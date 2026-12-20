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
fn TypeId Checker.vector_type(&self, VectorShape shape) {
    String[3] column = { "vec2", "vec3", "vec4" };
    String[3] int_column = { "ivec2", "ivec3", "ivec4" };
    String[3] row = { "mat<2,1>", "mat<3,1>", "mat<4,1>" };
    String[3] int_row = { "mat<2,1,int>", "mat<3,1,int>", "mat<4,1,int>" };
    String name = shape.row ? (shape.integral ? int_row : row)[shape.lanes - 2]
                            : (shape.integral ? int_column : column)[shape.lanes - 2];
    TypeId element = shape.integral ? TYPE_INT : TYPE_FLOAT;
    return self.table.insert({
        .name = name, .full_name = name, .kind = VECTOR,
        .child_kind = shape.integral ? INT : FLOAT, .child_id = element, .vector = shape,
    });
}


//---------------------------------------------------------
fn TypeId? Checker.check_vector_literal(&self, SourceSpan span, ExprList expr, TypeId type) {
    Type vector = self.table.types[type];
    if (expr.items.len() != vector.vector.lanes) {
        return self.type_error(span, "vector literal component count does not match its type.")~;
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
fn TypeId? Checker.check_vector_index(&self, Expression* expression, Type vector, TypeId index) {
    ExprId selector = self.ast.ungroup(expression.index_expr.index);
    Expression* key = self.ast.expression_at(selector);
    if (key.kind == LITERAL && key.literal.kind == STRING) {
        String mask = key.literal.text;
        if (!valid_vector_selector(mask, vector.vector.lanes)) {
            return self.type_error(key.span, "invalid vector component or swizzle for this shape.")~;
        }
        if (mask.len == 1) return vector.child_id;
        vector.vector.lanes = (char)mask.len;
        return self.vector_type(vector.vector);
    }
    if (index == TYPE_INT) return vector.child_id;
    return self.type_error(key.span, "vector index must be an int or a literal component selector.")~;
}


//---------------------------------------------------------
fn TypeId? Checker.check_vector_binary(&self, SourceSpan span, TokenKind op, Type lhs, Type rhs) {
    if (lhs.kind == VECTOR && rhs.kind == VECTOR && lhs.vector.same_dimensions(rhs.vector)) {
        if (op == EQUAL_EQUAL || op == BANG_EQUAL) return TYPE_BOOL;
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
