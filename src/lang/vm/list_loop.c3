module punk;

// A straight-line list loop with scalar or vector work can share one dispatch
// for its back edge and body. The original bytecode remains the fallback.
fn bool code_is_list_loop(VmInst[] code, int edge_ip) {
    VmInst* edge = &code[edge_ip];
    if (edge.op != RANGE_NEXT) return false;
    int body = edge.src2;
    int count = edge_ip - body - 1;
    if (count < 3 || count > 48 || code[edge_ip - 1].op != JUMP ||
        code[edge_ip - 1].src1 != edge_ip) return false;
    VmInst* read = &code[body];
    VmInst* bind = &code[body + 1];
    if ((read.op != INDEX_VALUE_STORE && read.op != FOR_INDEX_VALUE_STORE) || read.src2 != edge.dst ||
        bind.op != STORE_LOCAL || bind.src1 != read.dst || bind.dst == read.dst) return false;

    foreach (i, &inst : code[body:count]) {
        switch (inst.op) {
            case FOR_INDEX_VALUE_STORE:
            case INDEX_VALUE_STORE:
                if (i != 0) return false;
            case INDEX_VALUE:
            case LOAD_INT:
            case LOAD_FLOAT:
            case LOAD_LOCAL:
            case STORE_LOCAL:
            case ADD:
            case SUB:
            case MUL:
            case INT_RIGHT_CONST:
            case DOT_VECTOR:
            case VECTOR_NEW:
            case CAST_TO_INT:
                // The loop's private cursor and captured bound cannot be written.
                if (inst.dst == edge.dst || inst.dst == edge.src1) return false;
            case ADD_STORE_LOCAL:
                if (i + 1 >= count) return false;
                VmInst* store = &code[body + i + 1];
                if (store.op != STORE_LOCAL || store.dst != inst.src1 || store.src1 != inst.dst) return false;
            default: return false;
        }
    }
    return true;
}

fn bool Vm.try_list_loop(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* edge) {
    if (vm.assignment_active) return false;
    int body = edge.src2;
    int next = vm.inst_ptr - 1;
    VmInst[] instructions = code[body:next - body - 1];
    VmInst* read = &instructions[0];
    VmValue* collection;
    if (read.op == FOR_INDEX_VALUE_STORE) {
        if (vm.for_storage_guards.is_empty()) return false;
        ForStorageGuard* guard = &vm.for_storage_guards[vm.for_storage_guards.len() - 1];
        if (guard.detached) {
            collection = &guard.snapshot;
        } else {
            if (!guard.indices.is_empty()) return false;
            int slot = guard.slot;
            if (slot < 0) {
                if ((uint)~slot >= vm.globals.len()) return false;
                collection = &vm.globals[(sz)~slot];
            } else {
                if (slot >= vm.stack.count) return false;
                collection = &vm.stack.data[slot];
            }
        }
    } else {
        collection = &frame[read.src1];
    }
    if (collection.kind != LIST) return false;
    VmListItems* items = &collection.list.items;
    int[] integers = items.packed ? items.integers.array_view() : {};

    VmValue* cursor = &frame[edge.dst];
    int bound = frame[edge.src1].ival;
    if (cursor.ival < 0 || (uint)bound > items.len()) return false;

    VmValue* value = &frame[read.dst];
    VmValue* binding = &frame[instructions[1].dst];
    bool budgeted = vm.limit_instructions;
    int body_cost = (int)instructions.len + 1; // Include the jump to the back edge.
    foreach (&inst : instructions) {
        // All writes made by the loop keep these destinations non-owning.
        if (frame[inst.dst].kind.owns_storage()) return false;
    }
    if (budgeted) body_cost += list_loop_operand_cost(instructions);
    if (budgeted && vm.instructions_remaining < 4) return false;
    int edge_cost = 4; // The dispatcher charged the first instruction.
    while (true) {
        if (budgeted) {
            if (vm.instructions_remaining < edge_cost) {
                vm.inst_ptr = next;
                return true;
            }
            vm.instructions_remaining -= edge_cost;
        }
        int index = ++cursor.ival;
        if (index >= bound) {
            vm.inst_ptr = edge.src3;
            return true;
        }
        vm.inst_ptr = body;
        if (budgeted && vm.instructions_remaining < body_cost) return true;

        if (integers.ptr != null) {
            int element = integers[index];
            value.kind = INT;
            value.revision = 0;
            value.wide = false;
            value.ival = element;
            binding.kind = INT;
            binding.revision++;
            binding.wide = false;
            binding.ival = element;
        } else {
            VmValue element = items.values[index];
            if (!list_loop_value(element.kind)) return true;
            *value = element;
            if (!list_loop_store(binding, value)) {
                vm.inst_ptr = body + 1;
                if (budgeted) vm.instructions_remaining--;
                return true;
            }
        }

        for (int i = 2; i < instructions.len; i++) {
            VmInst* inst = &instructions[i];
            if (!vm.list_loop_instruction(frame, inst)) {
                vm.inst_ptr = body + i;
                if (budgeted) vm.instructions_remaining -= (long)i + list_loop_operand_cost(instructions[:i]);
                return true;
            }
            if (inst.op == ADD_STORE_LOCAL) i++; // The following store is part of the operation.
        }
        if (budgeted) vm.instructions_remaining -= body_cost;
        edge_cost = 5;
    }
}

fn int list_loop_operand_cost(VmInst[] instructions) {
    int cost = 0;
    foreach (&inst : instructions) {
        if (inst.op == DOT_VECTOR) cost += 2;
        if (inst.op == VECTOR_NEW) cost += inst.src3;
    }
    return cost;
}

fn bool list_loop_value(VmValueKind kind) @inline {
    return kind == INT || kind == FLOAT || kind == VECTOR;
}

fn long list_loop_integer(VmValue* value) @inline {
    return value.wide ? value.wide_int : value.ival;
}

fn void list_loop_set_integer(VmValue* dst, long result) @inline {
    dst.revision = 0;
    dst.kind = INT;
    dst.wide = !fits_int(result);
    if (dst.wide) {
        dst.wide_int = result;
    } else {
        dst.ival = (int)result;
    }
}

fn bool list_loop_store(VmValue* dst, VmValue* src) @inline {
    if (!list_loop_value(src.kind) || src.wide) return false;
    ulong revision = dst.revision + 1;
    *dst = *src;
    dst.revision = revision;
    return true;
}

fn bool Vm.list_loop_instruction(Vm* vm, VmValue[] frame, VmInst* inst) @inline {
    VmValue* dst = &frame[inst.dst];
    switch (inst.op) {
        case LOAD_INT:
        case LOAD_FLOAT:
            *dst = vm.image.statics[inst.src1];
        case LOAD_LOCAL:
            VmValue* lhs = &frame[inst.src1];
            if (!list_loop_value(lhs.kind)) return false;
            *dst = *lhs;
        case STORE_LOCAL:
            return list_loop_store(dst, &frame[inst.src1]);
        case INDEX_VALUE:
            VmValue* list = &frame[inst.src1];
            VmValue* index = &frame[inst.src2];
            if (list.kind != LIST || index.kind != INT || index.wide ||
                (uint)index.ival >= list.list.items.len()) return false;
            VmValue element = list.list.items[index.ival];
            if (!list_loop_value(element.kind)) return false;
            *dst = element;
        case DOT_VECTOR:
            VmValue* lhs = &frame[inst.src1];
            VmValue* rhs = &frame[inst.src2];
            if (lhs.kind != VECTOR || rhs.kind != VECTOR || lhs.vector.integral || rhs.vector.integral ||
                lhs.vector.lanes != rhs.vector.lanes) return false;
            *dst = float_value(dot_float_lanes(lhs.fvec, rhs.fvec, lhs.vector.lanes));
            vm.cursor_span = &inst.span;
        case VECTOR_NEW:
            VectorShape shape = vm.image.value_types[inst.src1].vector;
            if (shape.integral) return false;
            VectorFloats lanes = {};
            for (int lane = 0; lane < inst.src3; lane++) {
                int reg = vm.image.vector_operands[(sz)inst.src2 + lane];
                VmValue* value = &frame[reg];
                if (value.kind != FLOAT || value.wide) return false;
                lanes[lane] = value.fval;
            }
            *dst = { .kind = VECTOR, .vector = shape, .fvec = lanes };
        case CAST_TO_INT:
            VmValue* lhs = &frame[inst.src1];
            if (lhs.kind == INT && !lhs.wide) {
                *dst = *lhs;
            } else if (lhs.kind == FLOAT) {
                int? value = checked_float_to_int(lhs.wide ? lhs.wide_float : (double)lhs.fval);
                if (catch err = value) return false;
                *dst = int_value(value);
            } else {
                return false;
            }
        case ADD_STORE_LOCAL:
            VmValue* target = &frame[inst.src1];
            VmValue* rhs = &frame[inst.src2];
            if (target.kind != INT || target.wide || rhs.kind != INT || rhs.wide) return false;
            long sum = (long)target.ival + rhs.ival;
            if (!fits_int(sum)) return false;
            target.ival = (int)sum;
            target.revision++;
        case ADD:
        case SUB:
        case MUL:
        case INT_RIGHT_CONST:
            VmOp op = inst.op;
            VmValue* lhs = &frame[inst.src1];
            long right;
            bool narrow = !lhs.wide;
            if (op == INT_RIGHT_CONST) {
                if (lhs.kind != INT) return false;
                op = (VmOp)inst.src2;
                right = inst.src3;
            } else {
                VmValue* rhs = &frame[inst.src2];
                if (op == ADD && lhs.kind == VECTOR && rhs.kind == VECTOR &&
                    !lhs.vector.integral && !rhs.vector.integral && lhs.vector.same_dimensions(rhs.vector)) {
                    WideVectorFloats sum = (WideVectorFloats)lhs.fvec + (WideVectorFloats)rhs.fvec;
                    *dst = pack_float_vector(lhs.vector, sum);
                    return true;
                }
                if (lhs.kind != INT || rhs.kind != INT) return false;
                narrow = narrow && !rhs.wide;
                right = list_loop_integer(rhs);
            }
            long left = list_loop_integer(lhs);
            long? value;
            switch (op) {
                case ADD: value = narrow ? left + right : left.overflow_add(right);
                case SUB: value = narrow ? left - right : left.overflow_sub(right);
                case MUL: value = narrow ? left * right : left.overflow_mul(right);
                case MOD:
                    if (right <= 0 || (right & (right - 1)) != 0) return false;
                    long residue = (long)((ulong)left & (ulong)(right - 1));
                    value = left < 0 && residue != 0 ? residue - right : residue;
                default: return false;
            }
            if (catch err = value) return false;
            list_loop_set_integer(dst, value);
        default: return false;
    }
    return true;
}
