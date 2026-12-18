module punk;

fn VmValue? Vm.make_range_list(Vm* vm, SourceSpan span, TypeId type_id, int lo, int hi, bool inclusive) {
    long count = (long)hi - lo + (inclusive ? 1 : 0);
    if (count > int::max) {
        vm.diagnostics.report_vm_list_error(span, "range has too many elements for a list.");
        return VM_ERROR~;
    }
    VmValue value = new_list_value(type_id, {});
    for (long offset = 0; offset < count; offset++) {
        value.data.list.items.push({ .kind = INT, .data.ival = (int)(lo + offset) });
    }
    return value;
}

fn void? Vm.guard_for_write(Vm* vm, SourceSpan span, VmValue[] indices) {
    for (sz i = 0; i < indices.len; i += 2) {
        VmValue captured = indices[i];
        VmValue target = indices[i + 1];
        // Leave invalid write indices to the ordinary path validation.
        if (target.kind != INT || target.data.ival != captured.data.ival) return;
    }
    vm.diagnostics.report_vm_list_error(span, "cannot structurally modify a list during its for loop.");
    return VM_ERROR~;
}
