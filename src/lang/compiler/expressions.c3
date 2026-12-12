//-----------------------------------------------------------------------------
// data for expressions
//-----------------------------------------------------------------------------
module punk;
import std::collections;

alias ExprId = int;
const ExprId EXPR_INVALID = -1;
alias ExprIdList = List{ExprId};

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum ExprKind : int {
    BINARY, LOGICAL, LITERAL, UNARY, GROUP, VAR,
    CALL_NATIVE, PI, TYPE,
    NOOP,
}



//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct ExprBinary {
    ExprId lhs;
    Token op;
    ExprId rhs;
}

struct ExprCallNative {
    String id;
    ExprIdList params;
}

struct ExprGroup {
    ExprId expr;
}

struct ExprLiteral {
    Token value;
}

struct ExprLogical {
    ExprId lhs;
    ExprId rhs;
    Token op;
}

struct ExprType {
    Token family;
    String full_name;
    ExprId child;
}

struct ExprUnary {
    Token op;
    ExprId rhs;
}

struct ExprVar {
    String id;
}

union ExprData {
    ExprBinary binary_expr;
    ExprCallNative call_native_expr;
    ExprGroup group_expr;
    ExprLiteral literal_expr;
    ExprLogical logical_expr;
    ExprUnary unary_expr;
    ExprType type_expr;
    ExprVar var_expr;
}

struct Expression {
    ExprKind kind;
    ExprData data;
    SourceSpan span;
    SymbolId symbol_id;
    TypeId    type_id;
}


