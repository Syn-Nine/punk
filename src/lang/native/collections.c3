module punk;
import std::sort;

//---------------------------------------------------------
fn void Compiler.register_collection_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_builtin("len", { types.type_sized }, types.type_int, &native_len);
    CallParameter list = parameter(types.type_list_input, "xs");
    CallParameter value = parameter(types.type_var, "value");
    CallParameter object = parameter(types.type_obj, "object");
    TypeId indices = self.checker.table.list_of(types.type_int);
    self.register_named_builtin("list::find", { list, value }, types.type_int, &native_list_find);
    self.register_named_builtin("list::find_all", { list, value }, indices, &native_list_find_all);
    self.register_named_builtin("list::count", { list, value }, types.type_int, &native_list_count);
    self.register_named_builtin("list::unique", { list }, types.type_list, &native_list_unique);
    CallParameter[*] operands = { list, parameter(types.type_list_input, "ys") };
    NativeBinding[] bindings = {
        { "list::union", &native_list_union },
        { "list::intersect", &native_list_intersect },
        { "list::difference", &native_list_difference },
    };
    self.register_named_group(bindings, &operands, types.type_list);
    self.register_named_builtin("obj::keys", { object }, types.type_list, &native_obj_keys);
    self.register_named_builtin("obj::values", { object }, types.type_list, &native_obj_values);
    self.register_named_builtin("obj::contains", {
        object, parameter(types.type_var, "key", check: OBJECT_KEY),
    }, types.type_bool, &native_obj_contains);
    self.register_named_builtin("grid", {
        parameter(types.type_int, "width"),
        parameter(types.type_int, "height"),
    }, self.checker.table.list_of(indices), &native_grid);
    self.register_named_builtin("list::fill", {
        parameter(types.type_var, "value"),
        parameter(types.type_int, "count"),
    }, types.type_list, &native_list_fill);
    self.register_named_builtin("list::permsort", {
        parameter(types.type_list_input, "xs", check: ORDERABLE_LIST),
        parameter(types.type_bool, "descending", optional: true),
    }, indices, &native_list_permsort);
}


//---------------------------------------------------------
fn VmValue? native_len(Vm* vm, VmValue[] args) {
    VmValue value = args[0];
    if (value.kind == LIST) return int_value((int)value.list.items.len());
    if (value.kind != STRING) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "len requires a string or list.");
        return { .kind = INVALID };
    }
    int length = vm.string_length(*vm.cursor_span, value.sval.text)!;
    return int_value(length);
}


//---------------------------------------------------------
fn VmValue? native_list_find(Vm* vm, VmValue[] args) {
    VmList* source = vm.require_list(*vm.cursor_span, args[0])!;
    return int_value(source.find_value(args[1]));
}


//---------------------------------------------------------
fn VmValue? native_list_find_all(Vm* vm, VmValue[] args) {
    VmList* source = vm.require_list(*vm.cursor_span, args[0])!;
    VmValue needle = args[1];
    VmValue result = new_list_value(vm.image.integer_list_type, {});
    source.search(needle, positions: &result.list.items);
    return result;
}


//---------------------------------------------------------
fn VmValue? native_list_count(Vm* vm, VmValue[] args) {
    VmList* source = vm.require_list(*vm.cursor_span, args[0])!;
    return int_value(source.search(args[1]));
}


//---------------------------------------------------------
fn VmValue? native_list_fill(Vm* vm, VmValue[] args) {
    int count = args[1].ival;
    if (count < 0) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "list fill count cannot be negative.");
        return { .kind = INVALID };
    }
    if ((usz)count > (usz)int::max / VmValue::size) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "filled list exceeds the maximum supported allocation size.");
        return { .kind = INVALID };
    }
    TypeId type = vm.image.dynamic_list_type;
    if (!count) return new_list_value(type, {});
    VmValue[]? items = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = items) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "could not allocate a filled list.");
        return { .kind = INVALID };
    }
    VmValue value = args[0];
    foreach (&item : items) {
        *item = { .kind = INVALID };
        item.copy_value(value);
    }
    return wrap_list_items(type, items);
}


//---------------------------------------------------------
fn VmValue? native_grid(Vm* vm, VmValue[] args) {
    int width = args[0].ival;
    int height = args[1].ival;
    if (width < 0 || height < 0) return vm.native_error("grid dimensions cannot be negative.");
    long count = (long)width * height;
    if (count > (long)int::max / (VmList::size + 3 * VmValue::size)) {
        return vm.native_error("grid exceeds the maximum supported allocation size.");
    }

    TypeId cell_type = vm.image.integer_list_type;
    TypeId grid_type = vm.image.grid_type;
    if (!count) return new_list_value(grid_type, {});
    VmValue[]? cells = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = cells) {
        return vm.native_error("could not allocate grid coordinates.");
    }
    VmValue result = wrap_list_items(grid_type, cells);
    sz index = 0;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            cells[index++] = new_list_value(cell_type, {
                int_value(x), int_value(y),
            });
        }
    }
    return result;
}


//---------------------------------------------------------
struct PermutationOrder {
    VmList* source;
    bool descending;
}


//---------------------------------------------------------
fn int compare_permutation_indices(VmValue left, VmValue right, PermutationOrder* order) {
    VmValue a = order.source.items[left.ival];
    VmValue b = order.source.items[right.ival];
    return order.descending ? compare_list_items(b, a) : compare_list_items(a, b);
}


//---------------------------------------------------------
fn VmValue? native_list_permsort(Vm* vm, VmValue[] args) {
    SourceSpan span = *vm.cursor_span;
    VmList* source = vm.require_list(span, args[0])!;
    vm.validate_list_order(span, source)!;

    VmValue result = new_list_value(vm.image.integer_list_type, {});
    sz count = source.items.len();
    result.list.items.reserve(count);
    for (sz i = 0; i < count; i++) result.list.items.push(int_value((int)i));
    VmValue option = args[1];
    PermutationOrder order = { .source = source, .descending = option.kind == BOOL && option.bval };
    sort::mergesort(result.list.items.array_view(), cmp: &compare_permutation_indices,
        context: &order, buffer_allocator: mem);
    return result;
}
