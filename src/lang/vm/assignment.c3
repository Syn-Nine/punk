module punk;

struct AssignmentBackup {
    VmValue* slot;
    VmValue original;
}

// The store sequence cannot call functions or resize the register stack.
// Keeping one owned copy of each root also makes nested writes detach it.
fn void Vm.backup_assignment_slot(Vm* self, VmValue* slot) {
    foreach (backup : self.assignment_backups) {
        if (backup.slot == slot) return;
    }
    AssignmentBackup backup = { .slot = slot };
    backup.original.copy_value(*slot);
    self.assignment_backups.push(backup);
}

fn void Vm.finish_assignment(Vm* self, bool commit) {
    foreach (&backup : self.assignment_backups) {
        if (commit) {
            backup.original.clear_value();
        } else {
            backup.slot.replace_value(backup.original);
        }
    }
    self.assignment_backups.clear();
    self.assignment_active = false;
}
