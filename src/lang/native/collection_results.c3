module punk;

enum ListSetOperation {
    UNION,
    INTERSECT,
    DIFFERENCE,
}

//---------------------------------------------------------
fn void VmList.append_distinct(VmList* self, VmValue item) {
    if (self.find_value(item) >= 0) return;
    VmValue retained = { .kind = INVALID };
    retained.copy_value(item);
    self.items.push(retained);
}


//---------------------------------------------------------
fn VmValue native_list_unique(Vm* vm, VmValue[]* args) {
    VmList*? source = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    VmValue result = new_list_value(vm.image.list_result_type(VAR), {});
    foreach (item : source.items) result.data.list.append_distinct(item);
    return result;
}


//---------------------------------------------------------
fn VmValue list_set_result(Vm* vm, VmValue[] args, ListSetOperation operation) {
    SourceSpan span = *vm.cursor_span;
    VmList*? left = vm.require_list(span, args[0]);
    if (catch err = left) return { .kind = INVALID };
    VmList*? right = vm.require_list(span, args[1]);
    if (catch err = right) return { .kind = INVALID };
    VmValue result = new_list_value(vm.image.list_result_type(VAR), {});
    VmList* output = result.data.list;
    foreach (item : left.items) {
        if (operation != UNION && (right.find_value(item) >= 0) != (operation == INTERSECT)) continue;
        output.append_distinct(item);
    }
    if (operation == UNION) {
        foreach (item : right.items) output.append_distinct(item);
    }
    return result;
}


//---------------------------------------------------------
fn VmValue native_list_union(Vm* vm, VmValue[]* args) => list_set_result(vm, *args, UNION);
fn VmValue native_list_intersect(Vm* vm, VmValue[]* args) => list_set_result(vm, *args, INTERSECT);
fn VmValue native_list_difference(Vm* vm, VmValue[]* args) => list_set_result(vm, *args, DIFFERENCE);


//---------------------------------------------------------
fn VmValue object_member_list(Vm* vm, VmValue value, bool keys) {
    VmObject*? object = vm.require_object(*vm.cursor_span, value);
    if (catch err = object) return { .kind = INVALID };
    VmValue result = new_list_value(vm.image.list_result_type(VAR), {});
    result.data.list.items.reserve(object.members.len());
    foreach (member : object.members) {
        VmValue retained = { .kind = INVALID };
        retained.copy_value(keys ? member.key : member.value);
        result.data.list.items.push(retained);
    }
    return result;
}


//---------------------------------------------------------
fn VmValue native_obj_keys(Vm* vm, VmValue[]* args) => object_member_list(vm, (*args)[0], true);
fn VmValue native_obj_values(Vm* vm, VmValue[]* args) => object_member_list(vm, (*args)[0], false);


//---------------------------------------------------------
fn VmValue native_obj_contains(Vm* vm, VmValue[]* args) {
    SourceSpan span = *vm.cursor_span;
    VmObject*? object = vm.require_object(span, (*args)[0]);
    if (catch err = object) return { .kind = INVALID };
    bool? found = vm.object_contains(span, object, (*args)[1]);
    if (catch err = found) return { .kind = INVALID };
    return { .kind = BOOL, .data.bval = found };
}
