module punk;

fn bool VmValueKind.scalar_number(VmValueKind kind) => kind == INT || kind == FLOAT;

// Use only for native arguments and values already narrowed to storage.
fn float VmValue.stored_float(VmValue value) => value.kind == INT ? (float)value.ival : value.fval;

fn VmValue int_value(int value) => { .kind = INT, .ival = value };
fn VmValue float_value(float value) => { .kind = FLOAT, .fval = value };
fn VmValue bool_value(bool value) => { .kind = BOOL, .bval = value };


//---------------------------------------------------------
fn long VmValue.integer(VmValue self) {
    return self.wide ? self.wide_int : self.ival;
}


//---------------------------------------------------------
fn double VmValue.floating(VmValue self) {
    return self.wide ? self.wide_float : self.fval;
}


//---------------------------------------------------------
fn double VmValue.numeric_float(VmValue self) {
    return self.kind == INT ? (double)self.integer() : self.floating();
}


//---------------------------------------------------------
fn double VmValue.number_as_double(VmValue* value) @inline {
    if (value.kind == INT) return value.wide ? (double)value.wide_int : (double)value.ival;
    return value.wide ? value.wide_float : (double)value.fval;
}

fn bool VmValue.is_stored_int(VmValue* value) @inline => value.kind == INT && !value.wide;

fn void VmValue.prepare_scalar(VmValue* slot, VmValueKind kind, bool wide = false) @inline {
    if (slot.kind.owns_storage()) slot.clear_value();
    slot.kind = kind;
    slot.wide = wide;
    slot.revision = 0;
}

fn void VmValue.set_stored_int(VmValue* slot, int value) @inline {
    slot.prepare_scalar(INT);
    slot.ival = value;
}

fn void VmValue.set_stored_float(VmValue* slot, float value) @inline {
    slot.prepare_scalar(FLOAT);
    slot.fval = value;
}

fn void VmValue.set_wide_float(VmValue* slot, double value) @inline {
    slot.prepare_scalar(FLOAT, wide: true);
    slot.wide_float = value;
}

fn void VmValue.set_integer_result(VmValue* slot, long value) @inline {
    slot.prepare_scalar(INT, wide: !fits_int(value));
    if (slot.wide) {
        slot.wide_int = value;
    } else {
        slot.ival = (int)value;
    }
}

fn void VmValue.set_boolean(VmValue* slot, bool value) @inline {
    slot.prepare_scalar(BOOL);
    slot.bval = value;
}

fn VmValue integer_result(long value) {
    if (fits_int(value)) return int_value((int)value);
    return { .kind = INT, .wide = true, .wide_int = value };
}


//---------------------------------------------------------
fn VmValue float_result(double value) {
    return { .kind = FLOAT, .wide = true, .wide_float = value };
}


//---------------------------------------------------------
// Locals, globals, container members and call slots keep binary32/int32 data.
fn VmValue? Vm.narrow_value(Vm* vm, SourceSpan span, VmValue value) {
    if (!value.wide) return value;
    if (value.kind == FLOAT) return float_value((float)value.wide_float);
    if (!fits_int(value.wide_int)) {
        return vm.runtime_error(span, "integer value is outside the range of int.")~;
    }
    return int_value((int)value.wide_int);
}


//---------------------------------------------------------
fn void? Vm.narrow_operands(Vm* vm, SourceSpan span, VmValue[] values, bool call = false) @inline {
    bool has_reference = false;
    foreach (&value : values) {
        if (value.wide) *value = vm.narrow_value(span, *value)!;
        has_reference |= call && value.kind == REFERENCE;
    }
    // Conversion failures take precedence over stale references in arguments.
    if (has_reference) vm.validate_call_references(span, values)!;
}


//---------------------------------------------------------
fn VmValue? Vm.scalar_arithmetic(Vm* vm, SourceSpan span, VmOp op, VmValue lhs, VmValue rhs) {
    if (lhs.kind == INT && rhs.kind == INT && op != DIV) {
        long? result = integer_arithmetic(op, lhs.integer(), rhs.integer());
        if (catch err = result) {
            switch (err) {
                case NUMERIC_ZERO_DIVISOR: vm.diagnostics.report_vm_runtime_modulus_by_zero(span);
                case NUMERIC_ZERO_NEGATIVE_POWER: vm.diagnostics.error(VM, span, "zero raised to a negative exponent.");
                default: vm.diagnostics.error(VM, span, INTEGER_INTERMEDIATE_OVERFLOW);
            }
            return VM_ERROR~;
        }
        return integer_result(result);
    }
    return float_result(float_arithmetic(op, lhs.numeric_float(), rhs.numeric_float())!);
}
