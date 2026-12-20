module punk;

// A unit-step loop can interpret an integer argument and reduction together.
// Keep the original body so it can also execute normally after a bailout.
fn bool code_is_native_sum_loop(VmInst[] code, int ip) {
    VmInst* edge = &code[ip];
    if (edge.op != RANGE_NEXT_LOCAL || edge.src2 < 0 || (sz)edge.src2 + 5 >= code.len) return false;
    VmInst[] body = code[edge.src2:6];
    VmInst* load = &body[1];
    VmInst* call = &body[2];
    VmInst* sum = &body[3];
    VmInst* store = &body[4];
    int binding = body[0].dst;
    if (body[0].op != STORE_LOCAL || body[0].src1 != edge.dst ||
        load.op != ADD || (load.src1 != binding && load.src2 != binding) ||
        call.op != CALL_NATIVE_TEMP || call.src3 != 1 || call.src2 != load.dst || call.dst < 0 ||
        sum.op != ADD_STORE_LOCAL || sum.src2 != call.dst ||
        store.op != STORE_LOCAL || store.src1 != sum.dst || store.dst != sum.src1 ||
        body[5].op != JUMP || body[5].src1 != ip) return false;

    // Only the loop binding and accumulator may change either input.
    int offset = load.src1 == binding ? load.src2 : load.src1;
    return binding != sum.src1 && offset != load.dst && offset != call.dst &&
        offset != sum.dst && call.dst != sum.src1;
}


// Run the following iterations in the interpreter, with a native call on
// every iteration. A failed guard resumes at the corresponding instruction.
fn bool? Vm.run_native_sum_loop(Vm* vm, VmInst[] code, VmValue[] frame, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;

    int body = edge.src2;
    VmInst* load = &code[body + 1];
    VmInst* call = &code[body + 2];
    NativeFn* native = &vm.image.native_funcs[call.src1];
    if (native.curve != null) return false;

    int binding_slot = code[body].dst;
    int offset_slot = load.src1 == binding_slot ? load.src2 : load.src1;
    VmValue* cursor = vm.frame_register(frame, edge.dst)!;
    VmValue* binding = vm.frame_register(frame, binding_slot)!;
    VmValue* offset = vm.frame_register(frame, offset_slot)!;
    VmValue* accumulator = vm.frame_register(frame, code[body + 3].src1)!;
    VmValue* argument = vm.frame_register(frame, load.dst)!;
    VmValue* result_slot = vm.frame_register(frame, call.dst)!;
    if (binding.kind != INT || binding.wide || offset.kind != INT || offset.wide ||
        accumulator.kind != INT || accumulator.wide ||
        argument.kind.owns_storage() || result_slot.kind.owns_storage()) return false;

    int end = vm.frame_register(frame, edge.src1)!.ival;
    bool budgeted = vm.limit_instructions;
    int edge_cost = 4; // The first dispatch already charged one unit.
    while (true) {
        vm.cursor_span = &edge.span;
        if (budgeted) {
            if (vm.instructions_remaining < edge_cost) {
                vm.diagnostics.error(VM, edge.span, "headless instruction limit exceeded.");
                return VM_ERROR~;
            }
            vm.instructions_remaining -= edge_cost;
        }

        int index = ++cursor.ival;
        if (index >= end) {
            vm.inst_ptr = edge.src3;
            return true;
        }

        long input = (long)index + (offset_slot == binding_slot ? index : offset.ival);
        vm.inst_ptr = body;
        if ((budgeted && vm.instructions_remaining < 7) || !fits_int(input)) return true;

        binding.ival = index;
        binding.revision++;
        *argument = int_value((int)input);
        vm.cursor_span = &call.span;
        vm.inst_ptr = body + 3;
        if (budgeted) vm.instructions_remaining -= 4; // Binding, addition, staging and call.

        VmValue result = native.func(vm, argument[:1]) ?? { .kind = INVALID };
        if (argument.kind.owns_storage()) argument.clear_value();
        if (vm.diagnostics.has_errors || vm.control != RUNNING || result.kind != INT || result.wide) {
            result_slot.replace_value(result);
            return true;
        }

        long total = (long)accumulator.ival + result.ival;
        if (!fits_int(total)) {
            result_slot.replace_value(result);
            return true; // The ordinary store owns the overflow span.
        }

        accumulator.ival = (int)total;
        accumulator.revision++;
        if (budgeted) vm.instructions_remaining -= 3; // Accumulation, store and jump.
        edge_cost = 5;
    }
}
