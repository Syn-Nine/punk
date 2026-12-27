//---------------------------------------------------------
// parser to build AST
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Parser {
    Lexer lexer;
    Token next;
    Token next_next;
    Token previous;
    int expression_depth;
    Ast* ast;
    ProgramImage* image;
    Diagnostics* diagnostics;
    ModuleParse* module_parse;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn Token? Parser.advance(Parser* p) {
    p.previous = p.next;
    p.next = p.next_next;
    bool in_expression = p.expression_depth > 0;
    if (in_expression && p.next.kind == EOL && p.next.text == "\n") {
        p.next = p.lexer.scan_token(skip_newlines: true)!;
    }
    // Keep newlines after a closer until its parser decides which context follows.
    bool skip_newlines = in_expression && !p.next.kind.closes_expression();
    p.next_next = p.lexer.scan_token(skip_newlines)!;
    if (p.previous.kind == STRING) p.previous.text = p.decode_string_escapes(p.previous.text);
    return p.previous;
}


//---------------------------------------------------------
fn Token? Parser.open_expression_delimiter(Parser* p) {
    p.expression_depth++;
    return p.advance();
}

fn Token? Parser.close_expression_delimiter(Parser* p, TokenKind kind, String message) {
    p.expression_depth--;
    return p.consume(kind, message);
}

fn String Parser.decode_string_escapes(Parser* p, String input) {
    usz first = 0;
    while (first + 1 < input.len) {
        if (input[first] == '\\' && string_escape(input[first + 1]) != 0) break;
        first++;
    }
    if (first + 1 >= input.len) return input;
    char[] bytes = mem::new_array(char, (sz)input.len);
    bytes[:first] = input[:first];
    usz length = first;
    for (usz i = first; i < input.len; i++) {
        char value = input[i];
        if (value == '\\' && i + 1 < input.len) {
            char decoded = string_escape(input[i + 1]);
            if (decoded != 0) {
                value = decoded;
                i++;
            }
        }
        bytes[length++] = value;
    }
    String result = (String)bytes[:length];
    p.image.folded_const_strings.push(result);
    return result;
}


//---------------------------------------------------------
fn char string_escape(char value) {
    switch (value) {
        case 'n': return '\n';
        case 'r': return '\r';
        case 't': return '\t';
        case '"': return '"';
        case '\\': return '\\';
        default: return 0;
    }
}


//---------------------------------------------------------
fn bool Parser.check(Parser* p, TokenKind kind) {
    return p.next.kind == kind;
}


//---------------------------------------------------------
fn bool Parser.check_any(Parser* p, TokenKind... kinds) {
    foreach (k : kinds) {
        if (p.next.kind == k) return true;
    }
    return false;
}


//---------------------------------------------------------
fn bool TokenKind.closes_expression(TokenKind kind) =>
    kind == R_PAREN || kind == R_BRACKET || kind == R_BRACE;

fn bool TokenKind.is_basic_type(TokenKind kind) => kind >= VAR_BOOL && kind <= VAR_VECTOR;

fn bool Parser.check_any_basic_type(Parser* p) => p.next.kind.is_basic_type();


//---------------------------------------------------------
fn bool? Parser.match(Parser* p, TokenKind kind) {
    if (p.next.kind == EOF || !p.check(kind)) return false;
    p.advance()!;
    return true;
}


//---------------------------------------------------------
fn bool Parser.check_next(Parser* p, TokenKind kind) {
    return p.next_next.kind == kind;
}


//---------------------------------------------------------
fn Token? Parser.consume(Parser* p, TokenKind kind, String message) {
    if (p.next.kind != kind) {
        return p.syntax_error(p.next.span, message)~;
    }
    return p.advance()!;
}


//---------------------------------------------------------
fn bool Parser.at_statement_end(Parser* p) {
    return p.check_any(TokenKind.EOL, TokenKind.R_BRACE, TokenKind.EOF);
}


//---------------------------------------------------------
fn void? Parser.consume_eol(Parser* p) {
    if (p.is_at_end() || p.check(R_BRACE)) return;
    p.consume(EOL, "expected end of line.")!;
}


//---------------------------------------------------------
fn void? Parser.init(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer, int file_id = 0) {
    p.diagnostics = diagnostics;
    p.lexer.init(diagnostics, buffer, file_id);
    p.next = p.lexer.scan_token()!;
    p.next_next = p.lexer.scan_token()!;
    p.ast = ast;
}


//---------------------------------------------------------
fn bool Parser.is_at_end(Parser* p) {
    return p.next.kind == EOF;
}


//---------------------------------------------------------
fn StmtId? Parser.parse_module(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer) {
    diagnostics.info("Parsing Module");
    p.init(ast, diagnostics, buffer)!;
    
    SourceSpan span = p.next.span;
    ModuleParse state = { .source_bytes = buffer.bytes.len };
    p.module_parse = &state;
    defer p.module_parse = null;
    defer (catch err) state.globals.free();
    p.parse_module_file()!;
    span = p.finish_span(span);
    return p.push_stmt(BLOCK, span, { .block_stmt = { .body = state.globals } });
}


fn void? Parser.parse_module_file(Parser* p) {
    Diagnostics* diagnostics = p.diagnostics;
    ModuleParse* state = p.module_parse;
    state.active[state.depth++] = p.lexer.file;
    defer state.depth--;
    while (!p.is_at_end()) {
        if (p.check(IDENTIFIER) && p.next.text == "import") {
            p.import_source()!;
            continue;
        }
        if (p.next.text == "game" && p.check_next(STRING)) {
            Token title = p.advance()!;
            if (p.lexer.file != 0) return p.syntax_error(title.span, "game title must be declared in the root script.")~;
            if (state.game_declared) {
                diagnostics.error(PARSER, title.span, "game is already declared.");
                return SRC_ERROR~;
            }
            state.game_declared = true;
            p.image.game_title = p.advance()!.text;
            p.consume_eol()!;
            continue;
        }
        StmtId id;
        if (p.check(FN)) {
            id = p.function_stmt()!;
        } else if (p.check(AT)) {
            id = p.handler_stmt()!;
        } else if (p.plain_handler()) {
            return p.syntax_error(p.next.span, diagnostics.format_message(
                "handler `%s` requires `@`. Use `@%s`.", p.next.text, p.next.text))~;
        } else {
            id = p.statement()!;
        }
        if (STMT_INVALID == id) continue;
        Statement* stmt = &p.ast.statements[id];
        switch (stmt.kind) {
            case CONST:
            case VAR_DECL_GROUP:
                state.globals.push(id);
            case STATIC_DECL_GROUP:
                diagnostics.report_parser_consume_error(stmt.span, "static declarations require a local scope.");
                return SRC_ERROR~;
            case FUNCTION: break;
            case HANDLER:
                HandlerKind handler = stmt.handler_stmt.kind;
                if (handler == START || handler == UPDATE || handler == DRAW) {
                    if (state.handlers[handler]) {
                        diagnostics.error(PARSER, stmt.span, "game handler is already declared.");
                        return SRC_ERROR~;
                    }
                    state.handlers[handler] = true;
                }
            default:
                diagnostics.report_parser_invalid_statement_in_global(stmt.span);
                return SRC_ERROR~;
        }
    }

}


//---------------------------------------------------------
fn StmtId? Parser.statement(Parser* p) {

    if (p.match(EOL)!) return STMT_INVALID; // skip blank lines
    if (p.is_at_end()) return STMT_INVALID; // nothing to do

    switch (p.next.kind) {
        case RETURN: return p.return_stmt();
        case FN:
            return p.syntax_error(p.next.span, "functions must be declared at module scope.")~;
        case IF: return p.if_stmt();
        case WHILE:
        case LOOP: return p.while_stmt();
        case FOR: return p.for_stmt();
        case BREAK: return p.keyword_stmt(BREAK);
        case CONTINUE: return p.keyword_stmt(CONTINUE);
        case RESTART: return p.keyword_stmt(RESTART);
        case STOP: return p.keyword_stmt(STOP);
        case QUIT: return p.keyword_stmt(QUIT);
        case L_BRACE: return p.block_stmt();
        case AT:
            return p.syntax_error(p.next.span, "game handlers must be declared at module scope.")~;
        case IDENTIFIER:
            if (p.next.text == "import" && p.check_next(STRING)) {
                return p.syntax_error(p.next.span, "imports must be declared at module scope.")~;
            }
            if (p.check_next(L_PAREN)) return p.call_stmt();
        case TYPE_KIND:
            return p.syntax_error(p.next.span, "TypeKind is not a user-declarable type.")~;
        default: break;
    }
    if (!p.check_namespace()! && (p.check(CONST) || p.check(STATIC) || p.check(AUTO) || p.check_any_basic_type())) {
        return p.var_declaration_stmt()!;
    }

    return p.expr_stmt();
}


//---------------------------------------------------------
fn StmtId? Parser.keyword_stmt(Parser* p, StmtKind kind) {
    Token keyword = p.advance()!;
    p.consume_eol()!;
    return p.push_stmt(kind, keyword.span);
}

fn StmtId? Parser.block_stmt(Parser* p, bool consume_end = true) {
    SourceSpan span = p.consume(L_BRACE, "expected '{' to start block.")!.span;

    StmtIdList body;
    defer (catch err) body.free();
    while (!p.is_at_end() && !p.check(R_BRACE)) {
        StmtId id = p.statement()!;
        if (STMT_INVALID < id) body.push(id);
    }
    
    SourceSpan closing = p.consume(R_BRACE, "expected '}' for block.")!.span;
    span.end = closing.end;
    if (consume_end) p.consume_eol()!;

    return p.push_stmt(BLOCK, span, { .block_stmt = { body, closing } });
}


//---------------------------------------------------------
fn StmtId? Parser.if_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    ExprId condition = p.expression()!;
    StmtId then_branch = p.block_stmt(false)!;

    // an else may follow the closing brace directly or on a later line
    bool ended = false;
    while (p.match(EOL)!) ended = true;
    StmtId else_branch = STMT_INVALID;
    if (p.match(ELSE)!) {
        else_branch = p.check(IF) ? p.if_stmt()! : p.block_stmt()!;
    } else if (!ended) {
        p.consume_eol()!;
    }

    StmtId last_branch = else_branch == STMT_INVALID ? then_branch : else_branch;
    span = p.finish_statement_span(span, last_branch);
    return p.push_stmt(IF, span, { .if_stmt = { condition, then_branch, else_branch } });
}


//---------------------------------------------------------
fn StmtId? Parser.while_stmt(Parser* p) {
    Token keyword = p.advance()!;
    ExprId condition = keyword.kind == WHILE ? p.expression()! : EXPR_INVALID;
    StmtId body = p.block_stmt()!;
    return p.push_stmt(WHILE, p.finish_statement_span(keyword.span, body), {
        .while_stmt = { .condition = condition, .body = body }
    });
}


//---------------------------------------------------------
fn StmtId? Parser.for_stmt(Parser* p) {
    SourceSpan span = p.advance()!.span;
    Token binding = p.consume(IDENTIFIER, "expected a loop variable after 'for'.")!;
    bool pair = p.match(COMMA)!;
    Token value_binding;
    if (pair) value_binding = p.consume(IDENTIFIER, "expected a value variable after ','.")!;
    p.consume(IN, "expected 'in' after the loop variable.")!;
    ExprId source = p.expression()!;
    StmtId body = p.block_stmt()!;
    span = p.finish_statement_span(span, body);
    return p.push_stmt(FOR, span, {
        .for_stmt = { .binding = binding, .symbol_id = SYMBOL_INVALID, .source = source,
            .body = body, .pair = pair, .value_binding = value_binding, .value_symbol = SYMBOL_INVALID }
    });
}


//---------------------------------------------------------
fn bool Parser.plain_handler(Parser* p) {
    if (p.next.kind == STRING) return false;
    switch (p.next.text) {
        case "entry":
        case "start":
        case "update":
        case "draw": return p.check_next(L_BRACE) || p.check_next(IF);
        case "test": return p.check_next(STRING);
        case "every": return true;
        case "on": return !p.check_next(L_PAREN);
        default: return false;
    }
}


//---------------------------------------------------------
fn StmtId? Parser.handler_stmt(Parser* p) {
    p.consume(AT, "expected '@' before the handler name.")!;
    Token id = p.advance()!;
    StmtHandler handler = { .name = id.text, .period = EXPR_INVALID };

    switch (id.text) {
        case "entry": handler.kind = ENTRY;
        case "every":
            handler.kind = EVERY;
            handler.period = p.expression()!;
        case "on":
            handler.kind = ON;
            Token edge = p.consume(IDENTIFIER, "expected an input condition after on.")!;
            switch (edge.text) {
                case "pressed": handler.input_edge = PRESS;
                case "released": handler.input_edge = RELEASE;
                case "held": handler.input_edge = HOLD;
                default:
                    return p.syntax_error(edge.span, "input condition must be pressed, released, or held.",
                        closest_identifier(edge.text, { "pressed", "released", "held" }))~;
            }
            p.consume(L_PAREN, "expected '(' after the input condition.")!;
            if (!p.check(COLON)) {
                return p.syntax_error(p.next.span, "expected an enum input action.")~;
            }
            Token action = p.enum_token()!;
            String action_name = action.text[1..];
            handler.action = input_action(action_name);
            if (handler.action == INVALID) {
                String best = closest_identifier(action_name, InputAction::names[:(int)InputAction.INVALID]);
                String suggestion = best.len ? string::tformat(":%s", best) : "";
                return p.syntax_error(action.span, "unknown input action.", suggestion)~;
            }
            p.consume(R_PAREN, "expected ')' after the input action.")!;
        case "start": handler.kind = START;
        case "update": handler.kind = UPDATE;
        case "draw": handler.kind = DRAW;
        case "test":
            handler.kind = TEST;
            Token name = p.consume(STRING, "expected name for test case.")!;
            handler.test_name = name.text;
        default:
            String suggestion = closest_identifier(id.text, { "entry", "every", "on", "start", "update", "draw", "test" });
            if (id.text == "init") suggestion = "start";
            String qualified = suggestion.len ? string::tformat("@%s", suggestion) : "";
            p.diagnostics.report_parser_expected_handler_kind(id, p.diagnostics.identifier_help(qualified));
            return SRC_ERROR~;
    }

    ExprId guard = EXPR_INVALID;
    if (p.match(IF)!) guard = p.expression()!;
    if (!p.check(L_BRACE)) {
        p.diagnostics.report_parser_expected_lbrace_for_handler(p.next);
        return SRC_ERROR~;
    }

    handler.body = p.block_stmt()!;
    if (guard != EXPR_INVALID) {
        SourceSpan body_span = p.ast.statements[handler.body].span;
        StmtId guarded = p.push_stmt(IF, body_span, { .if_stmt = { guard, handler.body, STMT_INVALID } });
        StmtIdList statements;
        statements.push(guarded);
        handler.body = p.push_stmt(BLOCK, body_span, { .block_stmt = { .body = statements } });
    }
    return p.push_stmt(HANDLER, id.span, { .handler_stmt = handler });
}


//---------------------------------------------------------
fn List{CallArgument}? Parser.call_arguments(Parser* p) {
    p.open_expression_delimiter()!; // consume '('
    List{CallArgument} args;
    defer (catch err) args.free();
    if (!p.check(R_PAREN)) {
        do {
            Token name;
            if (p.check(IDENTIFIER) && p.check_next(EQUAL)) {
                name = p.advance()!;
                p.advance()!;
            }
            args.push({ .name = name, .value = p.expression()!, .reference_type = TYPE_INVALID });
            if (p.check(R_PAREN)) break;
            p.consume(COMMA, "expected ',' after parameter.")!;
        } while (true);
    }
    p.close_expression_delimiter(R_PAREN, "expected ')' after expression.")!;
    return args;
}


//---------------------------------------------------------
fn StmtId? Parser.call_stmt(Parser* p) {
    ExprId call = p.call_expr()!;
    p.consume_eol()!;
    return p.expression_statement(call);
}


//---------------------------------------------------------
fn ExprId? Parser.parse_type(Parser* p, bool allow_element = true) {

    Token family = p.advance()!;
    ExprId child = EXPR_INVALID;
    SourceSpan span = family.span;

    MatrixShape matrix;
    if (family.kind == VAR_VECTOR) {
        matrix = p.matrix_type_shape(family)!;
    } else if (allow_element && p.match(LESS)!) {
        if (!p.check_any_basic_type()) return p.syntax_error(p.next.span, "expected child type.")~;
        child = p.parse_type()!;
        p.consume(GREATER, "expected '>' after child type.")!;
    }

    span = p.finish_span(span);

    return p.push_expr(TYPE, span, {
        .type_expr = {
            .family = family,
            .child = child,
            .matrix = matrix,
        }
    });
    
}

//---------------------------------------------------------
fn StmtId? Parser.var_declaration_stmt(Parser* p) {
    SourceSpan span = p.next.span;
    
    bool is_const = p.match(CONST)!;
    bool is_static = !is_const && p.match(STATIC)!;
    bool inferred = !is_const && !is_static && p.match(AUTO)!;
    if (!inferred && !p.check_any_basic_type()) {
        return p.syntax_error(p.next.span, is_static
            ? "expected an explicit static type." : "expected an explicit constant type.")~;
    }
    ExprId type = inferred ? EXPR_INVALID : p.parse_type()!;
    bool reference = !inferred && p.match(AMPERSAND)!;
    if (reference && (is_const || is_static)) {
        return p.syntax_error(span, "reference bindings are only allowed as locals and parameters.")~;
    }

    List{Token} ids;
    List{SymbolId} symbols;
    List{ExprId} exprs;
    defer (catch err) {
        ids.free();
        symbols.free();
        exprs.free();
    }

    // get targets
    while (true) {
        Token id = p.consume(IDENTIFIER, "expected identifier.")!;
        ids.push(id);
        symbols.push(SYMBOL_INVALID);
        if (p.at_statement_end() || p.check(EQUAL)) break;
        p.consume(COMMA, "expected ',' after identifier.")!;
    }

    // get initializers
    if (inferred && !p.check(EQUAL)) {
        return p.syntax_error(span, "auto requires an initializer.")~;
    }
    if (reference && !p.check(EQUAL)) {
        return p.syntax_error(span, "a reference requires an initializer.")~;
    }
    if (is_const && !p.check(EQUAL)) {
        return p.syntax_error(p.next.span, "expected a constant initializer.")~;
    }

    if (p.match(EQUAL)!) {
        // Support both parallel initializers (`int a, b = 1, 2`) and
        // per-declarator initializers (`int a = 1, b = 2`). Keep the AST's
        // target/source arrays aligned in declaration order.
        while (true) {
            exprs.push(p.expression()!);
            if (p.at_statement_end()) break;
            p.consume(COMMA, "expected ',' or EOL after expression.")!;
            if (p.check(IDENTIFIER) && p.check_next(EQUAL)) {
                // A second `name = value` is valid only when each preceding
                // declarator has exactly one initializer; mixing both forms
                // would make the source-to-target mapping ambiguous.
                if (ids.len() != exprs.len()) {
                    p.diagnostics.report_parser_assignment_count_mismatch(span);
                    return SRC_ERROR~;
                }
                Token id = p.advance()!;
                ids.push(id);
                symbols.push(SYMBOL_INVALID);
                p.advance()!; // '=' belonging to this declarator
            }
        }
    }
    
    span = p.finish_span(span);

    p.consume_eol()!;

    if (!exprs.is_empty() && ids.len() != exprs.len()) {
        p.diagnostics.report_parser_assignment_count_mismatch(span);
        return SRC_ERROR~;
    }
    
    return p.push_stmt(is_const ? CONST : (is_static ? STATIC_DECL_GROUP : VAR_DECL_GROUP), span, {
        .var_decl_group_stmt = {
            .type = type,
            .reference = reference,
            .ids = ids,
            .symbols = symbols,
            .exprs = exprs
        }
    });
}


//---------------------------------------------------------
fn TokenKind compound_binary_operator(TokenKind kind) {
    switch (kind) {
        case PLUS_EQUAL:    return PLUS;
        case MINUS_EQUAL:   return MINUS;
        case STAR_EQUAL:    return STAR;
        case SLASH_EQUAL:   return SLASH;
        case PERCENT_EQUAL: return PERCENT;
        case HAT_EQUAL:     return HAT;
        default:            return INVALID;
    }
}


//---------------------------------------------------------
fn StmtId? Parser.assign_stmt(Parser* p, ExprId first_target) {
    SourceSpan span = p.ast.expression_span(first_target);
    StmtAssign assign;
    defer (catch err) {
        assign.targets.free();
        assign.sources.free();
    }

    assign.targets.push(first_target);
    while (p.match(COMMA)!) {
        assign.targets.push(p.expression()!);
    }

    p.consume(EQUAL, "expected '=' after assignment targets.")!;

    do {
        assign.sources.push(p.expression()!);
    } while (p.match(COMMA)!);

    span = p.finish_span(span);
    p.consume_eol()!;
    if (assign.targets.len() != assign.sources.len()) {
        p.diagnostics.report_parser_assignment_count_mismatch(span);
        return SRC_ERROR~;
    }

    return p.push_stmt(ASSIGN, span, { .assign_stmt = assign });
}


//---------------------------------------------------------
fn StmtId? Parser.compound_assignment_stmt(Parser* p, ExprId target, TokenKind binary_op) {
    SourceSpan span = p.ast.expression_span(target);
    
    Token op = p.advance()!;         // consume compound operator
    op.kind = binary_op;         // replace kind with non-compound kind

    ExprId source = p.expression()!;
    span = p.finish_span(span);
    p.consume_eol()!;

    return p.push_stmt(COMPOUND_ASSIGN, span, {
        .compound_assign_stmt = {
            .target = target,
            .op = op,
            .source = source,
            .result_type = TYPE_INVALID,
        }
    });
}


//---------------------------------------------------------
fn StmtId? Parser.expr_stmt(Parser* p) {
    ExprId expr = p.expression()!;
    if (p.check_any(TokenKind.EQUAL, TokenKind.COMMA)) return p.assign_stmt(expr);
    TokenKind op = compound_binary_operator(p.next.kind);
    if (op != INVALID) return p.compound_assignment_stmt(expr, op);

    return p.expression_statement(expr);
}


//---------------------------------------------------------
fn StmtId Parser.expression_statement(Parser* p, ExprId expr) {
    return p.push_stmt(EXPRESSION, p.ast.expression_span(expr), { .expression = expr });
}


//---------------------------------------------------------
fn ExprId? Parser.expression(Parser* p, bool slice_selector = false) {
    ExprId expr = p.ternary(slice_selector)!;
    if (p.check(AMPERSAND)) {
        return p.syntax_error(p.next.span, "'&' marks a reference and cannot be used as a binary operator.")~;
    }
    if (p.check(IN)) {
        return p.syntax_error(p.next.span, "use contains() to test membership.")~;
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.ternary(Parser* p, bool slice_selector) {
    SourceSpan span = p.next.span;
    ExprId condition = p.infix(slice_selector: slice_selector)!;
    if (!p.match(QUESTION)!) return condition;

    ExprId then_expr = p.ternary_arm()!;
    p.consume(COLON, "expected ':' after the true branch.")!;
    ExprId else_expr = p.ternary_arm()!;
    span = p.finish_span(span);
    return p.push_expr(TERNARY, span, { .ternary_expr = { condition, then_expr, else_expr } });
}


//---------------------------------------------------------
fn ExprId? Parser.ternary_arm(Parser* p) {
    if (p.check(L_BRACE)) {
        return p.syntax_error(p.next.span, "a ternary branch requires an expression in place of a brace block.")~;
    }
    return p.expression();
}


//---------------------------------------------------------
fn int infix_precedence(TokenKind kind) {
    switch (kind) {
        case OR: return 1;
        case AND: return 2;
        case BANG_EQUAL:
        case EQUAL_EQUAL: return 3;
        case GREATER:
        case GREATER_EQUAL:
        case LESS:
        case LESS_EQUAL: return 4;
        case RANGE:
        case RANGE_INCLUSIVE: return 5;
        case PLUS:
        case MINUS: return 6;
        case STAR:
        case SLASH:
        case PERCENT: return 7;
        default: return 0;
    }
}


//---------------------------------------------------------
fn ExprId? Parser.infix(Parser* p, int min_precedence = 1, bool slice_selector = false) {
    SourceSpan span = p.next.span;
    ExprId lhs = p.cast()!;
    bool saw_range = false;
    while (true) {
        TokenKind kind = p.next.kind;
        int precedence = infix_precedence(kind);
        if (precedence < min_precedence) return lhs;
        bool is_range = kind == RANGE || kind == RANGE_INCLUSIVE;
        if (is_range && saw_range) {
            return p.syntax_error(p.next.span, "range operators cannot be chained without parentheses.")~;
        }

        Token op = p.advance()!;
        if (is_range) {
            lhs = p.range_tail(lhs, op, span, slice_selector)!;
            saw_range = true;
            continue;
        }

        // Raise the minimum for the right operand so equal-precedence operators associate left.
        ExprId rhs = p.infix(precedence + 1)!;
        span = p.finish_span(span);
        lhs = kind == OR || kind == AND
            ? p.new_binary_expr(span, lhs, op, rhs, LOGICAL)
            : p.new_binary_expr(span, lhs, op, rhs);
    }
}


//---------------------------------------------------------
fn bool Parser.check_range_step(Parser* p) {
    return p.check(IDENTIFIER) && p.next.text == "by";
}


//---------------------------------------------------------
fn bool range_operand_can_start(TokenKind kind) {
    if (kind.is_basic_type()) return true;
    switch (kind) {
        case IDENTIFIER: case INTEGER: case FLOAT: case STRING: case TRUE: case FALSE:
        case L_PAREN: case L_BRACKET: case L_BRACE: case COLON: case PI: case TYPEOF:
        case MINUS: case BANG: case AMPERSAND:
            return true;
        default: return false;
    }
}

//---------------------------------------------------------
fn bool? Parser.slice_starts_step(Parser* p) {
    if (!p.check_range_step() || !range_operand_can_start(p.next_next.kind)) return false;

    // A postfix operation attached to the identifier belongs to the bound.
    if ((p.check_next(L_PAREN) || p.check_next(L_BRACKET)) &&
        p.next.span.end == p.next_next.span.start) return false;

    if (p.check_next(IDENTIFIER) && p.next_next.text == "by") {
        // "by by" can supply a step named by. If another operand follows,
        // the first by instead supplies the bound and the second is the marker.
        Lexer lookahead = p.lexer;
        Token after = lookahead.scan_token(skip_newlines: p.expression_depth > 0)!;
        if ((after.kind == L_PAREN || after.kind == L_BRACKET) &&
            p.next_next.span.end == after.span.start) return true;
        return !range_operand_can_start(after.kind);
    }
    return true;
}

//---------------------------------------------------------
fn ExprId? Parser.range_tail(Parser* p, ExprId lo, Token op, SourceSpan span, bool slice_selector) {
    int min_precedence = infix_precedence(op.kind) + 1;
    ExprId hi = EXPR_INVALID;
    bool omitted = p.at_statement_end() || p.check_any(TokenKind.R_BRACKET, TokenKind.R_PAREN, TokenKind.COMMA);
    if (slice_selector && p.slice_starts_step()!) omitted = true;
    if (!omitted) hi = p.infix(min_precedence)!;
    ExprId step = EXPR_INVALID;
    if (p.check_range_step()) {
        p.advance()!;
        step = p.infix(min_precedence)!;
    }
    span = p.finish_span(span);
    return p.push_expr(RANGE, span, {
        .range_expr = { .lo = lo, .hi = hi, .step = step, .inclusive = op.kind == RANGE_INCLUSIVE }
    });
}


//---------------------------------------------------------
fn ExprId? Parser.cast(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.unary()!;
    while (p.match(AS)!) {
        if (!p.check_any_basic_type()) {
            return p.syntax_error(p.next.span, "expected a type after 'as'.")~;
        }
        // Only list casts can have a type argument. A scalar cast can be followed by '<'.
        ExprId target = p.parse_type(p.check(VAR_LIST))!;
        span.end = p.ast.expression_span(target).end;
        expr = p.push_expr(CAST, span, { .cast_expr = { expr, target } });
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.unary(Parser* p) {
    SourceSpan span = p.next.span;
    if (p.check_any(TokenKind.BANG, TokenKind.MINUS, TokenKind.AMPERSAND)) {
        Token op = p.advance()!;
        ExprId rhs = p.unary()!;
        return p.new_unary_expr(op, rhs);
    }
    return p.power();
}


//---------------------------------------------------------
fn ExprId? Parser.power(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.indexed()!;
    if (p.check(HAT)) {
        Token op = p.advance()!;
        ExprId rhs = p.unary()!;
        span = p.finish_span(span);
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.indexed(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.primary()!;
    while (true) {
        if (p.check(L_BRACKET)) {
            p.open_expression_delimiter()!;
            ExprId index;
            if (p.check(RANGE) || p.check(RANGE_INCLUSIVE)) {
                Token op = p.advance()!;
                index = p.range_tail(EXPR_INVALID, op, op.span, true)!;
            } else {
                index = p.expression(slice_selector: true)!;
            }
            if (p.match(COMMA)!) {
                ExprId row = p.expression()!;
                SourceSpan coordinate_span = p.ast.expression_span(index);
                coordinate_span.end = p.previous.span.end;
                index = p.push_expr(COORDINATE, coordinate_span, { .coordinate_expr = { index, row } });
            }
            Token end = p.close_expression_delimiter(R_BRACKET, "expected ']' after index.")!;
            span.end = end.span.end;
            Expression* selector = p.ast.expression_at(index);
            if (selector.kind == RANGE) {
                expr = p.push_expr(SLICE, span, { .slice_expr = { .base = expr, .range = selector.range_expr } });
            } else {
                expr = p.new_index_expr(span, expr, index);
            }
        } else if (p.match(DOT)!) {
            if (p.check_next(L_PAREN)) {
                expr = p.list_method(span, expr)!;
            } else {
                Token name = p.consume(IDENTIFIER, "expected a member name after '.'.")!;
                span.end = name.span.end;
                name.kind = STRING;
                expr = p.new_index_expr(span, expr, p.new_literal_expr(name));
            }
        } else {
            break;
        }
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.primary(Parser* p) {
    if (p.check_any_basic_type()) {
        if (p.check_namespace()!) return p.qualified_call();
        ExprId type = p.parse_type()!;
        return p.push_expr(TYPE_VALUE, p.ast.expression_span(type), { .type_inspection.subject = type });
    }
    switch (p.next.kind) {
        case INTEGER:
        case FLOAT:
        case STRING:
        case FALSE:
        case TRUE: return p.new_literal_expr(p.advance()!);
        case L_BRACKET: return p.list_literal();
        case L_BRACE: return p.object_literal();
        case COLON: return p.enum_literal();
        case PI: return p.push_expr(PI, p.advance()!.span);
        case TYPEOF:
            SourceSpan span = p.advance()!.span;
            p.expression_depth++;
            p.consume(L_PAREN, "expected '(' after typeof.")!;
            ExprId subject = p.expression()!;
            span.end = p.close_expression_delimiter(R_PAREN, "expected ')' after the inspected expression.")!.span.end;
            return p.push_expr(TYPEOF, span, { .type_inspection.subject = subject });
        case L_PAREN:
            SourceSpan span = p.open_expression_delimiter()!.span;
            ExprId expr = p.expression()!;
            span.end = p.close_expression_delimiter(R_PAREN, "expected ')' after expression.")!.span.end;
            return p.push_expr(GROUP, span, { .grouped = expr });
        case IDENTIFIER:
            if (p.check_namespace()!) return p.qualified_call();
            return p.check_next(L_PAREN) ? p.call_expr() : p.var_expr();
        default:
            p.diagnostics.report_parser_expected_expression(p.next);
            return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn ExprId? Parser.list_literal(Parser* p) {
    SourceSpan span = p.open_expression_delimiter()!.span;
    ExprIdList items;
    defer (catch err) items.free();
    while (p.match(EOL)!) {}
    while (!p.check(R_BRACKET)) {
        items.push(p.expression()!);
        while (p.match(EOL)!) {}
        if (!p.match(COMMA)!) break;
        while (p.match(EOL)!) {}
    }
    Token end = p.close_expression_delimiter(R_BRACKET, "expected ']' after list literal.")!;
    span.end = end.span.end;
    return p.push_expr(LIST_LITERAL, span, { .list_expr = { .items = items } });
}


//---------------------------------------------------------
fn ExprId? Parser.list_method(Parser* p, SourceSpan span, ExprId receiver) {
    Token name = p.consume(IDENTIFIER, "expected a method name after '.'.")!;
    List{CallArgument} args = p.call_arguments()!;
    Token end = p.previous;
    span.end = end.span.end;
    return p.push_expr(LIST_METHOD, span, {
        .list_method_expr = { .native_symbol = SYMBOL_INVALID, .receiver = receiver, .name = name, .args = args }
    });
}


//---------------------------------------------------------
fn bool Parser.namespace_separator(Parser* p, Token part, Token colon) {
    int after = colon.span.end;
    return colon.kind == COLON && part.span.end == colon.span.start &&
        after < p.lexer.buffer.bytes.len && p.lexer.buffer.bytes[after] == ':';
}

fn bool? Parser.check_namespace(Parser* p) {
    bool family = p.check_any(TokenKind.IDENTIFIER, TokenKind.VAR_LIST, TokenKind.VAR_OBJ) ||
        (p.check(VAR_VECTOR) && p.next.text == "mat");
    if (!family || !p.namespace_separator(p.next, p.next_next)) return false;
    // A compact ternary can also put two colons before an enum arm.
    // Only a chain ending in a function call is a namespace here.
    Lexer lookahead = p.lexer;
    bool skip_newlines = p.expression_depth > 0;
    for (;;) {
        lookahead.scan_token(skip_newlines)!; // second colon
        Token member = lookahead.scan_token(skip_newlines)!;
        if (member.kind != IDENTIFIER) return false;
        Token next = lookahead.scan_token(skip_newlines)!;
        if (!p.namespace_separator(member, next)) return next.kind == L_PAREN;
    }
}


//---------------------------------------------------------
fn ExprId? Parser.qualified_call(Parser* p) {
    Token family = p.advance()!;
    String qualifier = family.text;
    Token name;
    while (true) {
        p.advance()!;
        p.consume(COLON, "expected '::' after the namespace.")!;
        name = p.consume(IDENTIFIER, "expected a function name after the namespace.")!;
        if (!p.namespace_separator(p.previous, p.next)) break;
        qualifier = string::tformat("%s::%s", qualifier, name.text);
    }
    StorageWriteKind operation = collection_write_kind(name.text);
    bool mutates = qualifier == family.text && (family.kind == VAR_OBJ ? operation == INSERT_MEMBER :
        family.kind == VAR_LIST && operation != REPLACE && operation != INSERT_MEMBER);
    if (!p.check(L_PAREN)) {
        return p.syntax_error(p.next.span, mutates
            ? "expected '(' before collection function arguments."
            : "expected '(' after the qualified function name.")~;
    }
    List{CallArgument} args = p.call_arguments()!;
    SourceSpan span = p.finish_span(family.span);
    if (!mutates) {
        name.span.start = family.span.start;
        return p.push_expr(CALL, span, { .call_expr = { .id = name, .qualifier = qualifier, .args = args } });
    }

    defer (catch err) args.free();
    ExprId receiver = EXPR_INVALID;
    String receiver_name = collection_receiver_name(family.kind == VAR_OBJ);
    foreach (i, arg : args) {
        if (arg.name.text != receiver_name && (i != 0 || arg.name.text.len)) continue;
        Expression* marker = p.ast.ungrouped_expression(arg.value);
        if (marker.kind != UNARY || marker.unary_expr.op.kind != AMPERSAND) {
            return p.syntax_error(marker.span, "an explicit reference argument is required.")~;
        }
        receiver = marker.unary_expr.rhs;
        break;
    }
    return p.push_expr(LIST_METHOD, span, {
        .list_method_expr = {
            .native_symbol = SYMBOL_INVALID, .namespace_kind = family.kind,
            .receiver = receiver, .name = name, .args = args,
        }
    });
}


//---------------------------------------------------------
fn ExprId? Parser.enum_literal(Parser* p) => p.new_literal_expr(p.enum_token()!);


//---------------------------------------------------------
fn Token? Parser.enum_token(Parser* p) {
    Token literal = p.advance()!;
    Token name = p.next;
    // a colon in primary position introduces an enum literal
    // this happens here instead of in the lexer so that ternary works without whitespace
    if (p.is_at_end() || name.span.start != literal.span.end ||
        !is_alpha(p.lexer.buffer.bytes[name.span.start])) {
        return p.syntax_error(name.span, "expected an enum name directly after ':'.")~;
    }
    p.advance()!;
    literal.kind = ENUM;
    literal.span.end = name.span.end;
    literal.text = (String)p.lexer.buffer.bytes[literal.span.start:literal.span.end - literal.span.start];
    return literal;
}


//---------------------------------------------------------
fn ExprId? Parser.call_expr(Parser* p) {
    Token id = p.advance()!;
    List{CallArgument} args = p.call_arguments()!;
    return p.push_expr(CALL, id.span, { .call_expr = { .id = id, .args = args } });
}


//---------------------------------------------------------
fn ExprId? Parser.var_expr(Parser* p) {
    Token id = p.advance()!;
    return p.push_expr(VAR, id.span, { .var_expr = { .id = id } });
}


//---------------------------------------------------------
fn StmtId Parser.push_stmt(Parser* p, StmtKind kind, SourceSpan span, StatementData data = {}) {
    p.ast.statements.push({ .kind = kind, .span = span, .data = data });
    return (StmtId)p.ast.statements.len() - 1;
}

//---------------------------------------------------------
fn ExprId Parser.push_expr(Parser* p, ExprKind kind, SourceSpan span, ExpressionData data = {}) {
    p.ast.expressions.push({ .kind = kind, .span = span, .data = data });
    return (ExprId)p.ast.expressions.len() - 1;
}


//---------------------------------------------------------
fn ExprId Parser.new_binary_expr(Parser* p, SourceSpan span, ExprId lhs, Token op, ExprId rhs, ExprKind kind = BINARY) {
    return p.push_expr(kind, span, { .binary_expr = { lhs, op, rhs } });
}


//---------------------------------------------------------
fn ExprId Parser.new_cast_expr(Parser* p, SourceSpan span, ExprId expr, ExprId target) {
    return p.push_expr(CAST, span, { .cast_expr = { expr, target } });
}



//---------------------------------------------------------
fn ExprId Parser.new_group_expr(Parser* p, SourceSpan span, ExprId value) {
    return p.push_expr(GROUP, span, { .grouped = value });
}


//---------------------------------------------------------
fn ExprId Parser.new_index_expr(Parser* p, SourceSpan span, ExprId expr, ExprId index) {
    return p.push_expr(INDEX, span, { .index_expr = { expr, index } });
}



//---------------------------------------------------------
fn ExprId Parser.new_literal_expr(Parser* p, Token value) {
    return p.push_expr(LITERAL, value.span, { .literal = value });
}


//---------------------------------------------------------
//---------------------------------------------------------
fn ExprId Parser.new_pi_expr(Parser* p, Token value) {
    return p.push_expr(PI, value.span);
}


//---------------------------------------------------------
fn ExprId Parser.new_unary_expr(Parser* p, Token op, ExprId rhs) {
    return p.push_expr(UNARY, op.span, { .unary_expr = { op, rhs } });
}
fn SourceSpan Parser.finish_span(Parser* p, SourceSpan span) {
    span.end = p.previous.span.end;
    return span;
}

fn SourceSpan Parser.finish_statement_span(Parser* p, SourceSpan span, StmtId end) {
    span.end = p.ast.statements[end].span.end;
    return span;
}

fn fault Parser.syntax_error(Parser* p, SourceSpan span, String message, String suggestion = "") {
    p.diagnostics.error(PARSER, span, message, p.diagnostics.identifier_help(suggestion));
    return SRC_ERROR;
}
