module punk;
import std::collections;


//---------------------------------------------------------
fn ExprId? Parser.function_type(Parser* p) {
    if (!p.check_any_basic_type()) return p.syntax_error(p.next.span, "expected a type in the function signature.")~;
    return p.parse_type();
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
                return p.syntax_error(param.span, "a reference parameter cannot have a default.")~;
            }
            params.push({ .reference = reference, .name = param, .type = type,
                .default_value = default_value, .symbol = SYMBOL_INVALID });
        } while (p.match(COMMA)!);
    }
    p.consume(R_PAREN, "expected ')' after the function parameters.")!;
    ExprId result = p.match(ARROW)! ? p.function_type()! : EXPR_INVALID;
    if (p.check(AMPERSAND)) {
        return p.syntax_error(p.next.span, "a function cannot return a reference.")~;
    }
    StmtId body = p.block_stmt()!;
    span = p.finish_statement_span(span, body);
    return p.push_stmt(FUNCTION, span, {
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
        span = p.finish_span(span);
    }
    p.consume_eol()!;
    return p.push_stmt(RETURN, span, { .return_expr = value });
}


//---------------------------------------------------------
fn void? Resolver.declare_function(&self, StmtId id, StmtFunction* function) {
    Token name = function.name;
    if (self.lookup(name.text) != SYMBOL_INVALID) {
        self.diagnostics.error(RESOLVER, name.span, "function name is already declared.");
        return SRC_ERROR~;
    }
    function.symbol = self.declare(name.text, FUNCTION, name.span).id;
    self.symbols[function.symbol].location.function_stmt = id;
}


//---------------------------------------------------------
fn void? Resolver.resolve_function(&self, StmtId id) {
    StmtFunction* function = &self.ast.statements[id].function_stmt;
    self.storage_root = id;
    self.init_storage(id);
    self.enter_scope();
    defer self.leave_scope(function.name.span);

    foreach (&param : function.params) {
        if (param.default_value != EXPR_INVALID) self.resolve_expr(param.default_value)!;
        Token name = param.name;
        StorageId storage = self.make_storage(FRAME_SLOT, id);
        SymbolDeclareResult declared = self.declare(name.text, FUNCTION_PARAM, name.span, storage);
        if (!declared.success || declared.status == REDECLARED) {
            self.diagnostics.error(RESOLVER, name.span, "parameter name conflicts with an existing declaration.");
            return SRC_ERROR~;
        }
        param.symbol = declared.id;
        self.symbols[declared.id].reference = param.reference;
    }
    return self.resolve_block(&self.ast.statements[function.body].block_stmt);
}


//---------------------------------------------------------
fn void? Checker.check_function_signature(&self, StmtFunction* function) {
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
fn void? Checker.bind_arguments(&self, SourceSpan span, Token callee,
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

    for (int index = 0; index < positional; index++) {
        if (params[index].optional) {
            return self.type_error(self.ast.expression_span(args[index].value), self.diagnostics.format_message(
                "optional parameter `%s` must be passed by name.", params[index].name))~;
        }
    }

    bool[] named;
    defer free(named.ptr);
    if (positional < args.len) {
        named = mem::new_array(bool, (sz)params.len);
        foreach (&arg : args[positional..]) {
            if (!arg.name.text.len) {
                return self.type_error(self.ast.expression_span(arg.value),
                    "positional arguments must precede named arguments.")~;
            }
            int index = -1;
            foreach (i, param : params) {
                if (param.name == arg.name.text) {
                    index = (int)i;
                    break;
                }
            }
            if (index < 0) {
                String[] names = mem::new_array(String, (sz)params.len);
                defer free(names.ptr);
                foreach (i, param : params) names[i] = param.name;
                return self.type_error(arg.name.span, self.diagnostics.format_message(
                    "function `%s` has no parameter named `%s`.", callee.text, arg.name.text),
                    closest_identifier(arg.name.text, names))~;
            }
            if (index < positional || named[index]) {
                return self.type_error(arg.name.span, self.diagnostics.format_message(
                    "parameter `%s` of function `%s` already has an argument.", arg.name.text, callee.text))~;
            }
            named[index] = true;
            arg.parameter = index;
        }
    }
    foreach (i, param : params[positional..]) {
        if (param.optional || (named.len && named[positional + i])) continue;
        if (named.len) {
            self.diagnostics.error(CHECKER, span, self.diagnostics.format_message(
                "missing argument for parameter `%s` of function `%s`.", param.name, callee.text));
        } else {
            self.diagnostics.report_checker_parameter_count_mismatch(span, callee);
        }
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Checker.check_return(&self, SourceSpan span, ExprId value) {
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
        return self.type_error(span, "a procedure cannot return a value.")~;
    }

    TypeId expected = self.ast.expression_at(function.result).type_id;
    if (value == EXPR_INVALID) {
        return self.type_error(span, self.diagnostics.format_message(
            "return requires a value of type %s.", self.types[expected].full_name))~;
    }
    TypeId actual = self.check_expr(value, expected)!;
    if (!self.can_coerce(actual, expected)) {
        return self.type_error(self.ast.expression_span(value), self.diagnostics.format_message(
            "return has type %s but the function requires %s.",
            self.types[actual].full_name, self.types[expected].full_name))~;
    }
}


//---------------------------------------------------------
fn void? Compiler.return_codegen(&self, SourceSpan span, ExprId value) {
    IrBuilder* builder = &self.ir_builder;
    if (value == EXPR_INVALID) {
        builder.make_ret_void(span);
        return;
    }
    StmtFunction* function = &self.statements[self.active_frame_root].function_stmt;
    TypeId expected = self.expression_at(function.result).type_id;
    int reg = self.expression_at(value).type_id == expected ? self.plain_local(value)! : -1;
    if (reg < 0) {
        reg = self.expr_codegen(value)!;
        reg = self.codegen_store_coercion(span, reg, self.expression_at(value).type_id, expected)!;
    }
    builder.close_block(make_instruction(RET, span, src1: reg));
}


//---------------------------------------------------------
fn void? Compiler.function_codegen(&self, StmtId id) {
    StmtFunction* function = &self.statements[id].function_stmt;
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
        builder.emit(VALIDATE_PARAMETERS, function.name.span, src1: (int)function.params.len());
    }
    self.stmt_codegen(function.body)!;
    if (!builder.get_bp().closed) {
        SourceSpan span = self.statements[function.body].block_stmt.closing;
        if (function.result != EXPR_INVALID && builder.block_reachable(entry, builder.block_ptr)) {
            TypeId result = self.expression_at(function.result).type_id;
            return self.checker.type_error(span, self.diagnostics.format_message(
                "function `%s` can reach its end without returning %s.",
                function.name.text, self.checker.table.types[result].full_name))~;
        }
        builder.make_ret_void(span);
    }
    return builder.verify_func(symbol.func_id);
}


//---------------------------------------------------------
fn void? Compiler.codegen_parameter_default(&self, FunctionParameter param) {
    IrBuilder* builder = &self.ir_builder;
    Expression* expr = self.expression_at(param.default_value);
    SourceSpan span = expr.span;
    int slot = self.variable_storage(param.name, param.symbol)!.slot;
    int missing = builder.emit_value(BOOL, LOCAL_IS_UNSET, span, slot);
    int initialize = builder.make_basic_block();
    int done = builder.make_basic_block();
    builder.end_branch(span, missing, initialize, done);

    builder.set_block(initialize);
    int first_temp = builder.next_addr();
    int value = self.codegen_coerced_expr(param.default_value, self.expression_at(param.type).type_id)!;
    builder.emit(STORE_LOCAL, span, slot, value);
    builder.release_temps(span, first_temp, builder.next_addr());
    builder.end_jump(span, done);
    builder.set_block(done);
}


//---------------------------------------------------------
fn bool IrBuilder.block_reachable(&self, int entry, int target) {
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
        IrBlock* current = &self.blocks[block];
        if (!current.closed) continue;
        VmInst term = current.terminator;
        switch (term.op) {
            case JUMP:
                pending.push(term.src1);
            case BRANCH_BOOL:
                IrValue condition = self.get_fp().values[term.src1];
                if (condition.constant) {
                    pending.push(condition.ival ? term.src2 : term.src3);
                    break;
                }
                nextcase RANGE_NEXT;
            case RANGE_NEXT:
                pending.push(term.src2);
                pending.push(term.src3);
            default: break;
        }
    }
    return false;
}
