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
    self.resolve_stmt(global_block)!;

    // for (int s = 0; s < ast.statements.len(); s++) {
    //     self.resolve_stmt(s)!;
    // }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt(Resolver* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];
    switch (stmt.kind) {
        case BLOCK: self.resolve_block(stmt.data.block_stmt)!;
        case VAR_DECL_GROUP: self.resolve_var_decl_group(stmt.span, &stmt.data.var_decl_group_stmt)!;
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
fn void? Resolver.resolve_expr(Resolver* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    expr.symbol_id = SYMBOL_INVALID;
    
    switch (expr.kind) {
        case BINARY: return self.resolve_expr_binary(expr.data.binary_expr)!;
        case GROUP: return self.resolve_expr_group(expr.data.group_expr)!;
        case LITERAL: return;
        case PI: return;
        case UNARY: return self.resolve_expr_unary(expr.data.unary_expr)!;
        case VAR: return self.resolve_expr_var(idx)!;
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
fn void? Resolver.resolve_expr_group(Resolver* self, ExprGroup expr) {
    self.resolve_expr(expr.expr)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_unary(Resolver* self, ExprUnary expr) {
    self.resolve_expr(expr.rhs)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_var(Resolver* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    SourceSpan span = expr.span;
    String name = expr.data.var_expr.id;

    SymbolId id = self.table.lookup(name);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(expr.span, name);
        return SRC_ERROR~;
    }
    expr.symbol_id = id;    
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_var_decl_group(Resolver* self, SourceSpan span, StmtVarDeclGroup* stmt) {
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