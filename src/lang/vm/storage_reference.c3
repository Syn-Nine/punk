module punk;
import std::collections;


struct StoragePath {
    int address;
    VmValue[] indices;
    List{VmValue} combined;
}


struct VmReference {
    int address; // Absolute register index, or the complement of a global slot.
    usz refs;
    List{VmValue} path;
    List{ulong} revisions;
}


//---------------------------------------------------------
fn void VmReference.release(VmReference* self) {
    if (--self.refs) return;
    foreach (&index : self.path) index.clear_value();
    self.path.free();
    self.revisions.free();
    free(self);
}


//---------------------------------------------------------
// A logical write changes the storage revision. Copy-on-write detachment
// preserves it, so a snapshot or unrelated member write cannot break aliases.
fn void VmValue.store_value(VmValue* self, VmValue value) {
    value.revision = self.revision + 1;
    self.replace_value(value);
}


//---------------------------------------------------------
fn VmValue*? Vm.absolute_storage(Vm* self, SourceSpan span, int address) {
    if (address < 0) return self.global_at(~address);
    if (address < self.stack.count) return &self.stack.data[address];
    self.diagnostics.error(VM, span, "reference storage is outside the active register stack.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn VmValue*? Vm.storage_child(Vm* self, SourceSpan span, VmValue* slot, VmValue key, TypeId* type = null) {
    if (key.kind == MATRIX_CELL && !slot.kind.matrix_like()) {
        self.diagnostics.error(VM, span, "two-coordinate indexing requires a matrix.");
        return VM_ERROR~;
    }
    if (slot.kind == OBJ) {
        VmObject* object = slot.data.object;
        VmMember* member = &object.members[self.object_member(span, object, key)!];
        if (type != null) *type = member.type_id;
        return &member.value;
    }
    if (slot.kind == LIST) {
        VmList* list = slot.data.list;
        if (type != null) *type = self.image.value_types[list.type_id].child_id;
        return self.list_element(span, list, self.index_int(span, key)!);
    }
    self.diagnostics.error(VM, span, "reference path requires an object or list.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn VmValue*? Vm.read_storage_path(Vm* self, SourceSpan span, int address, VmValue[] indices) {
    VmValue* slot = self.absolute_storage(span, address)!;
    foreach (index : indices) slot = self.storage_child(span, slot, index)!;
    return slot;
}


//---------------------------------------------------------
fn VmValue*? Vm.reference_path(Vm* self, SourceSpan span, VmReference* reference,
    TypeId expected = TYPE_INVALID, bool capture = false, bool probing = false) {
    VmValue* slot = self.absolute_storage(span, reference.address)!;
    TypeId type = TYPE_INVALID;
    foreach (i, key : reference.path) {
        if (capture) {
            reference.revisions.push(slot.revision);
        } else if (slot.revision != reference.revisions[i]) {
            if (!probing) {
                self.diagnostics.error(VM, span, "reference target was invalidated by replacement or structural mutation.");
            }
            return VM_ERROR~;
        }

        if (slot.kind.matrix_like() && i + 1 == reference.path.len()) {
            MatrixShape shape = slot.matrix_shape();
            int index = slot.kind == MATRIX || key.kind == MATRIX_CELL
                ? self.matrix_offset(span, shape, key)!
                : self.vector_lane(span, *slot, key)!;
            TypeKind component = shape.integral ? INT : FLOAT;
            if (expected != TYPE_INVALID && self.image.value_types[expected].kind != component) {
                self.diagnostics.error(VM, span, "reference target must have exactly the declared value type.");
                return VM_ERROR~;
            }
            self.reference_lane = matrix_component(*slot, index);
            return &self.reference_lane;
        }
        slot = self.storage_child(span, slot, key, &type)!;
    }
    if (slot.kind == INVALID) {
        if (!probing) self.diagnostics.error(VM, span, "reference target has not been initialized.");
        return VM_ERROR~;
    }
    if (expected != TYPE_INVALID && self.image.value_types[expected].kind == LIST_INPUT) {
        self.require_list(span, *slot)!;
    } else if (expected != TYPE_INVALID && type != TYPE_INVALID && type != expected) {
        self.diagnostics.error(VM, span, "reference target must have exactly the declared value type.");
        return VM_ERROR~;
    }
    return slot;
}


//---------------------------------------------------------
fn VmValue*? Vm.resolve_reference(Vm* self, SourceSpan span, VmReference* reference) {
    return self.reference_path(span, reference);
}


//---------------------------------------------------------
fn VmValue? Vm.capture_reference(Vm* self, SourceSpan span, int address, VmValue[] path, TypeId type) {
    if (address >= 0) address += self.current_frame().register_base;
    VmValue* slot = self.absolute_storage(span, address)!;
    VmValue[] prefix;
    if (slot.kind == REFERENCE) {
        VmReference* original = slot.data.reference;
        self.resolve_reference(span, original)!;
        if (!path.len) {
            VmValue retained;
            retained.copy_value(*slot);
            return retained;
        }
        address = original.address;
        prefix = original.path.array_view();
    }

    VmReference* reference = mem::new(VmReference);
    *reference = { .address = address, .refs = 1 };
    reference.path.init(mem, (sz)(prefix.len + path.len));
    reference.revisions.init(mem, (sz)(prefix.len + path.len));
    defer (catch err) reference.release();
    foreach (key : prefix) {
        VmValue owned;
        owned.copy_value(key);
        reference.path.push(owned);
    }
    foreach (key : path) {
        VmValue owned;
        owned.copy_value(key);
        reference.path.push(owned);
    }
    self.reference_path(span, reference, type, true)!;
    return { .kind = REFERENCE, .data.reference = reference };
}



//---------------------------------------------------------
fn void? Vm.storage_path(Vm* self, SourceSpan span, int address, VmValue[] path, StoragePath* result) {
    if (address >= 0) address += self.current_frame().register_base;
    result.address = address;
    result.indices = path;
    VmValue* slot = self.absolute_storage(span, address)!;
    if (slot.kind != REFERENCE) return;

    VmReference* reference = slot.data.reference;
    self.resolve_reference(span, reference)!;
    result.address = reference.address;
    VmValue[] prefix = reference.path.array_view();
    if (!path.len) {
        result.indices = prefix;
    } else if (prefix.len) {
        foreach (index : prefix) result.combined.push(index);
        foreach (index : path) result.combined.push(index);
        result.indices = result.combined.array_view();
    }
}


//---------------------------------------------------------
fn void? Vm.guard_storage(Vm* self, SourceSpan span, int address, VmValue[] captured_path, VmValue collection) {
    if (address >= 0) address += self.current_frame().register_base;
    VmValue* slot = self.absolute_storage(span, address)!;
    List{VmValue} indices;
    defer indices.free();
    if (slot.kind == REFERENCE) {
        VmReference* reference = slot.data.reference;
        VmValue*? referent = self.reference_path(span, reference, probing: true);
        if (catch err = referent) return self.enter_for_snapshot(collection);
        slot = referent;
        address = reference.address;
        indices.push_all(reference.path.array_view());
    }

    // Indexed reads evaluate each receiver before its selector. The captured
    // parent revisions distinguish replacement from a write to a sibling.
    for (sz i = 0; i < captured_path.len; i += 2) {
        VmValue container = captured_path[i];
        if (slot.kind != container.kind || slot.revision != container.revision) {
            return self.enter_for_snapshot(collection);
        }
        VmValue key = captured_path[i + 1];
        indices.push(key);
        slot = self.storage_child(span, slot, key)!;
    }
    bool same_collection = slot.kind == collection.kind && slot.revision == collection.revision &&
        (collection.kind == OBJ ? slot.data.object == collection.data.object : slot.data.list == collection.data.list);
    if (same_collection) {
        self.enter_for_storage(address, indices.array_view(), collection.kind == OBJ);
    } else {
        self.enter_for_snapshot(collection);
    }
}


//---------------------------------------------------------
fn void? Vm.write_storage(Vm* self, SourceSpan span, int address, VmValue[] path,
    StorageWrite write) {
    StoragePath target;
    defer target.combined.free();
    self.storage_path(span, address, path, &target)!;
    return self.write_resolved_storage(span, target.address, target.indices, write);
}


//---------------------------------------------------------
fn void? Vm.write_resolved_storage(Vm* self, SourceSpan span, int address, VmValue[] path, StorageWrite write) {
    self.check_for_storage_write(span, address, path, write)!;
    VmValue* root = self.absolute_storage(span, address)!;
    if (self.assignment_active) self.backup_assignment_slot(root);
    return self.update_storage_path(span, root, path, write);
}
