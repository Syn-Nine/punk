//---------------------------------------------------------
// game code to token lexer
//---------------------------------------------------------
module punk;
import std::io;
import std::core::string::conv;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Lexer {
    Diagnostics* diagnostics;
    ByteBuffer buffer;
    int file;
    int current;
    int start;
    int line;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn void Lexer.init(Lexer* lex, Diagnostics* diagnostics, ByteBuffer buffer, int file_id = 0) {
    lex.file = file_id;
    lex.diagnostics = diagnostics;
    lex.buffer = buffer;
    lex.line = 1;
}


//---------------------------------------------------------
fn bool is_alpha(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}


//---------------------------------------------------------
fn bool is_digit(char c) {
    return c >= '0' && c <= '9';
}


//---------------------------------------------------------
fn bool is_alpha_numeric(char c) {
    return is_alpha(c) || is_digit(c);
}


//---------------------------------------------------------
fn char Lexer.advance(Lexer* lex, int count = 1) {
    lex.current += count;
    return lex.buffer.bytes[lex.current - 1];
}


//---------------------------------------------------------
fn bool Lexer.is_at_end(Lexer* lex) {
    return lex.current >= lex.buffer.bytes.len;
}


//---------------------------------------------------------
fn bool Lexer.match(Lexer* lex, char c) {
    if (lex.is_at_end()) return false;
    if (lex.buffer.bytes[lex.current] != c) return false;
    lex.advance();
    return true;
}


//---------------------------------------------------------
fn char Lexer.peek(Lexer* lex) {
    if (lex.is_at_end()) return '\0';
    return lex.buffer.bytes[lex.current];
}


//---------------------------------------------------------
fn char Lexer.peek_next(Lexer* lex) {
    if (lex.current + 1 < (int)lex.buffer.bytes.len) return lex.buffer.bytes[lex.current + 1];
    return '\0';
}


//---------------------------------------------------------
fn Token Lexer.new_token(Lexer* lex, TokenKind kind) {
    String text = (String)lex.buffer.bytes[lex.start..lex.current-1];
    if ((kind == FLOAT || kind == INTEGER) && text.contains_char('_')) {
        text = text.treplace("_", "");
    }
    SourceSpan span = { lex.file, lex.line, lex.start, lex.current };
    return { kind, text, span };
}


//---------------------------------------------------------
fn void? Lexer.digits(Lexer* lex) {
    while (true) {
        char c = lex.peek();
        if (!is_digit(c) && c != '_') break;
        if (c == '_' && !is_digit(lex.peek_next())) {
            SourceSpan span = { lex.file, lex.line, lex.current, lex.current + 1 };
            lex.diagnostics.report_lexer_unexpected_character(span, c);
            return SRC_ERROR~;
        }
        lex.current++;
    }
}


//---------------------------------------------------------
fn TokenKind keyword_kind(String text) {
    switch (text) {
        case "fn": return FN;
        case "return": return RETURN;
        case "as": return AS;
        case "static": return STATIC;
        case "auto": return AUTO;
        case "typeof": return TYPEOF;
        case "TypeKind": return TYPE_KIND;
        case "const": return CONST;
        case "if": return IF;
        case "while": return WHILE;
        case "for": return FOR;
        case "in": return IN;
        case "loop": return LOOP;
        case "break": return BREAK;
        case "continue": return CONTINUE;
        case "restart": return RESTART;
        case "stop": return STOP;
        case "quit": return QUIT;
        case "else": return ELSE;
        case "pi": return PI;
        case "true": return TRUE;
        case "false": return FALSE;
        case "start": return START;
        case "bool": return VAR_BOOL;
        case "enum": return VAR_ENUM;
        case "float": return VAR_FLOAT;
        case "int": return VAR_INT;
        case "vec2": case "vec3": case "vec4":
        case "ivec2": case "ivec3": case "ivec4":
        case "mat": return VAR_VECTOR;
        case "list": return VAR_LIST;
        case "obj": return VAR_OBJ;
        case "string": return VAR_STRING;
        case "var": return VAR_VAR;
        default: return IDENTIFIER;
    }
}

fn Token Lexer.identifier(Lexer* lex) {
    while (is_alpha_numeric(lex.peek())) lex.current++;
    Token token = lex.new_token(IDENTIFIER);
    token.kind = keyword_kind(token.text);
    return token;
}


//---------------------------------------------------------
fn Token? Lexer.number(Lexer* lex, bool fractional = false) {
    if (!fractional) {
        lex.digits()!;
        if (lex.peek() != '.' || !is_digit(lex.peek_next())) return lex.new_token(INTEGER);
    }
    lex.advance();
    lex.digits()!;
    return lex.new_token(FLOAT);
}


//---------------------------------------------------------
fn bool is_whitespace(char c) {
    return c == ' ' || c == '\t' || c == '\r';
}


//---------------------------------------------------------
fn Token? Lexer.scan_block_comment(Lexer* lex) {
    int newline_start = -1;
    int comment_start = lex.start;
    int comment_line = lex.line;

    while (!lex.is_at_end()) {
        char c = lex.advance();
        if (c == '\n') {
            newline_start = lex.current - 1;
            lex.line++;
        }
        if (c == '*' && lex.peek() == '/') {
            lex.advance(); // consume slash
            if (newline_start < 0) return { .kind = INVALID };
            return { EOL, "\n", { lex.file, lex.line - 1, newline_start, newline_start + 1 } };
        }
    }

    SourceSpan span = { lex.file, comment_line, comment_start, lex.current };
    lex.diagnostics.report_lexer_unexpected_end_of_file(span, "Did you forget a closing */?");
    return SRC_ERROR~;
}


// returns the width of a valid non-ASCII UTF-8 scalar, or zero for malformed input.
//---------------------------------------------------------
fn int Lexer.string_scalar_width(Lexer* lex) {
    sz width = (sz)(lex.buffer.bytes.len - lex.current);
    if (catch err = conv::utf8_to_char32(lex.buffer.bytes.ptr + lex.current, &width)) return 0;
    return (int)width;
}


//---------------------------------------------------------
fn Token? Lexer.scan_string(Lexer* lex) {
    int opening_line = lex.line;
    int content_start = lex.current;

    while (!lex.is_at_end()) {
        char c = lex.buffer.bytes[lex.current];
        if (c == '"') break;
        if (c == '\\' && (lex.peek_next() == '\\' || lex.peek_next() == '"')) {
            lex.current += 2;
            continue;
        }
        int width = c <= 0x7f ? 1 : lex.string_scalar_width();
        if (width == 0) {
            SourceSpan span = { lex.file, lex.line, lex.current, lex.current + 1 };
            lex.diagnostics.report_lexer_invalid_utf8_sequence_in_string_literal(span);
            return SRC_ERROR~;
        }
        if (c == '\n') lex.line++;
        lex.current += width;
    }

    SourceSpan span = { lex.file, opening_line, lex.start, lex.current };
    if (lex.is_at_end()) {
        lex.diagnostics.report_lexer_unexpected_end_of_file(
            span, "Did you forget a closing \"?"
        );
        return SRC_ERROR~;
    }

    String text = (String)lex.buffer.bytes[content_start : lex.current - content_start];
    lex.current++; // closing quote
    span.end = lex.current;

    return { STRING, text, span };
}


//---------------------------------------------------------
struct OperatorToken {
    TokenKind bare;
    TokenKind assigned; // Zero for missing entries, INVALID for operators without an '=' form.
}

const OperatorToken[128] OPERATORS = {
    ['@'] = { AT, INVALID },
    [','] = { COMMA, INVALID },
    ['('] = { L_PAREN, INVALID },
    [')'] = { R_PAREN, INVALID },
    ['{'] = { L_BRACE, INVALID },
    ['}'] = { R_BRACE, INVALID },
    ['['] = { L_BRACKET, INVALID },
    [']'] = { R_BRACKET, INVALID },
    [';'] = { EOL, INVALID },
    ['+'] = { PLUS, PLUS_EQUAL },
    ['*'] = { STAR, STAR_EQUAL },
    ['^'] = { HAT, HAT_EQUAL },
    ['%'] = { PERCENT, PERCENT_EQUAL },
    ['='] = { EQUAL, EQUAL_EQUAL },
    ['!'] = { BANG, BANG_EQUAL },
    ['<'] = { LESS, LESS_EQUAL },
    ['>'] = { GREATER, GREATER_EQUAL },
    ['?'] = { QUESTION, INVALID },
    [':'] = { COLON, INVALID },
};

fn Token? Lexer.scan_token(Lexer* lex, bool skip_newlines = false) {
    while (true) {
        if (lex.is_at_end()) return { EOF, "", { lex.file, lex.line, lex.current, lex.current } };

        // strip whitespace
        char c = '\0';
        do { c = lex.advance(); }
        while (!lex.is_at_end() && is_whitespace(c));
        lex.start = lex.current-1;

        switch (c) {
            case '-':
                if (lex.match('>')) return lex.new_token(ARROW);
                return lex.new_token(lex.match('=') ? MINUS_EQUAL : MINUS);
            case '.':
                if (lex.match('.')) return lex.new_token(lex.match('=') ? RANGE_INCLUSIVE : RANGE);
                return is_digit(lex.peek()) ? lex.number(fractional: true) : lex.new_token(DOT);
            case '&':
                return lex.new_token(lex.match('&') ? AND : AMPERSAND);
            case '|':
                if (lex.match('|')) return lex.new_token(OR);
                nextcase default;
            case '\n':
                Token newline = lex.new_token(EOL);
                lex.line++;
                if (skip_newlines) continue;
                return newline;

            case '/':
                if (lex.match('/')) {
                    while (!lex.is_at_end() && lex.peek() != '\n') lex.advance();
                    lex.start = lex.current;
                    continue;
                }
                if (lex.match('*')) {
                    Token separator = lex.scan_block_comment()!;
                    if (!skip_newlines && separator.kind == EOL) return separator;
                    lex.start = lex.current;
                    continue;
                }
                return lex.new_token(lex.match('=') ? SLASH_EQUAL : SLASH);

            case '"': return lex.scan_string();

            default:
                if (is_digit(c)) return lex.number();
                if (is_alpha(c)) return lex.identifier();
                if (c < OPERATORS.len) {
                    OperatorToken op = OPERATORS[c];
                    // The zero-initialized entries have no assigned token.
                    if (op.assigned != TokenKind.AT) {
                        return lex.new_token(op.assigned != INVALID && lex.match('=') ? op.assigned : op.bare);
                    }
                }

                // unexpected character
                SourceSpan span = { lex.file, lex.line, lex.start, lex.current };
                lex.diagnostics.report_lexer_unexpected_character(span, c);
                return SRC_ERROR~;
        }
    }
}
