//-----------------------------------------------------------------------------
// game code to token lexer
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct Lexer {
    Diagnostics* diagnostics;
    ByteBuffer buffer;
    int file;
    int current;
    int start;
    int line;
    HashMap{String,TokenKind} keywords;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void? Lexer.init(Lexer* lex, Diagnostics* diagnostics, ByteBuffer buffer) {
    lex.diagnostics = diagnostics;
    lex.buffer = buffer;
    lex.keywords["as"] = AS;
    lex.keywords["const"] = CONST;
    lex.keywords["if"] = IF;
    lex.keywords["while"] = WHILE;
    lex.keywords["for"] = FOR;
    lex.keywords["in"] = IN;
    lex.keywords["loop"] = LOOP;
    lex.keywords["break"] = BREAK;
    lex.keywords["continue"] = CONTINUE;
    lex.keywords["else"] = ELSE;
    lex.keywords["pi"] = PI;
    lex.keywords["true"] = TRUE;
    lex.keywords["false"] = FALSE;
    lex.keywords["start"] = START;
    lex.keywords["stop"] = STOP;
    lex.keywords["bool"] = VAR_BOOL;
    lex.keywords["enum"] = VAR_ENUM;
    lex.keywords["float"] = VAR_FLOAT;
    lex.keywords["int"] = VAR_INT;
    lex.keywords["list"] = VAR_LIST;
    lex.keywords["obj"] = VAR_OBJ;
    lex.keywords["string"] = VAR_STRING;
    lex.keywords["var"] = VAR_VAR;
    lex.line = 1;
}


//-----------------------------------------------------------------------------
fn bool is_alpha(char c) {
    return (c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || c == '_';
}


//-----------------------------------------------------------------------------
fn bool is_digit(char c) {
    return c >= '0' && c <= '9';
}


//-----------------------------------------------------------------------------
fn bool is_alpha_numeric(char c) {
    return is_alpha(c) || is_digit(c);
}


//-----------------------------------------------------------------------------
fn char Lexer.advance(Lexer* lex, int count = 1) {
    lex.current += count;
    return lex.buffer.bytes[lex.current - 1];
}


//-----------------------------------------------------------------------------
fn bool Lexer.is_at_end(Lexer* lex) {
    return lex.current >= lex.buffer.bytes.len;
}


//-----------------------------------------------------------------------------
fn bool Lexer.match(Lexer* lex, char c) {
    if (lex.is_at_end()) return false;
    if (lex.buffer.bytes[lex.current] != c) return false;
    lex.advance();
    return true;
}


//-----------------------------------------------------------------------------
fn char Lexer.peek(Lexer* lex) {
    if (lex.is_at_end()) return '\0';
    return lex.buffer.bytes[lex.current];
}


//-----------------------------------------------------------------------------
fn char Lexer.peek_next(Lexer* lex) {
    if (lex.current + 1 < (int)lex.buffer.bytes.len) return lex.buffer.bytes[lex.current + 1];
    return '\0';
}


//-----------------------------------------------------------------------------
fn Token Lexer.new_token(Lexer* lex, TokenKind kind) {
    String text = (String)lex.buffer.bytes[lex.start..lex.current-1];
    if (kind == FLOAT || kind == INTEGER) text = text.replace(mem, "_", ""); // don't save the underscores
    SourceSpan span = { lex.file, lex.line, lex.start, lex.current };
    return { kind, text, span };
}


//-----------------------------------------------------------------------------
fn Token? Lexer.decimal(Lexer* lex) {
    // consume . and continue
    lex.advance();
    lex.digits()!;
    return lex.new_token(FLOAT);
}


//-----------------------------------------------------------------------------
fn void? Lexer.digits(Lexer* lex) {
    while (!lex.is_at_end()) {
        char c = lex.peek();
        if (is_digit(c)) {
            lex.advance();
            continue;
        }
        if (c == '_') {
            if (!is_digit(lex.peek_next())) {
                SourceSpan span = {
                    .file_id = lex.file,
                    .line = lex.line,
                    .start = lex.current,
                    .end = lex.current + 1
                };
                lex.diagnostics.report_lexer_unexpected_character(span, c);
                return SRC_ERROR~;
            }
            lex.advance();
            continue;
        }
        break;
    }
}


//-----------------------------------------------------------------------------
fn Token Lexer.identifier(Lexer* lex) {
    while (is_alpha_numeric(lex.peek())) { lex.advance(); }
    String text = (String)lex.buffer.bytes[lex.start..lex.current-1];
    TokenKind? kind = lex.keywords[text];
    if (catch err = kind) return lex.new_token(IDENTIFIER);
    return lex.new_token(kind);
}


//-----------------------------------------------------------------------------
fn Token? Lexer.number(Lexer* lex) {
    lex.digits()!;
    if (lex.peek() == '.' && is_digit(lex.peek_next())) return lex.decimal()!;
    return lex.new_token(INTEGER);
}


//-----------------------------------------------------------------------------
fn bool is_whitespace(char c) {
    return c == ' ' || c == '\t' || c == '\r';
}


//-----------------------------------------------------------------------------
fn Token? Lexer.scan_block_comment(Lexer* lex) {
    bool saw_newline = false;
    int newline_start = lex.current;
    int comment_start = lex.start;
    int comment_line = lex.line;

    while (!lex.is_at_end()) {
        char c = lex.advance();
        if (c == '\n') {
            saw_newline = true;
            newline_start = lex.current - 1;
            lex.line++;
        }
        if (c == '*' && lex.peek() == '/') {
            lex.advance(); // consume slash
            if (saw_newline) {
                SourceSpan span = {
                    .file_id = lex.file,
                    .line = lex.line,
                    .start = newline_start,
                    .end = newline_start + 1
                };
                return { EOL, "\n", span };
            }
            lex.start = lex.current;
            return lex.scan_token()!; // keep going after /* ... */ on the same line
        }
    }

    SourceSpan span = {
        .file_id = lex.file,
        .line = comment_line,
        .start = comment_start,
        .end = lex.current
    };    
    lex.diagnostics.report_lexer_unexpected_end_of_file(span, "Did you forget a closing */?");
    return SRC_ERROR~;
}


// returns width of one valid UTF-8 scalar, or zero for malformed input
//-----------------------------------------------------------------------------
fn int Lexer.string_scalar_width(Lexer* lex) {
    int start = lex.current;
    uint lead = (uint)lex.buffer.bytes[start] & 0xff;
    if (lead <= 0x7f) return 1;

    int width;
    uint scalar;
    uint minimum;
    if (lead >= 0xc2 && lead <= 0xdf) {
        width = 2;
        scalar = lead & 0x1f;
        minimum = 0x80;
    } else if (lead >= 0xe0 && lead <= 0xef) {
        width = 3;
        scalar = lead & 0x0f;
        minimum = 0x800;
    } else if (lead >= 0xf0 && lead <= 0xf4) {
        width = 4;
        scalar = lead & 0x07;
        minimum = 0x10000;
    } else {
        return 0;
    }

    if (width > (int)lex.buffer.bytes.len - start) return 0;

    for (int i = 1; i < width; i++) {
        uint byte = (uint)lex.buffer.bytes[start + i] & 0xff;
        if (byte < 0x80 || byte > 0xbf) return 0;
        scalar = (scalar << 6) | (byte & 0x3f);
    }

    if (scalar < minimum || scalar > 0x10ffff) return 0;
    if (scalar >= 0xd800 && scalar <= 0xdfff) return 0;
    return width;
}


//-----------------------------------------------------------------------------
fn Token? Lexer.scan_string(Lexer* lex) {
    int opening_line = lex.line;
    int content_start = lex.current;

    while (!lex.is_at_end() && lex.peek() != '"') {
        int width = lex.string_scalar_width();
        if (width == 0) {
            SourceSpan span = { lex.file, lex.line, lex.current, lex.current + 1 };
            lex.diagnostics.report_lexer_invalid_utf8_sequence_in_string_literal(span);
            return SRC_ERROR~;
        }
        if (lex.peek() == '\n') lex.line++;
        lex.advance(width);
    }

    SourceSpan span = { lex.file, opening_line, lex.start, lex.current };
    if (lex.is_at_end()) {
        lex.diagnostics.report_lexer_unexpected_end_of_file(
            span, "Did you forget a closing \"?"
        );
        return SRC_ERROR~;
    }

    int content_end = lex.current; // byte offset of the closing quote
    lex.advance();

    String text = "";
    if (content_end > content_start) {
        text = (String)lex.buffer.bytes[content_start..content_end - 1];
    }
    span.end = span.start + (int)text.utf8_codepoints() + 2;

    return { STRING, text, span };
}


//-----------------------------------------------------------------------------
fn Token? Lexer.scan_token(Lexer* lex) {

    if (lex.is_at_end()) return lex.new_token(EOF);

    // strip whitespace
    char c = '\0';
    do { c = lex.advance(); }
    while (!lex.is_at_end() && is_whitespace(c));
    lex.start = lex.current-1;
    
    switch (c) {
        case '@': return lex.new_token(AT);
        case ',': return lex.new_token(COMMA);
        case '(': return lex.new_token(L_PAREN);
        case ')': return lex.new_token(R_PAREN);
        case '{': return lex.new_token(L_BRACE);
        case '}': return lex.new_token(R_BRACE);
        case '[': return lex.new_token(L_BRACKET);
        case ']': return lex.new_token(R_BRACKET);
        case ';': return lex.new_token(EOL);
        case '+': return lex.match('=') ? lex.new_token(PLUS_EQUAL)    : lex.new_token(PLUS);
        case '-': return lex.match('=') ? lex.new_token(MINUS_EQUAL)   : lex.new_token(MINUS);
        case '*': return lex.match('=') ? lex.new_token(STAR_EQUAL)    : lex.new_token(STAR);
        case '^': return lex.match('=') ? lex.new_token(HAT_EQUAL)     : lex.new_token(HAT);
        case '%': return lex.match('=') ? lex.new_token(PERCENT_EQUAL) : lex.new_token(PERCENT);
        case '=': return lex.match('=') ? lex.new_token(EQUAL_EQUAL)   : lex.new_token(EQUAL);
        case '!': return lex.match('=') ? lex.new_token(BANG_EQUAL)    : lex.new_token(BANG);
        case '<': return lex.match('=') ? lex.new_token(LESS_EQUAL)    : lex.new_token(LESS);
        case '>': return lex.match('=') ? lex.new_token(GREATER_EQUAL) : lex.new_token(GREATER);
        case '?': return lex.new_token(QUESTION);
        case ':': return lex.new_token(COLON);
        case '.':
            if (lex.match('.')) return lex.new_token(lex.match('=') ? RANGE_INCLUSIVE : RANGE);
            return is_digit(lex.peek()) ? lex.decimal() : lex.new_token(DOT);
        case '&':
            if (lex.match('&')) return lex.new_token(AND);
            nextcase default;
        case '|':
            if (lex.match('|')) return lex.new_token(OR);
            nextcase default;
        case '\n': 
            lex.line++;
            return lex.new_token(EOL);
        
        case '/':
            if (lex.match('/')) {
                while (!lex.is_at_end() && lex.peek() != '\n') {
                    lex.advance();
                }
                lex.start = lex.current;
                return lex.scan_token()!;
            }
            if (lex.match('*')) {
                return lex.scan_block_comment()!;
            }
            return lex.match('=') ? lex.new_token(SLASH_EQUAL) : lex.new_token(SLASH);

        case '"': return lex.scan_string();

        default:
            if (is_digit(c)) {
                return lex.number()!;
            }
            else if (is_alpha(c)) {
                return lex.identifier();
            }

            // unexpected character
            SourceSpan span = {
                .file_id = 0,
                .line = lex.line,
                .start = lex.start,
                .end = lex.current
            };
            lex.diagnostics.report_lexer_unexpected_character(span, c);
            return SRC_ERROR~;
    }
   
}