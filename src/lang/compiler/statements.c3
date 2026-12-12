//-----------------------------------------------------------------------------
// data structures to hold statements
//-----------------------------------------------------------------------------
module punk;
import std::collections;

alias StmtId = int;
const StmtId STMT_INVALID = -1;
alias StmtIdList = List{StmtId};

enum StmtKind : int {
    BLOCK,
    BREAK,
    CALL_NATIVE,
    CALL_FN,
    CONST,
    CONTINUE,
    EXPRESSION,
    FORMAT,
    FUNCTION,
    HANDLER,
    IF,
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

struct StmtCallNative {
    String id;
    ExprIdList params;
}

struct StmtConst {
    Token id;
    ExprId expr;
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

struct StmtWhile {
    ExprId condition;
    ExprId post;
    StmtId body;
}

union StmtData {
    StmtBlock block_stmt;
    StmtCallNative call_native_stmt;
    StmtConst const_stmt;
    StmtExpr expr_stmt;
    StmtHandler handler_stmt;
    StmtVarDeclGroup   var_decl_group_stmt;
    StmtWhile while_stmt;
}

struct Statement {
    StmtKind kind;
    StmtData data;
    SourceSpan span;
    TypeId type_id;
}

