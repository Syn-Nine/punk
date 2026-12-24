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
    int literal_layout; // One plus the initializer offset, or zero for open layouts.
}

fn VmValue new_object(sz capacity = 0) {
    VmObject* object = mem::new(VmObject);
    *object = { .refs = 1 };
    object.members.init(mem, capacity);
    return { .kind = OBJ, .object = object };
}

fn void VmObject.release(&self) {
    if (--self.refs) return;
    foreach (&entry : self.members) {
        entry.key.clear_value();
        entry.value.clear_value();
    }
    self.members.free();
    free(self);
}

fn VmObject* VmObject.detach(&self, VmValue* slot) {
    if (self.refs == 1) return self;
    VmValue value = new_object();
    VmObject* copy = value.object;
    copy.members.push_all(self.members.array_view());
    copy.literal_layout = self.literal_layout;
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
    return vm.runtime_error(span, "expected an object.")~;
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
    return vm.runtime_error(span, "object keys must be int, string, or enum.")~;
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

fn int VmObject.find(&self, VmValue key) {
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
    if (key.kind == STRING) return vm.object_string_member(span, object, key.sval.text);
    int index = object.find(key);
    if (index >= 0) return index;
    return vm.runtime_error(span, "object key does not exist.")~;
}

fn int? Vm.object_string_member(Vm* vm, SourceSpan span, VmObject* object, String key) @inline {
    int index = vm.find_string_member(object, key);
    if (index >= 0) return index;
    return vm.unknown_object_string_member(span, object, key)~;
}

fn fault Vm.unknown_object_string_member(Vm* vm, SourceSpan span, VmObject* object, String key) => @pool() {
    List{String} names;
    foreach (&member : object.members) {
        VmValue normalized = normalize_object_key(member.key);
        if (normalized.kind == STRING) names.push(normalized.sval.text);
    }
    String suggestion = closest_identifier(key, names.array_view());
    vm.diagnostics.error(VM, span, "object key does not exist.", vm.diagnostics.identifier_help(suggestion));
    return VM_ERROR;
}

fn int Vm.find_string_member(Vm* vm, VmObject* object, String key) @inline {
    // A hint can be shared across instances with the same member order.
    // Validate the current key, including after an object is detached.
    uptr address = (uptr)key.ptr;
    int bucket = (int)((address ^ (address >> 6)) & 63);
    int hint = vm.object_member_hints[bucket];
    if ((usz)hint < (usz)object.members.len()) {
        VmValue* known = &object.members[hint].key;
        if (known.kind == STRING && (known.sval.text.ptr == key.ptr
                ? known.sval.text.len == key.len : known.sval.text == key)) return hint;
    }
    int index = object.find({ .kind = STRING, .sval.text = key });
    if (index >= 0) {
        vm.object_member_hints[bucket] = index;
        return index;
    }
    return -1;
}

fn VmObject* Vm.unique_object_receiver(Vm* vm, VmValue* root) @inline {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return null;
    if (root.kind == REFERENCE) root = vm.local_list_reference(root.reference, unique: true);
    if (root == null || root.kind != OBJ || root.object.refs != 1) return null;
    return root.object;
}

fn VmMember* Vm.try_int_member(Vm* vm, VmObject* object, String key) @inline {
    int index = vm.find_string_member(object, key);
    if (index < 0) return null;
    VmMember* member = &object.members[index];
    TypeKind kind = vm.image.value_types[member.type_id].kind;
    return member.value.is_stored_int() && (kind == INT || kind == VAR) ? member : null;
}

fn bool Vm.try_store_int_member(Vm* vm, VmValue* root, VmValue* key, VmValue* source) @inline {
    if (key.kind != STRING || !source.is_stored_int()) return false;
    VmObject* object = vm.unique_object_receiver(root);
    if (object == null) return false;
    VmMember* member = vm.try_int_member(object, key.sval.text);
    if (member == null) return false;
    member.value.ival = source.ival;
    member.value.revision++;
    return true;
}

fn bool Vm.try_execute_member_update(Vm* vm, VmValue[] frame, VmInst* inst) {
    if (!vm.can_charge(inst.src3)) return false;
    VmValue* rhs = &frame[inst.src1];
    if (!rhs.is_stored_int()) return false;
    VmObject* object = vm.unique_object_receiver(&frame[inst.dst]);
    if (object == null) return false;
    VmMember* member = vm.try_int_member(object, vm.image.statics[inst.src2].sval.text);
    if (member == null) return false;
    long lhs = member.value.ival;
    long result;
    switch (inst.op) {
        case TRY_MEMBER_ADD: result = lhs + rhs.ival;
        case TRY_MEMBER_SUB: result = lhs - rhs.ival;
        default: result = lhs * rhs.ival;
    }
    if (!fits_int(result)) return false;
    member.value.ival = (int)result;
    member.value.revision++;
    vm.inst_ptr += inst.src3;
    return true;
}

fn void? Vm.insert_member(Vm* vm, SourceSpan span, VmValue* slot, VmValue key, VmValue value, TypeId type) {
    VmObject* object = vm.require_object(span, *slot)!;
    key = vm.object_key(span, key)!;
    if (object.find(key) >= 0) {
        return vm.runtime_error(span, "object key already exists.")~;
    }
    VmMember member = { .value = vm.coerce_value(span, value, type)!, .type_id = type };
    member.key = key.retained_value();
    object = object.detach(slot);
    object.members.push(member);
    object.literal_layout = 0;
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

fn bool VmObject.content_equals(&self, VmObject* other) {
    if (self.members.len() != other.members.len()) return false;
    foreach (member : self.members) {
        int index = other.find(member.key);
        if (index < 0 || !VmValue.content_equals(member.value, other.members[index].value)) return false;
    }
    return true;
}

fn bool Vm.add_object_int_pair(Vm* vm, VmValue[] frame, VmInst* inst) {
    VmValue* receiver = &frame[inst.src1];
    if (inst.src3 >= 0 && receiver.kind == REFERENCE) receiver = vm.local_list_reference(receiver.reference);
    if (receiver == null || receiver.kind != OBJ) return false;
    VmObject* object = receiver.object;
    int lhs = vm.find_string_member(object, vm.image.statics[inst[0].src2].sval.text);
    int rhs = vm.find_string_member(object, vm.image.statics[inst[2].src2].sval.text);
    if (lhs < 0 || rhs < 0) return false;
    VmValue* left = &object.members[lhs].value;
    VmValue* right = &object.members[rhs].value;
    if (!left.is_stored_int() || !right.is_stored_int()) return false;
    for (int i = 0; i < 5; i++) if (frame[inst[i].dst].kind.owns_storage()) return false;
    frame[inst[0].dst] = *left;
    frame[inst[1].dst] = *left;
    frame[inst[2].dst] = *right;
    frame[inst[3].dst] = *right;
    frame[inst[4].dst].set_integer_result((long)left.ival + right.ival);
    return true;
}

fn bool Vm.try_store_two_int_members(Vm* vm, VmValue[] frame, VmInst* inst) {
    VmValue* left = &frame[inst[0].src1];
    VmValue* right = &frame[inst[1].src1];
    if (!left.is_stored_int() || !right.is_stored_int()) return false;
    VmObject* object = vm.unique_object_receiver(&frame[inst.dst]);
    if (object == null) return false;
    VmMember* a = vm.try_int_member(object, vm.image.statics[inst[0].src2].sval.text);
    VmMember* b = vm.try_int_member(object, vm.image.statics[inst[1].src2].sval.text);
    if (a == null || b == null) return false;
    a.value.ival = left.ival;
    a.value.revision++;
    b.value.ival = right.ival;
    b.value.revision++;
    return true;
}
