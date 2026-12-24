module punk;
import std::collections;

// Shape zero is unknown. Positive shape IDs refer to immutable checker facts.
struct ObjectKeyFact {
    bool numeric;
    int number;
    String text;
}

struct ObjectFieldFact {
    ObjectKeyFact key;
    TypeId type_id;
    int shape;
}

struct ObjectShape {
    List{ObjectFieldFact} fields;
    bool complete;
}



//---------------------------------------------------------
fn ExprId? Parser.object_literal(Parser* p) {
    SourceSpan span = p.open_expression_delimiter()!.span;
    List{ObjectField} fields;
    defer (catch err) fields.free();
    while (p.match(EOL)!) {}
    while (!p.check(R_BRACE)) {
        ExprId annotation = p.check_any_basic_type() ? p.parse_type()! : EXPR_INVALID;
        p.consume(DOT, "expected an explicit object field name and initializer.")!;
        Token name = p.consume(IDENTIFIER, "expected a field name after '.'.")!;
        p.consume(EQUAL, "expected '=' before the object field initializer.")!;
        ExprId value = p.expression()!;
        fields.push({ name, annotation, value, TYPE_INVALID });
        while (p.match(EOL)!) {}
        if (!p.match(COMMA)!) break;
        while (p.match(EOL)!) {}
    }
    span.end = p.close_expression_delimiter(R_BRACE, "expected '}' after the object literal.")!.span.end;
    return p.push_expr(OBJECT_LITERAL, span, { .object_expr.fields = fields });
}


//---------------------------------------------------------
fn bool ObjectKeyFact.equals(ObjectKeyFact a, ObjectKeyFact b) {
    return a.numeric == b.numeric && (a.numeric ? a.number == b.number : a.text == b.text);
}


//---------------------------------------------------------
fn int ObjectShape.find(&self, ObjectKeyFact key) {
    foreach (i, field : self.fields) {
        if (ObjectKeyFact.equals(key, field.key)) return (int)i;
    }
    return -1;
}


//---------------------------------------------------------
fn ObjectShape ObjectShape.copy_shape(ObjectShape source) {
    ObjectShape copy = { .complete = source.complete };
    copy.fields.push_all(source.fields.array_view());
    return copy;
}

fn int Checker.save_object_shape(&self, ObjectShape shape) {
    self.object_shapes.push(shape);
    return (int)self.object_shapes.len();
}


//---------------------------------------------------------
fn int Checker.merge_object_shapes(&self, int lhs, int rhs) {
    if (lhs == rhs) return lhs;
    if (!lhs || !rhs) return 0;
    ObjectShape left = self.object_shapes[(sz)lhs - 1];
    ObjectShape right = self.object_shapes[(sz)rhs - 1];
    ObjectShape merged;
    foreach (field : left.fields) {
        int index = right.find(field.key);
        if (index < 0 || field.type_id != right.fields[index].type_id) continue;
        field.shape = self.merge_object_shapes(field.shape, right.fields[index].shape);
        merged.fields.push(field);
    }
    merged.complete = left.complete && right.complete &&
        merged.fields.len() == left.fields.len() && merged.fields.len() == right.fields.len();
    return self.save_object_shape(merged);
}


//---------------------------------------------------------
fn int Symbol.known_object_shape(&self) {
    if ((self.kind == LOCAL_VAR || self.kind == FUNCTION_PARAM) && !self.reference && !self.aliased_shape) {
        return self.object_shape;
    }
    return 0;
}


//---------------------------------------------------------
fn List{int} Checker.snapshot_object_shapes(&self) {
    List{int} snapshot;
    snapshot.init(mem, self.symbols.symbols.len());
    foreach (&symbol : self.symbols.symbols) snapshot.push(symbol.object_shape);
    return snapshot;
}


//---------------------------------------------------------
fn void Checker.restore_object_shapes(&self, List{int}* snapshot) {
    foreach (i, shape : *snapshot) self.symbols.symbols[i].object_shape = shape;
}


//---------------------------------------------------------
fn void Checker.join_object_shapes(&self, List{int}* snapshot) {
    foreach (i, shape : *snapshot) {
        Symbol* symbol = &self.symbols.symbols[i];
        symbol.object_shape = self.merge_object_shapes(shape, symbol.object_shape);
    }
}


//---------------------------------------------------------
fn ObjectKeyFact? Ast.literal_object_key(&self, ExprId id) {
    Expression* expr = &self.expressions[self.ungroup(id)];
    if (expr.kind == UNARY && expr.unary_expr.op.kind == MINUS) {
        if (self.is_int_min_magnitude(expr.unary_expr.rhs)) return { .numeric = true, .number = int::min };
        ObjectKeyFact key = self.literal_object_key(expr.unary_expr.rhs)!;
        if (!key.numeric || key.number == int::min) return SRC_ERROR~;
        key.number = -key.number;
        return key;
    }
    if (expr.kind != LITERAL) return SRC_ERROR~;
    Token token = expr.literal;
    switch (token.kind) {
        case STRING: return { .text = token.text };
        case ENUM: return { .text = token.text[1:token.text.len - 1] };
        case INTEGER: return { .numeric = true, .number = token.text.to_int()! };
        default: return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Checker.check_object_key(&self, ExprId id, TypeId type) {
    TypeKind kind = self.kind_of(type);
    if (kind == INT || kind == STRING || kind == ENUM || kind == VAR) return;
    return self.type_error(self.ast.expression_span(id), "object keys must be int, string, or enum.")~;
}


//---------------------------------------------------------
fn TypeId? Checker.check_object_literal(&self, Expression* expr) {
    ObjectShape shape = { .complete = true };
    defer (catch err) shape.fields.free();
    foreach (&field : expr.object_expr.fields) {
        ObjectKeyFact key = { .text = field.name.text };
        if (shape.find(key) >= 0) {
            return self.type_error(field.name.span, "duplicate object key.")~;
        }
        TypeId expected = field.annotation == EXPR_INVALID ? TYPE_INVALID : self.check_expr(field.annotation)!;
        TypeId actual = self.check_expr(field.value, expected)!;
        if (actual == TYPE_INSPECTION && expected == TYPE_INVALID) {
            return self.type_error(field.name.span, "object members cannot store a type inspection result.")~;
        }
        field.type_id = expected == TYPE_INVALID ? actual : expected;
        self.check_assignment_store(field.value, actual, field.type_id)!;
        int nested = field.type_id == TYPE_OBJ ? self.ast.expression_at(field.value).shape : 0;
        shape.fields.push({ key, field.type_id, nested });
    }
    expr.shape = self.save_object_shape(shape);
    return TYPE_OBJ;
}


//---------------------------------------------------------
fn ObjectFieldFact* Checker.known_field(&self, int shape, ExprId index) {
    if (!shape) return null;
    ObjectKeyFact? key = self.ast.literal_object_key(index);
    if (catch err = key) return null;
    ObjectShape* parent = &self.object_shapes[(sz)shape - 1];
    int field = parent.find(key);
    return field < 0 ? null : &parent.fields[field];
}

fn TypeId? Checker.check_object_index(&self, Expression* expression, TypeId index) {
    ExprIndex expr = expression.index_expr;
    self.check_object_key(expr.index, index)!;
    expression.shape = 0;
    int shape_id = self.ast.expression_at(expr.base).shape;
    ObjectKeyFact? key = self.ast.literal_object_key(expr.index);
    if (catch err = key) return TYPE_VAR;
    if (!shape_id) return TYPE_VAR;
    ObjectShape* shape = &self.object_shapes[(sz)shape_id - 1];
    int field = shape.find(key);
    if (field >= 0) {
        expression.shape = shape.fields[field].shape;
        return shape.fields[field].type_id;
    }
    if (!shape.complete) return TYPE_VAR;
    String suggestion;
    if (!key.numeric) {
        String[] fields = mem::new_array(String, (sz)shape.fields.len());
        defer free(fields.ptr);
        foreach (i, entry : shape.fields) {
            if (!entry.key.numeric) fields[i] = entry.key.text;
        }
        suggestion = closest_identifier(key.text, fields);
    }
    return self.type_error(expression.span, "object key does not exist.", suggestion)~;
}


//---------------------------------------------------------
// Target expressions describe the values seen before the stores. Follow the
// current binding when updating shape facts so earlier stores are preserved.
fn int Checker.current_object_shape(&self, ExprId id) {
    Expression* expr = self.ast.ungrouped_expression(id);
    if (expr.kind == VAR) return self.symbols.symbols[expr.var_expr.symbol_id].object_shape;
    if (expr.kind != INDEX) return 0;

    ExprIndex index = expr.index_expr;
    int parent = self.current_object_shape(index.base);
    ObjectFieldFact* field = self.known_field(parent, index.index);
    return field == null ? 0 : field.shape;
}


//---------------------------------------------------------
fn void Checker.set_object_shape(&self, ExprId id, int shape) {
    Expression* expr = self.ast.ungrouped_expression(id);
    if (expr.kind == VAR) {
        self.symbols.symbols[expr.var_expr.symbol_id].object_shape = shape;
        return;
    }
    if (expr.kind != INDEX) return;
    int parent = self.current_object_shape(expr.index_expr.base);
    if (!parent) return;
    ObjectKeyFact? key = self.ast.literal_object_key(expr.index_expr.index);
    ObjectShape before = self.object_shapes[(sz)parent - 1];
    int index = -1;
    if (try key) {
        index = before.find(key);
        if (index < 0 || before.fields[index].shape == shape) return;
    }
    // Computed replacement preserves membership and declared field types.
    // Only nested shapes may have changed.
    ObjectShape updated = before.copy_shape();
    if (index < 0) {
        foreach (&field : updated.fields) field.shape = 0;
    } else {
        updated.fields[index].shape = shape;
    }
    self.set_object_shape(expr.index_expr.base, self.save_object_shape(updated));
}


//---------------------------------------------------------
fn TypeId? Checker.check_object_method(&self, ExprListMethod* expr, bool value_required) {
    int arity;
    switch (expr.name.text) {
        case "is_empty": arity = 0;
        case "contains": arity = 1;
        case "insert": arity = 2;
        default:
            return self.type_error(expr.name.span, "unknown object method.", self.closest_collection_method(expr.name.text, "obj::", TYPE_OBJ,
                { "contains", "is_empty", "insert" }))~;
    }
    if (!expr.qualified()) self.bind_collection_arguments(expr, true, arity)!;
    if (arity == 0) return TYPE_BOOL;
    ExprId key_expr = expr.operands[0];
    TypeId key_type = self.check_expr(key_expr)!;
    self.check_object_key(key_expr, key_type)!;
    if (arity == 1) return TYPE_BOOL;
    if (value_required) {
        self.diagnostics.report_checker_function_has_no_return_type(expr.name);
        return SRC_ERROR~;
    }
    self.check_writable_target(expr.receiver)!;
    self.check_structural_write(expr.receiver)!;
    TypeId type = self.check_expr(expr.operands[1])!;
    if (type == TYPE_INSPECTION) {
        return self.type_error(expr.name.span, "object members cannot store a type inspection result.")~;
    }
    int old = self.ast.expression_at(expr.receiver).shape;
    ObjectKeyFact? key = self.ast.literal_object_key(key_expr);
    ObjectShape updated;
    if (old) updated = self.object_shapes[(sz)old - 1].copy_shape();
    defer (catch err) updated.fields.free();
    if (try key) {
        if (updated.find(key) >= 0) {
            return self.type_error(self.ast.expression_span(key_expr), "duplicate object key.")~;
        }
        updated.fields.push({ key, type, self.ast.expression_at(expr.operands[1]).shape });
    } else {
        if (!old) return TYPE_INVALID;
        updated.complete = false;
    }
    self.set_object_shape(expr.receiver, self.save_object_shape(updated));
    return TYPE_INVALID;
}


//---------------------------------------------------------
fn void Checker.forget_target_shape(&self, ExprId target) {
    ExprId root = self.ast.index_root(target);
    Expression* expr = self.ast.ungrouped_expression(root);
    if (expr.kind == VAR) self.symbols.symbols[expr.var_expr.symbol_id].object_shape = 0;
}


//---------------------------------------------------------
fn void Checker.forget_loop_writes(&self, StmtId id) {
    Statement* stmt = &self.ast.statements[id];
    switch (stmt.kind) {
        case BLOCK:
            foreach (child : stmt.block_stmt.body) self.forget_loop_writes(child);
        case IF:
            self.forget_loop_writes(stmt.if_stmt.then_branch);
            if (stmt.if_stmt.else_branch != STMT_INVALID) self.forget_loop_writes(stmt.if_stmt.else_branch);
        case WHILE: self.forget_loop_writes(stmt.while_stmt.body);
        case FOR: self.forget_loop_writes(stmt.for_stmt.body);
        case ASSIGN:
            foreach (target : stmt.assign_stmt.targets) self.forget_target_shape(target);
        case EXPRESSION:
            Expression* expr = self.ast.expression_at(stmt.expression);
            if (expr.kind == LIST_METHOD && expr.list_method_expr.name.text == "insert") {
                ExprId receiver = expr.list_method_expr.receiver;
                if (receiver != EXPR_INVALID) self.forget_target_shape(receiver);
            }
        default: break;
    }
}


//---------------------------------------------------------
fn int? Compiler.codegen_object_literal(&self, SourceSpan span, ExprObject literal) {
    IrBuilder* b = &self.ir_builder;
    List{ObjectFieldInitializer} fields;
    defer fields.free();
    fields.init(mem, literal.fields.len());
    foreach (field : literal.fields) {
        fields.push({ .key = field.name.text, .source = self.expr_codegen(field.value)!, .type = field.type_id });
    }
    int start = (int)self.image.object_fields.len();
    self.image.object_fields.push_all(fields.array_view());
    return b.emit_value(OBJ, OBJECT_NEW, span, 0, start, (int)fields.len());
}
