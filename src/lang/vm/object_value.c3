module punk;
import std::collections;

struct VmMember {
    VmValue key;
    VmValue value;
    TypeId type_id;
}

struct VmObject {
    List{VmMember} members;
    usz refs;
}

fn VmValue new_object() {
    VmObject* object = mem::new(VmObject);
    *object = { .refs = 1 };
    object.members.init(mem, 0);
    return { .kind = OBJ, .object = object };
}

fn void VmObject.release(VmObject* self) {
    if (--self.refs) return;
    foreach (&entry : self.members) {
        entry.key.clear_value();
        entry.value.clear_value();
    }
    self.members.free();
    free(self);
}

fn VmObject* VmObject.detach(VmObject* self, VmValue* slot) {
    if (self.refs == 1) return self;
    VmValue value = new_object();
    VmObject* copy = value.object;
    copy.members.push_all(self.members.array_view());
    foreach (&member : copy.members) {
        member.key.retain();
        member.value.retain();
    }
    value.revision = slot.revision;
    slot.replace_value(value);
    return copy;
}

fn VmObject*? Vm.require_object(Vm* vm, SourceSpan span, VmValue value) {
    if (value.kind == OBJ) return value.object;
    vm.diagnostics.error(VM, span, "expected an object.");
    return VM_ERROR~;
}

// Enum keys use their spelling, while enum payloads retain their own kind.
fn VmValue normalize_object_key(VmValue value) {
    if (value.kind == ENUM) {
        String name = value.eval.spelling;
        return { .kind = STRING, .sval.text = name[1:name.len - 1] };
    }
    return value;
}

fn VmValue? Vm.object_key(Vm* vm, SourceSpan span, VmValue key) {
    key = normalize_object_key(key);
    if (key.kind == INT || key.kind == STRING) return vm.narrow_value(span, key);
    vm.diagnostics.error(VM, span, "object keys must be int, string, or enum.");
    return VM_ERROR~;
}

fn bool object_keys_equal(VmValue left, VmValue right) {
    left = normalize_object_key(left);
    right = normalize_object_key(right);
    if (left.kind != right.kind) return false;
    if (left.kind == INT) return left.integer() == right.integer();
    if (left.kind == MATRIX_CELL) {
        return left.coordinate.column == right.coordinate.column &&
            left.coordinate.row == right.coordinate.row;
    }
    return left.kind == STRING && left.sval.text == right.sval.text;
}

fn int VmObject.find(VmObject* self, VmValue key) {
    if (key.kind == STRING) {
        foreach (i, &member : self.members) {
            if (member.key.kind == STRING && member.key.sval.text == key.sval.text) return (int)i;
            if (member.key.kind == ENUM && object_keys_equal(key, member.key)) return (int)i;
        }
        return -1;
    }
    foreach (i, &member : self.members) {
        if (object_keys_equal(key, member.key)) return (int)i;
    }
    return -1;
}

fn bool? Vm.object_contains(Vm* vm, SourceSpan span, VmObject* object, VmValue key) {
    return object.find(vm.object_key(span, key)!) >= 0;
}

fn int? Vm.object_member(Vm* vm, SourceSpan span, VmObject* object, VmValue key) {
    if (key.kind != STRING || key.wide) key = vm.object_key(span, key)!;
    if (key.kind == STRING) {
        // A hint can be shared across instances with the same member order.
        // Validate the current key, including after an object is detached.
        uptr address = (uptr)key.sval.text.ptr;
        int bucket = (int)((address ^ (address >> 6)) & 63);
        int hint = vm.object_member_hints[bucket];
        if ((uint)hint < object.members.len()) {
            VmValue* known = &object.members[hint].key;
            if (known.kind == STRING && known.sval.text == key.sval.text) return hint;
        }
        int index = object.find(key);
        if (index >= 0) {
            vm.object_member_hints[bucket] = index;
            return index;
        }
    } else {
        int index = object.find(key);
        if (index >= 0) return index;
    }
    vm.diagnostics.error(VM, span, "object key does not exist.");
    return VM_ERROR~;
}

fn void? Vm.insert_member(Vm* vm, SourceSpan span, VmValue* slot, VmValue key, VmValue value, TypeId type) {
    VmObject* object = vm.require_object(span, *slot)!;
    key = vm.object_key(span, key)!;
    if (object.find(key) >= 0) {
        vm.diagnostics.error(VM, span, "object key already exists.");
        return VM_ERROR~;
    }
    VmMember member = { .value = vm.coerce_value(span, value, type)!, .type_id = type };
    member.key.copy_value(key);
    object = object.detach(slot);
    object.members.push(member);
    slot.revision++;
}

fn void? Vm.update_object_path(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    VmObject* object = slot.object;
    int index = vm.object_member(span, object, path[0])!;
    object = object.detach(slot);
    VmMember* member = &object.members[index];
    if (path.len == 1 && write.kind == REPLACE) {
        member.value.store_value(vm.coerce_value(span, write.value, member.type_id)!);
        return;
    }
    return vm.update_storage_path(span, &member.value, path[1:path.len - 1], write);
}

fn bool VmObject.content_equals(VmObject* self, VmObject* other) {
    if (self.members.len() != other.members.len()) return false;
    foreach (member : self.members) {
        int index = other.find(member.key);
        if (index < 0 || !VmValue.content_equals(member.value, other.members[index].value)) return false;
    }
    return true;
}
