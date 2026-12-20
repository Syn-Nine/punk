module punk;

fn int? Vm.split_field_length(Vm* vm, SourceSpan index_span, String text, SplitFieldPlan* plan) {
    usz start = 0;
    if (plan.separator.len == 1) {
        char delimiter = plan.separator[0];
        int remaining = plan.index;
        foreach (i, byte : text) {
            if (byte != delimiter) continue;
            if (remaining == 0) return vm.string_length(plan.length_span, (String)text[start:(usz)i - start]);
            remaining--;
            start = (usz)i + 1;
        }
        if (remaining == 0) return vm.string_length(plan.length_span, (String)text[start..]);
    } else {
        for (int i = 0; i < plan.index; i++) {
            sz? offset = ((String)text[start..]).index_of(plan.separator);
            if (catch err = offset) {
                vm.diagnostics.report_vm_list_error(index_span, "list index is out of bounds.");
                return VM_ERROR~;
            }
            start += (usz)offset + plan.separator.len;
        }
        String remainder = (String)text[start..];
        sz end = remainder.index_of(plan.separator) ?? (sz)remainder.len;
        return vm.string_length(plan.length_span, (String)remainder[:end]);
    }
    vm.diagnostics.report_vm_list_error(index_span, "list index is out of bounds.");
    return VM_ERROR~;
}
