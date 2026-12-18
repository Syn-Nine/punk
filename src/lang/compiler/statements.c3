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

struct StmtWhile {
    ExprId condition;
    StmtId body;
}

struct StmtFor {
    Token value_binding;
    SymbolId value_symbol;
    bool pair;
    Token binding;
    SymbolId symbol_id;
    ExprId source;
    StmtId body;
}

struct FunctionParameter {
    Token name;
    ExprId type;
    SymbolId symbol;
}

struct StmtFunction {
    Token name;
    List{FunctionParameter} params;
    ExprId result;
    StmtId body;
    SymbolId symbol;
}

union StmtData {
    StmtFunction function_stmt;
    ExprId return_expr;
    StmtFor for_stmt;
    StmtAssign assign_stmt;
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

