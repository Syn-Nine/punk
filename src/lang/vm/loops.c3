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
fn void? Vm.report_structural_iteration_write(Vm* vm, SourceSpan span, bool object) {
    return vm.runtime_error(span, object
        ? "cannot structurally modify an object during its for loop."
        : "cannot structurally modify a list during its for loop.")~;
}


//---------------------------------------------------------
fn void Vm.enter_for_storage(&self, int slot, VmValue[] path, bool object) {
    ForStorageGuard guard = { .slot = slot, .object = object };
    guard.indices.init(mem, (sz)path.len);
    foreach (index : path) {
        guard.indices.push(index.retained_value());
    }
    self.for_storage_guards.push(guard);
}


//---------------------------------------------------------
fn void Vm.enter_for_snapshot(&self, VmValue value) {
    ForStorageGuard guard = { .detached = true };
    guard.snapshot.copy_value(value);
    self.for_storage_guards.push(guard);
}


//---------------------------------------------------------
fn void Vm.leave_for_storage(&self) {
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
fn VmValue*? Vm.for_storage_value(&self, SourceSpan span) {
    if (!self.for_storage_guards.len()) {
        return self.runtime_error(span, "traversal has no active storage guard.")~;
    }
    ForStorageGuard* guard = &self.for_storage_guards[self.for_storage_guards.len() - 1];
    if (guard.detached) return &guard.snapshot;
    return self.read_storage_path(span, guard.slot, guard.indices.array_view());
}


//---------------------------------------------------------
fn void? Vm.check_for_storage_write(&self, SourceSpan span, int slot, VmValue[] path, StorageWrite write) {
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
                if (write.index.kind != INT || write.index.integer() < 0 ||
                    child.kind != INT || write.index.integer() > child.integer()) continue;
            case POP:
                VmValue child = guard.indices[path.len];
                VmValue* parent = self.read_storage_path(span, slot, path)!;
                VmList* list = self.require_list(span, *parent)!;
                if (child.kind != INT || child.integer() < (long)list.len() - 1) continue;
            default: break;
        }
        return self.report_structural_iteration_write(span, guard.object);
    }
}

// Fused ranges cannot replay guarded writes or bypass assignment rollback.
fn bool Vm.can_fuse_range(&self) @inline =>
    !self.assignment_active && self.for_storage_guards.is_empty();

fn VmInst[] fixed_range_body(VmInst[] code, int edge_index, int length) {
    VmInst* edge = &code[edge_index];
    int first = edge.src2;
    if (edge.op != RANGE_NEXT_LOCAL || first < 0 || edge_index - first != length) return {};
    return code[first:length];
}

fn void VmValue.store_repeated_int(&self, int value, long count) @inline {
    ulong revision = self.revision + (ulong)count;
    self.set_stored_int(value);
    self.revision = revision;
}

fn void Vm.finish_range(&self, VmInst* edge, VmValue* cursor, int end, long cost) @inline {
    cursor.ival = end;
    self.inst_ptr = edge.src3;
    self.charge(cost);
}
