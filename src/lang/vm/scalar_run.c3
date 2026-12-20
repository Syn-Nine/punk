module punk;

// The first instruction retains its old operation for bailout. All later
// instructions are left untouched, including their source spans and budgets.
fn void mark_scalar_runs(VmInst[] block) {
    for (int i = 0; i < block.len;) {
        if (block[i].op == VECTOR_PRODUCT_PAIR) {
            i += 15;
            continue;
        }
        if (!scalar_run_operation(block[i].op)) {
            i++;
            continue;
        }
        int first = i++;
        while (i < block.len && i - first < 32 && scalar_run_operation(block[i].op)) i++;
        if (i - first < 4) continue;
        block[first].first_op = block[first].op;
        block[first].run_length = (char)(i - first);
        block[first].op = RUN_SCALARS;
    }
}

fn bool scalar_run_operation(VmOp op) {
    switch (op) {
        case ADD: case SUB: case MUL: case DIV:
        case INT_RIGHT_CONST: case FLOAT_CONST:
        case LOAD_LOCAL: case STORE_LOCAL: case MOV:
        case LOAD_INT: case LOAD_FLOAT:
        case INDEX_STATIC_KEY: case RELEASE_TEMPS: return true;
        default: return false;
    }
}

fn int Vm.execute_scalar_run(Vm* vm, VmValue[] registers, VmInst* first, int count) {
    if (vm.assignment_active) return 0;
    VmValue* frame = registers.ptr;
    for (int i = 0; i < count; i++) {
        VmInst* inst = first + i;
        VmOp op = i ? inst.op : inst.first_op;
        VmValue* dst = &frame[inst.dst];
        if (op != RELEASE_TEMPS && dst.kind.owns_storage()) return i;
        switch (op) {
            case LOAD_INT:
            case LOAD_FLOAT:
                *dst = vm.image.statics[inst.src1];
            case LOAD_LOCAL:
            case MOV:
                VmValue* source = &frame[inst.src1];
                if (source.kind.owns_storage()) return i;
                *dst = *source;
            case STORE_LOCAL:
                VmValue* source = &frame[inst.src1];
                if (dst.kind == INT && source.kind == INT && !source.wide) {
                    dst.ival = source.ival;
                } else if (dst.kind == FLOAT && source.kind == FLOAT) {
                    dst.fval = source.wide ? (float)source.wide_float : source.fval;
                } else {
                    return i;
                }
                dst.wide = false;
                dst.revision++;
            case INDEX_STATIC_KEY:
                VmValue* source = &frame[inst.src1];
                if (source.kind != VECTOR || inst.src3 >= 0) return i;
                int lane = (int)inst.vector_lane - 1;
                if ((uint)lane >= (uint)source.vector.lanes) return i;
                if (source.vector.integral) {
                    dst.set_stored_int(source.ivec[lane]);
                } else {
                    dst.set_stored_float(source.fvec[lane]);
                }
            case RELEASE_TEMPS:
                VmValue[] temps = registers[inst.src1:inst.src2];
                foreach (&temp : temps) if (temp.kind.owns_storage()) return i;
                foreach (&temp : temps) {
                    temp.kind = INVALID;
                    temp.wide = false;
                    temp.revision = 0;
                }
            case FLOAT_CONST:
                double a = frame[inst.src1].number_as_double();
                double b = (double)bitcast(inst.src3, float);
                VmOp arithmetic = (VmOp)inst.src2;
                dst.set_wide_float(arithmetic == ADD ? a + b : arithmetic == SUB ? a - b : arithmetic == MUL ? a * b : a / b);
            case INT_RIGHT_CONST:
                VmValue* source = &frame[inst.src1];
                if (source.kind != INT || source.wide) return i;
                int lhs = source.ival;
                int rhs = inst.src3;
                long result;
                switch ((VmOp)inst.src2) {
                    case ADD: result = (long)lhs + rhs;
                    case SUB: result = (long)lhs - rhs;
                    case MUL: result = (long)lhs * rhs;
                    case MOD:
                        if (rhs <= 0) return i;
                        if ((rhs & (rhs - 1)) == 0) {
                            int remainder = (int)((uint)lhs & (uint)(rhs - 1));
                            result = lhs < 0 && remainder != 0 ? (long)remainder - rhs : remainder;
                        } else {
                            result = lhs % rhs;
                        }
                    default: return i;
                }
                list_loop_set_integer(dst, result);
            case ADD:
            case SUB:
            case MUL:
            case DIV:
                VmValue* lhs = &frame[inst.src1];
                VmValue* rhs = &frame[inst.src2];
                if (!lhs.kind.scalar_number() || !rhs.kind.scalar_number()) return i;
                if (lhs.kind == INT && rhs.kind == INT && op != DIV) {
                    if (lhs.wide || rhs.wide) return i;
                    long a = lhs.ival;
                    long b = rhs.ival;
                    list_loop_set_integer(dst, op == ADD ? a + b : op == SUB ? a - b : a * b);
                } else {
                    double a = lhs.number_as_double();
                    double b = rhs.number_as_double();
                    double result = op == ADD ? a + b : op == SUB ? a - b : op == MUL ? a * b : a / b;
                    dst.set_wide_float(result);
                }
            default: return i;
        }
    }
    return count;
}
