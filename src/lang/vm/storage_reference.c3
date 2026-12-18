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
fn VmValue*? Vm.reference_path(Vm* self, SourceSpan span, VmReference* reference,
    TypeId expected = TYPE_INVALID, bool capture = false) {
    VmValue* slot = self.absolute_storage(span, reference.address)!;
    TypeId type = TYPE_INVALID;
    foreach (i, key : reference.path) {
        if (capture) {
            reference.revisions.push(slot.revision);
        } else if (slot.revision != reference.revisions[i]) {
            self.diagnostics.error(VM, span, "reference target was invalidated by replacement or structural mutation.");
            return VM_ERROR~;
        }

        if (slot.kind == OBJ) {
            VmObject* object = slot.data.object;
            VmMember* member = &object.members[self.object_member(span, object, key)!];
            type = member.type_id;
            slot = &member.value;
        } else if (slot.kind == LIST) {
            VmList* list = slot.data.list;
            type = self.image.value_types[list.type_id].child_id;
            slot = self.list_element(span, list, self.index_int(span, key)!)!;
        } else {
            self.diagnostics.error(VM, span, "reference path requires an object or list.");
            return VM_ERROR~;
        }
    }
    if (slot.kind == INVALID) {
        self.diagnostics.error(VM, span, "reference target has not been initialized.");
        return VM_ERROR~;
    }
    if (expected != TYPE_INVALID && type != TYPE_INVALID && type != expected) {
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
fn void? Vm.guard_storage(Vm* self, SourceSpan span, int address, VmValue[] path, bool object) {
    StoragePath target;
    defer target.combined.free();
    self.storage_path(span, address, path, &target)!;
    self.enter_for_storage(target.address, target.indices, object);
}


//---------------------------------------------------------
fn void? Vm.write_storage(Vm* self, SourceSpan span, int address, VmValue[] path,
    VmValue value, bool push, TypeId insert_type = TYPE_INVALID) {
    StoragePath target;
    defer target.combined.free();
    self.storage_path(span, address, path, &target)!;
    // Insertion adds the key to the instruction's path, but changes the
    // containing object's structure rather than an individual member.
    bool structural = push || insert_type != TYPE_INVALID;
    VmValue[] guard_path = target.indices;
    if (insert_type != TYPE_INVALID) guard_path = guard_path[:guard_path.len - 1];
    self.check_for_storage_write(span, target.address, guard_path, structural)!;
    VmValue* root = self.absolute_storage(span, target.address)!;
    if (self.assignment_active) self.backup_assignment_slot(root);
    if (target.indices.len || structural) {
        return self.update_list_path(span, root, target.indices, value, push, insert_type);
    }
    VmValue retained;
    retained.copy_value(value);
    root.store_value(retained);
}
