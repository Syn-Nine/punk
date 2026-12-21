module punk;

const int INTEGER_LEAF_REGISTERS = 32;

// Straight-line integer functions can use a small interpreter register array
// when called with integers. All other calls use the normal VM frame.
fn bool integer_leaf_body(VmFunction function, VmInst[] code) {
    int count = function.register_count;
    if (code.len > 32 || count > INTEGER_LEAF_REGISTERS || function.param_count > count) return false;
    ulong initialized = (1UL << function.param_count) - 1;
    foreach (ip, inst : code) {
        switch (inst.op) {
            case RET:
                return ip + 1 == code.len && leaf_register_set(initialized, inst.src1, count);
            case LOAD_INT: break;
            case LOAD_LOCAL:
            case INT_RIGHT_CONST:
            case MOV:
                if (!leaf_register_set(initialized, inst.src1, count)) return false;
            case ADD:
            case SUB:
            case MUL:
            case MOD:
                if (!leaf_register_set(initialized, inst.src1, count) ||
                    !leaf_register_set(initialized, inst.src2, count)) return false;
            default: return false;
        }
        if ((uint)inst.dst >= (uint)count) return false;
        initialized |= 1UL << inst.dst;
    }
    return false;
}

fn bool leaf_register_set(ulong initialized, int index, int count) {
    return (uint)index < (uint)count && (initialized & (1UL << index)) != 0;
}

fn bool? Vm.try_integer_leaf(Vm* vm, VmFunction* function, VmValue[] args, int dst) {
    int count = function.code_count;
    if ((vm.limit_instructions && vm.instructions_remaining < count) ||
        vm.frame_ptr + 1 >= MAX_FRAME_DEPTH ||
        (long)vm.stack.count + function.register_count > vm.stack.capacity) return false;

    foreach (&argument : args) if (argument.kind != INT) return false;
    if (function.affine_plan) {
        AffinePlan* plan = &vm.image.affine_plans[(sz)function.affine_plan - 1];
        long value = plan.expression.constant;
        for (int i = 0; i < plan.slots; i++) value += plan.expression.factors[i] * args[plan.sources[i]].ival;
        return vm.finish_integer_leaf(count, dst, affine_remainder(value, plan.divisor));
    }
    VmInst[] instructions = vm.image.code.array_view()[function.code_start:count];
    if (count == 2 && instructions[0].op == INT_RIGHT_CONST) {
        VmInst* op = &instructions[0];
        // The two-op body only has parameters and this one result available.
        if (instructions[1].src1 == op.dst) {
            long? value = integer_arithmetic((VmOp)op.src2, args[op.src1].ival, op.src3);
            if (catch err = value) return false;
            return vm.finish_integer_leaf(count, dst, value);
        }
    }
    // Other integer leaves share the numeric register interpreter.
    return vm.try_numeric_leaf(function, args, dst);
}

fn bool? Vm.finish_integer_leaf(Vm* vm, int count, int dst, long result) @inline {
    if (!fits_int(result)) return false;
    vm.charge(count);
    if (dst >= 0) vm.reg(dst)!.replace_value(int_value((int)result));
    return true;
}
