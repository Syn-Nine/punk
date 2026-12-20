//---------------------------------------------------------
// data structures to hold statements
//---------------------------------------------------------
module punk;
import std::collections;

alias StmtId = int;
const StmtId STMT_INVALID = -1;
alias StmtIdList = List{StmtId};

enum StmtKind : int {
    ASSIGN,
    COMPOUND_ASSIGN,
    BLOCK,
    BREAK,
    CONST,
    CONTINUE,
    RESTART,
    STOP,
    QUIT,
    EXPRESSION,
    FOR,
    FORMAT,
    FUNCTION,
    HANDLER,
    IF,
    RETURN,
    VAR_DECL_GROUP, STATIC_DECL_GROUP,
    WHILE,
}

enum HandlerKind : int {
    ENTRY,
    EVERY,
    ON,
    START,
    TEST,
    UPDATE,
    DRAW,
}


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct StmtBlock {
    StmtIdList body;
    SourceSpan closing;
}

struct StmtHandler {
    HandlerKind kind;
    StmtId body;
    ExprId period;
    long period_ns;
    String name;
    String test_name;
    InputAction action;
    InputEdge input_edge;
}

struct StmtVarDeclGroup {
    bool reference;
    ExprId type;
    List{Token} ids;
    List{SymbolId} symbols;
    List{ExprId} exprs;
}

struct StmtAssign {
    ExprIdList targets;
    ExprIdList sources;
}

struct StmtCompoundAssign {
    ExprId target;
    Token op;
    ExprId source;
    TypeId result_type; // type after the binary operation.
}

struct StmtIf {
    ExprId condition;
    StmtId then_branch;
    StmtId else_branch;
}

struct LoopBorrows {
    sz start;
    sz count;
}

struct StmtWhile {
    ExprId condition;
    StmtId body;
    LoopBorrows borrows;
}

struct StmtFor {
    Token value_binding;
    SymbolId value_symbol;
    bool pair;
    Token binding;
    SymbolId symbol_id;
    ExprId source;
    StmtId body;
    LoopBorrows borrows;
}

struct FunctionParameter {
    bool reference;
    Token name;
    ExprId type;
    ExprId default_value;
    SymbolId symbol;
}

struct StmtFunction {
    Token name;
    List{FunctionParameter} params;
    StmtIdList object_callees;
    ExprId result;
    StmtId body;
    SymbolId symbol;
}

struct Statement {
    StmtKind kind;
    union {
        StmtFunction function_stmt;
        ExprId return_expr;
        StmtFor for_stmt;
        StmtAssign assign_stmt;
        StmtCompoundAssign compound_assign_stmt;
        StmtBlock block_stmt;
        ExprId expression;
        StmtHandler handler_stmt;
        StmtVarDeclGroup   var_decl_group_stmt;
        StmtIf if_stmt;
        StmtWhile while_stmt;
    }
    SourceSpan span;
}

