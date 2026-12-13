//-----------------------------------------------------------------------------
// resolves expression names to symbol table and types to type table
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


struct Resolver {
    Ast* ast;
    Diagnostics* diagnostics;
    SymbolTable table;
    bool in_global;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void Resolver.destroy(Resolver* self) {
    self.table.destroy();
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve(Resolver* self, Ast* ast, Diagnostics* diagnostics, StmtId global_block) {
    self.ast = ast;
    self.diagnostics = diagnostics;

    self.diagnostics.info("Resolving Symbols");

    self.table.init();
    self.in_global = true;

    // global block
    self.resolve_stmt(global_block)!;

    // handler blocks
    for (int s = 0; s < ast.statements.len(); s++) {
        if (ast.statements[s].kind == HANDLER) {
            self.resolve_handler(s)!;
        }
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_handler(Resolver* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].data.handler_stmt;    
    self.resolve_stmt(stmt.body)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt(Resolver* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];

    switch (stmt.kind) {
        case BLOCK: self.resolve_block(stmt.data.block_stmt)!;
        case CALL: self.resolve_stmt_call(stmt.data.call_stmt)!;
        case EXPRESSION: self.resolve_expr(stmt.data.expr_stmt.expr)!;
        case VAR_DECL_GROUP: self.resolve_stmt_var_decl_group(stmt.span, &stmt.data.var_decl_group_stmt)!;
        default:
            self.diagnostics.report_resolver_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_block(Resolver* self, StmtBlock stmt) {
    foreach (s : stmt.body) {
        self.resolve_stmt(s)!;
    }    
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_call(Resolver* self, StmtCall stmt) {
    // resolve symbol of function
    
    // does symbol exist
    SymbolId id = self.table.lookup(stmt.id.text);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(stmt.id);
        return SRC_ERROR~;
    }

    // is it a function?
    Symbol*? sym = self.table.get_symbol_by_ref(id);
    if (catch err = sym) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(stmt.id);
        return SRC_ERROR~;
    }
    if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
        self.diagnostics.report_symbol_symbol_is_not_callable(stmt.id);
        return SRC_ERROR~;
    }

    stmt.symbol_id = id;
    
    // resolve symbols in arguments
    foreach (a : stmt.args) {
        self.resolve_expr(a)!;
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_var_decl_group(Resolver* self, SourceSpan span, StmtVarDeclGroup* stmt) {
    // resolve initializers
    foreach (e : stmt.exprs) {
        self.resolve_expr(e)!;
    }

    // resolve targets
    for (int i = 0; i < stmt.ids.len(); i++) {
        Token* t = &stmt.ids[i];
        SymbolDeclareResult result = self.table.declare(
            t.text,
            self.in_global ? GLOBAL_VAR : LOCAL_VAR,
            span
        );

        if (result.success) {
            stmt.symbols[i] = result.id;
        }
        else {
            switch (result.status) {
                case SHADOWS_CONSTANT: 
                    self.diagnostics.report_resolver_attempted_to_shadow_constant(*t);
                case SHADOWS_FUNCTION: 
                    self.diagnostics.report_resolver_attempted_to_shadow_function(*t);
                default:
                    self.diagnostics.report_resolver_failed_to_declare_var(*t);
            }
            return SRC_ERROR~;
        }
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr(Resolver* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    
    switch (expr.kind) {
        case BINARY: return self.resolve_expr_binary(expr.data.binary_expr)!;
        case CALL: return self.resolve_expr_call(expr.data.call_expr)!;
        case GROUP: return self.resolve_expr(expr.data.group_expr.expr)!;
        case LITERAL: return;
        case PI: return;
        case UNARY: return self.resolve_expr(expr.data.unary_expr.rhs)!;
        case VAR: return self.resolve_expr_var(expr.data.var_expr)!;
        default:
            self.diagnostics.report_resolver_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_binary(Resolver* self, ExprBinary expr) {
    self.resolve_expr(expr.lhs)!;
    self.resolve_expr(expr.rhs)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_call(Resolver* self, ExprCall expr) {
    // resolve symbol of function
    
    // does symbol exist
    SymbolId id = self.table.lookup(expr.id.text);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(expr.id);
        return SRC_ERROR~;
    }

    // is it a function?
    Symbol*? sym = self.table.get_symbol_by_ref(id);
    if (catch err = sym) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(expr.id);
        return SRC_ERROR~;
    }
    if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
        self.diagnostics.report_symbol_symbol_is_not_callable(expr.id);
        return SRC_ERROR~;
    }

    expr.symbol_id = id;
    
    // resolve symbols in arguments
    foreach (a : expr.args) {
        self.resolve_expr(a)!;
    }
}



//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_var(Resolver* self, ExprVar expr) {
    SymbolId id = self.table.lookup(expr.id.text);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(expr.id);
        return SRC_ERROR~;
    }
    expr.symbol_id = id;
}

