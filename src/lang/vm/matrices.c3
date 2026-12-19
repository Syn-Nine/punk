module punk;
import std::math;

union MatrixComponent {
    int integer;
    float real;
}

struct VmMatrix {
    MatrixShape shape;
    usz refs;
    MatrixComponent[] cells;
}

struct MatrixCoordinate {
    int column;
    int row;
}


//---------------------------------------------------------
fn void VmMatrix.release(VmMatrix* self) {
    if (--self.refs) return;
    free(self.cells.ptr);
    free(self);
}


//---------------------------------------------------------
fn bool VmValueKind.matrix_like(VmValueKind self) => self == MATRIX || self == VECTOR;


//---------------------------------------------------------
fn MatrixShape VmValue.matrix_shape(VmValue self) {
    switch (self.kind) {
        case MATRIX: return self.data.matrix.shape;
        case VECTOR: return self.vector.matrix_shape();
        default: return {};
    }
}


//---------------------------------------------------------
fn VmValue new_matrix_value(MatrixShape shape) {
    VectorShape vector = shape.vector_shape();
    if (vector.lanes) return { .kind = VECTOR, .vector = vector };
    VmMatrix* matrix = mem::new(VmMatrix);
    *matrix = { .shape = shape, .refs = 1, .cells = mem::new_array(MatrixComponent, (sz)(shape.rows * shape.columns)) };
    return { .kind = MATRIX, .data.matrix = matrix };
}


//---------------------------------------------------------
fn VmValue matrix_component(VmValue value, int offset) {
    if (value.kind == VECTOR) return vector_lane_value(value, offset);
    VmMatrix* matrix = value.data.matrix;
    MatrixComponent cell = matrix.cells[offset];
    if (matrix.shape.integral) return { .kind = INT, .data.ival = cell.integer };
    return { .kind = FLOAT, .data.fval = cell.real };
}


//---------------------------------------------------------
// Receives a component already converted to the destination storage type.
fn void set_matrix_component(VmValue* value, int offset, VmValue cell) {
    if (value.kind == VECTOR) {
        if (value.vector.integral) {
            value.data.ivec[offset] = cell.data.ival;
        } else {
            value.data.fvec[offset] = cell.data.fval;
        }
    } else {
        VmMatrix* matrix = value.data.matrix;
        if (matrix.shape.integral) {
            matrix.cells[offset].integer = cell.data.ival;
        } else {
            matrix.cells[offset].real = cell.data.fval;
        }
    }
}


//---------------------------------------------------------
fn int? Vm.matrix_offset(Vm* vm, SourceSpan span, MatrixShape shape, VmValue key) {
    if (!shape.columns) {
        vm.diagnostics.error(VM, span, "two-coordinate indexing requires a matrix.");
        return VM_ERROR~;
    }
    if (key.kind != MATRIX_CELL) {
        vm.diagnostics.error(VM, span, "matrix indexing requires a column and row.");
        return VM_ERROR~;
    }
    MatrixCoordinate index = key.data.coordinate;
    if (index.column < 0 || index.column >= shape.columns) {
        vm.diagnostics.error(VM, span, "matrix column is out of bounds.");
        return VM_ERROR~;
    }
    if (index.row < 0 || index.row >= shape.rows) {
        vm.diagnostics.error(VM, span, "matrix row is out of bounds.");
        return VM_ERROR~;
    }
    return index.row * shape.columns + index.column;
}


//---------------------------------------------------------
fn VmValue? Vm.matrix_component_for_store(Vm* vm, SourceSpan span, bool integral, VmValue source) {
    if (!integral && source.kind == INT) return { .kind = FLOAT, .data.fval = (float)source.integer() };
    if (source.kind == (integral ? INT : FLOAT)) return vm.narrow_value(span, source);
    vm.diagnostics.error(VM, span, "value is incompatible with the matrix component type.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn void? Vm.write_matrix_component(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    if (path.len != 1 || write.kind != REPLACE) {
        vm.diagnostics.error(VM, span, "only a single matrix component can be written.");
        return VM_ERROR~;
    }
    MatrixShape shape = slot.matrix_shape();
    int offset = vm.matrix_offset(span, shape, path[0])!;
    VmValue cell = vm.matrix_component_for_store(span, shape.integral, write.value)!;
    if (slot.kind == MATRIX && slot.data.matrix.refs > 1) {
        VmValue detached = new_matrix_value(shape);
        detached.revision = slot.revision;
        detached.data.matrix.cells[..] = slot.data.matrix.cells[..];
        slot.replace_value(detached);
    }
    set_matrix_component(slot, offset, cell);
}


//---------------------------------------------------------
fn bool VmMatrix.content_equals(VmMatrix* first, VmMatrix* second) {
    if (!first.shape.same_dimensions(second.shape)) return false;
    VmValue a = { .kind = MATRIX, .data.matrix = first };
    VmValue b = { .kind = MATRIX, .data.matrix = second };
    for (int offset = 0; offset < first.cells.len; offset++) {
        if (!VmValue.content_equals(matrix_component(a, offset), matrix_component(b, offset))) return false;
    }
    return true;
}


//---------------------------------------------------------
fn VmValue? Vm.convert_matrix(Vm* vm, SourceSpan span, VmValue source, VmType target, bool explicit_cast) {
    MatrixShape from = source.matrix_shape();
    MatrixShape to = target.matrix_shape();
    if (!from.columns || (to.columns && (!from.same_dimensions(to) ||
        (to.integral && !from.integral && !explicit_cast)))) {
        vm.diagnostics.error(VM, span, "value is incompatible with the destination type.");
        return VM_ERROR~;
    }
    if (!to.columns || from.integral == to.integral) {
        VmValue retained;
        retained.copy_value(source);
        return retained;
    }

    VmValue result = new_matrix_value(to);
    defer (catch err) result.clear_value();
    for (int i = 0; i < to.columns * to.rows; i++) {
        VmValue cell = matrix_component(source, i);
        if (to.integral) {
            int? integer = checked_float_to_int(cell.data.fval);
            if (catch err = integer) {
                vm.diagnostics.error(VM, span, "float matrix component cannot be converted to int.");
                return VM_ERROR~;
            }
            cell = { .kind = INT, .data.ival = integer };
        } else {
            cell = { .kind = FLOAT, .data.fval = (float)cell.data.ival };
        }
        set_matrix_component(&result, i, cell);
    }
    return result;
}


//---------------------------------------------------------
fn VmValue? Vm.checked_matrix_component(Vm* vm, SourceSpan span, int128 value) {
    if (value < int::min || value > int::max) {
        vm.diagnostics.error(VM, span, "integer matrix component is outside the range of int.");
        return VM_ERROR~;
    }
    return { .kind = INT, .data.ival = (int)value };
}


//---------------------------------------------------------
fn int matrix_integer_at(VmValue* value, int offset) {
    return value.kind == VECTOR ? value.data.ivec[offset] : value.data.matrix.cells[offset].integer;
}


//---------------------------------------------------------
fn double matrix_number_at(VmValue* value, int offset, bool integral) {
    if (integral) return (double)matrix_integer_at(value, offset);
    return value.kind == VECTOR ? value.data.fvec[offset] : value.data.matrix.cells[offset].real;
}


//---------------------------------------------------------
fn VmValue? Vm.matrix_product_cell(Vm* vm, SourceSpan span, VmValue* lhs, VmValue* rhs,
    MatrixShape left, MatrixShape right, int column, int row) {
    int first = row * left.columns;
    if (left.integral && right.integral) {
        int128 sum = 0;
        for (int k = 0; k < left.columns; k++) {
            int a = matrix_integer_at(lhs, first + k);
            int b = matrix_integer_at(rhs, k * right.columns + column);
            sum += (int128)((long)a * b);
        }
        return vm.checked_matrix_component(span, sum);
    }
    // Starting with the first term preserves negative zero when all terms are negative zero.
    double sum = matrix_number_at(lhs, first, left.integral) * matrix_number_at(rhs, column, right.integral);
    double correction = 0.0;
    for (int k = 1; k < left.columns; k++) {
        double a = matrix_number_at(lhs, first + k, left.integral);
        double b = matrix_number_at(rhs, k * right.columns + column, right.integral);
        double term = a * b;
        double next = sum + term;
        correction += math::abs(sum) >= math::abs(term) ? (sum - next) + term : (term - next) + sum;
        sum = next;
    }
    if (correction != 0.0 && !math::is_inf(sum) && !math::is_nan(sum)) sum += correction;
    return { .kind = FLOAT, .data.fval = (float)sum };
}


//---------------------------------------------------------
fn VmValue? Vm.matrix_arithmetic(Vm* vm, SourceSpan span, VmOp op, VmValue lhs, VmValue rhs) {
    MatrixShape left = lhs.matrix_shape();
    MatrixShape right = rhs.matrix_shape();
    bool pair = left.columns && right.columns;
    MatrixShape shape = left.columns ? left : right;
    if (pair && op == MUL) {
        if (left.columns != right.rows) {
            vm.diagnostics.error(VM, span, "matrix multiplication requires left columns to equal right rows.");
            return VM_ERROR~;
        }
        shape = { right.columns, left.rows, left.integral && right.integral };
        if (!shape.valid()) {
            vm.diagnostics.error(VM, span, "matrix result exceeds 65536 cells.");
            return VM_ERROR~;
        }
        VmValue product = new_matrix_value(shape);
        defer (catch err) product.clear_value();
        for (int row = 0; row < shape.rows; row++) {
            for (int column = 0; column < shape.columns; column++) {
                VmValue component = vm.matrix_product_cell(span, &lhs, &rhs, left, right, column, row)!;
                set_matrix_component(&product, row * shape.columns + column, component);
            }
        }
        return product;
    }

    if (pair) {
        if (!left.same_dimensions(right) || (op != ADD && op != SUB)) {
            vm.diagnostics.error(VM, span, "matrix addition and subtraction require matching dimensions.");
            return VM_ERROR~;
        }
        shape.integral = left.integral && right.integral;
    } else {
        VmValue scalar = left.columns ? rhs : lhs;
        if (op != MUL || (scalar.kind != INT && scalar.kind != FLOAT)) {
            vm.diagnostics.error(VM, span, "matrix arithmetic requires compatible matrix or scalar operands.");
            return VM_ERROR~;
        }
        shape.integral &= scalar.kind == INT;
    }

    VmValue result = new_matrix_value(shape);
    defer (catch err) result.clear_value();
    for (int i = 0; i < shape.columns * shape.rows; i++) {
        VmValue a = left.columns ? matrix_component(lhs, i) : lhs;
        VmValue b = right.columns ? matrix_component(rhs, i) : rhs;
        VmValue cell = shape.integral
            ? vm.checked_matrix_component(span, integer_arithmetic(op, a.integer(), b.integer())!)!
            : (VmValue){ .kind = FLOAT, .data.fval = (float)float_arithmetic(op, a.numeric_float(), b.numeric_float())! };
        set_matrix_component(&result, i, cell);
    }
    return result;
}
