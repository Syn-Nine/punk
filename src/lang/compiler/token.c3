//-----------------------------------------------------------------------------
// token enumeration and utilities
//-----------------------------------------------------------------------------
module punk;
import std::collections;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum TokenKind {
    // syntax
    AT, COMMA, QUESTION, COLON, DOT, RANGE, RANGE_INCLUSIVE, MINUS, PLUS, STAR, SLASH, HAT, PERCENT,
    PLUS_EQUAL, MINUS_EQUAL, STAR_EQUAL, SLASH_EQUAL, PERCENT_EQUAL, HAT_EQUAL,
    ARROW, L_PAREN, R_PAREN, L_BRACE, R_BRACE, L_BRACKET, R_BRACKET,
    BANG, EQUAL, GREATER, LESS, OR, AND,
    BANG_EQUAL, EQUAL_EQUAL, GREATER_EQUAL, LESS_EQUAL,
    IDENTIFIER, STRING, INTEGER, FLOAT, ENUM,
    
    // keywords
    AS,
    CONST, STATIC, AUTO, TYPEOF, TYPE_KIND,
    ELSE, FN, RETURN,
    IF,
    WHILE, FOR, IN, LOOP, BREAK, CONTINUE,
    FALSE, TRUE,
    PI,
    START, STOP,

    // types
    VAR_BOOL, VAR_ENUM, VAR_FLOAT, VAR_INT, VAR_LIST, VAR_OBJ, VAR_STRING, VAR_VAR,
    
    //
    EOL,
    EOF,
    INVALID,
}

alias TokenKindList = List{TokenKind};

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct Token {
    TokenKind kind;
    String text;
    SourceSpan span;
}


