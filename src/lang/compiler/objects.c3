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



//-----------------------------------------------------------------------------
fn ExprId? Parser.object_literal(Parser* p) {
    SourceSpan span = p.advance()!.span;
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
    span.end = p.consume(R_BRACE, "expected '}' after the object literal.")!.span.end;
    return p.push_expr({ .kind = OBJECT_LITERAL, .span = span, .data.object_expr.fields = fields });
}


//-----------------------------------------------------------------------------
fn bool ObjectKeyFact.equals(ObjectKeyFact a, ObjectKeyFact b) {
    return a.numeric == b.numeric && (a.numeric ? a.number == b.number : a.text == b.text);
}


//-----------------------------------------------------------------------------
fn int ObjectShape.find(ObjectShape* self, ObjectKeyFact key) {
    foreach (i, field : self.fields) {
        if (ObjectKeyFact.equals(key, field.key)) return (int)i;
    }
    return -1;
}


//-----------------------------------------------------------------------------
fn int Checker.save_object_shape(Checker* self, ObjectShape shape) {
    self.object_shapes.push(shape);
    return (int)self.object_shapes.len();
}


//-----------------------------------------------------------------------------
fn int Checker.merge_object_shapes(Checker* self, int lhs, int rhs) {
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


//-----------------------------------------------------------------------------
fn List{int} Checker.snapshot_object_shapes(Checker* self) {
    List{int} snapshot;
    foreach (symbol : self.symbols.symbols) snapshot.push(symbol.object_shape);
    return snapshot;
}


//-----------------------------------------------------------------------------
fn void Checker.restore_object_shapes(Checker* self, List{int}* snapshot) {
    foreach (i, shape : *snapshot) self.symbols.symbols[i].object_shape = shape;
}


//-----------------------------------------------------------------------------
fn void Checker.join_object_shapes(Checker* self, List{int}* snapshot) {
    foreach (i, shape : *snapshot) {
        Symbol* symbol = &self.symbols.symbols[i];
        symbol.object_shape = self.merge_object_shapes(shape, symbol.object_shape);
    }
}


//-----------------------------------------------------------------------------
fn ObjectKeyFact? Ast.literal_object_key(Ast* self, ExprId id) {
    Expression* expr = &self.expressions[self.ungroup(id)];
    if (expr.kind == UNARY && expr.data.unary_expr.op.kind == MINUS) {
        if (self.is_int_min_magnitude(expr.data.unary_expr.rhs)) return { .numeric = true, .number = int::min };
        ObjectKeyFact key = self.literal_object_key(expr.data.unary_expr.rhs)!;
        if (!key.numeric || key.number == int::min) return SRC_ERROR~;
        key.number = -key.number;
        return key;
    }
    if (expr.kind != LITERAL) return SRC_ERROR~;
    Token token = expr.data.literal_expr.value;
    switch (token.kind) {
        case STRING: return { .text = token.text };
        case ENUM: return { .text = token.text[1:token.text.len - 1] };
        case INTEGER: return { .numeric = true, .number = token.text.to_int()! };
        default: return SRC_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Checker.check_object_key(Checker* self, ExprId id, TypeId type) {
    TypeKind kind = self.table.types[type].kind;
    if (kind == INT || kind == STRING || kind == ENUM || kind == VAR) return;
    self.diagnostics.error(CHECKER, self.ast.expressions[id].span, "object keys must be int, string, or enum.");
    return SRC_ERROR~;
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_object_literal(Checker* self, Expression* expr) {
    ObjectShape shape = { .complete = true };
    defer (catch err) shape.fields.free();
    foreach (&field : expr.data.object_expr.fields) {
        ObjectKeyFact key = { .text = field.name.text };
        if (shape.find(key) >= 0) {
            self.diagnostics.error(CHECKER, field.name.span, "duplicate object key.");
            return SRC_ERROR~;
        }
        TypeId expected = field.annotation == EXPR_INVALID ? TYPE_INVALID : self.check_expr(field.annotation)!;
        TypeId actual = self.check_expr(field.value, expected)!;
        if (actual == self.basic_types.type_inspection && expected == TYPE_INVALID) {
            self.diagnostics.error(CHECKER, field.name.span, "object members cannot store a type inspection result.");
            return SRC_ERROR~;
        }
        field.type_id = expected == TYPE_INVALID ? actual : expected;
        self.check_assignment_store(field.value, actual, field.type_id)!;
        int nested = field.type_id == self.basic_types.type_obj ? self.ast.expressions[field.value].shape : 0;
        shape.fields.push({ key, field.type_id, nested });
    }
    expr.shape = self.save_object_shape(shape);
    return self.basic_types.type_obj;
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_object_index(Checker* self, Expression* expression, TypeId index) {
    ExprIndex expr = expression.data.index_expr;
    self.check_object_key(expr.index, index)!;
    expression.shape = 0;
    int shape_id = self.ast.expressions[expr.base].shape;
    ObjectKeyFact? key = self.ast.literal_object_key(expr.index);
    if (catch err = key) return self.basic_types.type_var;
    if (!shape_id) return self.basic_types.type_var;
    ObjectShape* shape = &self.object_shapes[(sz)shape_id - 1];
    int field = shape.find(key);
    if (field >= 0) {
        expression.shape = shape.fields[field].shape;
        return shape.fields[field].type_id;
    }
    if (!shape.complete) return self.basic_types.type_var;
    self.diagnostics.error(CHECKER, expression.span, "object key does not exist.");
    return SRC_ERROR~;
}


//-----------------------------------------------------------------------------
// Target expressions describe the values seen before the stores. Follow the
// current binding when updating shape facts so earlier stores are preserved.
fn int Checker.current_object_shape(Checker* self, ExprId id) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(id)];
    if (expr.kind == VAR) return self.symbols.symbols[expr.data.var_expr.symbol_id].object_shape;
    if (expr.kind != INDEX) return 0;

    ExprIndex index = expr.data.index_expr;
    int parent = self.current_object_shape(index.base);
    if (!parent) return 0;
    ObjectKeyFact? key = self.ast.literal_object_key(index.index);
    if (catch err = key) return 0;
    ObjectShape* shape = &self.object_shapes[(sz)parent - 1];
    int field = shape.find(key);
    return field < 0 ? 0 : shape.fields[field].shape;
}


//-----------------------------------------------------------------------------
fn void Checker.set_object_shape(Checker* self, ExprId id, int shape) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(id)];
    if (expr.kind == VAR) {
        self.symbols.symbols[expr.data.var_expr.symbol_id].object_shape = shape;
        return;
    }
    if (expr.kind != INDEX) return;
    int parent = self.current_object_shape(expr.data.index_expr.base);
    if (!parent) return;
    ObjectKeyFact? key = self.ast.literal_object_key(expr.data.index_expr.index);
    ObjectShape before = self.object_shapes[(sz)parent - 1];
    if (catch err = key) {
        // Computed replacement preserves membership and declared field types.
        // Only nested shapes may have changed.
        ObjectShape updated = { .complete = before.complete };
        foreach (field : before.fields) {
            field.shape = 0;
            updated.fields.push(field);
        }
        self.set_object_shape(expr.data.index_expr.base, self.save_object_shape(updated));
        return;
    }
    int index = before.find(key);
    if (index < 0 || before.fields[index].shape == shape) return;
    ObjectShape updated = { .complete = before.complete };
    foreach (i, field : before.fields) {
        if (i == index) field.shape = shape;
        updated.fields.push(field);
    }
    self.set_object_shape(expr.data.index_expr.base, self.save_object_shape(updated));
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_object_method(Checker* self, ExprListMethod expr, bool value_required) {
    int arity;
    switch (expr.name.text) {
        case "is_empty": arity = 0;
        case "contains": arity = 1;
        case "insert": arity = 2;
        default:
            self.diagnostics.error(CHECKER, expr.name.span, "unknown object method.");
            return SRC_ERROR~;
    }
    if (expr.args.len() != arity) {
        self.diagnostics.report_checker_parameter_count_mismatch(expr.name.span, expr.name);
        return SRC_ERROR~;
    }
    if (arity == 0) return self.basic_types.type_bool;
    ExprId key_expr = expr.args[0];
    TypeId key_type = self.check_expr(key_expr)!;
    self.check_object_key(key_expr, key_type)!;
    if (arity == 1) return self.basic_types.type_bool;
    if (value_required) {
        self.diagnostics.report_checker_function_has_no_return_type(expr.name);
        return SRC_ERROR~;
    }
    self.check_writable_target(expr.receiver)!;
    self.check_structural_write(expr.receiver)!;
    TypeId type = self.check_expr(expr.args[1])!;
    if (type == self.basic_types.type_inspection) {
        self.diagnostics.error(CHECKER, expr.name.span, "object members cannot store a type inspection result.");
        return SRC_ERROR~;
    }
    int old = self.ast.expressions[expr.receiver].shape;
    ObjectKeyFact? key = self.ast.literal_object_key(key_expr);
    if (catch err = key) {
        if (old) {
            ObjectShape prior = self.object_shapes[(sz)old - 1];
            ObjectShape partial;
            foreach (field : prior.fields) partial.fields.push(field);
            self.set_object_shape(expr.receiver, self.save_object_shape(partial));
        }
        return TYPE_INVALID;
    }
    ObjectShape updated;
    if (old) {
        ObjectShape before = self.object_shapes[(sz)old - 1];
        if (before.find(key) >= 0) {
            self.diagnostics.error(CHECKER, self.ast.expressions[key_expr].span, "duplicate object key.");
            return SRC_ERROR~;
        }
        updated.complete = before.complete;
        foreach (field : before.fields) updated.fields.push(field);
    }
    updated.fields.push({ key, type, self.ast.expressions[expr.args[1]].shape });
    self.set_object_shape(expr.receiver, self.save_object_shape(updated));
    return TYPE_INVALID;
}


//-----------------------------------------------------------------------------
fn void Checker.forget_target_shape(Checker* self, ExprId target) {
    ExprId root = self.ast.index_root(target);
    Expression* expr = &self.ast.expressions[self.ast.ungroup(root)];
    if (expr.kind == VAR) self.symbols.symbols[expr.data.var_expr.symbol_id].object_shape = 0;
}


//-----------------------------------------------------------------------------
fn void Checker.forget_loop_writes(Checker* self, StmtId id) {
    Statement* stmt = &self.ast.statements[id];
    switch (stmt.kind) {
        case BLOCK:
            foreach (child : stmt.data.block_stmt.body) self.forget_loop_writes(child);
        case IF:
            self.forget_loop_writes(stmt.data.if_stmt.then_branch);
            if (stmt.data.if_stmt.else_branch != STMT_INVALID) self.forget_loop_writes(stmt.data.if_stmt.else_branch);
        case WHILE: self.forget_loop_writes(stmt.data.while_stmt.body);
        case FOR: self.forget_loop_writes(stmt.data.for_stmt.body);
        case ASSIGN:
            foreach (target : stmt.data.assign_stmt.targets) self.forget_target_shape(target);
        case EXPRESSION:
            Expression* expr = &self.ast.expressions[stmt.data.expr_stmt.expr];
            if (expr.kind == LIST_METHOD && expr.data.list_method_expr.name.text == "insert") {
                self.forget_target_shape(expr.data.list_method_expr.receiver);
            }
        default: break;
    }
}


//-----------------------------------------------------------------------------
fn int? Compiler.codegen_object_literal(Compiler* self, SourceSpan span, ExprObject literal) {
    IrBuilder* b = &self.ir_builder;
    List{int} operands;
    defer operands.free();
    foreach (field : literal.fields) {
        operands.push(b.make_static_string(field.name.span, field.name.text));
        operands.push(self.expr_codegen(field.value)!);
        operands.push(b.make_int(field.name.span, field.type_id));
    }
    return b.emit_value(OBJ, { .op = OBJECT_NEW, .span = span,
        .src2 = b.pack_operands(operands.array_view()), .src3 = (int)operands.len() });
}


//-----------------------------------------------------------------------------
fn void? Compiler.codegen_object_insert(Compiler* self, SourceSpan span, ExprListMethod expr) {
    List{int} path;
    defer path.free();
    self.codegen_index_path(expr.receiver, &path, false)!;
    int key = self.expr_codegen(expr.args[0])!;
    int value = self.expr_codegen(expr.args[1])!;
    ExprVar root = self.ast.expressions[self.ast.index_root(expr.receiver)].data.var_expr;
    self.check_for_write(span, root.symbol_id, path.array_view(), true);
    path.push(key);
    path.push(self.ir_builder.make_int(span, self.ast.expressions[expr.args[1]].type_id));
    int start = self.ir_builder.pack_operands(path.array_view());
    return self.emit_path_write(OBJECT_INSERT, span, expr.receiver, {
        .source = value, .path_start = start, .path_count = (int)path.len(),
    });
}
