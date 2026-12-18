//-----------------------------------------------------------------------------
// data structures to hold statements
//-----------------------------------------------------------------------------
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
    CALL,
    CONST,
    CONTINUE,
    EXPRESSION,
    FORMAT,
    FUNCTION,
    HANDLER,
    IF,
    INDEX_ASSIGN,
    RETURN,
    VAR_DECL_GROUP,
    WHILE,
}

enum HandlerKind : int {
    ENTRY,
    EVERY,
    ON,
    START,
    TEST,
    UPDATE,
}


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct StmtBlock {
    StmtIdList body;
}

struct StmtCall {
    Token id;
    ExprIdList args;
    SymbolId symbol_id;
}

struct StmtExpr {
    ExprId expr;
}

struct StmtHandler {
    HandlerKind kind;
    StmtId body;
    ExprId guard;
    String name;
    String test_name;
    bool has_guard;
}

struct StmtVarDeclGroup {
    ExprId type;
    List{Token} ids;
    List{SymbolId} symbols;
    List{ExprId} exprs;
}

struct StmtAssign {
    List{Token} targets;
    List{SymbolId} symbols;
    ExprIdList sources;
}

struct StmtIndexAssign {
    ExprId target;
    ExprId source;
}

struct StmtCompoundAssign {
    Token target;
    SymbolId symbol_id;
    Token op;
    ExprId source;
    TypeId result_type; // type after the binary operation.
}

struct StmtIf {
    ExprId condition;
    StmtId then_branch;
    StmtId else_branch;
}

struct StmtWhile {
    ExprId condition;
    ExprId post;
    StmtId body;
}

union StmtData {
    StmtAssign assign_stmt;
    StmtIndexAssign index_assign_stmt;
    StmtCompoundAssign compound_assign_stmt;
    StmtBlock block_stmt;
    StmtCall call_stmt;
    StmtExpr expr_stmt;
    StmtHandler handler_stmt;
    StmtVarDeclGroup   var_decl_group_stmt;
    StmtIf if_stmt;
    StmtWhile while_stmt;
}

struct Statement {
    StmtKind kind;
    StmtData data;
    SourceSpan span;
}

