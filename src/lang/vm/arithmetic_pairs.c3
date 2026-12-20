module punk;

// Combine adjacent bytecodes while retaining the original operands and spans.
// If a runtime kind, range check, or budget disallows the pair, execute the
// same operations through the normal dispatcher.
fn void mark_arithmetic_pairs(ProgramImage* image, VmInst[] code) {
    for (int i = 0; i + 1 < (int)code.len; i++) {
        VmInst* first = &code[i];
        VmInst* next = first + 1;
        if (first.op == LOAD_LOCAL && (next.op == BRANCH_BOOL || next.op == BRANCH_ADD_LOCAL) &&
            next.src1 == first.dst) {
            first.op = LOCAL_BRANCH;
            i++;
        } else if (first.op >= CMP_EQ && first.op <= CMP_GE && next.op == BRANCH_BOOL && next.src1 == first.dst) {
            first.first_op = first.op;
            first.op = COMPARE_BRANCH;
            i++;
        } else if (first.first_op == VECTOR_PRODUCT_PAIR && i + 14 < (int)code.len &&
            mark_vector_product_pair(image, first[:15])) {
            i += 14;
        } else if (i + 2 < (int)code.len && first.op == FLOAT_CONST && next.op == FLOAT_CONST &&
            next.src1 == first.dst && first[2].op == STORE_LOCAL && first[2].src1 == next.dst) {
            first.op = FLOAT_PAIR_STORE;
            i += 2;
        } else if ((first.op == ADD || first.op == SUB || first.op == MUL || first.op == DIV) &&
            next.op == STORE_LOCAL && next.src1 == first.dst) {
            first.first_op = first.op;
            first.op = ARITHMETIC_STORE;
            i++;
        } else if (first.op == INT_RIGHT_CONST && next.op == STORE_LOCAL && next.src1 == first.dst) {
            first.op = INT_CONST_STORE;
            i++;
        } else if (first.op == INT_RIGHT_CONST && (next.op == ADD || next.op == SUB || next.op == MUL) &&
            (next.src1 == first.dst) != (next.src2 == first.dst)) {
            first.op = INT_CONST_PAIR;
            i++;
        } else if (i + 2 < (int)code.len && first.op == INDEX_STATIC_KEY && next.op == INDEX_STATIC_KEY &&
            first.src3 < 0 && next.src3 < 0 && first.vector_lane && next.vector_lane &&
            first[2].op == MUL && first[2].src1 == first.dst && first[2].src2 == next.dst) {
            first.op = VECTOR_COMPONENT_PRODUCT;
            i += 2;
        } else if (i + 3 < (int)code.len && first.op == INDEX_REFERENCE && next.op == DIV &&
            next.src1 == first.dst && first[2].op == ADD_STORE_LOCAL && first[2].src2 == next.dst &&
            first[3].op == STORE_LOCAL && first[3].dst == first[2].src1 && first[3].src1 == first[2].dst) {
            first.op = LIST_DIVIDE_ACCUMULATE;
            i += 3;
        }
    }
}

fn bool run_integer_constant_pair(VmValue[] frame, VmInst* inst) {
    VmInst* next = inst + 1;
    VmValue* input = &frame[inst.src1];
    bool first_is_left = next.src1 == inst.dst;
    VmValue* other = &frame[first_is_left ? next.src2 : next.src1];
    if (input.kind != INT || other.kind != INT || input.wide || other.wide) return false;
    int value = input.ival;
    int immediate = inst.src3;
    long intermediate;
    switch ((VmOp)inst.src2) {
        case ADD: intermediate = (long)value + immediate;
        case SUB: intermediate = (long)value - immediate;
        case MUL: intermediate = (long)value * immediate;
        case MOD:
            if (immediate <= 0) return false;
            intermediate = value % immediate;
        default: return false;
    }
    VmOp operation = next.op == RUN_SCALARS ? next.first_op : next.op;
    long result;
    switch (operation) {
        case ADD: result = intermediate + other.ival;
        case SUB: result = first_is_left ? intermediate - other.ival : (long)other.ival - intermediate;
        case MUL:
            long? checked = intermediate.overflow_mul(other.ival);
            if (catch err = checked) return false;
            result = checked;
        default: return false;
    }
    frame[inst.dst].set_integer_result(intermediate);
    frame[next.dst].set_integer_result(result);
    return true;
}

fn bool product_of_vector_components(VmValue[] frame, VmInst* inst) {
    VmInst* second = inst + 1;
    VmValue* a = &frame[inst.src1];
    VmValue* b = &frame[second.src1];
    int a_lane = (int)inst.vector_lane - 1;
    int b_lane = (int)second.vector_lane - 1;
    if (a.kind != VECTOR || b.kind != VECTOR || a.vector.integral || b.vector.integral ||
        (uint)a_lane >= a.vector.lanes || (uint)b_lane >= b.vector.lanes) return false;
    float left = a.fvec[a_lane];
    float right = b.fvec[b_lane];
    frame[inst.dst].set_stored_float(left);
    frame[second.dst].set_stored_float(right);
    frame[inst[2].dst].set_wide_float((double)left * right);
    return true;
}

fn bool Vm.accumulate_list_quotient(Vm* vm, VmValue[] frame, VmInst* inst) {
    if (vm.assignment_active) return false;
    VmValue* base = &frame[inst.src1];
    VmValue* index = &frame[inst.src2];
    VmValue* divisor = &frame[inst[1].src2];
    VmValue* total = &frame[inst[2].src1];
    if (index.kind != INT || index.wide || !divisor.kind.scalar_number() ||
        total.kind != FLOAT || total.wide) return false;
    if (base.kind == REFERENCE) {
        VmReference* ref = base.reference;
        if (ref.path.keys.len || (uint)ref.address >= (uint)vm.stack.count) return false;
        base = &vm.stack.data[ref.address];
    }
    if (base.kind != LIST) return false;
    VmListItems* items = &base.list.items;
    if (items.packed || (usz)index.ival >= (usz)items.values.len()) return false;
    VmValue* item = &items.values[index.ival];
    if (!item.kind.scalar_number()) return false;
    double quotient = item.number_as_double() / divisor.number_as_double();
    float result = (float)((double)total.fval + quotient);
    frame[inst.dst].copy_from(item);
    frame[inst[1].dst].set_wide_float(quotient);
    total.fval = result;
    total.revision++;
    return true;
}

fn bool Vm.store_integer_constant_result(Vm* vm, VmValue[] frame, VmInst* inst) {
    if (vm.assignment_active) return false;
    VmValue* src = &frame[inst.src1];
    VmValue* target = &frame[inst[1].dst];
    if (src.kind != INT || src.wide || target.kind != INT) return false;
    int a = src.ival;
    int b = inst.src3;
    long result;
    switch ((VmOp)inst.src2) {
        case ADD: result = (long)a + b;
        case SUB: result = (long)a - b;
        case MUL: result = (long)a * b;
        case MOD:
            if (b <= 0) return false;
            if ((b & (b - 1)) == 0) {
                long residue = (long)((uint)a & (uint)(b - 1));
                result = a < 0 && residue ? residue - b : residue;
            } else {
                result = a % b;
            }
        default: return false;
    }
    if (!fits_int(result)) return false;
    frame[inst.dst].set_stored_int((int)result);
    target.ival = (int)result;
    target.wide = false;
    target.revision++;
    return true;
}

// Recognize two sums or differences of paired vector components. All
// intermediate registers belong to the enclosing vector expression.
fn bool mark_vector_product_pair(ProgramImage* image, VmInst[] code) {
    VmInst* result = &code[14];
    if (result.op != VECTOR_NEW || result.src3 != 2 || image.value_types[result.src1].vector.integral) return false;
    for (int lane = 0; lane < 2; lane++) {
        VmInst* part = &code[lane * 7];
        VmInst* combine = part + 6;
        if ((combine.op != ADD && combine.op != SUB) || combine.src1 != part[2].dst ||
            combine.src2 != part[5].dst || image.vector_operands[(sz)result.src2 + lane] != combine.dst) return false;
        for (int pair = 0; pair < 2; pair++) {
            VmInst* a = part + pair * 3;
            VmInst* b = a + 1;
            VmInst* product = a + 2;
            if (a.op != INDEX_STATIC_KEY || b.op != INDEX_STATIC_KEY || a.src3 >= 0 || b.src3 >= 0 ||
                !a.vector_lane || !b.vector_lane || a.src1 != code[0].src1 || b.src1 != code[1].src1 ||
                product.op != MUL || product.src1 != a.dst || product.src2 != b.dst) return false;
        }
    }
    char max_lane = 0;
    for (int i = 0; i < 14; i++) {
        if (code[i].op == INDEX_STATIC_KEY && code[i].vector_lane > max_lane) max_lane = code[i].vector_lane;
    }
    code[0].run_length = max_lane;
    code[0].op = VECTOR_PRODUCT_PAIR;
    return true;
}

fn bool Vm.execute_vector_product_pair(Vm* vm, VmValue[] frame, VmInst* code) {
    VmValue* a = &frame[code[0].src1];
    VmValue* b = &frame[code[1].src1];
    if (a.kind != VECTOR || b.kind != VECTOR || a.vector.integral || b.vector.integral ||
        a.vector.lanes < code[0].run_length || b.vector.lanes < code[0].run_length) return false;
    WideVectorFloats x = { a.fvec[code[0].vector_lane - 1], a.fvec[code[3].vector_lane - 1],
        a.fvec[code[7].vector_lane - 1], a.fvec[code[10].vector_lane - 1] };
    WideVectorFloats y = { b.fvec[code[1].vector_lane - 1], b.fvec[code[4].vector_lane - 1],
        b.fvec[code[8].vector_lane - 1], b.fvec[code[11].vector_lane - 1] };
    WideVectorFloats p = x * y;
    VectorShape shape = vm.image.value_types[code[14].src1].vector;
    VectorFloats lanes = { (float)(code[6].op == ADD ? p[0] + p[1] : p[0] - p[1]),
        (float)(code[13].op == ADD ? p[2] + p[3] : p[2] - p[3]), 0, 0 };
    frame[code[14].dst].replace_value({ .kind = VECTOR, .vector = shape, .fvec = lanes });
    return true;
}

fn double evaluate_float_pair(VmOp op, double lhs, double rhs) @inline {
    return op == ADD ? lhs + rhs : op == SUB ? lhs - rhs : op == MUL ? lhs * rhs : lhs / rhs;
}

fn bool Vm.store_float_pair(Vm* vm, VmValue[] frame, VmInst* inst) {
    if (vm.assignment_active) return false;
    VmValue* source = &frame[inst.src1];
    VmValue* target = &frame[inst[2].dst];
    if (!source.kind.scalar_number() || target.kind != FLOAT) return false;
    double first = evaluate_float_pair((VmOp)inst.src2, source.number_as_double(), (double)bitcast(inst.src3, float));
    double second = evaluate_float_pair((VmOp)inst[1].src2, first, (double)bitcast(inst[1].src3, float));
    frame[inst.dst].set_wide_float(first);
    frame[inst[1].dst].set_wide_float(second);
    target.fval = (float)second;
    target.wide = false;
    target.revision++;
    return true;
}

fn bool Vm.store_arithmetic_result(Vm* vm, VmValue[] frame, VmInst* inst) {
    if (vm.assignment_active) return false;
    VmValue* lhs = &frame[inst.src1];
    VmValue* rhs = &frame[inst.src2];
    VmValue* target = &frame[inst[1].dst];
    VmValue* intermediate = &frame[inst.dst];
    VmOp op = inst.first_op;
    if (lhs.kind == INT && rhs.kind == INT && op != DIV) {
        if (target.kind != INT || lhs.wide || rhs.wide) return false;
        long a = lhs.ival;
        long b = rhs.ival;
        long result = op == ADD ? a + b : op == SUB ? a - b : a * b;
        if (!fits_int(result)) return false;
        intermediate.set_stored_int((int)result);
        target.ival = (int)result;
    } else {
        if (target.kind != FLOAT || !lhs.kind.scalar_number() || !rhs.kind.scalar_number()) return false;
        double result = evaluate_float_pair(op, lhs.number_as_double(), rhs.number_as_double());
        intermediate.set_wide_float(result);
        target.fval = (float)result;
    }
    target.wide = false;
    target.revision++;
    return true;
}

fn void mark_branch_accumulation(VmInst[] code, int ip, int start) {
    if (ip > start && code[ip - 1].op == INT_RIGHT_COMPARE_BRANCH) return;
    VmInst* condition = &code[ip];
    if (condition.src2 + 2 >= (int)code.len || condition.src3 + 2 >= (int)code.len) return;
    VmInst* yes = &code[condition.src2];
    VmInst* no = &code[condition.src3];
    if (yes.op == ADD_STORE_LOCAL && no.op == ADD_STORE_LOCAL &&
        yes[1].op == STORE_LOCAL && no[1].op == STORE_LOCAL &&
        yes[1].dst == yes.src1 && no[1].dst == no.src1 &&
        yes[1].src1 == yes.dst && no[1].src1 == no.dst &&
        yes[2].op == JUMP && no[2].op == JUMP && yes[2].src1 == no[2].src1) {
        condition.op = BRANCH_ADD_LOCAL;
    }
}

fn bool Vm.try_branch_accumulation(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* inst) {
    VmValue* condition = &frame[inst.src1];
    if (vm.assignment_active || condition.kind != BOOL) return false;
    VmInst* arm = &code[condition.bval ? inst.src2 : inst.src3];
    VmValue* target = &frame[arm.src1];
    VmValue* addend = &frame[arm.src2];
    if (target.kind == FLOAT && !target.wide && addend.kind.scalar_number()) {
        target.fval = (float)((double)target.fval + addend.number_as_double());
    } else if (target.kind == INT && !target.wide && addend.kind == INT && !addend.wide) {
        long sum = (long)target.ival + addend.ival;
        if (!fits_int(sum)) return false;
        target.ival = (int)sum;
    } else {
        return false;
    }
    target.revision++;
    vm.inst_ptr = arm[2].src1;
    return true;
}
