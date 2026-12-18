module punk;
import std::collections;



// Key the guard by storage slot and index path. Distinct slots may temporarily
// share the same list allocation under copy-on-write.
struct ForStorageGuard {
    int slot;
    List{VmValue} indices;
    bool object;
    bool detached;
    VmValue snapshot;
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
fn void Vm.enter_for_snapshot(Vm* self, VmValue value) {
    ForStorageGuard guard = { .detached = true };
    guard.snapshot.copy_value(value);
    self.for_storage_guards.push(guard);
}


//---------------------------------------------------------
fn void Vm.leave_for_storage(Vm* self) {
    ForStorageGuard guard = self.for_storage_guards.pop()!!;
    if (guard.detached) guard.snapshot.clear_value();
    foreach (&index : guard.indices) index.clear_value();
    guard.indices.free();
}


//---------------------------------------------------------
fn bool ForStorageGuard.is_at_or_below(ForStorageGuard* guard, int slot, VmValue[] path) {
    if (guard.detached || guard.slot != slot || path.len > guard.indices.len()) return false;
    foreach (i, index : path) {
        if (!object_keys_equal(index, guard.indices[i])) return false;
    }
    return true;
}


//---------------------------------------------------------
fn VmValue*? Vm.for_storage_value(Vm* self, SourceSpan span) {
    if (!self.for_storage_guards.len()) {
        self.diagnostics.error(VM, span, "traversal has no active storage guard.");
        return VM_ERROR~;
    }
    ForStorageGuard* guard = &self.for_storage_guards[self.for_storage_guards.len() - 1];
    if (guard.detached) return &guard.snapshot;
    return self.read_storage_path(span, guard.slot, guard.indices.array_view());
}


//---------------------------------------------------------
fn void? Vm.check_for_storage_write(Vm* self, SourceSpan span, int slot, VmValue[] path, StorageWrite write) {
    foreach (&guard : self.for_storage_guards) {
        if (!guard.is_at_or_below(slot, path)) continue;
        if (path.len == guard.indices.len() || write.kind == REPLACE) {
            return self.report_structural_iteration_write(span, guard.object);
        }

        // Ancestor mutations are safe only when the child on the guarded path
        // retains its position. Appending and member insertion never move it.
        switch (write.kind) {
            case PUSH:
            case INSERT_MEMBER:
                continue;
            case INSERT_AT:
            case ERASE_AT:
                VmValue child = guard.indices[path.len];
                if (write.index.kind != INT || write.index.data.ival < 0 ||
                    child.kind != INT || write.index.data.ival > child.data.ival) continue;
            case POP:
                VmValue child = guard.indices[path.len];
                VmValue* parent = self.read_storage_path(span, slot, path)!;
                VmList* list = self.require_list(span, *parent)!;
                if (child.kind != INT || child.data.ival < list.items.len() - 1) continue;
            default: break;
        }
        return self.report_structural_iteration_write(span, guard.object);
    }
}
