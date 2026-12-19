module punk;

struct VectorShape {
    char lanes;
    bool row;
    bool integral;
}


//---------------------------------------------------------
fn bool VectorShape.same_dimensions(VectorShape self, VectorShape other) =>
    self.lanes == other.lanes && self.row == other.row;


//---------------------------------------------------------
fn VectorShape? Parser.vector_type_shape(Parser* self, Token family) {
    if (family.text != "mat") {
        return { (char)(family.text[family.text.len - 1] - '0'), false, family.text[0] == 'i' };
    }
    self.consume(LESS, "expected '<' after mat.")!;
    Token columns_token = self.consume(INTEGER, "expected a literal column count.")!;
    self.consume(COMMA, "expected ',' between matrix dimensions.")!;
    Token rows_token = self.consume(INTEGER, "expected a literal row count.")!;
    bool integral = false;
    if (self.match(COMMA)!) {
        if (self.match(VAR_INT)!) {
            integral = true;
        } else {
            self.consume(VAR_FLOAT, "expected int or float for the component type.")!;
        }
    }
    self.consume(GREATER, "expected '>' after matrix dimensions.")!;
    int columns = columns_token.text.to_int() ?? 0;
    int rows = rows_token.text.to_int() ?? 0;
    bool row = rows == 1;
    int lanes = row ? columns : rows;
    if ((rows != 1 && columns != 1) || lanes < 2 || lanes > 4) {
        self.diagnostics.error(PARSER, family.span, "expected a row or column vector with two to four components.");
        return SRC_ERROR~;
    }
    return { (char)lanes, row, integral };
}


//---------------------------------------------------------
fn TypeId Checker.vector_type(Checker* self, VectorShape shape) {
    String[3] column = { "vec2", "vec3", "vec4" };
    String[3] int_column = { "ivec2", "ivec3", "ivec4" };
    String[3] row = { "mat<2,1>", "mat<3,1>", "mat<4,1>" };
    String[3] int_row = { "mat<2,1,int>", "mat<3,1,int>", "mat<4,1,int>" };
    String name = shape.row ? (shape.integral ? int_row : row)[shape.lanes - 2]
                            : (shape.integral ? int_column : column)[shape.lanes - 2];
    TypeId element = shape.integral ? self.basic_types.type_int : self.basic_types.type_float;
    return self.table.insert({
        .name = name, .full_name = name, .kind = VECTOR,
        .child_kind = shape.integral ? INT : FLOAT, .child_id = element, .vector = shape,
    });
}


//---------------------------------------------------------
fn TypeId? Checker.check_vector_literal(Checker* self, SourceSpan span, ExprList expr, TypeId type) {
    Type vector = self.table.types[type];
    if (expr.items.len() != vector.vector.lanes) {
        self.diagnostics.error(CHECKER, span, "vector literal component count does not match its type.");
        return SRC_ERROR~;
    }
    foreach (item : expr.items) {
        TypeId actual = self.check_expr(item, vector.child_id)!;
        self.check_assignment_store(item, actual, vector.child_id)!;
    }
    return type;
}


//---------------------------------------------------------
fn int vector_component(char name) {
    switch (name) {
        case 'x': return 0;
        case 'y': return 1;
        case 'z': return 2;
        case 'w': return 3;
        default: return -1;
    }
}


//---------------------------------------------------------
fn bool valid_vector_selector(String mask, int lanes) {
    if (!mask.len || mask.len > 4) return false;
    foreach (name : mask) {
        int index = vector_component(name);
        if (index < 0 || index >= lanes) return false;
    }
    return true;
}


//---------------------------------------------------------
fn TypeId? Checker.check_vector_index(Checker* self, Expression* expression, Type vector, TypeId index) {
    ExprId selector = self.ast.ungroup(expression.data.index_expr.index);
    Expression* key = &self.ast.expressions[selector];
    if (key.kind == LITERAL && key.data.literal_expr.value.kind == STRING) {
        String mask = key.data.literal_expr.value.text;
        if (!valid_vector_selector(mask, vector.vector.lanes)) {
            self.diagnostics.error(CHECKER, key.span, "invalid vector component or swizzle for this shape.");
            return SRC_ERROR~;
        }
        if (mask.len == 1) return vector.child_id;
        vector.vector.lanes = (char)mask.len;
        return self.vector_type(vector.vector);
    }
    if (index == self.basic_types.type_int) return vector.child_id;
    self.diagnostics.error(CHECKER, key.span, "vector index must be an int or a literal component selector.");
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn TypeId? Checker.check_vector_binary(Checker* self, SourceSpan span, TokenKind op, Type lhs, Type rhs) {
    if (lhs.kind == VECTOR && rhs.kind == VECTOR && lhs.vector.same_dimensions(rhs.vector)) {
        if (op == EQUAL_EQUAL || op == BANG_EQUAL) return self.basic_types.type_bool;
        if (op == PLUS || op == MINUS) {
            lhs.vector.integral = lhs.vector.integral && rhs.vector.integral;
            return self.vector_type(lhs.vector);
        }
    } else if (op == STAR) {
        Type vector = lhs.kind == VECTOR ? lhs : rhs;
        Type scalar = lhs.kind == VECTOR ? rhs : lhs;
        if (scalar.kind == INT || scalar.kind == FLOAT) {
            vector.vector.integral = vector.vector.integral && scalar.kind == INT;
            return self.vector_type(vector.vector);
        }
    }
    self.diagnostics.report_checker_binary_has_incompatible_types(span, lhs.full_name, rhs.full_name);
    return SRC_ERROR~;
}
