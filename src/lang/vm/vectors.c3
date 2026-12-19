module punk;

alias VectorInts = int[<4>];
alias VectorFloats = float[<4>];
alias WideVectorInts = long[<4>];
alias WideVectorFloats = double[<4>];


//---------------------------------------------------------
fn VmValue make_vector(VectorShape shape, VmValue[] components) {
    VmValue vector = { .kind = VECTOR, .vector = shape };
    foreach (i, component : components) {
        if (shape.integral) {
            vector.data.ivec[i] = component.data.ival;
        } else {
            vector.data.fvec[i] = component.data.fval;
        }
    }
    return vector;
}


//---------------------------------------------------------
fn VmValue vector_lane_value(VmValue value, int index) {
    if (value.vector.integral) return { .kind = INT, .data.ival = value.data.ivec[index] };
    return { .kind = FLOAT, .data.fval = value.data.fvec[index] };
}


//---------------------------------------------------------
fn int? Vm.vector_lane(Vm* self, SourceSpan span, VmValue value, VmValue key) {
    int index = -1;
    if (key.kind == INT) index = self.index_int(span, key)!;
    if (key.kind == STRING && key.data.sval.text.len == 1) index = vector_component(key.data.sval.text[0]);
    if (index >= 0 && index < value.vector.lanes) return index;
    self.diagnostics.error(VM, span, "vector component index is out of range or is not a single component.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn VmValue? Vm.read_vector_index(Vm* self, SourceSpan span, VmValue value, VmValue key) {
    if (key.kind != STRING || key.data.sval.text.len <= 1) {
        return vector_lane_value(value, self.vector_lane(span, value, key)!);
    }
    String mask = key.data.sval.text;
    if (!valid_vector_selector(mask, value.vector.lanes)) {
        self.diagnostics.error(VM, span, "invalid vector component or swizzle for this shape.");
        return VM_ERROR~;
    }
    VmValue[4] items;
    foreach (i, name : mask) items[i] = vector_lane_value(value, vector_component(name));
    value.vector.lanes = (char)mask.len;
    return make_vector(value.vector, items[:mask.len]);
}


//---------------------------------------------------------
fn void? Vm.write_vector_lane(Vm* self, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    if (path.len != 1 || write.kind != REPLACE) {
        self.diagnostics.error(VM, span, "only a single vector component can be written.");
        return VM_ERROR~;
    }
    int index = self.vector_lane(span, *slot, path[0])!;
    VmValue value = self.narrow_value(span, write.value)!;
    if (slot.vector.integral && value.kind == INT) {
        slot.data.ivec[index] = value.data.ival;
    } else if (!slot.vector.integral && (value.kind == FLOAT || value.kind == INT)) {
        slot.data.fvec[index] = value.kind == INT ? (float)value.data.ival : value.data.fval;
    } else {
        self.diagnostics.error(VM, span, "value is incompatible with the vector component type.");
        return VM_ERROR~;
    }
}


//---------------------------------------------------------
fn WideVectorInts vector_wide_ints(VmValue value) {
    if (value.kind == INT) return (WideVectorInts)value.data.ival;
    return (WideVectorInts)value.data.ivec;
}


//---------------------------------------------------------
fn WideVectorFloats vector_wide_floats(VmValue value) {
    switch (value.kind) {
        case INT: return (WideVectorFloats)value.data.ival;
        case FLOAT: return (WideVectorFloats)value.data.fval;
        default: return value.vector.integral ? (WideVectorFloats)value.data.ivec : (WideVectorFloats)value.data.fvec;
    }
}


//---------------------------------------------------------
fn VmValue? Vm.pack_integer_vector(Vm* self, SourceSpan span, VectorShape shape, WideVectorInts result) {
    for (int lane = 0; lane < shape.lanes; lane++) {
        if (result[lane] >= int::min && result[lane] <= int::max) continue;
        self.diagnostics.error(VM, span, "integer vector component is outside the range of int.");
        return VM_ERROR~;
    }
    for (int lane = shape.lanes; lane < 4; lane++) result[lane] = 0;
    return { .kind = VECTOR, .vector = shape, .data.ivec = (VectorInts)result };
}


//---------------------------------------------------------
fn VmValue pack_float_vector(VectorShape shape, WideVectorFloats result) {
    for (int lane = shape.lanes; lane < 4; lane++) result[lane] = 0.0;
    return { .kind = VECTOR, .vector = shape, .data.fvec = (VectorFloats)result };
}


//---------------------------------------------------------
fn VmValue? Vm.vector_arithmetic(Vm* self, SourceSpan span, VmOp op, VmValue lhs, VmValue rhs) {
    bool left_vector = lhs.kind == VECTOR;
    bool right_vector = rhs.kind == VECTOR;
    bool both = left_vector && right_vector;
    VmValue vector = left_vector ? lhs : rhs;
    VmValue other = left_vector ? rhs : lhs;
    VectorShape shape = vector.vector;
    if (both ? (!shape.same_dimensions(other.vector) || (op != ADD && op != SUB))
             : (op != MUL || (other.kind != INT && other.kind != FLOAT))) {
        self.diagnostics.error(VM, span, "invalid vector arithmetic operands or shapes.");
        return VM_ERROR~;
    }
    shape.integral = shape.integral && (both ? other.vector.integral : other.kind == INT);
    if (shape.integral) {
        WideVectorInts a = vector_wide_ints(lhs);
        WideVectorInts b = vector_wide_ints(rhs);
        WideVectorInts result = op == ADD ? a + b : op == SUB ? a - b : a * b;
        return self.pack_integer_vector(span, shape, result);
    }
    WideVectorFloats a = vector_wide_floats(lhs);
    WideVectorFloats b = vector_wide_floats(rhs);
    WideVectorFloats result = op == ADD ? a + b : op == SUB ? a - b : a * b;
    return pack_float_vector(shape, result);
}


//---------------------------------------------------------
fn VmValue? Vm.negate_vector(Vm* self, SourceSpan span, VmValue src) {
    if (src.vector.integral) return self.pack_integer_vector(span, src.vector, -vector_wide_ints(src));
    return pack_float_vector(src.vector, -vector_wide_floats(src));
}


//---------------------------------------------------------
fn VmValue? Vm.narrow_vector(Vm* self, SourceSpan span, VectorShape shape, VmValue value) {
    WideVectorFloats lanes = vector_wide_floats(value);
    for (int i = 0; i < shape.lanes; i++) {
        if (lanes[i] >= int::min && lanes[i] <= int::max) continue;
        self.diagnostics.error(VM, span, "float vector component cannot be converted to int.");
        return VM_ERROR~;
    }
    return { .kind = VECTOR, .vector = shape, .data.ivec = (VectorInts)lanes };
}
