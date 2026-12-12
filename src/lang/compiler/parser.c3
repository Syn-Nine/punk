//-----------------------------------------------------------------------------
// parser to build AST
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct Parser {
    Lexer lexer;
    Token next;
    Token next_next;
    Token previous;
    Ast* ast;
    Diagnostics* diagnostics;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn Token? Parser.advance(Parser* p) {
    p.previous = p.next;
    p.next = p.next_next;
    p.next_next = p.lexer.scan_token()!;
    return p.previous;
}


//-----------------------------------------------------------------------------
fn bool Parser.check(Parser* p, TokenKind kind) {
    return p.next.kind == kind;
}


//-----------------------------------------------------------------------------
fn bool? Parser.match(Parser* p, TokenKind kind) {
    if (p.is_at_end()) return false;
    if (!p.check(kind)) return false;
    p.advance()!;
    return true;
}


//-----------------------------------------------------------------------------
fn bool Parser.check_any(Parser* p, TokenKind... kinds) {
    foreach (k : kinds) {
        if (p.next.kind == k) return true;
    }
    return false;
}


//-----------------------------------------------------------------------------
fn bool Parser.check_next(Parser* p, TokenKind kind) {
    return p.next_next.kind == kind;
}


//-----------------------------------------------------------------------------
fn Token? Parser.consume(Parser* p, TokenKind kind, String message) {
    if (p.next.kind != kind) {
        p.diagnostics.report_parser_consume_error(p.next.span, message);
        return SRC_ERROR~;
    }
    return p.advance()!;
}


//-----------------------------------------------------------------------------
fn void? Parser.consume_eol(Parser* p) {
    if (p.is_at_end()) return;
    p.consume(EOL, "expected end of line.")!;
}


//-----------------------------------------------------------------------------
fn void? Parser.init(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer) {
    p.diagnostics = diagnostics;
    p.lexer.init(diagnostics, buffer)!;
    p.next = p.lexer.scan_token()!;
    p.next_next = p.lexer.scan_token()!;
    p.ast = ast;
}


//-----------------------------------------------------------------------------
fn bool Parser.is_at_end(Parser* p) {
    return p.peek().kind == EOF;
}


//-----------------------------------------------------------------------------
fn Token Parser.peek(Parser* p) {
    return p.next;
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.parse_module(Parser* p, Ast* ast, Diagnostics* diagnostics, ByteBuffer buffer) {
    diagnostics.info("Parsing Module");
    p.init(ast, diagnostics, buffer)!;
    
    SourceSpan span = p.next.span;
    StmtIdList global;
    while (!p.is_at_end()) {
        StmtId id = p.statement()!;
        if (-1 == id) continue;
        StmtKind kind = ast.statements[(sz)id].kind;
        if (kind == CONST || kind == VAR_DECLARATION) global.push(id);
    }

    span.end = p.previous.span.end;
    Statement stmt = {
        .kind = BLOCK,
        .data = { .block_stmt = { global }},
        .span = span,
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.statement(Parser* p) {

    if (p.match(EOL)!) return -1; // skip blank lines
    if (p.is_at_end()) return -1; // nothing to do

    // io::printfn("statement: %s", p.peek().kind);
    if (p.check(L_BRACE)) return p.block_stmt()!;
    if (p.check(AT)) return p.handler_stmt()!;
    if (p.check(IDENTIFIER) && p.check_next(L_PAREN)) return p.call_stmt()!;
    // if (p.check(CONST)) return p.const_stmt()!;
    if (p.check_any(TokenKind.VAR_BOOL, TokenKind.VAR_INT, TokenKind.VAR_FLOAT)) return p.var_declaration_stmt()!;

    return p.expr_stmt();
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.block_stmt(Parser* p) {
    // io::printn("block_stmt");
    SourceSpan span = p.peek().span;
    p.advance()!; // consume '{'

    StmtIdList body;
    while (!p.is_at_end() && !p.check(R_BRACE)) {
        StmtId id = p.statement()!;
        if (-1 < id) body.push(id);
    }
    
    span.end = p.peek().span.end;
    p.consume(R_BRACE, "expected '}' for block.")!;
    p.consume_eol()!;

    Statement stmt = {
        .kind = BLOCK,
        .data = { .block_stmt = { body }},
        .span = span
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.handler_stmt(Parser* p) {
    p.advance()!; // consume '@'
    Token id = p.advance()!;
    HandlerKind kind;
    
    Token test_name = { .kind = INVALID };
    switch (id.text) {
        case "entry":  kind = ENTRY;
        case "every":  kind = EVERY;
        case "on":     kind = ON;
        case "start":  kind = START;
        case "test":
            kind = TEST;
            test_name = p.consume(STRING, "expected name for test case.")!;
        case "update": kind = UPDATE;
            
        default:
            p.diagnostics.report_parser_expected_handler_kind(id);
            return SRC_ERROR~;
    }
        
    if (!p.check(L_BRACE)) {
        p.diagnostics.report_parser_expected_lbrace_for_handler(p.peek());
        return SRC_ERROR~;
    }
    
    StmtId body = p.statement()!;
    Statement stmt = {
        .kind = HANDLER,
        .data = {
            .handler_stmt = {
                .kind = kind,
                .body = body,
                .name = id.text,
                .test_name = test_name.text
            }
        },
        .span = id.span
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.call_stmt(Parser* p) {
    Token id = p.advance()!;
    p.advance()!; // consume '('
    ExprIdList params;
    if (!p.check(R_PAREN)) {
        while (true) {
            params.push(p.expression()!);
            if (p.check(R_PAREN)) break;
            p.consume(COMMA, "expected ',' after parameter.")!;
        }
    }
    
    p.consume(R_PAREN, "expected ')' after expression.")!;
    p.consume_eol()!;
    Statement stmt = {
        .kind = CALL_NATIVE,
        .data = { .call_native_stmt = { .id = id.text, .params = params } },
        .span = id.span,
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
// fn void? Parser.const_stmt(Parser* p) {
//     // io::printn("const_stmt");
//     Token prev = p.advance()!;
// }


//-----------------------------------------------------------------------------
fn StmtId? Parser.var_declaration_stmt(Parser* p) {
    SourceSpan span = p.peek().span;
    Token type = p.advance()!;
    Token id = p.consume(IDENTIFIER, "expected identifier.")!;
    ExprId expr = -1;
    if (p.match(EQUAL)!) expr = p.expression()!;
    span.end = p.ast.expressions[expr].span.end;
    p.consume_eol()!;
    
    Statement stmt = {
        .kind = VAR_DECLARATION,
        .data = { .var_decl_stmt = { .type = type, .id = id, .expr = expr }},
        .span = span,
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
fn StmtId? Parser.expr_stmt(Parser* p) {
    // io::printn("expr_stmt");
    ExprId expr = p.expression()!;
    Statement stmt = {
        .kind = EXPRESSION,
        .data = { .expr_stmt = { expr } },
        .span = p.ast.expressions[expr].span
    };
    return p.push_stmt(stmt);
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.expression(Parser* p) {
    // io::printn("expression");
    return p.addition()!;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.addition(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.multiplication()!;
    while (p.check_any(TokenKind.PLUS, TokenKind.MINUS)) {
        Token op = p.advance()!;
        ExprId rhs = p.multiplication()!;
        span.end = p.previous.span.end;
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.multiplication(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.power()!;
    while (p.check_any(TokenKind.STAR, TokenKind.SLASH)) {
        Token op = p.advance()!;
        ExprId rhs = p.power()!;
        span.end = p.previous.span.end;
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.power(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.modulus()!;
    while (p.check(HAT)) {
        Token op = p.advance()!;
        ExprId rhs = p.modulus()!;
        span.end = p.previous.span.end;
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.modulus(Parser* p) {
    SourceSpan span = p.next.span;
    ExprId expr = p.unary()!;
    while (p.check(PERCENT)) {
        Token op = p.advance()!;
        ExprId rhs = p.unary()!;
        span.end = p.previous.span.end;
        expr = p.new_binary_expr(span, expr, op, rhs);
    }
    return expr;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.unary(Parser* p) {
    SourceSpan span = p.next.span;
    if (p.check_any(TokenKind.BANG, TokenKind.MINUS)) {
        Token op = p.advance()!;
        ExprId rhs = p.unary()!;
        return p.new_unary_expr(op, rhs);
    }
    return p.primary();
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.primary(Parser* p) {
    // io::printn("primary");
    
    if (p.check(INTEGER) || p.check(FLOAT) || p.check(STRING) || p.check(ENUM)) {
        return p.new_literal_expr(p.advance()!);
    }

    if (p.check(PI)) {
        return p.new_pi_expr(p.advance()!);
    }

    if (p.check(L_PAREN)) {
        Token lparen = p.advance()!; // consume '('
        ExprId expr = p.expression()!;
        Token rparen = p.consume(R_PAREN, "expected ')' after expression.")!;
        SourceSpan span = lparen.span;
        span.end = rparen.span.end;
        return p.new_group_expr(span, expr);
    }

    if (p.check(IDENTIFIER) && p.check_next(L_PAREN)) return p.call_expr()!;


    p.diagnostics.report_parser_expected_expression(p.peek());
    return SRC_ERROR~;
}


//-----------------------------------------------------------------------------
fn ExprId? Parser.call_expr(Parser* p) {
    Token id = p.advance()!;
    p.advance()!; // consume '('
    ExprIdList params;
    if (!p.check(R_PAREN)) {
        while (true) {
            params.push(p.expression()!);
            if (p.check(R_PAREN)) break;
            p.consume(COMMA, "expected ',' after parameter.")!;
        }
    }
    
    p.consume(R_PAREN, "expected ')' after expression.")!;
    Expression expr = {
        .kind = CALL_NATIVE,
        .data = { .call_native_expr = { .id = id.text, .params = params } },
        .span = id.span,
    };
    return p.push_expr(expr);
}


//-----------------------------------------------------------------------------
fn StmtId Parser.push_stmt(Parser* p, Statement stmt) {
    p.ast.statements.push(stmt);
    return (ExprId)(p.ast.statements.len()-1);
}

//-----------------------------------------------------------------------------
fn ExprId Parser.push_expr(Parser* p, Expression expr) {
    p.ast.expressions.push(expr);
    return (ExprId)(p.ast.expressions.len()-1);
}


//-----------------------------------------------------------------------------
fn ExprId Parser.new_binary_expr(Parser* p, SourceSpan span, ExprId lhs, Token op, ExprId rhs) {
    Expression expr = {
        .kind = BINARY,
        .data = { .binary_expr = { lhs, op, rhs } },
        .span = span,
    };
    return p.push_expr(expr);
}


//-----------------------------------------------------------------------------
fn ExprId Parser.new_group_expr(Parser* p, SourceSpan span, ExprId value) {
    Expression expr = {
        .kind = GROUP,
        .data = { .group_expr = { .expr = value } },
    };
    return p.push_expr(expr);
}


//-----------------------------------------------------------------------------
fn ExprId Parser.new_literal_expr(Parser* p, Token value) {
    Expression expr = {
        .kind = LITERAL,
        .data = { .literal_expr = { value } },
        .span = value.span,
    };
    return p.push_expr(expr);
}


//-----------------------------------------------------------------------------
fn ExprId Parser.new_pi_expr(Parser* p, Token value) {
    Expression expr = {
        .kind = PI,
        .span = value.span,
    };
    return p.push_expr(expr);
}


//-----------------------------------------------------------------------------
fn ExprId Parser.new_unary_expr(Parser* p, Token op, ExprId rhs) {
    Expression expr = {
        .kind = UNARY,
        .data = { .unary_expr = { op, rhs } },
        .span = op.span,
    };
    return p.push_expr(expr);
}