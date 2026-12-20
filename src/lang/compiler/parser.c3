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
    bool skip_newlines = in_expression && !p.check_any(TokenKind.R_PAREN, TokenKind.R_BRACKET, TokenKind.R_BRACE);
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
fn bool TokenKind.is_basic_type(TokenKind kind) => kind >= VAR_BOOL && kind <= VAR_VECTOR;

fn bool Parser.check_any_basic_type(Parser* p) => p.next.kind.is_basic_type();


//---------------------------------------------------------
fn bool? Parser.match(Parser* p, TokenKind kind) {
    if (p.is_at_end()) return false;
    if (!p.check(kind)) return false;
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
        p.diagnostics.report_parser_consume_error(p.next.span, message);
        return SRC_ERROR~;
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
fn void? Parser.init(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer) {
    p.diagnostics = diagnostics;
    p.lexer.init(diagnostics, buffer);
    p.next = p.lexer.scan_token()!;
    p.next_next = p.lexer.scan_token()!;
    p.ast = ast;
}


//---------------------------------------------------------
fn bool Parser.is_at_end(Parser* p) {
    return p.peek().kind == EOF;
}


//---------------------------------------------------------
fn Token Parser.peek(Parser* p) {
    return p.next;
}


//---------------------------------------------------------
fn StmtId? Parser.parse_module(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer) {
    diagnostics.info("Parsing Module");
    p.init(ast, diagnostics, buffer)!;
    
    SourceSpan span = p.next.span;
    StmtIdList global;
    bool game_declared = false;
    bool[HandlerKind::len] handlers;
    while (!p.is_at_end()) {
        if (p.next.text == "game" && p.check_next(STRING)) {
            Token title = p.advance()!;
            if (game_declared) {
                diagnostics.error(PARSER, title.span, "game is already declared.");
                return SRC_ERROR~;
            }
            game_declared = true;
            p.image.game_title = p.advance()!.text;
            p.consume_eol()!;
            continue;
        }
        StmtId id;
        if (p.check(FN)) {
            id = p.function_stmt()!;
        } else if (p.check(AT) || p.plain_handler()) {
            id = p.handler_stmt()!;
        } else {
            id = p.statement()!;
        }
        if (STMT_INVALID == id) continue;
        StmtKind kind = ast.statements[(sz)id].kind;
        switch (kind) {
            case CONST: nextcase;
            case VAR_DECL_GROUP:
                global.push(id);
            case STATIC_DECL_GROUP:
                diagnostics.report_parser_consume_error(ast.statements[id].span, "static declarations require a local scope.");
                return SRC_ERROR~;
            case FUNCTION: break;
            case HANDLER:
                HandlerKind handler = ast.statements[id].handler_stmt.kind;
                if (handler == START || handler == UPDATE || handler == DRAW) {
                    if (handlers[handler]) {
                        diagnostics.error(PARSER, ast.statements[id].span, "game handler is already declared.");
                        return SRC_ERROR~;
                    }
                    handlers[handler] = true;
                }
            default:
                diagnostics.report_parser_invalid_statement_in_global(ast.statements[(sz)id].span);
                return SRC_ERROR~;
        }
    }

    span.end = p.previous.span.end;
    Statement stmt = {
        .kind = BLOCK,
        .block_stmt = { .body = global },
        .span = span,
    };
    return p.push_stmt(stmt);
}


//---------------------------------------------------------
fn StmtId? Parser.statement(Parser* p) {

    if (p.match(EOL)!) return STMT_INVALID; // skip blank lines
    if (p.is_at_end()) return STMT_INVALID; // nothing to do

    switch (p.next.kind) {
        case RETURN: return p.return_stmt();
        case FN:
            p.diagnostics.report_parser_consume_error(p.next.span, "functions must be declared at module scope.");
            return SRC_ERROR~;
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
            p.diagnostics.error(PARSER, p.next.span, "game handlers must be declared at module scope.");
            return SRC_ERROR~;
        case IDENTIFIER:
            if (p.check_next(L_PAREN)) return p.call_stmt();
        case TYPE_KIND:
            p.diagnostics.error(PARSER, p.next.span, "TypeKind is not a user-declarable type.");
            return SRC_ERROR~;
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
    return p.push_stmt({ .kind = kind, .span = keyword.span });
}

fn StmtId? Parser.block_stmt(Parser* p, bool consume_end = true) {
    // io::printn("block_stmt");
    SourceSpan span = p.peek().span;
    p.consume(L_BRACE, "expected '{' to start block.")!;

    StmtIdList body;
    defer (catch err) body.free();
    while (!p.is_at_end() && !p.check(R_BRACE)) {
        StmtId id = p.statement()!;
        if (STMT_INVALID < id) body.push(id);
    }
    
    SourceSpan closing = p.consume(R_BRACE, "expected '}' for block.")!.span;
    span.end = closing.end;
    if (consume_end) p.consume_eol()!;

    Statement stmt = {
        .kind = BLOCK,
        .block_stmt = { body, closing },
        .span = span
    };
    return p.push_stmt(stmt);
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
    span.end = p.ast.statements[last_branch].span.end;
    return p.push_stmt({
        .kind = IF,
        .span = span,
        .if_stmt = { condition, then_branch, else_branch },
    });
}


//---------------------------------------------------------
fn StmtId? Parser.while_stmt(Parser* p) {
    Token keyword = p.advance()!;
    ExprId condition = keyword.kind == WHILE ? p.expression()! : EXPR_INVALID;
    StmtId body = p.block_stmt()!;
    SourceSpan span = keyword.span;
    span.end = p.ast.statements[body].span.end;
    return p.push_stmt({ .kind = WHILE, .span = span, .while_stmt = { .condition = condition, .body = body } });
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
    span.end = p.ast.statements[body].span.end;
    return p.push_stmt({
        .kind = FOR, .span = span,
        .for_stmt = { .binding = binding, .symbol_id = SYMBOL_INVALID, .source = source,
            .body = body, .pair = pair, .value_binding = value_binding, .value_symbol = SYMBOL_INVALID },
    });
}


//---------------------------------------------------------
fn bool Parser.plain_handler(Parser* p) {
    switch (p.next.text) {
        case "start": return p.check_next(L_BRACE);
        case "update":
        case "draw": return p.check_next(L_BRACE) || p.check_next(IF);
        case "every": return true;
        case "on": return !p.check_next(L_PAREN);
        default: return false;
    }
}


//---------------------------------------------------------
fn StmtId? Parser.handler_stmt(Parser* p) {
    p.match(AT)!;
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
                    p.diagnostics.error(PARSER, edge.span, "input condition must be pressed, released, or held.");
                    return SRC_ERROR~;
            }
            p.consume(L_PAREN, "expected '(' after the input condition.")!;
            if (!p.check(COLON)) {
                p.diagnostics.error(PARSER, p.next.span, "expected an enum input action.");
                return SRC_ERROR~;
            }
            Token action = p.enum_token()!;
            handler.action = input_action((String)action.text[1..]);
            if (handler.action == INVALID) {
                p.diagnostics.error(PARSER, action.span, "unknown input action.");
                return SRC_ERROR~;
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
            String help;
			if (id.text == "init") help = "Did you mean `start`?";
			p.diagnostics.report_parser_expected_handler_kind(id, help);
            return SRC_ERROR~;
    }

    ExprId guard = EXPR_INVALID;
    if (p.match(IF)!) guard = p.expression()!;
    if (!p.check(L_BRACE)) {
        p.diagnostics.report_parser_expected_lbrace_for_handler(p.peek());
        return SRC_ERROR~;
    }

    handler.body = p.block_stmt()!;
    if (guard != EXPR_INVALID) {
        SourceSpan body_span = p.ast.statements[handler.body].span;
        StmtId guarded = p.push_stmt({
            .kind = IF, .span = body_span, .if_stmt = { guard, handler.body, STMT_INVALID },
        });
        StmtIdList statements;
        statements.push(guarded);
        handler.body = p.push_stmt({ .kind = BLOCK, .span = body_span, .block_stmt = { .body = statements } });
    }
    return p.push_stmt({ .kind = HANDLER, .span = id.span, .handler_stmt = handler });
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
        if (!p.check_any_basic_type()) {
            p.diagnostics.report_parser_consume_error(p.next.span, "expected child type.");
            return SRC_ERROR~;
        }
        child = p.parse_type()!;
        p.consume(GREATER, "expected '>' after child type.")!;
    }

    span.end = p.previous.span.end;

    Expression expr = {
        .kind = TYPE,
        .span = span,
        .type_expr = {
            .family = family,
            .child = child,
            .matrix = matrix,
        },
    };
    return p.push_expr(expr);
    
}

//---------------------------------------------------------
fn StmtId? Parser.var_declaration_stmt(Parser* p) {
    SourceSpan span = p.peek().span;
    
    bool is_const = p.match(CONST)!;
    bool is_static = !is_const && p.match(STATIC)!;
    bool inferred = !is_const && !is_static && p.match(AUTO)!;
    if (!inferred && !p.check_any_basic_type()) {
        p.diagnostics.report_parser_consume_error(p.peek().span, is_static
            ? "expected an explicit static type." : "expected an explicit constant type.");
        return SRC_ERROR~;
    }
    ExprId type = inferred ? EXPR_INVALID : p.parse_type()!;
    bool reference = !inferred && p.match(AMPERSAND)!;
    if (reference && (is_const || is_static)) {
        p.diagnostics.error(PARSER, span, "reference bindings are only allowed as locals and parameters.");
        return SRC_ERROR~;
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
        p.consume(COMMA, "Expected ',' after identifier.")!;
    }

    // get initializers
    if (inferred && !p.check(EQUAL)) {
        p.diagnostics.error(PARSER, span, "auto requires an initializer.");
        return SRC_ERROR~;
    }
    if (reference && !p.check(EQUAL)) {
        p.diagnostics.error(PARSER, span, "a reference requires an initializer.");
        return SRC_ERROR~;
    }
    if (is_const && !p.check(EQUAL)) {
        p.diagnostics.report_parser_consume_error(p.peek().span, "expected a constant initializer.");
        return SRC_ERROR~;
    }

    if (p.match(EQUAL)!) {
        while (true) {
            ExprId expr = p.expression()!;
            exprs.push(expr);
            if (p.at_statement_end()) break;
            p.consume(COMMA, "Expected ',' or EOL after expression.")!;
        }    
    }
    
    span.end = p.previous.span.end;

    p.consume_eol()!;

    if (!exprs.is_empty() && ids.len() != exprs.len()) {
        p.diagnostics.report_parser_assignment_count_mismatch(span);
        return SRC_ERROR~;
    }
    
    Statement stmt = {
        .kind = is_const ? CONST : (is_static ? STATIC_DECL_GROUP : VAR_DECL_GROUP),
        .var_decl_group_stmt = {
            .type = type,
            .reference = reference,
            .ids = ids,
            .symbols = symbols,
            .exprs = exprs
    },
        .span = span,
    };
    return p.push_stmt(stmt);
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
    SourceSpan span = p.ast.expressions[first_target].span;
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

    span.end = p.previous.span.end;
    p.consume_eol()!;
    if (assign.targets.len() != assign.sources.len()) {
        p.diagnostics.report_parser_assignment_count_mismatch(span);
        return SRC_ERROR~;
    }

    StmtId id = p.push_stmt({
        .kind = ASSIGN,
        .assign_stmt = assign,
        .span = span,
    });
    return id;
}


//---------------------------------------------------------
fn StmtId? Parser.compound_assignment_stmt(Parser* p, ExprId target, TokenKind binary_op) {
    SourceSpan span = p.ast.expressions[target].span;
    
    Token op = p.advance()!;         // consume compound operator
    op.kind = binary_op;         // replace kind with non-compound kind

    ExprId source = p.expression()!;
    span.end = p.previous.span.end;
    p.consume_eol()!;

    return p.push_stmt({
        .kind = COMPOUND_ASSIGN,
        .span = span,
        .compound_assign_stmt = {
            .target = target,
            .op = op,
            .source = source,
            .result_type = TYPE_INVALID,
        },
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
    return p.push_stmt({ .kind = EXPRESSION, .expression = expr, .span = p.ast.expressions[expr].span });
}


//---------------------------------------------------------
fn ExprId? Parser.expression(Parser* p, bool slice_selector = false) {
    ExprId expr = p.ternary(slice_selector)!;
    if (p.check(AMPERSAND)) {
        p.diagnostics.error(PARSER, p.next.span, "'&' marks a reference and cannot be used as a binary operator.");
        return SRC_ERROR~;
    }
    if (p.check(IN)) {
        p.diagnostics.error(PARSER, p.next.span, "use contains() to test membership.");
        return SRC_ERROR~;
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.ternary(Parser* p, bool slice_selector) {
    SourceSpan span = p.peek().span;
    ExprId condition = p.infix(slice_selector: slice_selector)!;
    if (!p.match(QUESTION)!) return condition;

    ExprId then_expr = p.ternary_arm()!;
    p.consume(COLON, "expected ':' after the true branch.")!;
    ExprId else_expr = p.ternary_arm()!;
    span.end = p.previous.span.end;
    return p.push_expr({
        .kind = TERNARY,
        .span = span,
        .ternary_expr = { condition, then_expr, else_expr },
    });
}


//---------------------------------------------------------
fn ExprId? Parser.ternary_arm(Parser* p) {
    if (p.check(L_BRACE)) {
        p.diagnostics.error(PARSER, p.next.span, "a ternary branch requires an expression in place of a brace block.");
        return SRC_ERROR~;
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
            p.diagnostics.error(PARSER, p.next.span, "range operators cannot be chained without parentheses.");
            return SRC_ERROR~;
        }

        Token op = p.advance()!;
        if (is_range) {
            lhs = p.range_tail(lhs, op, span, slice_selector)!;
            saw_range = true;
            continue;
        }

        // Raise the minimum for the right operand so equal-precedence operators associate left.
        ExprId rhs = p.infix(precedence + 1)!;
        span.end = p.previous.span.end;
        lhs = kind == OR || kind == AND
            ? p.new_logical_expr(span, lhs, op, rhs)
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
    span.end = p.previous.span.end;
    return p.push_expr({
        .kind = RANGE, .span = span,
        .range_expr = { .lo = lo, .hi = hi, .step = step, .inclusive = op.kind == RANGE_INCLUSIVE },
    });
}


//---------------------------------------------------------
fn ExprId? Parser.cast(Parser* p) {
    SourceSpan span = p.peek().span;
    ExprId expr = p.unary()!;
    while (p.match(AS)!) {
        if (!p.check_any_basic_type()) {
            p.diagnostics.report_parser_consume_error(p.peek().span, "expected a type after 'as'.");
            return SRC_ERROR~;
        }
        // Only list casts can have a type argument. A scalar cast can be followed by '<'.
        ExprId target = p.parse_type(p.check(VAR_LIST))!;
        span.end = p.ast.expressions[target].span.end;
        expr = p.new_cast_expr(span, expr, target);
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
        span.end = p.previous.span.end;
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//---------------------------------------------------------
fn ExprId? Parser.indexed(Parser* p) {
    SourceSpan span = p.peek().span;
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
                SourceSpan coordinate_span = p.ast.expressions[index].span;
                coordinate_span.end = p.previous.span.end;
                index = p.push_expr({ .kind = COORDINATE, .span = coordinate_span,
                    .coordinate_expr = { index, row } });
            }
            Token end = p.close_expression_delimiter(R_BRACKET, "expected ']' after index.")!;
            span.end = end.span.end;
            Expression* selector = &p.ast.expressions[index];
            if (selector.kind == RANGE) {
                expr = p.push_expr({ .kind = SLICE, .span = span,
                    .slice_expr = { .base = expr, .range = selector.range_expr } });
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
        return p.push_expr({ .kind = TYPE_VALUE, .span = p.ast.expressions[type].span,
            .type_inspection.subject = type });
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
        case PI: return p.new_pi_expr(p.advance()!);
        case TYPEOF:
            SourceSpan span = p.advance()!.span;
            p.expression_depth++;
            p.consume(L_PAREN, "expected '(' after typeof.")!;
            ExprId subject = p.expression()!;
            span.end = p.close_expression_delimiter(R_PAREN, "expected ')' after the inspected expression.")!.span.end;
            return p.push_expr({ .kind = TYPEOF, .span = span, .type_inspection.subject = subject });
        case L_PAREN:
            SourceSpan span = p.open_expression_delimiter()!.span;
            ExprId expr = p.expression()!;
            span.end = p.close_expression_delimiter(R_PAREN, "expected ')' after expression.")!.span.end;
            return p.new_group_expr(span, expr);
        case IDENTIFIER:
            if (p.check_namespace()!) return p.qualified_call();
            return p.check_next(L_PAREN) ? p.call_expr() : p.var_expr();
        default:
            p.diagnostics.report_parser_expected_expression(p.peek());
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
    return p.push_expr({ .kind = LIST_LITERAL, .span = span, .list_expr = { .items = items } });
}


//---------------------------------------------------------
fn ExprId? Parser.list_method(Parser* p, SourceSpan span, ExprId receiver) {
    Token name = p.consume(IDENTIFIER, "expected a method name after '.'.")!;
    List{CallArgument} args = p.call_arguments()!;
    Token end = p.previous;
    span.end = end.span.end;
    return p.push_expr({
        .kind = LIST_METHOD, .span = span, .list_method_expr = { .native_symbol = SYMBOL_INVALID, .receiver = receiver, .name = name, .args = args },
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
    p.advance()!;
    p.consume(COLON, "expected '::' after the namespace.")!;
    Token name = p.consume(IDENTIFIER, "expected a function name after the namespace.")!;
    String qualifier = family.text;
    while (p.namespace_separator(p.previous, p.next)) {
        qualifier = string::tformat("%s::%s", qualifier, name.text);
        p.advance()!;
        p.consume(COLON, "expected '::' after the namespace.")!;
        name = p.consume(IDENTIFIER, "expected a function name after the namespace.")!;
    }
    StorageWriteKind operation = collection_write_kind(name.text);
    bool mutates = qualifier == family.text && (family.kind == VAR_OBJ ? operation == INSERT_MEMBER :
        family.kind == VAR_LIST && operation != REPLACE && operation != INSERT_MEMBER);
    SourceSpan span = family.span;
    span.end = name.span.end;
    if (!mutates) {
        if (!p.check(L_PAREN)) {
            p.diagnostics.report_parser_consume_error(p.next.span, "expected '(' after the qualified function name.");
            return SRC_ERROR~;
        }
        List{CallArgument} args = p.call_arguments()!;
        span.end = p.previous.span.end;
        name.span.start = family.span.start;
        return p.push_expr({ .kind = CALL, .span = span,
            .call_expr = { .id = name, .qualifier = qualifier, .args = args } });
    }

    if (!p.check(L_PAREN)) {
        p.diagnostics.report_parser_consume_error(p.next.span, "expected '(' before collection function arguments.");
        return SRC_ERROR~;
    }
    List{CallArgument} args = p.call_arguments()!;
    defer (catch err) args.free();
    ExprId receiver = EXPR_INVALID;
    String receiver_name = collection_receiver_name(family.kind == VAR_OBJ);
    foreach (i, arg : args) {
        if (arg.name.text != receiver_name && (i != 0 || arg.name.text.len)) continue;
        Expression* marker = &p.ast.expressions[p.ast.ungroup(arg.value)];
        if (marker.kind != UNARY || marker.unary_expr.op.kind != AMPERSAND) {
            p.diagnostics.error(PARSER, marker.span, "an explicit reference argument is required.");
            return SRC_ERROR~;
        }
        receiver = marker.unary_expr.rhs;
        break;
    }
    span.end = p.previous.span.end;
    return p.push_expr({
        .kind = LIST_METHOD, .span = span,
        .list_method_expr = { .native_symbol = SYMBOL_INVALID, .namespace_kind = family.kind, .receiver = receiver, .name = name, .args = args },
    });
}


//---------------------------------------------------------
fn ExprId? Parser.enum_literal(Parser* p) => p.new_literal_expr(p.enum_token()!);


//---------------------------------------------------------
fn Token? Parser.enum_token(Parser* p) {
    Token literal = p.advance()!;
    Token name = p.peek();
    // a colon in primary position introduces an enum literal
    // this happens here instead of in the lexer so that ternary works without whitespace
    if (p.is_at_end() || name.span.start != literal.span.end ||
        !is_alpha(p.lexer.buffer.bytes[name.span.start])) {
        p.diagnostics.report_parser_consume_error(name.span, "expected an enum name directly after ':'.");
        return SRC_ERROR~;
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
    Expression expr = {
        .kind = CALL,
        .call_expr = { .id = id, .args = args },
        .span = id.span,
    };
    return p.push_expr(expr);
}


//---------------------------------------------------------
fn ExprId? Parser.var_expr(Parser* p) {
    Token id = p.advance()!;
    Expression expr = {
        .kind = VAR,
        .var_expr = { .id = id },
        .span = id.span,
    };
    return p.push_expr(expr);
}


//---------------------------------------------------------
fn StmtId Parser.push_stmt(Parser* p, Statement stmt) {
    p.ast.statements.push(stmt);
    return (ExprId)(p.ast.statements.len()-1);
}

//---------------------------------------------------------
fn ExprId Parser.push_expr(Parser* p, Expression expr) {
    p.ast.expressions.push(expr);
    return (ExprId)(p.ast.expressions.len()-1);
}


//---------------------------------------------------------
fn ExprId Parser.new_binary_expr(Parser* p, SourceSpan span, ExprId lhs, Token op, ExprId rhs) {
    return p.push_expr({
        .kind = BINARY,
        .binary_expr = { lhs, op, rhs },
        .span = span,
    });
}


//---------------------------------------------------------
fn ExprId Parser.new_cast_expr(Parser* p, SourceSpan span, ExprId expr, ExprId target) {
    return p.push_expr({
        .kind = CAST,
        .span = span,
        .cast_expr = { expr, target },
    });
}



//---------------------------------------------------------
fn ExprId Parser.new_group_expr(Parser* p, SourceSpan span, ExprId value) {
    return p.push_expr({
        .kind = GROUP,
        .span = span,
        .grouped = value,
    });
}


//---------------------------------------------------------
fn ExprId Parser.new_index_expr(Parser* p, SourceSpan span, ExprId expr, ExprId index) {
    return p.push_expr({
        .kind = INDEX,
        .span = span,
        .index_expr = { expr, index },
    });
}



//---------------------------------------------------------
fn ExprId Parser.new_literal_expr(Parser* p, Token value) {
    return p.push_expr({
        .kind = LITERAL,
        .literal = value,
        .span = value.span,
    });
}


//---------------------------------------------------------
fn ExprId Parser.new_logical_expr(Parser* p, SourceSpan span, ExprId lhs, Token op, ExprId rhs) {
    return p.push_expr({
        .kind = LOGICAL,
        .logical_expr = { lhs, op, rhs },
        .span = span,
    });
}


//---------------------------------------------------------
fn ExprId Parser.new_pi_expr(Parser* p, Token value) {
    return p.push_expr({
        .kind = PI,
        .span = value.span,
    });
}


//---------------------------------------------------------
fn ExprId Parser.new_unary_expr(Parser* p, Token op, ExprId rhs) {
    return p.push_expr({
        .kind = UNARY,
        .unary_expr = { op, rhs },
        .span = op.span,
    });
}