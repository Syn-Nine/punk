//-----------------------------------------------------------------------------
// vm string reference management and utilities
//-----------------------------------------------------------------------------
module punk;

//-----------------------------------------------------------------------------
fn VmValue? Vm.concat_string_values(Vm* vm, SourceSpan span, String lhs, String rhs) {

    // runtime strings use one allocation for the owner followed by the UTF-8 bytes
    usz max_bytes = (usz)int::max - RuntimeString::size;
    if (lhs.len > max_bytes || rhs.len > max_bytes - lhs.len) {
        vm.diagnostics.report_vm_runtime_string_too_large(span);
        return VM_ERROR~;
    }

    // allocate the buffer for the ref counter and string
    usz length = lhs.len + rhs.len;
    RuntimeString*? owner = (RuntimeString*)alloc::malloc_try(
        mem, (sz)(RuntimeString::size + length)
    );
    if (catch err = owner) {
        vm.diagnostics.report_vm_failed_to_allocate_runtime_string(span);
        return VM_ERROR~;
    }
    owner.refs = 1;

    // concatenate the strings
    char* data = (char*)owner + RuntimeString::size; // string and .ref don't overlap
    foreach (i, ch : lhs) data[i] = ch;
    foreach (i, ch : rhs) data[lhs.len + i] = ch;

    return {
        .kind = STRING,
        .data = { .sval = { .text = (String)data[:length], .owner = owner } },
    };
}


//-----------------------------------------------------------------------------
fn void VmValue.clear_value(VmValue* self) {
    if (self.kind == STRING && self.data.sval.owner != null) {
        RuntimeString* owner = self.data.sval.owner;
        owner.refs--;
        if (owner.refs == 0) free(owner);
    }
    *self = { .kind = INVALID };
}


// transfer an owned result into this slot
//-----------------------------------------------------------------------------
fn void VmValue.replace_value(VmValue* self, VmValue value) {
    self.clear_value();
    *self = value;
}


//-----------------------------------------------------------------------------
fn void VmValue.copy_value(VmValue* self, VmValue value) {
    if (value.kind == STRING && value.data.sval.owner != null) {
        // retain before releasing the previous value, which may own the same buffer
        value.data.sval.owner.refs++;
    }
    self.replace_value(value);
}
