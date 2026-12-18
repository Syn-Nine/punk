module punk;
import std::collections;



// Key the guard by storage slot and index path. Distinct slots may temporarily
// share the same list allocation under copy-on-write.
struct ForStorageGuard {
    int slot;
    List{VmValue} indices;
    bool object;
}


//---------------------------------------------------------
fn VmValue? Vm.make_range_list(Vm* vm, SourceSpan span, TypeId type_id, int lo, int hi, bool inclusive) {
    long count = (long)hi - lo + (inclusive ? 1 : 0);
    if (count > int::max || count > sz::max / VmValue::size) {
        vm.diagnostics.report_vm_list_error(span, "range has too many elements for a list.");
        return VM_ERROR~;
    }
    VmList*? list = alloc::alloc_try(mem, VmList);
    if (catch err = list) {
        vm.diagnostics.error(VM, span, "could not allocate a range list.");
        return VM_ERROR~;
    }
    *list = { .refs = 1, .type_id = type_id };
    defer (catch err) free(list);

    if (count > 0) {
        VmValue[]? items = alloc::alloc_array_try(mem, VmValue, (sz)count);
        if (catch err = items) {
            vm.diagnostics.error(VM, span, "could not allocate a range list.");
            return VM_ERROR~;
        }
        foreach (offset, &item : items) {
            *item = { .kind = INT, .data.ival = (int)(lo + (long)offset) };
        }
        // The list adopts the allocation and frees it with its other heap storage.
        list.items.init_wrapping_array(mem, items);
    }
    return { .kind = LIST, .data.list = list };
}


//---------------------------------------------------------
fn void? Vm.report_structural_iteration_write(Vm* vm, SourceSpan span, bool object) {
    vm.diagnostics.report_vm_list_error(span, object
        ? "cannot structurally modify an object during its for loop."
        : "cannot structurally modify a list during its for loop.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn void Vm.enter_for_storage(Vm* self, int slot, VmValue[] path, bool object) {
    ForStorageGuard guard = { .slot = slot, .object = object };
    foreach (index : path) {
        VmValue retained;
        retained.copy_value(index);
        guard.indices.push(retained);
    }
    self.for_storage_guards.push(guard);
}


//---------------------------------------------------------
fn void Vm.leave_for_storage(Vm* self) {
    ForStorageGuard guard = self.for_storage_guards.pop()!!;
    foreach (&index : guard.indices) index.clear_value();
    guard.indices.free();
}


//---------------------------------------------------------
fn bool ForStorageGuard.blocks_write(ForStorageGuard* guard, int slot, VmValue[] path, bool push) {
    if (guard.slot != slot) return false;
    // Replacement also invalidates traversals below the destination path.
    if (push ? path.len != guard.indices.len() : path.len > guard.indices.len()) return false;
    foreach (i, index : path) {
        if (!object_keys_equal(index, guard.indices[i])) return false;
    }
    return true;
}


//---------------------------------------------------------
fn void? Vm.check_for_storage_write(Vm* self, SourceSpan span, int slot, VmValue[] path, bool push) {
    foreach (&guard : self.for_storage_guards) {
        if (!guard.blocks_write(slot, path, push)) continue;
        return self.report_structural_iteration_write(span, guard.object);
    }
}
