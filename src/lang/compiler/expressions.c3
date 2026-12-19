//---------------------------------------------------------
// data for expressions
//---------------------------------------------------------
module punk;
import std::collections;

alias ExprId = int;
const ExprId EXPR_INVALID = -1;
alias ExprIdList = List{ExprId};

//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

enum ExprKind : int {
    BINARY, LOGICAL, LITERAL, UNARY, GROUP, VAR,
    CALL, CAST, INDEX, LIST_LITERAL, LIST_METHOD, PI, RANGE, SLICE, TERNARY, TYPE, TYPEOF, TYPE_VALUE,
    NOOP, OBJECT_LITERAL, COORDINATE,
}



//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct ExprBinary {
    ExprId lhs;
    Token op;
    ExprId rhs;
}

struct CallArgument {
    TypeId reference_type;
    Token name;
    ExprId value;
    int parameter;
}

struct ExprCall {
    Token id;
    String qualifier;
    List{CallArgument} args;
    SymbolId symbol_id;
}

struct ExprCast {
    ExprId value;
    ExprId target;
}

struct ExprCoordinate {
    ExprId column;
    ExprId row;
}

struct ExprIndex {
    ExprId base;
    ExprId index;
}

struct ExprGroup {
    ExprId expr;
}

struct ObjectField {
    Token name;
    ExprId annotation;
    ExprId value;
    TypeId type_id;
}

struct ExprObject {
    List{ObjectField} fields;
}

struct ExprList {
    ExprIdList items;
}

struct ExprListMethod {
    SymbolId native_symbol;
    TokenKind namespace_kind;
    ExprId receiver;
    Token name;
    List{CallArgument} args;
    ExprId[2] operands;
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
    ExprId step;
    bool inclusive;
}

struct ExprSlice {
    ExprId base;
    ExprRange range;
}

struct ExprTernary {
    ExprId condition;
    ExprId then_expr;
    ExprId else_expr;
}

struct ExprType {
    Token family;
    ExprId child;
    MatrixShape matrix;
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

struct Expression {
    int shape;
    ExprKind kind;
    union {
        ExprObject object_expr;
        ExprTypeInspection type_inspection;
        ExprBinary binary_expr;
        ExprCall call_expr;
        ExprCast cast_expr;
        ExprIndex index_expr;
        ExprCoordinate coordinate_expr;
        ExprGroup group_expr;
        ExprLiteral literal_expr;
        ExprList list_expr;
        ExprListMethod list_method_expr;
        ExprLogical logical_expr;
        ExprUnary unary_expr;
        ExprRange range_expr;
        ExprSlice slice_expr;
        ExprTernary ternary_expr;
        ExprType type_expr;
        ExprVar var_expr;
    }
    SourceSpan span;
    TypeId type_id;
}


