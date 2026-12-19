module punk;
import std::collections;

union VmListBuffer {
    List{VmValue} values;
    List{int} integers;
}

// Integer elements have no owned payload or child storage. Keep their data
// packed until a caller needs an addressable buffer of VM values.
struct VmListItems {
    inline VmListBuffer buffer;
    bool packed;
}

fn List{VmValue}* VmListItems.unpack(VmListItems* self) {
    if (!self.packed) return &self.values;
    List{int} integers = self.integers;
    *self = {};
    self.values.init(mem, integers.len());
    foreach (value : integers) self.values.push(int_value(value));
    integers.free();
    return &self.values;
}

fn sz VmListItems.len(VmListItems* self) @operator(len) @inline {
    return self.packed ? self.integers.len() : self.values.len();
}

fn bool VmListItems.is_empty(VmListItems* self) @inline => self.len() == 0;

fn VmValue VmListItems.get(VmListItems* self, sz index) @operator([]) @inline {
    return self.packed ? int_value(self.integers[index]) : self.values[index];
}

fn VmValue* VmListItems.address(VmListItems* self, sz index) @operator(&[]) {
    return &(*self.unpack())[index];
}

fn void VmListItems.set(VmListItems* self, sz index, VmValue value) @operator([]=) {
    if (self.packed && value.kind == INT && !value.wide) {
        self.integers[index] = value.ival;
    } else {
        (*self.unpack())[index] = value;
    }
}

fn VmValue[] VmListItems.array_view(VmListItems* self) => self.unpack().array_view();

fn void VmListItems.init(VmListItems* self, Allocator allocator, sz capacity) {
    self.values.init(allocator, capacity);
}

fn void VmListItems.init_wrapping_array(VmListItems* self, Allocator allocator, VmValue[] elements) {
    self.values.init_wrapping_array(allocator, elements);
}

fn void VmListItems.reserve(VmListItems* self, sz count) {
    if (self.packed) {
        self.integers.reserve(count);
    } else {
        self.values.reserve(count);
    }
}

fn void VmListItems.push(VmListItems* self, VmValue value) @inline {
    if (self.packed && value.kind == INT && !value.wide) {
        self.integers.push(value.ival);
    } else {
        self.unpack().push(value);
    }
}

fn void VmListItems.push_all(VmListItems* self, VmValue[] elements) {
    self.unpack().push_all(elements);
}

fn void VmListItems.insert_at(VmListItems* self, sz index, VmValue value) {
    if (self.packed && value.kind == INT && !value.wide) {
        self.integers.insert_at(index, value.ival);
    } else {
        self.unpack().insert_at(index, value);
    }
}

fn void VmListItems.erase(VmListItems* self, sz index) {
    if (self.packed) {
        self.integers.remove_at(index);
    } else {
        self.values[index].clear_value();
        self.values.remove_at(index);
    }
}

fn void VmListItems.reverse(VmListItems* self) {
    if (self.packed) {
        self.integers.reverse();
    } else {
        self.values.reverse();
    }
}

fn void VmListItems.free(VmListItems* self) {
    if (self.packed) {
        self.integers.free();
    } else {
        foreach (&value : self.values) value.clear_value();
        self.values.free();
    }
}
