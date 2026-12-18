module punk;

fn void Compiler.register_collection_natives(Compiler* self) {
    self.register_builtin("len", { self.checker.basic_types.type_sized }, self.checker.basic_types.type_int, &native_len);
}

fn VmValue native_len(Vm* vm, VmValue[]* args) {
    VmValue value = (*args)[0];
    if (value.kind == LIST) return { .kind = INT, .data.ival = (int)value.data.list.items.len() };
    if (value.kind != STRING) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "len requires a string or list.");
        return { .kind = INVALID };
    }
    int? length = vm.string_length(*vm.cursor_span, value.data.sval.text);
    if (catch err = length) return { .kind = INVALID };
    return { .kind = INT, .data.ival = length };
}
