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
    return { .kind = LIST, .list = list };
}


//---------------------------------------------------------
fn VmValue new_list_value(TypeId type_id, VmValue[] items, bool retain_items = true) {
    VmList* list = allocate_list(type_id);
    list.items.init(mem, (sz)items.len);
    list.push_all(items);
    if (retain_items) {
        foreach (&item : list.items) item.retain();
    }
    return { .kind = LIST, .list = list };
}


fn VmValue Vm.new_typed_list(Vm* vm, TypeId type, VmValue[] items) {
    TypeId element = vm.image.value_types[type].child_id;
    if (vm.image.value_types[element].kind != INT) return new_list_value(type, items);
    foreach (&value : items) {
        if (!value.is_stored_int()) return new_list_value(type, items);
    }
    if (items.len <= 16) return { .kind = LIST, .list = new_inline_integer_list(type, items) };
    VmList* list = allocate_list(type);
    list.packed = true;
    list.items.integers.init(mem, (sz)items.len);
    foreach (&value : items) list.items.integers.push(value.ival);
    return { .kind = LIST, .list = list };
}

//---------------------------------------------------------
fn VmList*? Vm.require_list(Vm* vm, SourceSpan span, VmValue value) {
    if (value.kind == LIST) return value.list;
    return vm.runtime_error(span, "expected a list.")~;
}


//---------------------------------------------------------
fn int VmList.find_value(&self, VmValue needle) => self.search(needle, first_only: true);

fn int VmList.search(&self, VmValue needle, bool first_only = false, VmListItems* positions = null) {
    int matches = 0;
    if (self.items.packed) {
        if (needle.kind != INT && needle.kind != FLOAT) return first_only ? -1 : 0;
        bool exact = needle.kind == INT;
        long integer = exact ? needle.integer() : 0;
        double floating = exact ? 0.0 : needle.floating();
        foreach (i, item : self.items.integers) {
            // Keep the same binary32 promotion as a mixed numeric comparison.
            if (exact ? item != integer : (double)(float)item != floating) continue;
            if (first_only) return (int)i;
            matches++;
            if (positions != null) positions.push(int_value((int)i));
        }
    } else {
        foreach (i, item : self.items.values) {
            if (!VmValue.content_equals(item, needle)) continue;
            if (first_only) return (int)i;
            matches++;
            if (positions != null) positions.push(int_value((int)i));
        }
    }
    return first_only ? -1 : matches;
}



//---------------------------------------------------------
fn VmList*? Vm.writable_list(Vm* vm, SourceSpan span, VmValue* slot) {
    VmList* list = vm.require_list(span, *slot)!;
    if (list.refs == 1) return list;

    // Detach only the list being written. Children retain their own value semantics.
    TypeId element = vm.image.value_types[list.type_id].child_id;
    bool retain_items = vm.image.value_types[element].kind != INT;
    if (list.packed) return detach_packed_list(slot, list);
    VmValue copy = new_list_value(list.type_id, list.items.array_view(), retain_items: retain_items);
    copy.revision = slot.revision;
    slot.replace_value(copy);
    return copy.list;
}


// The generic storage path handles alias roots, guarded writes, and all faults.
fn bool Vm.try_store_list_element(Vm* vm, VmValue[] registers, int dst, VmValue* key, VmValue* source) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty() || (uint)dst >= registers.len) return false;
    VmValue* root = &registers[dst];
    if (root.kind == REFERENCE) {
        VmReference* reference = root.reference;
        if (reference.path.keys.len || (uint)reference.address >= (uint)vm.count) return false;
        root = &vm.data[reference.address];
    }
    if (root.kind != LIST || !key.is_stored_int()) return false;
    int index = key.ival;
    VmList* list = root.list;
    if ((usz)index >= (usz)list.len()) return false;

    if (list.packed) {
        if (!source.is_stored_int()) return false;
        if (list.refs != 1) list = detach_packed_list(root, list);
        list.items.integers[index] = source.ival;
        return true;
    }

    TypeId element_type = vm.image.value_types[list.type_id].child_id;
    switch (vm.image.value_types[element_type].kind) {
        case INT: if (!source.is_stored_int()) return false;
        case FLOAT: if (source.kind != FLOAT) return false;
        case VECTOR:
            VectorShape shape = vm.image.value_types[element_type].vector;
            if (source.kind != VECTOR || source.vector.integral != shape.integral ||
                !source.vector.same_dimensions(shape)) return false;
        case LIST: if (source.kind != LIST || source.list.type_id != element_type) return false;
        default: return false;
    }
    // Use the same copy-on-write path as the general list store.
    if (list.refs != 1) list = vm.writable_list({}, root)!!;
    VmValue* item = &list.items.values[index];
    if (item.kind == FLOAT && source.kind == FLOAT) {
        item.fval = source.wide ? (float)source.wide_float : source.fval;
        item.wide = false;
        item.revision++;
    } else {
        item.store_value(source.retained_value());
    }
    return true;
}


fn void? Vm.update_integer_element(Vm* vm, VmValue[] frame, VmInst* inst) {
    VmValue* root = vm.frame_register(frame, inst.dst)!;
    VmValue* increment = vm.frame_register(frame, inst.src1)!;
    VmValue* key = vm.frame_register(frame, inst.src2)!;
    IndexedIntegerUpdate update = vm.image.integer_updates[inst.src3];
    if (root.kind == LIST && root.list.packed && key.is_stored_int() &&
        (usz)key.ival < (usz)root.list.items.integers.len() && increment.is_stored_int() &&
        !vm.assignment_active && vm.for_storage_guards.is_empty()) {
        VmList* list = root.list;
        int index = key.ival;
        long result = narrow_integer_arithmetic(update.operation, list.items.integers[index], increment.ival);
        if (fits_int(result)) {
            if (list.refs != 1) list = detach_packed_list(root, list);
            list.items.integers[index] = (int)result;
            return;
        }
    }

    VmValue previous = vm.read_index(update.index_span, *root, *key)!;
    defer previous.clear_value();
    VmValue value = vm.scalar_arithmetic(inst.span, update.operation, previous, *increment)!;
    vm.write_storage(inst.span, inst.dst, key[:1], { .value = value })!;
}

//---------------------------------------------------------
fn int? Vm.index_int(Vm* vm, SourceSpan span, VmValue index) {
    if (index.kind == INT) return index.wide ? vm.narrow_value(span, index)!.ival : index.ival;
    return vm.runtime_error(span, "index must have type int.")~;
}


//---------------------------------------------------------
fn void? Vm.check_list_index(Vm* vm, SourceSpan span, VmList* list, int index) {
    if (index < 0) {
        return vm.runtime_error(span, "negative list index.")~;
    }
    if (index >= list.len()) {
        return vm.runtime_error(span, "list index is out of bounds.")~;
    }
}

fn VmValue*? Vm.list_element(Vm* vm, SourceSpan span, VmList* list, int index) {
    vm.check_list_index(span, list, index)!;
    return &list.items[index];
}


//---------------------------------------------------------
fn VmValue? Vm.read_index(Vm* vm, SourceSpan span, VmValue base, VmValue index_value) {
    if (base.kind == MATRIX || index_value.kind == MATRIX_CELL) {
        MatrixShape shape = base.matrix_shape();
        return matrix_component(base, vm.matrix_offset(span, shape, index_value)!);
    }
    if (base.kind == VECTOR) return vm.read_vector_index(span, base, index_value);
    if (base.kind == OBJ) {
        int index = vm.object_member(span, base.object, index_value)!;
        return base.object.members[index].value.retained_value();
    }
    int index = vm.index_int(span, index_value)!;
    if (base.kind == STRING) {
        String scalar = vm.string_scalar_at(span, base.sval.text, index)!;
        return vm.build_string(span, { scalar });
    }
    VmList* list = vm.require_list(span, base)!;
    vm.check_list_index(span, list, index)!;
    return list.items[index].retained_value();
}


//---------------------------------------------------------
fn void? Vm.update_storage_path(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    if (!path.len) {
        switch (write.kind) {
            case REPLACE:
                slot.store_value((vm.narrow_value(span, write.value)!).retained_value());
                return;
            case INSERT_MEMBER:
                return vm.insert_member(span, slot, write.index, write.value, write.member_type);
            default:
                return vm.mutate_list(span, slot, write);
        }
    }

    if (slot.kind == MATRIX || path[0].kind == MATRIX_CELL) {
        return vm.write_matrix_component(span, slot, path, write);
    }
    if (slot.kind == OBJ) return vm.update_object_path(span, slot, path, write);
    if (slot.kind == VECTOR) return vm.write_vector_lane(span, slot, path, write);
    int index = vm.index_int(span, path[0])!;
    bool replace_element = path.len == 1 && write.kind == REPLACE;
    if (slot.kind == STRING && replace_element) {
        if (write.value.kind != STRING) {
            return vm.runtime_error(span, "string replacement must have type string.")~;
        }
        VmValue replacement = vm.replace_string_scalar(span, slot.sval.text, index, write.value.sval.text)!;
        slot.store_value(replacement);
        return;
    }

    VmList* list = vm.require_list(span, *slot)!;
    vm.check_list_index(span, list, index)!;
    list = vm.writable_list(span, slot)!;
    if (replace_element) {
        TypeId type = vm.image.value_types[list.type_id].child_id;
        VmValue value = vm.coerce_value(span, write.value, type)!;
        if (list.packed) {
            list.items.integers[index] = value.ival;
        } else {
            list.items[index].store_value(value);
        }
        return;
    }
    return vm.update_storage_path(span, &list.items[index], path[1:path.len - 1], write);
}


//---------------------------------------------------------
fn VmValue? Vm.coerce_value(Vm* vm, SourceSpan span, VmValue value, TypeId target, bool explicit_vector_cast = false) {
    VmType type = vm.image.value_types[target];
    if (value.is_stored_int() && (type.kind == INT || type.kind == VAR)) return value;
    if (type.kind == FLOAT && value.kind == INT) {
        return float_value((float)value.integer());
    }
    if (type.kind == LIST && value.kind == LIST && value.list.type_id != target) {
        VmValue result = new_list_value(target, {});
        defer (catch err) result.clear_value();
        foreach (item : value.list.items) {
            result.list.push(vm.coerce_value(span, item, type.child_id)!);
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
        return vm.runtime_error(span, "value is incompatible with the destination type.")~;
    }
    return (vm.narrow_value(span, value)!).retained_value();
}


//---------------------------------------------------------
fn bool VmValue.content_equals(VmValue left, VmValue right) {
    if (left.kind != right.kind) {
        if (left.kind == FLOAT && right.kind == INT) return left.floating() == comparison_float(right.integer());
        if (left.kind == INT && right.kind == FLOAT) return comparison_float(left.integer()) == right.floating();
        return false;
    }
    switch (left.kind) {
        case BOOL: return left.bval == right.bval;
        case INT: return left.integer() == right.integer();
        case FLOAT: return left.floating() == right.floating();
        case ENUM: return left.eval.id == right.eval.id;
        case STRING:
        case TYPE_VALUE: return left.sval.text == right.sval.text;
        case VECTOR:
            if (!left.vector.same_dimensions(right.vector)) return false;
            for (int i = 0; i < left.vector.lanes; i++) {
                if (!VmValue.content_equals(vector_lane_value(left, i), vector_lane_value(right, i))) return false;
            }
            return true;
        case OBJ: return left.object.content_equals(right.object);
        case MATRIX: return left.matrix.content_equals(right.matrix);
        case LIST:
            VmList* a = left.list;
            VmList* b = right.list;
            if (a.items.len() != b.items.len()) return false;
            foreach (i, item : a.items) {
                if (!VmValue.content_equals(item, b.items[i])) return false;
            }
            return true;
        default: return false;
    }
}
