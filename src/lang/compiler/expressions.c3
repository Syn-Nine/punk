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
    CALL, CAST, INDEX, LIST_LITERAL, LIST_METHOD, PI, RANGE, TERNARY, TYPE, TYPEOF, TYPE_VALUE,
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

struct ExprCall {
    Token id;
    ExprIdList args;
    SymbolId symbol_id;
}

struct ExprCast {
    ExprId value;
    Token target;
}

struct ExprIndex {
    ExprId base;
    ExprId index;
}

struct ExprGroup {
    ExprId expr;
}

struct ExprList {
    ExprIdList items;
}

struct ExprListMethod {
    ExprId receiver;
    Token name;
    ExprIdList args;
}

struct ExprLiteral {
    Token value;
}

struct ExprLogical {
    ExprId lhs;
    Token op;
    ExprId rhs;
}

struct ExprRange {
    ExprId lo;
    ExprId hi;
    bool inclusive;
}

struct ExprTernary {
    ExprId condition;
    ExprId then_expr;
    ExprId else_expr;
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
    Token id;
    SymbolId symbol_id;
}

struct ExprTypeInspection {
    ExprId subject;
    TypeId inspected;
}

union ExprData {
    ExprTypeInspection type_inspection;
    ExprBinary binary_expr;
    ExprCall call_expr;
    ExprCast cast_expr;
    ExprIndex index_expr;
    ExprGroup group_expr;
    ExprLiteral literal_expr;
    ExprList list_expr;
    ExprListMethod list_method_expr;
    ExprLogical logical_expr;
    ExprUnary unary_expr;
    ExprRange range_expr;
    ExprTernary ternary_expr;
    ExprType type_expr;
    ExprVar var_expr;
}

struct Expression {
    ExprKind kind;
    ExprData data;
    SourceSpan span;
    TypeId type_id;
}


