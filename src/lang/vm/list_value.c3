//-----------------------------------------------------------------------------
// list storage and copy-on-write updates
//-----------------------------------------------------------------------------
module punk;


//-----------------------------------------------------------------------------
fn VmValue new_list_value(TypeId type_id, VmValue[] items) {
    VmList* list = mem::new(VmList);
    *list = { .refs = 1, .type_id = type_id };
    foreach (item : items) {
        VmValue retained;
        retained.copy_value(item);
        list.items.push(retained);
    }
    return { .kind = LIST, .data.list = list };
}


//-----------------------------------------------------------------------------
fn VmList*? Vm.require_list(Vm* vm, SourceSpan span, VmValue value) {
    if (value.kind == LIST) return value.data.list;
    vm.diagnostics.report_vm_list_error(span, "expected a list.");
    return VM_ERROR~;
}


//-----------------------------------------------------------------------------
fn VmList*? Vm.writable_list(Vm* vm, SourceSpan span, VmValue* slot) {
    VmList* list = vm.require_list(span, *slot)!;
    if (list.refs == 1) return list;

    // Detach only the list being written. Children retain their own value semantics.
    VmValue copy = new_list_value(list.type_id, list.items.array_view());
    slot.replace_value(copy);
    return copy.data.list;
}


//-----------------------------------------------------------------------------
fn int? Vm.index_int(Vm* vm, SourceSpan span, VmValue index) {
    if (index.kind == INT) return index.data.ival;
    vm.diagnostics.report_vm_list_error(span, "index must have type int.");
    return VM_ERROR~;
}


//-----------------------------------------------------------------------------
fn VmValue*? Vm.list_element(Vm* vm, SourceSpan span, VmList* list, int index) {
    if (index < 0) {
        vm.diagnostics.report_vm_list_error(span, "negative list index.");
        return VM_ERROR~;
    }
    if (index >= list.items.len()) {
        vm.diagnostics.report_vm_list_error(span, "list index is out of bounds.");
        return VM_ERROR~;
    }
    return &list.items[index];
}


//-----------------------------------------------------------------------------
fn VmValue? Vm.read_index(Vm* vm, SourceSpan span, VmValue base, VmValue index_value) {
    if (base.kind == OBJ) {
        int index = vm.object_member(span, base.data.object, index_value)!;
        VmValue retained;
        retained.copy_value(base.data.object.members[index].value);
        return retained;
    }
    int index = vm.index_int(span, index_value)!;
    if (base.kind == STRING) {
        String scalar = vm.string_scalar_at(span, base.data.sval.text, index)!;
        return vm.build_string(span, { scalar });
    }
    VmList* list = vm.require_list(span, base)!;
    VmValue* element = vm.list_element(span, list, index)!;
    VmValue retained;
    retained.copy_value(*element);
    return retained;
}


//-----------------------------------------------------------------------------
fn void? Vm.update_list_path(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, VmValue value, bool push, TypeId insert_type = TYPE_INVALID) {
    if (insert_type != TYPE_INVALID && path.len == 1) {
        return vm.insert_member(span, slot, path[0], value, insert_type);
    }
    if (slot.kind == OBJ && path.len) {
        return vm.update_object_path(span, slot, path, value, push, insert_type);
    }
    if (!path.len) {
        VmList* list = vm.require_list(span, *slot)!;
        if (list.items.len() >= int::max) {
            vm.diagnostics.report_vm_list_error(span, "list is too large.");
            return VM_ERROR~;
        }
        TypeId child = vm.image.value_types[list.type_id].child_id;
        VmValue converted = vm.coerce_value(span, value, child)!;
        defer (catch err) converted.clear_value();
        list = vm.writable_list(span, slot)!;
        list.items.push(converted);
        return;
    }

    int index = vm.index_int(span, path[0])!;
    if (slot.kind == STRING && path.len == 1 && !push) {
        if (value.kind != STRING) {
            vm.diagnostics.report_vm_list_error(span, "string replacement must have type string.");
            return VM_ERROR~;
        }
        VmValue replacement = vm.replace_string_scalar(span, slot.data.sval.text, index, value.data.sval.text)!;
        slot.replace_value(replacement);
        return;
    }

    VmList* list = vm.require_list(span, *slot)!;
    vm.list_element(span, list, index)!;
    list = vm.writable_list(span, slot)!;
    VmValue* child = &list.items[index];
    if (path.len == 1 && !push) {
        TypeId type = vm.image.value_types[list.type_id].child_id;
        child.replace_value(vm.coerce_value(span, value, type)!);
        return;
    }
    vm.update_list_path(span, child, path[1:path.len - 1], value, push, insert_type)!;
}


//-----------------------------------------------------------------------------
fn VmValue? Vm.coerce_value(Vm* vm, SourceSpan span, VmValue value, TypeId target) {
    VmType type = vm.image.value_types[target];
    if (type.kind == FLOAT && value.kind == INT) {
        return { .kind = FLOAT, .data.fval = (float)value.data.ival };
    }
    if (type.kind == LIST && value.kind == LIST && value.data.list.type_id != target) {
        VmValue result = new_list_value(target, {});
        defer (catch err) result.clear_value();
        foreach (item : value.data.list.items) {
            result.data.list.items.push(vm.coerce_value(span, item, type.child_id)!);
        }
        return result;
    }
    bool compatible = type.kind == VAR ||
        (type.kind == INT && value.kind == INT) ||
        (type.kind == FLOAT && value.kind == FLOAT) ||
        (type.kind == BOOL && value.kind == BOOL) ||
        (type.kind == ENUM && value.kind == ENUM) ||
        (type.kind == STRING && value.kind == STRING) ||
        (type.kind == LIST && value.kind == LIST) ||
        (type.kind == OBJ && value.kind == OBJ);
    if (!compatible) {
        vm.diagnostics.report_vm_list_error(span, "value is incompatible with the destination type.");
        return VM_ERROR~;
    }
    VmValue retained;
    retained.copy_value(value);
    return retained;
}


//-----------------------------------------------------------------------------
fn bool VmValue.content_equals(VmValue left, VmValue right) {
    if (left.kind != right.kind) {
        if (left.kind == FLOAT && right.kind == INT) return left.data.fval == (float)right.data.ival;
        if (left.kind == INT && right.kind == FLOAT) return (float)left.data.ival == right.data.fval;
        return false;
    }
    switch (left.kind) {
        case BOOL: return left.data.bval == right.data.bval;
        case INT: return left.data.ival == right.data.ival;
        case FLOAT: return left.data.fval == right.data.fval;
        case ENUM: return left.data.eval.id == right.data.eval.id;
        case STRING:
        case TYPE_VALUE: return left.data.sval.text == right.data.sval.text;
        case OBJ: return left.data.object.content_equals(right.data.object);
        case LIST:
            VmList* a = left.data.list;
            VmList* b = right.data.list;
            if (a.items.len() != b.items.len()) return false;
            foreach (i, item : a.items) {
                if (!VmValue.content_equals(item, b.items[i])) return false;
            }
            return true;
        default: return false;
    }
}
