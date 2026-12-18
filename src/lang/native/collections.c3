module punk;
import std::sort;

//---------------------------------------------------------
fn void Compiler.register_collection_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_builtin("len", { types.type_sized }, types.type_int, &native_len);
    CallParameter list = { .type = types.type_list_input, .name = "xs" };
    CallParameter value = { .type = types.type_var, .name = "value" };
    CallParameter object = { .type = types.type_obj, .name = "object" };
    TypeId indices = self.checker.table.list_of(types.type_int);
    self.register_named_builtin("list::find", { list, value }, types.type_int, &native_list_find);
    self.register_named_builtin("list::find_all", { list, value }, indices, &native_list_find_all);
    self.register_named_builtin("list::count", { list, value }, types.type_int, &native_list_count);
    self.register_named_builtin("list::unique", { list }, types.type_list, &native_list_unique);
    CallParameter[*] operands = { list, { .type = types.type_list_input, .name = "ys" } };
    self.register_named_builtin("list::union", &operands, types.type_list, &native_list_union);
    self.register_named_builtin("list::intersect", &operands, types.type_list, &native_list_intersect);
    self.register_named_builtin("list::difference", &operands, types.type_list, &native_list_difference);
    self.register_named_builtin("obj::keys", { object }, types.type_list, &native_obj_keys);
    self.register_named_builtin("obj::values", { object }, types.type_list, &native_obj_values);
    self.register_named_builtin("obj::contains", {
        object, { .type = types.type_var, .name = "key", .check = OBJECT_KEY },
    }, types.type_bool, &native_obj_contains);
    self.register_named_builtin("list::fill", {
        { .type = types.type_var, .name = "value" },
        { .type = types.type_int, .name = "count" },
    }, types.type_list, &native_list_fill);
    self.register_named_builtin("list::permsort", {
        { .type = types.type_list_input, .name = "xs", .check = ORDERABLE_LIST },
        { .type = types.type_bool, .name = "descending", .optional = true },
    }, indices, &native_list_permsort);
}


//---------------------------------------------------------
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


//---------------------------------------------------------
fn VmValue native_list_find(Vm* vm, VmValue[]* args) {
    VmList*? source = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    return { .kind = INT, .data.ival = source.find_value((*args)[1]) };
}


//---------------------------------------------------------
fn VmValue native_list_find_all(Vm* vm, VmValue[]* args) {
    VmList*? source = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    VmValue needle = (*args)[1];
    VmValue result = new_list_value(vm.image.list_result_type(INT), {});
    foreach (i, item : source.items) {
        if (VmValue.content_equals(item, needle)) result.data.list.items.push({ .kind = INT, .data.ival = (int)i });
    }
    return result;
}


//---------------------------------------------------------
fn VmValue native_list_count(Vm* vm, VmValue[]* args) {
    VmList*? source = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    VmValue needle = (*args)[1];
    int count = 0;
    foreach (item : source.items) {
        if (VmValue.content_equals(item, needle)) count++;
    }
    return { .kind = INT, .data.ival = count };
}


//---------------------------------------------------------
fn TypeId ProgramImage.list_result_type(ProgramImage* self, TypeKind element) {
    foreach (id, type : self.value_types) {
        if (type.kind == LIST && self.value_types[type.child_id].kind == element) return (TypeId)id;
    }
    unreachable("a registered native result is missing its list type");
}


//---------------------------------------------------------
fn TypeId ProgramImage.list_type_for_element(ProgramImage* self, TypeId element) {
    foreach (id, type : self.value_types) {
        if (type.kind == LIST && type.child_id == element) return (TypeId)id;
    }
    unreachable("a registered native result is missing its list type");
}


//---------------------------------------------------------
fn VmValue native_list_fill(Vm* vm, VmValue[]* args) {
    int count = (*args)[1].data.ival;
    if (count < 0) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "list fill count cannot be negative.");
        return { .kind = INVALID };
    }
    if ((usz)count > (usz)int::max / VmValue::size) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "filled list exceeds the maximum supported allocation size.");
        return { .kind = INVALID };
    }
    TypeId type = vm.image.list_result_type(VAR);
    if (!count) return new_list_value(type, {});
    VmValue[]? items = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = items) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "could not allocate a filled list.");
        return { .kind = INVALID };
    }
    VmValue value = (*args)[0];
    foreach (&item : items) {
        *item = { .kind = INVALID };
        item.copy_value(value);
    }
    VmValue result = new_list_value(type, {});
    result.data.list.items.init_wrapping_array(mem, items);
    return result;
}


//---------------------------------------------------------
struct PermutationOrder {
    VmList* source;
    bool descending;
}


//---------------------------------------------------------
fn int compare_permutation_indices(VmValue left, VmValue right, PermutationOrder* order) {
    VmValue a = order.source.items[left.data.ival];
    VmValue b = order.source.items[right.data.ival];
    return order.descending ? compare_list_items(b, a) : compare_list_items(a, b);
}


//---------------------------------------------------------
fn VmValue native_list_permsort(Vm* vm, VmValue[]* args) {
    SourceSpan span = *vm.cursor_span;
    VmList*? source = vm.require_list(span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    if (catch err = vm.validate_list_order(span, source)) return { .kind = INVALID };

    VmValue result = new_list_value(vm.image.list_result_type(INT), {});
    sz count = source.items.len();
    result.data.list.items.reserve(count);
    for (sz i = 0; i < count; i++) result.data.list.items.push({ .kind = INT, .data.ival = (int)i });
    VmValue option = (*args)[1];
    PermutationOrder order = { .source = source, .descending = option.kind == BOOL && option.data.bval };
    sort::mergesort(result.data.list.items.array_view(), cmp: &compare_permutation_indices,
        context: &order, buffer_allocator: mem);
    return result;
}
