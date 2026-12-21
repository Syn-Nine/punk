module punk;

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
fn void VmMatrix.release(&self) {
    if (--self.refs) return;
    free(self.cells.ptr);
    free(self);
}


//---------------------------------------------------------
fn bool VmValueKind.matrix_like(VmValueKind self) => self == MATRIX || self == VECTOR;


//---------------------------------------------------------
fn MatrixShape VmValue.matrix_shape(VmValue self) {
    switch (self.kind) {
        case MATRIX: return self.matrix.shape;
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
    return { .kind = MATRIX, .matrix = matrix };
}


//---------------------------------------------------------
// Both SIMD lanes and general matrices store their components as one int32
// or float32 per cell. Form a view once before traversing an aggregate.
fn MatrixComponent[] matrix_cells(VmValue* value) @inline {
    if (value.kind == MATRIX) return value.matrix.cells;
    return ((MatrixComponent*)&value.ivec)[:value.vector.lanes];
}

fn VmValue matrix_component(VmValue value, int offset) {
    MatrixComponent cell = matrix_cells(&value)[offset];
    return value.matrix_shape().integral ? int_value(cell.integer) : float_value(cell.real);
}

// Receives a component already converted to the destination storage type.
fn void set_matrix_component(VmValue* value, int offset, VmValue cell) {
    matrix_cells(value)[offset] = cell.kind == INT
        ? (MatrixComponent){ .integer = cell.ival } : (MatrixComponent){ .real = cell.fval };
}


//---------------------------------------------------------
fn int? Vm.matrix_offset(Vm* vm, SourceSpan span, MatrixShape shape, VmValue key) {
    if (!shape.columns) {
        return vm.runtime_error(span, "two-coordinate indexing requires a matrix.")~;
    }
    if (key.kind != MATRIX_CELL) {
        return vm.runtime_error(span, "matrix indexing requires a column and row.")~;
    }
    MatrixCoordinate index = key.coordinate;
    if (index.column < 0 || index.column >= shape.columns) {
        return vm.runtime_error(span, "matrix column is out of bounds.")~;
    }
    if (index.row < 0 || index.row >= shape.rows) {
        return vm.runtime_error(span, "matrix row is out of bounds.")~;
    }
    return index.row * shape.columns + index.column;
}


//---------------------------------------------------------
fn VmValue? Vm.matrix_component_for_store(Vm* vm, SourceSpan span, bool integral, VmValue source) {
    if (!integral && source.kind == INT) return float_value((float)source.integer());
    if (source.kind == (integral ? INT : FLOAT)) return vm.narrow_value(span, source);
    return vm.runtime_error(span, "value is incompatible with the matrix component type.")~;
}


//---------------------------------------------------------
fn void? Vm.write_matrix_component(Vm* vm, SourceSpan span, VmValue* slot, VmValue[] path, StorageWrite write) {
    if (path.len != 1 || write.kind != REPLACE) {
        return vm.runtime_error(span, "only a single matrix component can be written.")~;
    }
    MatrixShape shape = slot.matrix_shape();
    int offset = vm.matrix_offset(span, shape, path[0])!;
    VmValue cell = vm.matrix_component_for_store(span, shape.integral, write.value)!;
    if (slot.kind == MATRIX && slot.matrix.refs > 1) {
        VmValue detached = new_matrix_value(shape);
        detached.revision = slot.revision;
        detached.matrix.cells[..] = slot.matrix.cells[..];
        slot.replace_value(detached);
    }
    set_matrix_component(slot, offset, cell);
}


//---------------------------------------------------------
fn bool VmMatrix.content_equals(VmMatrix* first, VmMatrix* second) {
    if (!first.shape.same_dimensions(second.shape)) return false;
    VmValue a = { .kind = MATRIX, .matrix = first };
    VmValue b = { .kind = MATRIX, .matrix = second };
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
        return vm.runtime_error(span, "value is incompatible with the destination type.")~;
    }
    if (!to.columns || from.integral == to.integral) {
        return source.retained_value();
    }

    VmValue result = new_matrix_value(to);
    defer (catch err) result.clear_value();
    for (int i = 0; i < to.columns * to.rows; i++) {
        VmValue cell = matrix_component(source, i);
        if (to.integral) {
            int? integer = checked_float_to_int(cell.fval);
            if (catch err = integer) {
                return vm.runtime_error(span, "float matrix component cannot be converted to int.")~;
            }
            cell = int_value(integer);
        } else {
            cell = float_value((float)cell.ival);
        }
        set_matrix_component(&result, i, cell);
    }
    return result;
}


//---------------------------------------------------------
fn VmValue? Vm.checked_matrix_component(Vm* vm, SourceSpan span, int128 value) {
    if (value < int::min || value > int::max) {
        return vm.runtime_error(span, "integer matrix component is outside the range of int.")~;
    }
    return int_value((int)value);
}


//---------------------------------------------------------
fn double MatrixComponent.number(MatrixComponent cell, bool integral) @inline {
    return integral ? (double)cell.integer : (double)cell.real;
}

fn VmValue? Vm.matrix_product_cell(Vm* vm, SourceSpan span, MatrixComponent[] lhs, MatrixComponent[] rhs,
    MatrixShape left, MatrixShape right, int column, int row) {
    int first = row * left.columns;
    if (left.integral && right.integral) {
        int128 sum = 0;
        for (int k = 0; k < left.columns; k++) {
            sum += (int128)((long)lhs[first + k].integer * rhs[k * right.columns + column].integer);
        }
        return vm.checked_matrix_component(span, sum);
    }
    // Starting with the first term preserves negative zero when all terms are negative zero.
    CompensatedSum total = { .sum = lhs[first].number(left.integral) * rhs[column].number(right.integral) };
    for (int k = 1; k < left.columns; k++) {
        total.add(lhs[first + k].number(left.integral) * rhs[k * right.columns + column].number(right.integral));
    }
    return float_value((float)total.result());
}

//---------------------------------------------------------
fn VmValue? Vm.matrix_arithmetic(Vm* vm, SourceSpan span, VmOp op, VmValue lhs, VmValue rhs) {
    MatrixShape left = lhs.matrix_shape();
    MatrixShape right = rhs.matrix_shape();
    bool pair = left.columns && right.columns;
    MatrixShape shape = left.columns ? left : right;
    if (pair && op == MUL) {
        if (left.columns != right.rows) {
            return vm.runtime_error(span, "matrix multiplication requires left columns to equal right rows.")~;
        }
        shape = { right.columns, left.rows, left.integral && right.integral };
        if (!shape.valid()) {
            return vm.runtime_error(span, "matrix result exceeds 65536 cells.")~;
        }
        VmValue product = new_matrix_value(shape);
        defer (catch err) product.clear_value();
        MatrixComponent[] a = matrix_cells(&lhs);
        MatrixComponent[] b = matrix_cells(&rhs);
        for (int row = 0; row < shape.rows; row++) {
            for (int column = 0; column < shape.columns; column++) {
                VmValue component = vm.matrix_product_cell(span, a, b, left, right, column, row)!;
                set_matrix_component(&product, row * shape.columns + column, component);
            }
        }
        return product;
    }

    if (pair) {
        if (!left.same_dimensions(right) || (op != ADD && op != SUB)) {
            return vm.runtime_error(span, "matrix addition and subtraction require matching dimensions.")~;
        }
        shape.integral = left.integral && right.integral;
    } else {
        VmValue scalar = left.columns ? rhs : lhs;
        if (op != MUL || (!scalar.kind.scalar_number())) {
            return vm.runtime_error(span, "matrix arithmetic requires compatible matrix or scalar operands.")~;
        }
        shape.integral &= scalar.kind == INT;
    }

    VmValue result = new_matrix_value(shape);
    defer (catch err) result.clear_value();
    for (int i = 0; i < shape.columns * shape.rows; i++) {
        VmValue a = left.columns ? matrix_component(lhs, i) : lhs;
        VmValue b = right.columns ? matrix_component(rhs, i) : rhs;
        // Components are already narrowed. Int32 operands fit into int64
        // intermediates for these three operations.
        VmValue cell = shape.integral
            ? vm.checked_matrix_component(span, narrow_integer_arithmetic(op, a.ival, b.ival))!
            : float_value((float)basic_float_arithmetic(op, a.numeric_float(), b.numeric_float()));
        set_matrix_component(&result, i, cell);
    }
    return result;
}

// Matrix products include vector-by-vector multiplication. Other vector
// arithmetic retains the SIMD shape and follows the vector rules.
fn VmValue? Vm.aggregate_arithmetic(&self, SourceSpan span, VmOp op, VmValue lhs, VmValue rhs) {
    if (lhs.kind == MATRIX || rhs.kind == MATRIX || (op == MUL && lhs.kind == VECTOR && rhs.kind == VECTOR)) {
        return self.matrix_arithmetic(span, op, lhs, rhs);
    }
    return self.vector_arithmetic(span, op, lhs, rhs);
}
