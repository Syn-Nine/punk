//---------------------------------------------------------
// list storage and copy-on-write updates
//---------------------------------------------------------
module punk;


//---------------------------------------------------------
fn VmList* allocate_list(TypeId type_id) {
    VmList* list = mem::new(VmList);
    *list = { .refs = 1, .type_id = type_id };
    return list;
}


//---------------------------------------------------------
fn VmValue wrap_list_items(TypeId type_id, VmValue[] items) {
    VmList* list = allocate_list(type_id);
    list.items.init_wrapping_array(mem, items);
    return { .kind = LIST, .data.list = list };
}


//---------------------------------------------------------
fn VmValue new_list_value(TypeId type_id, VmValue[] items) {
    VmList* list = allocate_list(type_id);
    list.items.init(mem, (sz)items.len);
    foreach (item : items) {
        VmValue retained;
        retained.copy_value(item);
        list.items.push(retained);
    }
    return { .kind = LIST, .data.list = list };
}


//---------------------------------------------------------
fn VmList*? Vm.require_list(Vm* vm, SourceSpan span, VmValue value) {
    if (value.kind == LIST) return value.data.list;
    vm.diagnostics.report_vm_list_error(span, "expected a list.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn int VmList.find_value(VmList* self, VmValue needle) {
    foreach (i, item : self.items) {
        if (VmValue.content_equals(item, needle)) return (int)i;
    }
    return -1;
}


//---------------------------------------------------------
fn VmList*? Vm.writable_list(Vm* vm, SourceSpan span, VmValue* slot) {
    VmList* list = vm.require_list(span, *slot)!;
    if (list.refs == 1) return list;

    // Detach only the list being written. Children retain their own value semantics.
    VmValue copy = new_list_value(list.type_id, list.items.array_view());
    copy.revision = slot.revision;
    slot.replace_value(copy);
    return copy.data.list;
}


//---------------------------------------------------------
fn int? Vm.index_int(Vm* vm, SourceSpan span, VmValue index) {
    if (index.kind == INT) return vm.narrow_value(span, index)!.data.ival;
    vm.diagnostics.report_vm_list_error(span, "index must have type int.");
    return VM_ERROR~;
}


//---------------------------------------------------------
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


//---------------------------------------------------------
fn VmValue? Vm.read_index(Vm* vm, SourceSpan span, VmValue base, VmValue index_value) {
    if (base.kind == MATRIX || index_value.kind == MATRIX_CELL) {
        MatrixShape shape = base.matrix_shape();
        if (!shape.columns) {
            vm.diagnostics.error(VM, span, "two-coordinate indexing requires a matrix.");
            return VM_ERROR~;
        }
        return matrix_component(base, vm.matrix_offset(span, shape, index_value)!);
    }
    if (base.kind == VECTOR) return vm.read_vector_index(span, base, index_value);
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


//---------------------------------------------------------
fn void? Vm.update_storage_path(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    if (!path.len) {
        switch (write.kind) {
            case REPLACE:
                VmValue retained;
                retained.copy_value(vm.narrow_value(span, write.value)!);
                slot.store_value(retained);
                return;
            case INSERT_MEMBER:
                return vm.insert_member(span, slot, write.index, write.value, write.member_type);
            default:
                return vm.mutate_list(span, slot, write);
        }
    }

    if (slot.kind == OBJ) {
        return vm.update_object_path(span, slot, path, write);
    }

    if (slot.kind == MATRIX || (slot.kind == VECTOR && path[0].kind == MATRIX_CELL)) {
        return vm.write_matrix_component(span, slot, path, write);
    }
    if (slot.kind == VECTOR) return vm.write_vector_lane(span, slot, path, write);
    int index = vm.index_int(span, path[0])!;
    bool replace_element = path.len == 1 && write.kind == REPLACE;
    if (slot.kind == STRING && replace_element) {
        if (write.value.kind != STRING) {
            vm.diagnostics.report_vm_list_error(span, "string replacement must have type string.");
            return VM_ERROR~;
        }
        VmValue replacement = vm.replace_string_scalar(span, slot.data.sval.text, index, write.value.data.sval.text)!;
        slot.store_value(replacement);
        return;
    }

    VmList* list = vm.require_list(span, *slot)!;
    vm.list_element(span, list, index)!;
    list = vm.writable_list(span, slot)!;
    VmValue* child = &list.items[index];
    if (replace_element) {
        TypeId type = vm.image.value_types[list.type_id].child_id;
        child.store_value(vm.coerce_value(span, write.value, type)!);
        return;
    }
    return vm.update_storage_path(span, child, path[1:path.len - 1], write);
}


//---------------------------------------------------------
fn VmValue? Vm.coerce_value(Vm* vm, SourceSpan span, VmValue value, TypeId target, bool explicit_vector_cast = false) {
    VmType type = vm.image.value_types[target];
    if (type.kind == FLOAT && value.kind == INT) {
        return { .kind = FLOAT, .data.fval = (float)value.integer() };
    }
    if (type.kind == LIST && value.kind == LIST && value.data.list.type_id != target) {
        VmValue result = new_list_value(target, {});
        defer (catch err) result.clear_value();
        foreach (item : value.data.list.items) {
            result.data.list.items.push(vm.coerce_value(span, item, type.child_id)!);
        }
        return result;
    }
    if (type.kind == VECTOR && value.kind == VECTOR && type.vector.same_dimensions(value.vector)) {
        if (type.vector.integral == value.vector.integral) return value;
        if (!type.vector.integral) return pack_float_vector(type.vector, vector_wide_floats(value));
        if (explicit_vector_cast) return vm.narrow_vector(span, type.vector, value);
    }
    if (type.kind == MATRIX) return vm.convert_matrix(span, value, type, explicit_vector_cast);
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
    retained.copy_value(vm.narrow_value(span, value)!);
    return retained;
}


//---------------------------------------------------------
fn bool VmValue.content_equals(VmValue left, VmValue right) {
    if (left.kind != right.kind) {
        if (left.kind == FLOAT && right.kind == INT) return left.floating() == comparison_float(right.integer());
        if (left.kind == INT && right.kind == FLOAT) return comparison_float(left.integer()) == right.floating();
        return false;
    }
    switch (left.kind) {
        case BOOL: return left.data.bval == right.data.bval;
        case INT: return left.integer() == right.integer();
        case FLOAT: return left.floating() == right.floating();
        case ENUM: return left.data.eval.id == right.data.eval.id;
        case STRING:
        case TYPE_VALUE: return left.data.sval.text == right.data.sval.text;
        case VECTOR:
            if (!left.vector.same_dimensions(right.vector)) return false;
            for (int i = 0; i < left.vector.lanes; i++) {
                if (!VmValue.content_equals(vector_lane_value(left, i), vector_lane_value(right, i))) return false;
            }
            return true;
        case OBJ: return left.data.object.content_equals(right.data.object);
        case MATRIX: return left.data.matrix.content_equals(right.data.matrix);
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
