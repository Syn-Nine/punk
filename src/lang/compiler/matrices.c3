module punk;

const int MAX_MATRIX_CELLS = 65536;

struct MatrixShape {
    int columns;
    int rows;
    bool integral;
}


//---------------------------------------------------------
fn bool MatrixShape.valid(MatrixShape self) {
    return self.columns > 0 && self.rows > 0 && (long)self.columns * self.rows <= MAX_MATRIX_CELLS;
}


//---------------------------------------------------------
fn bool MatrixShape.same_dimensions(MatrixShape self, MatrixShape other) {
    return self.columns == other.columns && self.rows == other.rows;
}


//---------------------------------------------------------
fn MatrixShape VectorShape.matrix_shape(VectorShape self) {
    return { self.row ? self.lanes : 1, self.row ? 1 : self.lanes, self.integral };
}


//---------------------------------------------------------
fn VectorShape MatrixShape.vector_shape(MatrixShape self) {
    bool row = self.rows == 1;
    int lanes = row ? self.columns : self.rows;
    if ((row || self.columns == 1) && lanes >= 2 && lanes <= 4) return { (char)lanes, row, self.integral };
    return {};
}


//---------------------------------------------------------
fn bool TypeKind.matrix_like(TypeKind self) => self == MATRIX || self == VECTOR;


//---------------------------------------------------------
fn MatrixShape Type.matrix_shape(Type self) {
    return self.kind == VECTOR ? self.vector.matrix_shape() : self.matrix;
}


//---------------------------------------------------------
fn MatrixShape VmType.matrix_shape(VmType self) {
    return self.kind == VECTOR ? self.vector.matrix_shape() : self.matrix;
}


//---------------------------------------------------------
fn MatrixShape? Parser.matrix_type_shape(Parser* self, Token family) {
    if (family.text != "mat") {
        return { 1, family.text[family.text.len - 1] - '0', family.text[0] == 'i' };
    }
    if (!self.match(LESS)!) return {};
    Token columns = self.consume(INTEGER, "expected a literal column count.")!;
    self.consume(COMMA, "expected ',' between matrix dimensions.")!;
    Token rows = self.consume(INTEGER, "expected a literal row count.")!;
    bool integral = false;
    if (self.match(COMMA)!) {
        integral = self.match(VAR_INT)!;
        if (!integral) self.consume(VAR_FLOAT, "expected int or float for the component type.")!;
    }
    self.consume(GREATER, "expected '>' after matrix dimensions.")!;
    MatrixShape shape = { columns.text.to_int() ?? 0, rows.text.to_int() ?? 0, integral };
    if (!shape.valid()) {
        self.diagnostics.error(PARSER, family.span, "matrix dimensions must be positive and contain at most 65536 cells.");
        return SRC_ERROR~;
    }
    return shape;
}


//---------------------------------------------------------
fn TypeId Checker.matrix_type(Checker* self, MatrixShape shape) {
    if (!shape.columns) return self.basic_types.type_matrix;
    VectorShape vector = shape.vector_shape();
    if (vector.lanes) return self.vector_type(vector);

    String suffix = shape.integral ? ",int" : "";
    String label = string::tformat("mat<%d,%d%s>", shape.columns, shape.rows, suffix);
    TypeId? existing = self.table.full_name_to_id.get(label);
    if (try existing) return existing;
    String name = string::format(mem, "mat<%d,%d%s>", shape.columns, shape.rows, suffix);
    self.table.owned_type_names.push(name);
    return self.table.insert({
        .kind = MATRIX, .name = name, .full_name = name, .matrix = shape,
        .child_id = shape.integral ? self.basic_types.type_int : self.basic_types.type_float,
        .child_kind = shape.integral ? INT : FLOAT,
    });
}


//---------------------------------------------------------
fn bool matrix_can_convert(Type source, Type target, bool explicit_cast = false) {
    if (!source.kind.matrix_like() || !target.kind.matrix_like()) return false;
    MatrixShape a = source.matrix_shape();
    MatrixShape b = target.matrix_shape();
    if (!a.columns || !b.columns) return true;
    return a.same_dimensions(b) && (explicit_cast || a.integral || !b.integral);
}


//---------------------------------------------------------
fn TypeId? Checker.check_matrix_literal(Checker* self, SourceSpan span, ExprList expr, TypeId type) {
    Type matrix = self.table.types[type];
    if (!matrix.matrix.columns) {
        self.diagnostics.error(CHECKER, span, "a matrix literal requires a fixed matrix type.");
        return SRC_ERROR~;
    }
    if (expr.items.len() != (sz)(matrix.matrix.columns * matrix.matrix.rows)) {
        self.diagnostics.error(CHECKER, span, "matrix literal component count does not match its type.");
        return SRC_ERROR~;
    }
    foreach (item : expr.items) {
        TypeId actual = self.check_expr(item, matrix.child_id)!;
        self.check_assignment_store(item, actual, matrix.child_id)!;
    }
    return type;
}


//---------------------------------------------------------
fn void? Checker.check_coordinate(Checker* self, ExprCoordinate coord) {
    foreach (axis : (ExprId[2]){coord.column, coord.row}) {
        TypeId type = self.check_expr(axis)!;
        if (type != self.basic_types.type_int && type != self.basic_types.type_var) {
            self.diagnostics.error(CHECKER, self.ast.expressions[axis].span, "matrix coordinates must have type int.");
            return SRC_ERROR~;
        }
    }
}


//---------------------------------------------------------
fn TypeId? Checker.check_matrix_binary(Checker* self, SourceSpan span, TokenKind op, Type lhs, Type rhs) {
    MatrixShape left = lhs.matrix_shape();
    MatrixShape right = rhs.matrix_shape();
    if (lhs.kind.matrix_like() && rhs.kind.matrix_like()) {
        if (!left.columns || !right.columns) {
            if (op == EQUAL_EQUAL || op == BANG_EQUAL) return self.basic_types.type_bool;
            if (op == STAR || op == PLUS || op == MINUS) return self.basic_types.type_matrix;
        } else if (op == STAR) {
            if (left.columns != right.rows) {
                self.diagnostics.error(CHECKER, span, "matrix multiplication requires left columns to equal right rows.");
                return SRC_ERROR~;
            }
            MatrixShape shape = { right.columns, left.rows, left.integral && right.integral };
            if (!shape.valid()) {
                self.diagnostics.error(CHECKER, span, "matrix result exceeds 65536 cells.");
                return SRC_ERROR~;
            }
            return self.matrix_type(shape);
        } else if (left.same_dimensions(right)) {
            if (op == EQUAL_EQUAL || op == BANG_EQUAL) return self.basic_types.type_bool;
            if (op == PLUS || op == MINUS) {
                left.integral &= right.integral;
                return self.matrix_type(left);
            }
        }
    } else if (op == STAR) {
        Type scalar = lhs.kind.matrix_like() ? rhs : lhs;
        MatrixShape shape = lhs.kind.matrix_like() ? left : right;
        if (scalar.kind == INT || scalar.kind == FLOAT) {
            shape.integral &= scalar.kind == INT;
            return self.matrix_type(shape);
        }
    }
    self.diagnostics.report_checker_binary_has_incompatible_types(span, lhs.full_name, rhs.full_name);
    return SRC_ERROR~;
}
