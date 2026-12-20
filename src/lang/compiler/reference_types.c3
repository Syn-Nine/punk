module punk;
import std::collections;


//---------------------------------------------------------
fn void? Checker.check_reference(Checker* self, ExprId marker, TypeId expected) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(marker)];
    if (expr.kind != UNARY || expr.unary_expr.op.kind != AMPERSAND) {
        self.diagnostics.error(CHECKER, expr.span, "an explicit reference initializer or argument is required.");
        return SRC_ERROR~;
    }

    ExprId target = expr.unary_expr.rhs;
    Expression* base = &self.ast.expressions[self.ast.index_root(target)];
    if (base.kind != VAR) {
        self.diagnostics.error(CHECKER, expr.span, "reference target must be writable storage.");
        return SRC_ERROR~;
    }
    TypeId actual = self.check_writable_target(target)!;
    Expression* place = &self.ast.expressions[self.ast.ungroup(target)];
    bool dynamic_member = false;
    if (place.kind == INDEX) {
        TypeId owner = self.ast.expressions[place.index_expr.base].type_id;
        TypeKind kind = self.table.types[owner].kind;
        if (kind == STRING) {
            self.diagnostics.error(CHECKER, place.span, "a string character cannot be referenced.");
            return SRC_ERROR~;
        }
        dynamic_member = actual == self.basic_types.type_var && (kind == OBJ || kind == VAR || kind == MATRIX);
        int shape = self.ast.expressions[place.index_expr.base].shape;
        if (dynamic_member && shape) {
            ObjectKeyFact? key = self.ast.literal_object_key(place.index_expr.index);
            if (try key) dynamic_member = self.object_shapes[(sz)shape - 1].find(key) < 0;
        }
    }
    bool compatible = expected == self.basic_types.type_list_input ?
        self.can_coerce(actual, expected) : actual == expected;
    if (!compatible && !dynamic_member) {
        self.diagnostics.error(CHECKER, place.span, "reference target must have exactly the declared value type.");
        return SRC_ERROR~;
    }
    if (self.reachable && !self.inspecting_type &&
        (expected == self.basic_types.type_obj || expected == self.basic_types.type_var)) {
        // Any object reachable through this root can acquire a different shape
        // through the alias. Ordinary value copies retain their own facts.
        self.symbols.symbols[base.var_expr.symbol_id].aliased_shape = true;
    }
}


//---------------------------------------------------------
fn int? Compiler.codegen_reference(Compiler* self, ExprId target, SourceSpan span, TypeId type) {
    ExprId root_id = self.ast.index_root(target);
    ExprVar root = self.ast.expressions[root_id].var_expr;
    StorageLocation loc = self.variable_storage(root.id, root.symbol_id)!;
    int address = loc.kind == GLOBAL_SLOT ? ~loc.slot : loc.slot;
    if (self.ast.ungroup(target) != root_id && self.resolver.table.symbols[root.symbol_id].reference) {
        // Validate the base alias before index expressions can have effects.
        // MAKE_REFERENCE checks it again after those expressions finish.
        address = self.codegen_reference(root_id, span, TYPE_INVALID)!;
    }
    List{int} path;
    defer path.free();
    self.codegen_index_path(target, &path, false)!;
    IrBuilder* builder = &self.ir_builder;
    if (path.len() <= 1) {
        int index = path.len() ? path[0] : -1;
        return builder.emit_value(REFERENCE, MAKE_REFERENCE_SHORT, span, address, index, type);
    }
    path.push(builder.make_int(span, type));
    return builder.emit_value(REFERENCE, MAKE_REFERENCE, span,
        address, builder.pack_operands(path.array_view()), (int)path.len());
}

fn bool? Compiler.emit_list_reference_binding(Compiler* self, StmtVarDeclGroup stmt) {
    Expression* marker = &self.ast.expressions[self.ast.ungroup(stmt.exprs[0])];
    Expression* target = &self.ast.expressions[self.ast.ungroup(marker.unary_expr.rhs)];
    if (target.kind != INDEX) return false;
    Expression* root = &self.ast.expressions[self.ast.ungroup(target.index_expr.base)];
    if (self.checker.table.types[root.type_id].kind != LIST) return false;
    int base = self.plain_local(target.index_expr.base)!;
    StorageLocation destination = self.variable_storage(stmt.ids[0], stmt.symbols[0])!;
    int index = self.plain_int_local(target.index_expr.index)!;
    if (base < 0 || destination.kind == GLOBAL_SLOT || index < 0) return false;
    self.ir_builder.get_bp().inst.push({
        .op = BIND_LOCAL_LIST_REFERENCE, .span = marker.span, .dst = destination.slot,
        .src1 = base, .src2 = index, .src3 = self.resolver.table.symbols[stmt.symbols[0]].type_id,
    });
    return true;
}
