module punk;
import std::collections;


//---------------------------------------------------------
fn ExprId? Parser.function_type(Parser* p) {
    if (p.check_any_basic_type()) return p.parse_type();
    p.diagnostics.report_parser_consume_error(p.next.span, "expected a type in the function signature.");
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn StmtId? Parser.function_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    Token name = p.consume(IDENTIFIER, "expected a function name after 'fn'.")!;
    p.consume(L_PAREN, "expected '(' after the function name.")!;

    List{FunctionParameter} params;
    defer (catch err) params.free();
    if (!p.check(R_PAREN)) {
        do {
            ExprId type = p.function_type()!;
            bool reference = p.match(AMPERSAND)!;
            Token param = p.consume(IDENTIFIER, "expected a parameter name after its type.")!;
            ExprId default_value = p.match(EQUAL)! ? p.expression()! : EXPR_INVALID;
            if (reference && default_value != EXPR_INVALID) {
                p.diagnostics.error(PARSER, param.span, "a reference parameter cannot have a default.");
                return SRC_ERROR~;
            }
            params.push({ .reference = reference, .name = param, .type = type,
                .default_value = default_value, .symbol = SYMBOL_INVALID });
        } while (p.match(COMMA)!);
    }
    p.consume(R_PAREN, "expected ')' after the function parameters.")!;
    ExprId result = p.match(ARROW)! ? p.function_type()! : EXPR_INVALID;
    if (p.check(AMPERSAND)) {
        p.diagnostics.error(PARSER, p.next.span, "a function cannot return a reference.");
        return SRC_ERROR~;
    }
    StmtId body = p.block_stmt()!;
    span.end = p.ast.statements[body].span.end;
    return p.push_stmt({ .kind = FUNCTION, .span = span,
        .function_stmt = {
        .name = name,
        .params = params,
        .result = result,
        .body = body,
        .symbol = SYMBOL_INVALID
    }
    });
}


//---------------------------------------------------------
fn StmtId? Parser.return_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    ExprId value = EXPR_INVALID;
    if (!p.at_statement_end()) {
        value = p.expression()!;
        span.end = p.previous.span.end;
    }
    p.consume_eol()!;
    return p.push_stmt({ .kind = RETURN, .span = span, .return_expr = value });
}


//---------------------------------------------------------
fn void? Resolver.declare_function(Resolver* self, StmtId id, StmtFunction* function) {
    Token name = function.name;
    if (self.table.lookup(name.text) != SYMBOL_INVALID) {
        self.diagnostics.error(RESOLVER, name.span, "function name is already declared.");
        return SRC_ERROR~;
    }
    function.symbol = self.table.declare(name.text, FUNCTION, name.span).id;
    self.table.symbols[function.symbol].location.function_stmt = id;
}


//---------------------------------------------------------
fn void? Resolver.resolve_function(Resolver* self, StmtId id) {
    StmtFunction* function = &self.ast.statements[id].function_stmt;
    self.storage_root = id;
    self.table.init_storage(id);
    self.table.enter_scope();
    defer self.leave_scope(function.name.span);

    foreach (&param : function.params) {
        if (param.default_value != EXPR_INVALID) self.resolve_expr(param.default_value)!;
        Token name = param.name;
        StorageId storage = self.table.make_storage(FRAME_SLOT, id);
        SymbolDeclareResult declared = self.table.declare(name.text, FUNCTION_PARAM, name.span, storage);
        if (!declared.success || declared.status == REDECLARED) {
            self.diagnostics.error(RESOLVER, name.span, "parameter name conflicts with an existing declaration.");
            return SRC_ERROR~;
        }
        param.symbol = declared.id;
        self.table.symbols[declared.id].reference = param.reference;
    }
    return self.resolve_block(&self.ast.statements[function.body].block_stmt);
}


//---------------------------------------------------------
fn void? Checker.check_function_signature(Checker* self, StmtFunction* function) {
    List{CallParameter} params;
    defer params.free();
    foreach (param : function.params) {
        TypeId type = self.check_expr(param.type)!;
        Symbol* symbol = self.symbols.get_symbol_by_ref(param.symbol)!!;
        symbol.type_id = type;
        params.push({ .type = type, .name = param.name.text,
            .optional = param.default_value != EXPR_INVALID, .reference = param.reference });
    }
    TypeId result = function.result == EXPR_INVALID ? TYPE_INVALID : self.check_expr(function.result)!;
    Symbol* symbol = self.symbols.get_symbol_by_ref(function.symbol)!!;
    symbol.sig_id = self.signatures.insert(params.array_view(), result, false, binds_arguments: true);
}


//---------------------------------------------------------
fn void? Checker.bind_arguments(Checker* self, SourceSpan span, Token callee,
    CallParameter[] params, CallArgument[] args) {
    int positional = 0;
    while (positional < args.len && !args[positional].name.text.len) {
        args[positional].parameter = positional;
        positional++;
    }
    if (positional > params.len) {
        self.diagnostics.report_checker_parameter_count_mismatch(span, callee);
        return SRC_ERROR~;
    }

    List{bool} named;
    defer named.free();
    if (positional < args.len) {
        foreach (param : params) named.push(false);
        foreach (&arg : args[positional..]) {
            if (!arg.name.text.len) {
                self.diagnostics.error(CHECKER, self.ast.expressions[arg.value].span,
                    "positional arguments must precede named arguments.");
                return SRC_ERROR~;
            }
            int index = -1;
            foreach (i, param : params) {
                if (param.name == arg.name.text) {
                    index = (int)i;
                    break;
                }
            }
            if (index < 0) {
                self.diagnostics.error(CHECKER, arg.name.span, string::format(mem,
                    "function `%s` has no parameter named `%s`.", callee.text, arg.name.text));
                return SRC_ERROR~;
            }
            if (index < positional || named[index]) {
                self.diagnostics.error(CHECKER, arg.name.span, string::format(mem,
                    "parameter `%s` of function `%s` already has an argument.", arg.name.text, callee.text));
                return SRC_ERROR~;
            }
            named[index] = true;
            arg.parameter = index;
        }
    }
    foreach (i, param : params[positional..]) {
        if (param.optional || (named.len() && named[positional + i])) continue;
        if (named.len()) {
            self.diagnostics.error(CHECKER, span, string::format(mem,
                "missing argument for parameter `%s` of function `%s`.", param.name, callee.text));
        } else {
            self.diagnostics.report_checker_parameter_count_mismatch(span, callee);
        }
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Checker.check_return(Checker* self, SourceSpan span, ExprId value) {
    if (self.active_function == STMT_INVALID) {
        if (self.in_game_handler) {
            if (value == EXPR_INVALID) return;
            self.diagnostics.error(CHECKER, span, "a game handler cannot return a value.");
        } else {
            self.diagnostics.error(CHECKER, span, "return requires an enclosing function or game handler.");
        }
        return SRC_ERROR~;
    }
    StmtFunction* function = &self.ast.statements[self.active_function].function_stmt;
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


//---------------------------------------------------------
fn void? Compiler.return_codegen(Compiler* self, SourceSpan span, ExprId value) {
    IrBuilder* builder = &self.ir_builder;
    if (value == EXPR_INVALID) {
        builder.make_ret_void(span);
        return;
    }
    StmtFunction* function = &self.ast.statements[self.active_frame_root].function_stmt;
    TypeId expected = self.ast.expressions[function.result].type_id;
    int reg = self.ast.expressions[value].type_id == expected ? self.plain_local(value)! : -1;
    if (reg < 0) {
        reg = self.expr_codegen(value)!;
        reg = self.codegen_store_coercion(span, reg, self.ast.expressions[value].type_id, expected)!;
    }
    IrBlock* block = builder.get_bp();
    block.inst.push({ .op = RET, .span = span, .src1 = reg });
    block.term = { .kind = RET_VALUE, .span = span };
}


//---------------------------------------------------------
fn void? Compiler.function_codegen(Compiler* self, StmtId id) {
    StmtFunction* function = &self.ast.statements[id].function_stmt;
    Symbol* symbol = self.resolver.table.get_symbol_by_ref(function.symbol)!!;
    IrBuilder* builder = &self.ir_builder;
    builder.set_function(symbol.func_id);
    builder.reserve_slots(self.resolver.table.storage.alloca_count.get(id)!!);
    int entry = builder.make_basic_block();
    builder.set_block(entry);

    self.active_frame_root = id;
    bool has_reference = false;
    bool has_default = false;
    foreach (param : function.params) {
        has_reference |= param.reference;
        if (param.default_value == EXPR_INVALID) continue;
        has_default = true;
        self.codegen_parameter_default(param)!;
    }
    if (has_reference && has_default) {
        // Default expressions can replace storage captured by a supplied reference.
        builder.get_bp().inst.push({
            .op = VALIDATE_PARAMETERS, .span = function.name.span, .src1 = (int)function.params.len(),
        });
    }
    self.stmt_codegen(function.body)!;
    if (builder.get_bp().term.kind == OPEN) {
        SourceSpan span = self.ast.statements[function.body].block_stmt.closing;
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


//---------------------------------------------------------
fn void? Compiler.codegen_parameter_default(Compiler* self, FunctionParameter param) {
    IrBuilder* builder = &self.ir_builder;
    Expression* expr = &self.ast.expressions[param.default_value];
    SourceSpan span = expr.span;
    int slot = self.variable_storage(param.name, param.symbol)!.slot;
    int missing = builder.emit_value(BOOL, LOCAL_IS_UNSET, span, slot);
    int initialize = builder.make_basic_block();
    int done = builder.make_basic_block();
    builder.end_branch(span, missing, initialize, done);

    builder.set_block(initialize);
    int first_temp = builder.get_fp().next_addr();
    int value = self.expr_codegen(param.default_value)!;
    value = self.codegen_store_coercion(span, value, expr.type_id, self.ast.expressions[param.type].type_id)!;
    builder.make_store_var(STORE_LOCAL, span, slot, value);
    builder.release_temps(span, first_temp, builder.get_fp().next_addr());
    builder.end_jump(span, done);
    builder.set_block(done);
}


//---------------------------------------------------------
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
        if (term.kind == RANGE_NEXT) {
            pending.push(term.jmp_tgt);
            pending.push(term.false_tgt);
        }
        if (term.kind == BRANCH) {
            IrValue condition = self.get_fp().values[term.condition];
            if (condition.constant) {
                pending.push(condition.ival ? term.jmp_tgt : term.false_tgt);
            } else {
                pending.push(term.jmp_tgt);
                pending.push(term.false_tgt);
            }
        }
    }
    return false;
}
