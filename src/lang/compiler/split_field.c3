module punk;

fn bool Compiler.is_native_call(Compiler* self, Expression* expr, NativeFnPtr native) {
    if (expr.kind != CALL) return false;
    Symbol* symbol = &self.resolver.table.symbols[expr.call_expr.symbol_id];
    return symbol.kind != FUNCTION && self.image.native_funcs[symbol.func_id].func == native;
}

// A list declared and read once at the end of its own lexical block is
// unobservable. Select the required field without allocating the split list.
fn bool? Compiler.codegen_split_length_block(Compiler* self, StmtBlock* block) {
    if (block.body.len() != 2) return false;
    Statement* declaration = &self.ast.statements[block.body[0]];
    Statement* use = &self.ast.statements[block.body[1]];
    if (declaration.kind != VAR_DECL_GROUP || use.kind != COMPOUND_ASSIGN) return false;
    StmtVarDeclGroup* vars = &declaration.var_decl_group_stmt;
    StmtCompoundAssign* assign = &use.compound_assign_stmt;
    if (vars.reference || vars.symbols.len() != 1 || vars.exprs.len() != 1 || assign.op.kind != PLUS ||
        assign.result_type != self.checker.basic_types.type_int ||
        self.resolver.table.symbols[vars.symbols[0]].type_id != self.image.string_list_type) return false;
    int target_slot = self.plain_int_local(assign.target)!;
    if (target_slot < 0) return false;
    Expression* target = &self.ast.expressions[self.ast.ungroup(assign.target)];
    Expression* split = &self.ast.expressions[self.ast.ungroup(vars.exprs[0])];
    Expression* length = &self.ast.expressions[self.ast.ungroup(assign.source)];
    if (!self.is_native_call(split, &native_str_split) || split.call_expr.args.len() != 2 ||
        !self.is_native_call(length, &native_len) || length.call_expr.args.len() != 1) return false;
    Expression* field = &self.ast.expressions[self.ast.ungroup(length.call_expr.args[0].value)];
    if (field.kind != INDEX) return false;
    Expression* base = &self.ast.expressions[self.ast.ungroup(field.index_expr.base)];
    Expression* key = &self.ast.expressions[self.ast.ungroup(field.index_expr.index)];
    if (base.kind != VAR || base.var_expr.symbol_id != vars.symbols[0] ||
        key.kind != LITERAL || key.literal.kind != INTEGER) return false;
    int? ordinal = key.literal.text.to_int();
    if (catch err = ordinal) return false;
    if (ordinal < 0) return false;
    CallArgument first = split.call_expr.args[0];
    CallArgument second = split.call_expr.args[1];
    ExprId source = first.parameter == 0 ? first.value : second.value;
    ExprId delimiter = first.parameter == 1 ? first.value : second.value;
    Expression* separator = &self.ast.expressions[self.ast.ungroup(delimiter)];
    if (separator.kind != LITERAL || separator.literal.kind != STRING || !separator.literal.text.len ||
        self.ast.expressions[source].type_id != self.checker.basic_types.type_string) return false;
    int source_slot = self.plain_local(source)!;
    if (source_slot < 0) return false;

    int plan = (int)self.image.split_fields.len();
    self.image.split_fields.push({ .length_span = length.span, .separator = separator.literal.text, .index = ordinal });
    int size = self.ir_builder.emit_value(INT, SPLIT_FIELD_LENGTH, field.span, source_slot, plan);
    int sum = self.ir_builder.emit_value(INT, ADD_STORE_LOCAL, assign.op.span, target_slot, size);
    self.store_variable(target.var_expr.id, target.var_expr.symbol_id, sum)!;
    return true;
}
