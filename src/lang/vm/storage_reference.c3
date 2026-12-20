module punk;
import std::collections;


struct StoragePath {
    int address;
    VmValue[] indices;
    List{VmValue} combined;
}


const int INLINE_REFERENCE_DEPTH = 2;

struct ReferencePath {
    VmValue[] keys;
}

fn sz ReferencePath.len(ReferencePath* self) @inline => (sz)self.keys.len;
fn VmValue[] ReferencePath.array_view(ReferencePath* self) @inline => self.keys;

struct VmReference {
    int address; // Absolute register index, or the complement of a global slot.
    usz refs;
    ReferencePath path;
    ulong[] revisions;
    VmValue[INLINE_REFERENCE_DEPTH] short_path;
    ulong[INLINE_REFERENCE_DEPTH] short_revisions;
}


//---------------------------------------------------------
fn void VmReference.release(VmReference* self) {
    if (--self.refs) return;
    foreach (&index : self.path.keys) index.clear_value();
    if (self.path.keys.len > INLINE_REFERENCE_DEPTH) {
        free(self.path.keys.ptr);
        free(self.revisions.ptr);
    }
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
        VmObject* object = slot.object;
        VmMember* member = &object.members[self.object_member(span, object, key)!];
        if (type != null) *type = member.type_id;
        return &member.value;
    }
    if (slot.kind == LIST) {
        VmList* list = slot.list;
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
    TypeId expected = TYPE_INVALID, bool capture = false, bool probing = false, bool* unique = null, TypeId* leaf_type = null) {
    VmValue* slot = self.absolute_storage(span, reference.address)!;
    TypeId type = TYPE_INVALID;
    foreach (i, key : reference.path.keys) {
        if (capture) {
            reference.revisions[i] = slot.revision;
        } else if (slot.revision != reference.revisions[i]) {
            if (!probing) {
                self.diagnostics.error(VM, span, "reference target was invalidated by replacement or structural mutation.");
            }
            return VM_ERROR~;
        }

        if (slot.kind.matrix_like() && i + 1 == reference.path.keys.len) {
            MatrixShape shape = slot.matrix_shape();
            int index = slot.kind == MATRIX || key.kind == MATRIX_CELL
                ? self.matrix_offset(span, shape, key)!
                : self.vector_lane(span, *slot, key)!;
            TypeKind component = shape.integral ? INT : FLOAT;
            if (expected != TYPE_INVALID && self.image.value_types[expected].kind != component) {
                self.diagnostics.error(VM, span, "reference target must have exactly the declared value type.");
                return VM_ERROR~;
            }
            if (unique != null) *unique = false;
            self.reference_lane = matrix_component(*slot, index);
            return &self.reference_lane;
        }
        if (unique != null && *unique) {
            *unique = slot.kind == LIST ? slot.list.refs == 1 : slot.kind == OBJ && slot.object.refs == 1;
        }
        slot = self.storage_child(span, slot, key, &type)!;
    }
    if (leaf_type != null) *leaf_type = type;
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
    int address = reference.address;
    if ((uint)address < (uint)self.stack.count && !reference.path.keys.len) {
        VmValue* root = &self.stack.data[address];
        if (root.kind != INVALID) return root;
    }
    VmValue* element = self.local_list_reference(reference);
    if (element != null) return element;
    VmMember* member = self.local_list_member_reference(reference);
    if (member != null && member.value.kind != INVALID) return &member.value;
    return self.reference_path(span, reference);
}

fn VmValue* Vm.local_list_reference(Vm* vm, VmReference* reference, bool unique = false) @inline {
    int address = reference.address;
    if (reference.path.keys.len != 1) return null;
    return vm.reference_list_element(reference, address, unique);
}

fn VmValue* Vm.reference_list_element(Vm* vm, VmReference* reference, int address, bool unique) @inline {
    if ((uint)address >= (uint)vm.stack.count) return null;
    VmValue* root = &vm.stack.data[address];
    if (root.kind != LIST || root.revision != reference.revisions[0]) return null;
    VmList* list = root.list;
    if (list.items.packed || (unique && list.refs != 1)) return null;
    VmValue* key = &reference.path.keys[0];
    if (key.kind != INT || key.wide || (usz)key.ival >= (usz)list.items.values.len()) return null;
    VmValue* item = &list.items.values[key.ival];
    return item.kind == INVALID ? null : item;
}


//---------------------------------------------------------
fn VmMember* Vm.local_list_member_reference(Vm* vm, VmReference* reference, bool unique = false) @inline {
    if (reference.path.keys.len != 2) return null;
    VmValue* element = vm.reference_list_element(reference, reference.address, unique);
    if (element == null || element.kind != OBJ || element.revision != reference.revisions[1]) return null;
    VmObject* object = element.object;
    if (unique && object.refs != 1) return null;
    VmValue* key = &reference.path.keys[1];
    if (key.kind != STRING) return null;
    int index = vm.find_string_member(object, key.sval.text);
    return index < 0 ? null : &object.members[index];
}

fn VmValue? Vm.capture_reference(Vm* self, SourceSpan span, int address, VmValue[] path, TypeId type) {
    if (address >= 0) address += self.current_frame().register_base;
    VmValue* slot = self.absolute_storage(span, address)!;
    VmValue[] prefix;
    if (slot.kind == REFERENCE) {
        VmReference* original = slot.reference;
        self.resolve_reference(span, original)!;
        if (!path.len) {
            VmValue retained;
            retained.copy_value(*slot);
            return retained;
        }
        address = original.address;
        prefix = original.path.keys;
    }

    VmReference* reference = mem::new(VmReference);
    *reference = { .address = address, .refs = 1 };
    sz length = (sz)(prefix.len + path.len);
    if (length <= INLINE_REFERENCE_DEPTH) {
        reference.path.keys = reference.short_path[:length];
        reference.revisions = reference.short_revisions[:length];
    } else {
        reference.path.keys = mem::new_array(VmValue, length);
        reference.revisions = mem::new_array(ulong, length);
    }
    defer (catch err) reference.release();
    foreach (i, &key : reference.path.keys) {
        key.copy_value(i < prefix.len ? prefix[i] : path[i - prefix.len]);
    }
    if (!prefix.len && length == 1 && slot.kind == LIST && !slot.list.items.packed) {
        VmValue* key = &reference.path.keys[0];
        if (key.kind == INT && !key.wide && (usz)key.ival < (usz)slot.list.items.values.len() &&
            slot.list.items.values[key.ival].kind != INVALID &&
            (type == TYPE_INVALID || type == self.image.value_types[slot.list.type_id].child_id)) {
            reference.revisions[0] = slot.revision;
            return { .kind = REFERENCE, .reference = reference };
        }
    }
    self.reference_path(span, reference, type, true)!;
    return { .kind = REFERENCE, .reference = reference };
}



//---------------------------------------------------------
fn void build_reference_storage_path(VmReference* reference, VmValue[] path, StoragePath* result) {
    result.address = reference.address;
    result.indices = path;
    VmValue[] prefix = reference.path.keys;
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
        VmReference* reference = slot.reference;
        VmValue*? referent = self.reference_path(span, reference, probing: true);
        if (catch err = referent) return self.enter_for_snapshot(collection);
        slot = referent;
        address = reference.address;
        indices.push_all(reference.path.keys);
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
        (collection.kind == OBJ ? slot.object == collection.object : slot.list == collection.list);
    if (same_collection) {
        self.enter_for_storage(address, indices.array_view(), collection.kind == OBJ);
    } else {
        self.enter_for_snapshot(collection);
    }
}


//---------------------------------------------------------
fn void? Vm.write_storage(Vm* self, SourceSpan span, int address, VmValue[] path,
    StorageWrite write) {
    if (address >= 0) address += self.current_frame().register_base;
    VmValue* root = self.absolute_storage(span, address)!;
    if (root.kind != REFERENCE) return self.write_storage_root(span, address, root, path, write);

    VmReference* reference = root.reference;
    if (path.len <= 1 && write.kind == REPLACE && write.value.kind == INT && !write.value.wide &&
        !self.assignment_active && self.for_storage_guards.is_empty()) {
        if (!path.len) {
            VmMember* member = self.local_list_member_reference(reference, unique: true);
            if (member != null && member.value.kind == INT) {
                TypeKind kind = self.image.value_types[member.type_id].kind;
                if (kind == INT || kind == VAR) {
                    member.value.ival = write.value.ival;
                    member.value.wide = false;
                    member.value.revision++;
                    return;
                }
            }
        }
        bool unique = true;
        TypeId type = TYPE_INVALID;
        VmValue* leaf = self.reference_path(span, reference, unique: &unique, leaf_type: &type)!;
        // A shared ancestor must detach before its child can be modified.
        if (unique && path.len == 1 && leaf.kind == OBJ && leaf.object.refs == 1) {
            int index = self.object_member(span, leaf.object, path[0])!;
            VmMember* member = &leaf.object.members[index];
            member.value.store_value(self.coerce_value(span, write.value, member.type_id)!);
            return;
        }
        if (unique && !path.len && (type == TYPE_INVALID || self.image.value_types[type].kind == INT ||
            self.image.value_types[type].kind == VAR)) {
            leaf.store_value(write.value);
            return;
        }
    } else {
        self.resolve_reference(span, reference)!;
    }
    StoragePath target;
    defer target.combined.free();
    build_reference_storage_path(reference, path, &target);
    return self.write_resolved_storage(span, target.address, target.indices, write);
}


//---------------------------------------------------------
fn void? Vm.write_resolved_storage(Vm* self, SourceSpan span, int address, VmValue[] path, StorageWrite write) {
    VmValue* root = self.absolute_storage(span, address)!;
    return self.write_storage_root(span, address, root, path, write);
}


//---------------------------------------------------------
fn void? Vm.write_storage_root(Vm* self, SourceSpan span, int address, VmValue* root,
    VmValue[] path, StorageWrite write) {
    if (!self.for_storage_guards.is_empty()) self.check_for_storage_write(span, address, path, write)!;
    if (self.assignment_active) self.backup_assignment_slot(root);
    return self.update_storage_path(span, root, path, write);
}

fn bool Vm.bind_local_list_reference(Vm* vm, VmValue* dst, VmValue* root, VmValue* key, int slot, TypeId type) {
    if (root.kind != LIST || key.kind != INT || key.wide) return false;
    VmList* list = root.list;
    if (list.items.packed || (usz)key.ival >= (usz)list.items.values.len() ||
        list.items.values[key.ival].kind == INVALID ||
        vm.image.value_types[list.type_id].child_id != type) return false;
    VmReference* reference;
    if (dst.kind == REFERENCE && dst.reference.refs == 1 && dst.reference.path.keys.len == 1) {
        reference = dst.reference;
        if (reference.path.keys[0].kind.owns_storage()) reference.path.keys[0].clear_value();
    } else {
        reference = mem::malloc(VmReference::size);
        reference.refs = 1;
        reference.path.keys = reference.short_path[:1];
        reference.revisions = reference.short_revisions[:1];
        dst.replace_value({ .kind = REFERENCE, .reference = reference });
    }
    reference.address = vm.current_frame().register_base + slot;
    reference.path.keys[0] = *key;
    reference.revisions[0] = root.revision;
    return true;
}
