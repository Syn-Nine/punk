module punk;


//-----------------------------------------------------------------------------
fn VmValue? Vm.make_range_list(Vm* vm, SourceSpan span, TypeId type_id, int lo, int hi, bool inclusive) {
    long count = (long)hi - lo + (inclusive ? 1 : 0);
    if (count > int::max || count > sz::max / VmValue::size) {
        vm.diagnostics.report_vm_list_error(span, "range has too many elements for a list.");
        return VM_ERROR~;
    }
    VmList*? list = alloc::alloc_try(mem, VmList);
    if (catch err = list) {
        vm.diagnostics.error(VM, span, "could not allocate a range list.");
        return VM_ERROR~;
    }
    *list = { .refs = 1, .type_id = type_id };
    defer (catch err) free(list);

    if (count > 0) {
        VmValue[]? items = alloc::alloc_array_try(mem, VmValue, (sz)count);
        if (catch err = items) {
            vm.diagnostics.error(VM, span, "could not allocate a range list.");
            return VM_ERROR~;
        }
        foreach (offset, &item : items) {
            *item = { .kind = INT, .data.ival = (int)(lo + (long)offset) };
        }
        // The list adopts the allocation and frees it with its other heap storage.
        list.items.init_wrapping_array(mem, items);
    }
    return { .kind = LIST, .data.list = list };
}


//-----------------------------------------------------------------------------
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
