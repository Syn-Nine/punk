module punk;

fn bool ProgramImage.code_is_affine_call_loop(ProgramImage* image, VmInst[] code, int edge_index) {
    VmInst* edge = &code[edge_index];
    if (edge.op != RANGE_NEXT_LOCAL || edge_index - edge.src2 != 7) return false;
    VmInst[] body = code[edge.src2:7];
    VmInst* call = &body[3];
    if (call.op != CALL_USER_TEMP || call.src3 != 2 ||
        (usz)call.src1 >= (usz)image.functions.len()) return false;
    VmFunction* function = &image.functions[call.src1];
    if (!function.integer_leaf || !function.affine_plan || function.param_count != 2) return false;
    int binding = body[0].dst;
    return body[0].op == STORE_LOCAL && body[0].src1 == edge.dst &&
        body[1].op == LOAD_LOCAL && body[1].dst == call.src2 &&
        body[2].op == ADD && body[2].dst == call.src2 + 1 &&
        (body[2].src1 == binding) != (body[2].src2 == binding) &&
        body[4].op == COERCE_VALUE && body[4].src1 == call.dst &&
        image.value_types[body[4].src2].kind == INT &&
        body[5].op == STORE_LOCAL && body[5].dst == body[1].src1 && body[5].src1 == body[4].dst &&
        body[5].dst != binding && body[2].src1 != body[5].dst && body[2].src2 != body[5].dst &&
        body[6].op == JUMP && body[6].src1 == edge_index;
}

fn bool Vm.run_affine_call_loop(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;
    VmInst[] body = code[edge.src2:7];
    VmFunction* function = &vm.image.functions[body[3].src1];
    if (vm.frame_ptr + 1 >= MAX_FRAME_DEPTH ||
        (long)vm.stack.count + function.register_count > vm.stack.capacity) return false;
    VmValue* cursor = &frame[edge.dst];
    int end = frame[edge.src1].ival;
    long count = (long)end - cursor.ival - 1;
    if (count <= 0) return false;
    VmValue* state = &frame[body[1].src1];
    int basis_slot = body[2].src1 == body[0].dst ? body[2].src2 : body[2].src1;
    VmValue* basis = &frame[basis_slot];
    if (state.kind != INT || state.wide || basis.kind != INT || basis.wide) return false;
    for (int i = 0; i < 5; i++) if (frame[body[i].dst].kind.owns_storage()) return false;
    long first_input = (long)basis.ival + cursor.ival + 1;
    long last_input = (long)basis.ival + end - 1;
    if (!fits_int(first_input) || !fits_int(last_input)) return false;
    long cost = count * (14L + function.code_count) + 4;
    if (vm.limit_instructions && vm.instructions_remaining < cost) return false;

    AffinePlan* plan = &vm.image.affine_plans[(sz)function.affine_plan - 1];
    long[2] factors;
    for (int i = 0; i < plan.slots; i++) factors[plan.sources[i]] = plan.expression.factors[i];
    long result = state.ival;
    long previous = result;
    for (long input = first_input; input <= last_input; input++) {
        previous = result;
        long expression = result * factors[0] + input * factors[1] + plan.expression.constant;
        result = affine_remainder(expression, plan.divisor);
        if (!fits_int(result)) return false;
    }

    VmValue* binding = &frame[body[0].dst];
    ulong binding_revision = binding.revision + (ulong)count;
    binding.set_stored_int(end - 1);
    binding.revision = binding_revision;
    frame[body[1].dst].set_stored_int((int)previous);
    frame[body[1].dst].revision = state.revision + (ulong)count - 1;
    frame[body[2].dst].set_stored_int((int)last_input);
    frame[body[3].dst].set_stored_int((int)result);
    frame[body[4].dst].set_stored_int((int)result);
    state.ival = (int)result;
    state.revision += (ulong)count;
    cursor.ival = end;
    vm.inst_ptr = edge.src3;
    if (vm.limit_instructions) vm.instructions_remaining -= cost;
    return true;
}
