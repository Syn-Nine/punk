module punk;

// A stored integer reached through a reference can stay unboxed across a
// range when the body contains only the validated arithmetic and write.
fn bool code_is_reference_recurrence(VmInst[] code, int edge_index) {
    VmInst* edge = &code[edge_index];
    if (edge.op != RANGE_NEXT_LOCAL || edge_index - edge.src2 != 8) return false;
    VmInst[] body = code[edge.src2:8];
    return body[0].op == STORE_LOCAL && body[0].src1 == edge.dst &&
        body[1].op == LOAD_LOCAL &&
        body[2].op == INT_RIGHT_CONST && body[2].src1 == body[1].dst && body[2].src2 == (int)VmOp.MUL &&
        body[3].op == INT_RIGHT_CONST && body[3].src1 == body[0].dst &&
        body[3].src2 == (int)VmOp.MOD && body[3].src3 > 0 &&
        body[4].op == ADD && body[4].src1 == body[2].dst && body[4].src2 == body[3].dst &&
        body[5].op == INT_RIGHT_CONST && body[5].src1 == body[4].dst &&
        body[5].src2 == (int)VmOp.MOD && body[5].src3 > 0 &&
        body[6].op == STORE_LOCAL && body[6].dst == body[1].src1 && body[6].src1 == body[5].dst &&
        body[7].op == JUMP && body[7].src1 == edge_index;
}

fn bool Vm.run_reference_recurrence(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;
    VmInst[] body = code[edge.src2:8];
    VmValue* receiver = &frame[body[1].src1];
    if (receiver.kind != REFERENCE) return false;
    VmMember* field = vm.local_list_member_reference(receiver.reference, unique: true);
    if (field == null || field.value.kind != INT || field.value.wide) return false;
    TypeKind type = vm.image.value_types[field.type_id].kind;
    if (type != INT && type != VAR) return false;
    VmValue* cursor = &frame[edge.dst];
    int last = frame[edge.src1].ival;
    long count = (long)last - cursor.ival - 1;
    if (count <= 0) return false;
    // The dispatcher has already charged one instruction for this back edge.
    long cost = count * 13 + 4;
    if (vm.limit_instructions && vm.instructions_remaining < cost) return false;
    foreach (&op : body[:6]) if (frame[op.dst].kind.owns_storage()) return false;

    int coefficient = body[2].src3;
    int input_divisor = body[3].src3;
    int result_divisor = body[5].src3;
    bool input_power = (input_divisor & (input_divisor - 1)) == 0;
    bool result_power = (result_divisor & (result_divisor - 1)) == 0;
    int value = field.value.ival;
    int previous;
    int input;
    long product;
    long sum;
    for (int i = cursor.ival + 1; i < last; i++) {
        previous = value;
        product = (long)previous * coefficient;
        input = input_power ? (int)positive_remainder(i, input_divisor) : i % input_divisor;
        sum = product + input;
        value = (int)(result_power ? positive_remainder(sum, result_divisor) : sum % result_divisor);
    }
    VmValue* binding = &frame[body[0].dst];
    ulong revision = binding.revision + (ulong)count;
    binding.set_stored_int(last - 1);
    binding.revision = revision;
    frame[body[1].dst].set_stored_int(previous);
    frame[body[1].dst].revision = field.value.revision + (ulong)count - 1;
    frame[body[2].dst].set_integer_result(product);
    frame[body[3].dst].set_stored_int(input);
    frame[body[4].dst].set_integer_result(sum);
    frame[body[5].dst].set_stored_int(value);
    field.value.ival = value;
    field.value.revision += (ulong)count;
    cursor.ival = last;
    vm.inst_ptr = edge.src3;
    if (vm.limit_instructions) vm.instructions_remaining -= cost;
    return true;
}

fn long positive_remainder(long value, int divisor) @inline {
    long residue = (long)((ulong)value & (uint)(divisor - 1));
    return value < 0 && residue ? residue - divisor : residue;
}
