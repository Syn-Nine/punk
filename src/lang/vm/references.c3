//---------------------------------------------------------
// vm reference management and utilities
//---------------------------------------------------------
module punk;

fn void clear_values(VmValue[] values) {
    foreach (&value : values) value.clear_value();
}
import std::core::string::conv;

faultdef NEGATIVE_STRING_INDEX, STRING_INDEX_OUT_OF_BOUNDS;

//---------------------------------------------------------
fn VmValue? Vm.concat_string_values(Vm* vm, SourceSpan span, String lhs, String rhs) {
    return vm.build_string(span, { lhs, rhs });
}


//---------------------------------------------------------
fn VmValue? Vm.build_string(Vm* vm, SourceSpan span, String[] parts) {
    usz max_bytes = runtime_string_max_bytes();
    usz length = 0;
    foreach (part : parts) {
        if (part.len > max_bytes - length) {
            vm.diagnostics.report_vm_runtime_string_too_large(span);
            return VM_ERROR~;
        }
        length += part.len;
    }

    VmValue result = vm.allocate_string(span, length)!;
    char* data = result.sval.text.ptr;
    usz offset = 0;
    foreach (part : parts) {
        copy_string_part(data, &offset, part);
    }
    return result;
}


//---------------------------------------------------------
fn void copy_string_part(char* output, usz* offset, String part) @inline {
    if (!part.len) return;
    mem::copy(output + *offset, part.ptr, (sz)part.len);
    *offset += part.len;
}

fn usz runtime_string_max_bytes() {
    return (usz)int::max - RuntimeString::size;
}


//---------------------------------------------------------
fn VmValue? Vm.allocate_string(Vm* vm, SourceSpan span, usz length) {
    if (length > runtime_string_max_bytes()) {
        vm.diagnostics.report_vm_runtime_string_too_large(span);
        return VM_ERROR~;
    }
    // The owner and its immutable UTF-8 bytes share one allocation.
    RuntimeString*? owner = (RuntimeString*)alloc::malloc_try(
        mem, (sz)(RuntimeString::size + length)
    );
    if (catch err = owner) {
        vm.diagnostics.report_vm_failed_to_allocate_runtime_string(span);
        return VM_ERROR~;
    }
    owner.refs = 1;

    char* data = (char*)owner + RuntimeString::size;
    return {
        .kind = STRING,
        .sval = { .text = (String)data[:length], .owner = owner },
    };
}


//---------------------------------------------------------
fn usz? Vm.string_scalar_width(Vm* vm, SourceSpan span, String text, usz offset) {
    sz width = (sz)(text.len - offset);
    if (catch err = conv::utf8_to_char32(text.ptr + offset, &width)) {
        vm.diagnostics.report_vm_string_contians_invalid_utf8(span);
        return VM_ERROR~;
    }
    return (usz)width;
}


//---------------------------------------------------------
fn int? Vm.string_length(Vm* vm, SourceSpan span, String text) {
    int count = 0;
    for (usz offset = 0; offset < text.len; count++) {
        offset += text[offset] < 128 ? 1 : vm.string_scalar_width(span, text, offset)!;
    }
    return count;
}


//---------------------------------------------------------
fn String? string_scalar_at(String text, int index) {
    if (index < 0) return NEGATIVE_STRING_INDEX~;
    for (usz offset = 0; offset < text.len; index--) {
        sz width = (sz)(text.len - offset);
        conv::utf8_to_char32(text.ptr + offset, &width)!;
        if (index == 0) return (String)text[offset:(usz)width];
        offset += (usz)width;
    }
    return STRING_INDEX_OUT_OF_BOUNDS~;
}


//---------------------------------------------------------
fn String? Vm.string_scalar_at(Vm* vm, SourceSpan span, String text, int index) {
    String? scalar = punk::string_scalar_at(text, index);
    if (catch err = scalar) {
        switch (err) {
            case NEGATIVE_STRING_INDEX: vm.diagnostics.report_vm_string_negative_string_index(span);
            case STRING_INDEX_OUT_OF_BOUNDS: vm.diagnostics.report_vm_string_index_out_of_bounds(span);
            default: vm.diagnostics.report_vm_string_contians_invalid_utf8(span);
        }
        return VM_ERROR~;
    }
    return scalar;
}


//---------------------------------------------------------
fn VmValue? Vm.replace_string_scalar(Vm* vm, SourceSpan span, String text, int index, String replacement) {
    String selected = vm.string_scalar_at(span, text, index)!;
    if (!replacement.len || vm.string_scalar_width(span, replacement, 0)! != replacement.len) {
        vm.diagnostics.report_vm_string_invalid_replacement_scalar(span);
        return VM_ERROR~;
    }
    usz start = (usz)(selected.ptr - text.ptr);
    usz end = start + selected.len;
    return vm.build_string(span, { (String)text[:start], replacement, (String)text[end:text.len - end] });
}


//---------------------------------------------------------
fn void VmValue.clear_value(&self) {
    switch (self.kind) {
        case REFERENCE: self.reference.release();
        case OBJ: self.object.release();
        case MATRIX: self.matrix.release();
        case LIST:
            VmList* list = self.list;
            if (list != null && --list.refs == 0) {
                list.items.free();
                free(list);
            }
        case STRING:
            RuntimeString* owner = self.sval.owner;
            if (owner != null && --owner.refs == 0) free(owner);
        default: break;
    }
    *self = { .kind = INVALID };
}


fn bool VmValueKind.owns_storage(VmValueKind kind) @inline {
    switch (kind) {
        case REFERENCE:
        case OBJ:
        case MATRIX:
        case LIST:
        case STRING: return true;
        default: return false;
    }
}


// transfer an owned result into this slot
//---------------------------------------------------------
fn void VmValue.replace_value(&self, VmValue value) {
    if (self.kind.owns_storage()) self.clear_value();
    *self = value;
}


//---------------------------------------------------------
fn void VmValue.retain(VmValue* value) @inline {
    switch (value.kind) {
        case STRING:
            if (value.sval.owner != null) value.sval.owner.refs++;
        case REFERENCE: value.reference.refs++;
        case LIST: value.list.refs++;
        case OBJ: value.object.refs++;
        case MATRIX: value.matrix.refs++;
        default: break;
    }
}

fn void VmValue.copy_from(&self, VmValue* other) @inline {
    if (!self.kind.owns_storage() && !other.kind.owns_storage()) {
        *self = *other;
    } else {
        self.copy_value(*other);
    }
}

fn VmValue VmValue.retained_value(VmValue value) @inline {
    value.retain();
    return value;
}

fn void VmValue.copy_value(&self, VmValue value) {
    // Retain before releasing the previous value, which may share ownership.
    self.replace_value(value.retained_value());
}
