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
        } else if ((first.op == ADD || first.op == SUB || first.op == MUL || first.op == DIV) &&
            next.op == STORE_LOCAL && next.src1 == first.dst) {
            first.first_op = first.op;
            first.op = ARITHMETIC_STORE;
            i++;
        }
    }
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
        long result = narrow_integer_arithmetic(op, a, b);
        if (!fits_int(result)) return false;
        intermediate.set_stored_int((int)result);
        target.ival = (int)result;
    } else {
        if (target.kind != FLOAT || !lhs.kind.scalar_number() || !rhs.kind.scalar_number()) return false;
        double result = basic_float_arithmetic(op, lhs.number_as_double(), rhs.number_as_double());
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
    } else if (target.is_stored_int() && addend.is_stored_int()) {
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
