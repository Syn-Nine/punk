module punk;

const int AFFINE_INPUTS = 4;

struct AffineExpression {
    long constant;
    long[AFFINE_INPUTS] factors;
}

struct AffinePlan {
    AffineExpression expression;
    int[AFFINE_INPUTS] sources;
    int slots;
    int divisor;
    int period;
    int edge;
    int binding;
    int list_slot;
    int iteration_cost;
}

struct AffineBuilder {
    AffineExpression[64] expressions;
    ulong initialized;
    ulong written;
    int parameters; // -1 allows any loop-invariant input.
    AffinePlan plan;
}

fn bool AffineBuilder.read_slot(AffineBuilder* builder, int slot, AffineExpression* result) {
    if ((uint)slot >= 64) return false;
    if (builder.initialized & (1UL << slot)) {
        *result = builder.expressions[slot];
        return true;
    }
    if ((builder.written & (1UL << slot)) || (builder.parameters >= 0 && slot >= builder.parameters)) return false;
    int input = 0;
    while (input < builder.plan.slots && builder.plan.sources[input] != slot) input++;
    if (input == AFFINE_INPUTS) return false;
    if (input == builder.plan.slots) builder.plan.sources[builder.plan.slots++] = slot;
    *result = {};
    result.factors[input] = 1;
    return true;
}

fn bool AffineExpression.scale(AffineExpression* expression, long factor) {
    long? scaled = expression.constant.overflow_mul(factor);
    if (catch err = scaled) return false;
    expression.constant = scaled;
    foreach (&coefficient : expression.factors) {
        long? term = coefficient.overflow_mul(factor);
        if (catch err = term) return false;
        *coefficient = term;
    }
    return true;
}

fn bool AffineExpression.small(AffineExpression* expression) {
    // With these bounds every intermediate is exact for int32 inputs.
    if (expression.constant < -1_000_000_000_000L || expression.constant > 1_000_000_000_000L) return false;
    foreach (coefficient : expression.factors) {
        if (coefficient < -1_000_000 || coefficient > 1_000_000) return false;
    }
    return true;
}

fn bool ProgramImage.build_affine_expression(ProgramImage* image, VmInst[] ops, int result,
        int parameters, AffinePlan* output, int periodic_binding = -1) {
    AffineBuilder builder = { .parameters = parameters };
    foreach (&op : ops) {
        if ((uint)op.dst >= 64) return false;
        builder.written |= 1UL << op.dst;
    }
    foreach (i, &op : ops) {
        AffineExpression value;
        AffineExpression right;
        if (op.op == LOAD_INT) {
            value = { .constant = image.statics[op.src1].ival };
        } else {
            if (!builder.read_slot(op.src1, &value)) return false;
            switch (op.op) {
                case LOAD_LOCAL:
                case MOV: break;
                case INT_RIGHT_CONST:
                    switch ((VmOp)op.src2) {
                        case ADD: value.constant += op.src3;
                        case SUB: value.constant -= op.src3;
                        case MUL: if (!value.scale(op.src3)) return false;
                        case MOD:
                            if (op.src3 <= 0) return false;
                            if (i + 1 == ops.len && op.dst == result) {
                                builder.plan.divisor = op.src3;
                            } else if (op.src1 == periodic_binding && builder.plan.period == 0 &&
                                builder.plan.slots < AFFINE_INPUTS) {
                                value = {};
                                value.factors[builder.plan.slots] = 1;
                                builder.plan.sources[builder.plan.slots++] = -1;
                                builder.plan.period = op.src3;
                            } else {
                                return false;
                            }
                        default: return false;
                    }
                case ADD:
                case SUB:
                    if (!builder.read_slot(op.src2, &right)) return false;
                    int sign = op.op == ADD ? 1 : -1;
                    value.constant += sign * right.constant;
                    for (int j = 0; j < AFFINE_INPUTS; j++) value.factors[j] += sign * right.factors[j];
                default: return false;
            }
        }
        if (!value.small()) return false;
        builder.expressions[op.dst] = value;
        builder.initialized |= 1UL << op.dst;
    }
    if (!builder.read_slot(result, &builder.plan.expression)) return false;
    *output = builder.plan;
    return true;
}

fn void ProgramImage.prepare_affine_plan(ProgramImage* image, VmFunction* function) {
    VmInst[] code = image.code.array_view();
    int first = function.code_start;
    int end = first + function.code_count;
    AffinePlan plan;
    if (function.integer_leaf && function.code_count >= 4 &&
        image.build_affine_expression(code[first:function.code_count - 1], code[end - 1].src1, function.param_count, &plan)) {
        image.affine_plans.push(plan);
        function.affine_plan = (int)image.affine_plans.len();
        return;
    }
    if (!function.numeric_leaf) return;
    for (int ip = first; ip < end; ip++) {
        VmInst* edge = &code[ip];
        if (edge.op != RANGE_NEXT_LOCAL || edge.src2 + 4 >= ip || edge.src3 + 1 >= end) continue;
        VmInst* binding = &code[edge.src2];
        VmInst* append = &code[ip - 2];
        VmInst* release = &code[edge.src3];
        VmInst* done = release + 1;
        if (append.op != LIST_MUTATE || append.src3 != (int)StorageWriteKind.PUSH ||
            code[ip - 1].op != JUMP || code[ip - 1].src1 != ip ||
            binding.op != STORE_LOCAL || binding.src1 != edge.dst ||
            release.op != RELEASE_TEMPS || done.op != RET || done.src1 != append.dst) continue;
        // This loop has no observable register results after the append.
        VmInst[] expression = code[edge.src2 + 1:ip - edge.src2 - 3];
        if (!image.build_affine_expression(expression, append.src1, -1, &plan)) continue;
        plan.edge = ip;
        plan.binding = binding.dst;
        plan.list_slot = append.dst;
        plan.iteration_cost = ip - edge.src2 + 5;
        image.affine_plans.push(plan);
        function.affine_plan = (int)image.affine_plans.len();
        return;
    }
}

fn long affine_remainder(long value, int divisor) @inline {
    if (!divisor) return value;
    return (divisor & (divisor - 1)) == 0 ? power_of_two_remainder(value, divisor) : value % divisor;
}

fn bool append_affine_tail(AffinePlan* plan, NumericRegister[] locals, int[] buffer, int* used,
        int* left, long cursor, long end) {
    if (!fits_int(cursor) || !fits_int(end)) return false;
    long count = end - cursor - 1;
    if (count <= 0 || count > (long)buffer.len - (long)*used) return false;
    long cost = count * plan.iteration_cost + 4;
    if (*left < cost) return false;
    long base = plan.expression.constant;
    long step = 0;
    for (int i = 0; i < plan.slots; i++) {
        int source = plan.sources[i];
        if (source == plan.binding) {
            step = plan.expression.factors[i];
        } else {
            NumericRegister* local = &locals[source];
            if (local.kind != INT || !fits_int(local.integer)) return false;
            base += plan.expression.factors[i] * local.integer;
        }
    }
    long value = base + step * (cursor + 1);
    for (int i = *used; i < *used + count; i++) {
        long item = affine_remainder(value, plan.divisor);
        if (!fits_int(item)) return false;
        buffer[i] = (int)item;
        value += step;
    }
    *used += (int)count;
    *left -= (int)cost;
    return true;
}
