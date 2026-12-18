module punk;
import std::collections;


//-----------------------------------------------------------------------------
fn ExprId? Parser.function_type(Parser* p) {
    if (p.check_any_basic_type()) return p.parse_type();
    p.diagnostics.report_parser_consume_error(p.next.span, "expected a type in the function signature.");
    return SRC_ERROR~;
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.function_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    Token name = p.consume(IDENTIFIER, "expected a function name after 'fn'.")!;
    p.consume(L_PAREN, "expected '(' after the function name.")!;

    List{FunctionParameter} params;
    defer (catch err) params.free();
    if (!p.check(R_PAREN)) {
        do {
            ExprId type = p.function_type()!;
            Token param = p.consume(IDENTIFIER, "expected a parameter name after its type.")!;
            params.push({ param, type, SYMBOL_INVALID });
        } while (p.match(COMMA)!);
    }
    p.consume(R_PAREN, "expected ')' after the function parameters.")!;
    ExprId result = p.match(ARROW)! ? p.function_type()! : EXPR_INVALID;
    StmtId body = p.block_stmt()!;
    span.end = p.ast.statements[body].span.end;
    return p.push_stmt({ .kind = FUNCTION, .span = span,
        .data.function_stmt = { name, params, result, body, SYMBOL_INVALID } });
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.return_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    ExprId value = EXPR_INVALID;
    if (!p.at_statement_end()) {
        value = p.expression()!;
        span.end = p.previous.span.end;
    }
    p.consume_eol()!;
    return p.push_stmt({ .kind = RETURN, .span = span, .data.return_expr = value });
}


//-----------------------------------------------------------------------------
fn void? Resolver.declare_function(Resolver* self, StmtFunction* function) {
    Token name = function.name;
    if (self.table.lookup(name.text) != SYMBOL_INVALID) {
        self.diagnostics.error(RESOLVER, name.span, "function name is already declared.");
        return SRC_ERROR~;
    }
    function.symbol = self.table.declare(name.text, FUNCTION, name.span).id;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_function(Resolver* self, StmtId id) {
    StmtFunction* function = &self.ast.statements[id].data.function_stmt;
    self.storage_root = id;
    self.table.init_storage(id);
    self.table.enter_scope();
    defer self.leave_scope(function.name.span);

    foreach (&param : function.params) {
        Token name = param.name;
        StorageId storage = self.table.make_storage(FRAME_SLOT, id);
        SymbolDeclareResult declared = self.table.declare(name.text, FUNCTION_PARAM, name.span, storage);
        if (!declared.success || declared.status == REDECLARED) {
            self.diagnostics.error(RESOLVER, name.span, "parameter name conflicts with an existing declaration.");
            return SRC_ERROR~;
        }
        param.symbol = declared.id;
    }
    return self.resolve_block(&self.ast.statements[function.body].data.block_stmt);
}


//-----------------------------------------------------------------------------
fn void? Checker.check_function_signature(Checker* self, StmtFunction* function) {
    List{TypeId} types;
    defer types.free();
    foreach (param : function.params) {
        TypeId type = self.check_expr(param.type)!;
        Symbol* symbol = self.symbols.get_symbol_by_ref(param.symbol)!!;
        symbol.type_id = type;
        types.push(type);
    }
    TypeId result = function.result == EXPR_INVALID ? TYPE_INVALID : self.check_expr(function.result)!;
    Symbol* symbol = self.symbols.get_symbol_by_ref(function.symbol)!!;
    symbol.sig_id = self.signatures.insert(types.array_view(), result, false);
}


//-----------------------------------------------------------------------------
fn void? Checker.check_return(Checker* self, SourceSpan span, ExprId value) {
    if (self.active_function == STMT_INVALID) {
        self.diagnostics.error(CHECKER, span, "return requires an enclosing function.");
        return SRC_ERROR~;
    }
    StmtFunction* function = &self.ast.statements[self.active_function].data.function_stmt;
    if (function.result == EXPR_INVALID) {
        if (value == EXPR_INVALID) return;
        self.diagnostics.error(CHECKER, span, "a procedure cannot return a value.");
        return SRC_ERROR~;
    }

    TypeId expected = self.ast.expressions[function.result].type_id;
    if (value == EXPR_INVALID) {
        self.diagnostics.error(CHECKER, span, string::format(mem,
            "return requires a value of type %s.", self.table.types[expected].full_name));
        return SRC_ERROR~;
    }
    TypeId actual = self.check_expr(value, expected)!;
    if (!self.can_coerce(actual, expected)) {
        self.diagnostics.error(CHECKER, self.ast.expressions[value].span, string::format(mem,
            "return has type %s but the function requires %s.",
            self.table.types[actual].full_name, self.table.types[expected].full_name));
        return SRC_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Compiler.return_codegen(Compiler* self, SourceSpan span, ExprId value) {
    IrBuilder* builder = &self.ir_builder;
    if (value == EXPR_INVALID) {
        builder.make_ret_void(span);
        return;
    }
    StmtFunction* function = &self.ast.statements[self.active_frame_root].data.function_stmt;
    TypeId expected = self.ast.expressions[function.result].type_id;
    int reg = self.expr_codegen(value)!;
    reg = self.codegen_store_coercion(span, reg, self.ast.expressions[value].type_id, expected)!;
    IrBlock* block = builder.get_bp();
    block.inst.push({ .op = RET, .span = span, .src1 = reg });
    block.term = { .kind = RET_VALUE, .span = span };
}


//-----------------------------------------------------------------------------
fn void? Compiler.function_codegen(Compiler* self, StmtId id) {
    StmtFunction* function = &self.ast.statements[id].data.function_stmt;
    Symbol* symbol = self.resolver.table.get_symbol_by_ref(function.symbol)!!;
    IrBuilder* builder = &self.ir_builder;
    builder.set_function(symbol.func_id);
    builder.reserve_slots(self.resolver.table.storage.alloca_count.get(id)!!);
    int entry = builder.make_basic_block(symbol.func_id);
    builder.set_block(entry);

    self.active_frame_root = id;
    self.stmt_codegen(function.body)!;
    if (builder.get_bp().term.kind == OPEN) {
        SourceSpan span = self.ast.statements[function.body].span;
        span.start = span.end - 1;
        if (function.result != EXPR_INVALID && builder.block_reachable(entry, builder.block_ptr)) {
            TypeId result = self.ast.expressions[function.result].type_id;
            self.diagnostics.error(CHECKER, span, string::format(mem,
                "function `%s` can reach its end without returning %s.",
                function.name.text, self.checker.table.types[result].full_name));
            return SRC_ERROR~;
        }
        builder.make_ret_void(span);
    }
    return builder.verify_func(symbol.func_id);
}


//-----------------------------------------------------------------------------
fn bool IrBuilder.block_reachable(IrBuilder* self, int entry, int target) {
    List{int} pending;
    HashMap{int, bool} visited;
    defer pending.free();
    defer visited.free();
    pending.push(entry);
    while (!pending.is_empty()) {
        int block = pending.pop()!!;
        if (block == target) return true;
        if (visited.has_key(block)) continue;
        visited.set(block, true);
        IrTerm term = self.blocks[block].term;
        if (term.kind == JUMP) pending.push(term.jmp_tgt);
        if (term.kind == BRANCH) {
            IrValue condition = self.get_fp().values[term.condition];
            if (condition.constant) {
                pending.push(condition.data.ival ? term.jmp_tgt : term.false_tgt);
            } else {
                pending.push(term.jmp_tgt);
                pending.push(term.false_tgt);
            }
        }
    }
    return false;
}
