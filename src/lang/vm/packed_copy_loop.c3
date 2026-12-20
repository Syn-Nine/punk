module punk;

// Retained snapshots can be built directly from the immutable packed source,
// with the same per-slot revisions as ordinary copy-on-write stores.
fn bool code_is_packed_copy_loop(VmInst[] code, int edge_index) {
    VmInst* edge = &code[edge_index];
    if (edge.op != RANGE_NEXT_LOCAL || edge_index - edge.src2 != 8) return false;
    VmInst[] ops = code[edge.src2:8];
    int binding = ops[0].dst;
    int snapshot = ops[1].dst;
    int source = ops[1].src1;
    int output = ops[6].dst;
    if (source == snapshot || source == output || snapshot == output ||
        binding == source || binding == snapshot || binding == output) return false;
    return ops[0].op == STORE_LOCAL && ops[0].src1 == edge.dst && ops[1].op == STORE_LOCAL &&
        ops[2].op == INT_RIGHT_CONST && ops[2].src1 == binding && ops[2].src2 == (int)VmOp.ADD &&
        ops[3].op == INT_RIGHT_CONST && ops[3].src1 == binding && ops[3].src2 == (int)VmOp.MOD &&
        ops[3].src3 > 0 && ops[4].op == INDEX_UPDATE_INT && ops[4].dst == snapshot &&
        ops[4].src1 == ops[2].dst && ops[4].src2 == ops[3].dst &&
        ops[5].op == LOAD_LOCAL && ops[5].src1 == binding &&
        ops[6].op == INDEX_STORE_ONE && ops[6].src1 == snapshot && ops[6].src2 == ops[5].dst &&
        ops[7].op == JUMP && ops[7].src1 == edge_index;
}

fn long apply_packed_update(VmOp op, int item, int operand) @inline {
    switch (op) {
        case ADD: return (long)item + operand;
        case SUB: return (long)item - operand;
        default: return (long)item * operand;
    }
}

fn bool packed_update_fits(VmOp op, int[] source, int low_operand, int high_operand) {
    int low = source[0];
    int high = low;
    foreach (item : source) {
        if (item < low) low = item;
        if (item > high) high = item;
    }
    return fits_int(apply_packed_update(op, low, low_operand)) &&
        fits_int(apply_packed_update(op, low, high_operand)) &&
        fits_int(apply_packed_update(op, high, low_operand)) &&
        fits_int(apply_packed_update(op, high, high_operand));
}

fn bool Vm.run_packed_copy_loop(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;
    VmInst[] ops = code[edge.src2:8];
    VmValue* source = &frame[ops[1].src1];
    VmValue* snapshot = &frame[ops[1].dst];
    VmValue* output = &frame[ops[6].dst];
    if (source.kind != LIST || !source.list.items.packed || output.kind != LIST ||
        output.list.refs != 1 || output.list.items.packed || snapshot.kind == REFERENCE ||
        vm.image.value_types[output.list.type_id].child_id != source.list.type_id) return false;
    VmValue* cursor = &frame[edge.dst];
    int first = cursor.ival + 1;
    int end = frame[edge.src1].ival;
    if (first < 0 || first >= end || (usz)end > (usz)output.list.items.values.len()) return false;
    int[] values = source.list.items.integers.array_view();
    int divisor = ops[3].src3;
    if ((uint)divisor > values.len || values.len > INLINE_PACKED_LIST_LIMIT) return false;
    int offset = ops[2].src3;
    long low = (long)first + offset;
    long high = (long)end - 1 + offset;
    VmOp operation = vm.image.integer_updates[ops[4].src3].operation;
    if (!fits_int(low) || !fits_int(high) || !packed_update_fits(operation, values, (int)low, (int)high)) return false;
    long count = (long)end - first;
    long cost = count * 14 + 4;
    if (vm.limit_instructions && vm.instructions_remaining < cost) return false;

    bool masked = (divisor & (divisor - 1)) == 0;
    int index;
    int operand;
    for (int i = first; i < end; i++) {
        index = masked ? i & (divisor - 1) : i % divisor;
        operand = i + offset;
        VmList* result = new_packed_integer_result(source.list.type_id, values);
        result.items.integers[index] = (int)apply_packed_update(operation, values[index], operand);
        output.list.items.values[i].store_value({ .kind = LIST, .list = result });
    }
    ulong snapshot_revision = snapshot.revision + (ulong)count;
    snapshot.copy_from(&output.list.items.values[(sz)end - 1]);
    snapshot.revision = snapshot_revision;
    VmValue* binding = &frame[ops[0].dst];
    ulong revision = binding.revision + (ulong)count;
    binding.set_stored_int(end - 1);
    binding.revision = revision;
    frame[ops[2].dst].set_stored_int(operand);
    frame[ops[3].dst].set_stored_int(index);
    frame[ops[5].dst].copy_from(binding);
    cursor.ival = end;
    vm.inst_ptr = edge.src3;
    if (vm.limit_instructions) vm.instructions_remaining -= cost;
    return true;
}
