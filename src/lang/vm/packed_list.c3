module punk;

const sz INLINE_PACKED_LIST_LIMIT = 64;

// The list header stays at the start of the allocation so the existing
// release path owns both the header and its initial integer buffer.
struct InlineListStorage (Allocator) {
    inline VmList list;
    Allocator backing;
    sz bytes;
    VmValue[*] elements;
}

fn void*? InlineListStorage.acquire(InlineListStorage* self, sz bytes, AllocInitType init, sz alignment) @dynamic {
    return self.backing.acquire(bytes, init, alignment);
}

fn void*? InlineListStorage.resize(InlineListStorage* self, void* previous, sz bytes, sz alignment) @dynamic {
    if (previous != &self.elements[0]) return self.backing.resize(previous, bytes, alignment);
    void* replacement = self.backing.acquire(bytes, NO_ZERO, alignment)!;
    sz original = self.bytes;
    mem::copy(replacement, previous, bytes < original ? bytes : original);
    return replacement;
}

fn void InlineListStorage.release(InlineListStorage* self, void* previous, bool aligned) @dynamic {
    if (previous != &self.elements[0]) self.backing.release(previous, aligned);
}

fn InlineListStorage* allocate_inline_list(TypeId type, sz bytes) {
    InlineListStorage* storage = mem::malloc(InlineListStorage::size + bytes);
    *storage = { .list = { .refs = 1, .type_id = type }, .backing = mem, .bytes = bytes };
    return storage;
}

fn VmValue new_inline_value_list(TypeId type, sz count) {
    InlineListStorage* storage = allocate_inline_list(type, count * VmValue::size);
    storage.items.values.init_wrapping_array(storage, storage.elements[:count]);
    return { .kind = LIST, .list = &storage.list };
}

fn VmList* new_inline_integer_list(TypeId type, VmValue[] items) {
    sz capacity = items.len > 8 ? (sz)items.len : 8;
    InlineListStorage* storage = allocate_inline_list(type, capacity * int::size);
    storage.items.packed = true;
    int* buffer = (int*)&storage.elements[0];
    storage.items.integers.init_wrapping_array(storage, buffer[:capacity]);
    storage.items.integers.clear();
    foreach (&item : items) storage.items.integers.push(item.ival);
    return &storage.list;
}

fn VmList* new_packed_integer_result(TypeId type, int[] items) {
    sz capacity = items.len > 8 ? (sz)items.len : 8;
    InlineListStorage* storage = allocate_inline_list(type, capacity * int::size);
    storage.items.packed = true;
    int* buffer = (int*)&storage.elements[0];
    storage.items.integers.init_wrapping_array(storage, buffer[:capacity]);
    storage.items.integers.clear();
    storage.items.integers.push_all(items);
    return &storage.list;
}

fn VmList* detach_packed_list(VmValue* slot, VmList* original) {
    int[] values = original.items.integers.array_view();
    sz count = (sz)values.len;
    VmList* copy;
    if (count > 0 && count <= INLINE_PACKED_LIST_LIMIT) {
        InlineListStorage* storage = allocate_inline_list(original.type_id, count * int::size);
        copy = &storage.list;
        int* buffer = (int*)&storage.elements[0];
        mem::copy(buffer, values.ptr, count * int::size);
        copy.items.integers.init_wrapping_array(storage, buffer[:count]);
    } else {
        copy = allocate_list(original.type_id);
        copy.items.integers.init_with_array(mem, values);
    }
    copy.items.packed = true;
    original.refs--;
    slot.list = copy;
    return copy;
}
