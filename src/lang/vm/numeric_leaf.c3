module punk;

const int NUMERIC_LEAF_REGISTERS = 64;
const int NUMERIC_LEAF_BUDGET = 8192;

struct NumericRegister {
    union {
        long integer;
        double real;
        VectorFloats lanes;
    }
    VmValueKind kind;
    char lane_count;
}

fn bool numeric_leaf_body(ProgramImage* image, VmFunction function, VmInst[] code) {
    if (code.len < 10 || code.len > 96 || function.register_count > NUMERIC_LEAF_REGISTERS) return false;
    bool has_control_flow = false;
    int result_list = -1;
    foreach (i, &inst : code) {
        switch (inst.op) {
            case JUMP:
            case BRANCH_BOOL:
            case RANGE_NEXT:
            case RANGE_NEXT_LOCAL:
                has_control_flow = true;
            case LIST_NEW:
                if (result_list >= 0 || inst.src3 != 0 ||
                    image.value_types[image.value_types[inst.src1].child_id].kind != INT ||
                    i + 1 >= code.len || code[i + 1].op != STORE_LOCAL ||
                    code[i + 1].src1 != inst.dst) return false;
                result_list = code[i + 1].dst;
            case LIST_MUTATE:
                if (result_list < 0 || inst.dst != result_list || inst.src3 != (int)StorageWriteKind.PUSH) return false;
            case LOAD_INT: case LOAD_FLOAT: case LOAD_LOCAL: case STORE_LOCAL:
            case MOV: case RELEASE_TEMPS: case COERCE_VALUE:
            case ADD: case SUB: case MUL: case DIV: case FLOAT_CONST: case INT_RIGHT_CONST:
            case INT_DIV_CONST: case INT_RIGHT_COMPARE: case INT_RIGHT_COMPARE_BRANCH:
            case CMP_EQ: case CMP_NE: case CMP_LT: case CMP_LE: case CMP_GT: case CMP_GE:
            case RET:
                break;
            case INDEX_STATIC_KEY:
                if (inst.src3 >= 0) return false;
            default: return false;
        }
    }
    return has_control_flow;
}

fn double NumericRegister.number(NumericRegister* slot) @inline {
    return slot.kind == FLOAT ? slot.real : (double)slot.integer;
}

fn bool NumericRegister.store(NumericRegister* dst, NumericRegister* src) @inline {
    if (src.kind == INT) {
        if (!fits_int(src.integer)) return false;
        dst.integer = src.integer;
    } else if (src.kind == FLOAT) {
        dst.real = (double)(float)src.real;
    } else {
        return false;
    }
    dst.kind = src.kind;
    return true;
}

fn bool? Vm.try_numeric_leaf(Vm* vm, VmFunction* function, VmValue[] args, int destination) {
    if (vm.assignment_active || vm.frame_ptr + 1 >= MAX_FRAME_DEPTH ||
        (long)vm.stack.count + function.register_count > vm.stack.capacity) return false;
    int available = NUMERIC_LEAF_BUDGET;
    if (vm.limit_instructions && vm.instructions_remaining < available) available = (int)vm.instructions_remaining;
    if (available < 4) return false;

    NumericRegister[NUMERIC_LEAF_REGISTERS] locals @noinit;
    for (int i = 0; i < function.register_count; i++) locals[i].kind = INVALID;
    foreach (i, &argument : args) {
        NumericRegister* dst = &locals[i];
        dst.kind = argument.kind;
        switch (argument.kind) {
            case INT: dst.integer = argument.ival;
            case FLOAT: dst.real = argument.fval;
            case BOOL: dst.integer = (long)argument.bval;
            case VECTOR:
                if (argument.vector.integral) return false;
                dst.lanes = argument.fvec;
                dst.lane_count = argument.vector.lanes;
            default: return false;
        }
    }

    // A declined run has no externally visible effects. The ordinary frame
    // can repeat the call to report its original fault and source span.
    VmInst* code = vm.image.code.array_view().ptr;
    VmInst* ip = code + function.code_start;
    int left = available;
    int result_list = -1;
    TypeId list_type = TYPE_INVALID;
    int[64] items @noinit;
    int item_count = 0;
    while (left-- > 0) {
        VmInst* inst = ip++;
        NumericRegister* dst = &locals[inst.dst];
        VmOp op = inst.op;
        switch (op) {
            case LOAD_INT:
                dst.kind = INT;
                dst.integer = vm.image.statics[inst.src1].ival;
            case LOAD_FLOAT:
                dst.kind = FLOAT;
                dst.real = vm.image.statics[inst.src1].fval;
            case LOAD_LOCAL:
            case MOV:
                if (locals[inst.src1].kind == LIST) return false;
                *dst = locals[inst.src1];
            case STORE_LOCAL:
                NumericRegister* source = &locals[inst.src1];
                if (source.kind == LIST) {
                    if (result_list >= 0 || !left) return false;
                    result_list = inst.dst;
                    dst.kind = LIST;
                    source.kind = INVALID;
                } else if (inst.dst == result_list || !dst.store(source)) {
                    return false;
                }
            case LIST_NEW:
                dst.kind = LIST;
                list_type = inst.src1;
            case LIST_MUTATE:
                NumericRegister* input = &locals[inst.src1];
                if (dst.kind != LIST || input.kind != INT || !fits_int(input.integer) || item_count == items.len) return false;
                items[item_count++] = (int)input.integer;
            case COERCE_VALUE:
                NumericRegister* src = &locals[inst.src1];
                TypeKind kind = vm.image.value_types[inst.src2].kind;
                if (kind == FLOAT && src.kind == INT) {
                    dst.real = (double)(float)src.integer;
                    dst.kind = FLOAT;
                } else if ((kind != INT || src.kind != INT) && (kind != FLOAT || src.kind != FLOAT)) {
                    return false;
                } else if (!dst.store(src)) {
                    return false;
                }
            case INDEX_STATIC_KEY:
                NumericRegister* source = &locals[inst.src1];
                if (source.kind != VECTOR) return false;
                int lane = (int)inst.vector_lane - 1;
                if ((uint)lane >= source.lane_count) return false;
                dst.real = (double)source.lanes[lane];
                dst.kind = FLOAT;
            case FLOAT_CONST:
                NumericRegister* src = &locals[inst.src1];
                if (!src.kind.scalar_number()) return false;
                double a = src.number();
                double b = (double)bitcast(inst.src3, float);
                VmOp arithmetic = (VmOp)inst.src2;
                dst.real = arithmetic == ADD ? a + b : arithmetic == SUB ? a - b : arithmetic == MUL ? a * b : a / b;
                dst.kind = FLOAT;
            case INT_DIV_CONST:
                NumericRegister* src = &locals[inst.src1];
                if (left < 2 || src.kind != INT || !fits_int(src.integer)) return false;
                left -= 2;
                dst.kind = INT;
                dst.integer = divide_by_positive_constant((int)src.integer, inst.src2, inst.src3);
            case INT_RIGHT_COMPARE:
            case INT_RIGHT_COMPARE_BRANCH:
                NumericRegister* source = &locals[inst.src1];
                if (source.kind != INT) return false;
                bool? result = compare_integers((VmOp)inst.src2, source.integer, inst.src3);
                if (catch err = result) return false;
                dst.kind = BOOL;
                dst.integer = (long)result;
                if (op == INT_RIGHT_COMPARE_BRANCH && left > 0) {
                    left--;
                    ip = code + (result ? ip.src2 : ip.src3);
                }
            case INT_RIGHT_CONST:
                NumericRegister* src = &locals[inst.src1];
                if (src.kind != INT) return false;
                VmOp arithmetic = (VmOp)inst.src2;
                int operand = inst.src3;
                if (arithmetic == MOD && operand > 0 && (operand & (operand - 1)) == 0) {
                    long residue = (long)((ulong)src.integer & (uint)(operand - 1));
                    dst.integer = src.integer < 0 && residue ? residue - operand : residue;
                } else if (fits_int(src.integer)) {
                    long a = src.integer;
                    switch (arithmetic) {
                        case ADD: dst.integer = a + operand;
                        case SUB: dst.integer = a - operand;
                        case MUL: dst.integer = a * operand;
                        case MOD:
                            if (operand <= 0) return false;
                            dst.integer = (int)a % operand;
                        default: return false;
                    }
                } else {
                    long? value = integer_arithmetic(arithmetic, src.integer, operand);
                    if (catch err = value) return false;
                    dst.integer = value;
                }
                dst.kind = INT;
            case ADD: case SUB: case MUL: case DIV:
                NumericRegister* lhs = &locals[inst.src1];
                NumericRegister* rhs = &locals[inst.src2];
                if (!lhs.kind.scalar_number() || !rhs.kind.scalar_number()) return false;
                if (lhs.kind == INT && rhs.kind == INT && op != DIV) {
                    long a = lhs.integer;
                    long b = rhs.integer;
                    if (fits_int(a) && fits_int(b)) {
                        dst.integer = op == ADD ? a + b : op == SUB ? a - b : a * b;
                    } else {
                        long? value = integer_arithmetic(op, a, b);
                        if (catch err = value) return false;
                        dst.integer = value;
                    }
                    dst.kind = INT;
                } else {
                    double a = lhs.number();
                    double b = rhs.number();
                    dst.real = op == ADD ? a + b : op == SUB ? a - b : op == MUL ? a * b : a / b;
                    dst.kind = FLOAT;
                }
            case CMP_EQ: case CMP_NE: case CMP_LT: case CMP_LE: case CMP_GT: case CMP_GE:
                NumericRegister* lhs = &locals[inst.src1];
                NumericRegister* rhs = &locals[inst.src2];
                if (!lhs.kind.scalar_number() || !rhs.kind.scalar_number()) return false;
                bool? result;
                if (lhs.kind == INT && rhs.kind == INT) {
                    result = compare_integers(op, lhs.integer, rhs.integer);
                } else {
                    double a = lhs.kind == INT ? comparison_float(lhs.integer) : lhs.real;
                    double b = rhs.kind == INT ? comparison_float(rhs.integer) : rhs.real;
                    result = compare_numbers(op, a, b);
                }
                if (catch err = result) return false;
                dst.integer = (long)result;
                dst.kind = BOOL;
                if (left > 0 && ip.op == BRANCH_BOOL && ip.src1 == inst.dst) {
                    left--;
                    ip = code + (result ? ip.src2 : ip.src3);
                }
            case RANGE_NEXT:
            case RANGE_NEXT_LOCAL:
                NumericRegister* stop = &locals[inst.src1];
                if (left < 4 || dst.kind != INT || stop.kind != INT) return false;
                if (function.affine_plan) {
                    AffinePlan* plan = &vm.image.affine_plans[(sz)function.affine_plan - 1];
                    if (inst == code + plan.edge && result_list == plan.list_slot &&
                        append_affine_tail(plan, locals[..], items[..], &item_count, &left, dst.integer, stop.integer)) {
                        ip = code + inst.src3;
                        break;
                    }
                }
                left -= 4;
                ip = code + (++dst.integer < stop.integer ? inst.src2 : inst.src3);
            case JUMP:
                if (inst.src3 && left >= inst.src3) {
                    ip = code + inst.src2;
                    left -= inst.src3;
                } else {
                    ip = code + inst.src1;
                }
            case BRANCH_BOOL:
                NumericRegister* test = &locals[inst.src1];
                if (test.kind != BOOL) return false;
                ip = code + (test.integer ? inst.src2 : inst.src3);
            case RELEASE_TEMPS:
                for (int i = 0; i < inst.src2; i++) locals[inst.src1 + i].kind = INVALID;
            case RET:
                NumericRegister* src = &locals[inst.src1];
                VmValue result;
                switch (src.kind) {
                    case INT:
                        if (!fits_int(src.integer)) return false;
                        result = int_value((int)src.integer);
                    case FLOAT: result = float_value((float)src.real);
                    case BOOL: result = bool_value(src.integer != 0);
                    case LIST:
                        if (inst.src1 != result_list || list_type == TYPE_INVALID) return false;
                        result = { .kind = LIST, .list = new_packed_integer_result(list_type, items[:item_count]),
                            .revision = (ulong)item_count + 1 };
                    default: return false;
                }
                if (vm.limit_instructions) vm.instructions_remaining -= available - (long)left;
                if (destination >= 0) {
                    defer (catch err) result.clear_value();
                    vm.reg(destination)!.replace_value(result);
                } else if (result.kind.owns_storage()) {
                    result.clear_value();
                }
                return true;
            default: return false;
        }
    }
    return false;
}
