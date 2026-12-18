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
    ProgramImage* image;
    SymbolTable table;
    StmtId storage_root;
    bool in_global;
    bool in_nested_block;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void Resolver.destroy(Resolver* self) {
    self.table.destroy();
}


//-----------------------------------------------------------------------------
fn void Resolver.init(Resolver* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
    self.table.init();
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve(Resolver* self, Ast* ast, ProgramImage* image, StmtId global_block) {
    self.ast = ast;
    self.image = image;

    self.diagnostics.info("Resolving Symbols");

    self.in_global = true;

    // global block
    self.storage_root = global_block;
    self.table.init_storage(self.storage_root);
    self.resolve_stmt(global_block)!;

    self.in_global = false;

    // handler blocks
    for (int s = 0; s < ast.statements.len(); s++) {
        if (ast.statements[s].kind == HANDLER) {
            self.storage_root = s;
            self.table.init_storage(self.storage_root);
            self.resolve_handler(s)!;
        }
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_handler(Resolver* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].data.handler_stmt;
    self.table.enter_scope();
    defer self.table.leave_scope()!!;
    self.resolve_block(&self.ast.statements[stmt.body].data.block_stmt)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt(Resolver* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];

    switch (stmt.kind) {
        case BLOCK:
            if (self.in_global) {
                self.resolve_block(&stmt.data.block_stmt)!;
            } else {
                self.resolve_nested_block(&stmt.data.block_stmt)!;
            }
        case IF: self.resolve_stmt_if(&stmt.data.if_stmt)!;
        case CALL: self.resolve_call(stmt.data.call_stmt.id, stmt.data.call_stmt.args, &stmt.data.call_stmt.symbol_id)!;
        case EXPRESSION: self.resolve_expr(stmt.data.expr_stmt.expr)!;
        case INDEX_ASSIGN: self.resolve_stmt_index_assign(&stmt.data.index_assign_stmt)!;
        case ASSIGN: self.resolve_stmt_assign(&stmt.data.assign_stmt)!;
        case COMPOUND_ASSIGN: self.resolve_smt_compound_assign(&stmt.data.compound_assign_stmt)!;
        case CONST: nextcase;
        case VAR_DECL_GROUP:
            self.resolve_stmt_var_decl_group(stmt.span, &stmt.data.var_decl_group_stmt, stmt.kind == CONST)!;
        default:
            self.diagnostics.report_resolver_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_block(Resolver* self, StmtBlock* stmt) {
    foreach (s : stmt.body) {
        self.resolve_stmt(s)!;
    }    
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_nested_block(Resolver* self, StmtBlock* stmt) {
    bool prev_nested = self.in_nested_block;
    self.in_nested_block = true;
    self.table.enter_scope();
    defer {
        self.table.leave_scope()!!;
        self.in_nested_block = prev_nested;
    }
    self.resolve_block(stmt)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_call(Resolver* self, Token name, ExprIdList args, SymbolId* sym_id) {
    // resolve symbol of function
    
    // does symbol exist
    SymbolId id = self.table.lookup(name.text);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(name);
        return SRC_ERROR~;
    }

    // is it a function?
    Symbol*? sym = self.table.get_symbol_by_ref(id);
    if (catch err = sym) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(name);
        return SRC_ERROR~;
    }
    if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
        self.diagnostics.report_symbol_symbol_is_not_callable(name);
        return SRC_ERROR~;
    }

    *sym_id = id;
    
    // resolve symbols in arguments
    foreach (a : args) {
        self.resolve_expr(a)!;
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_if(Resolver* self, StmtIf* stmt) {
    self.resolve_expr(stmt.condition)!;
    self.resolve_stmt(stmt.then_branch)!;
    if (stmt.else_branch != STMT_INVALID) self.resolve_stmt(stmt.else_branch)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_index_assign(Resolver* self, StmtIndexAssign* stmt) {
    self.resolve_expr(stmt.source)!;
    self.resolve_expr(stmt.target)!;
}



//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_assign(Resolver* self, StmtAssign* stmt) {
    // resolve sources
    foreach (source : stmt.sources) {
        self.resolve_expr(source)!;
    }

    // resolve targets
    foreach (i, target : stmt.targets) {
        self.resolve_expr_var(target, &stmt.symbols[i])!;
    }
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_smt_compound_assign(Resolver* self, StmtCompoundAssign* stmt) {
    self.resolve_expr(stmt.source)!;
    self.resolve_expr_var(stmt.target, &stmt.symbol_id)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_stmt_var_decl_group(Resolver* self, SourceSpan span, StmtVarDeclGroup* stmt, bool is_const) {
    // resolve initializers
    foreach (e : stmt.exprs) {
        self.resolve_expr(e)!;
    }

    // resolve targets
    for (int i = 0; i < stmt.ids.len(); i++) {
        Token* t = &stmt.ids[i];

        // make storage slots if variables are not constants
        StorageId storage_id = STORAGE_INVALID;
        if (!is_const) {
            storage_id = self.table.make_storage(
                self.in_global ? GLOBAL_SLOT : FRAME_SLOT, self.storage_root
            );
        }
    
        SymbolDeclareResult result = self.table.declare(
            t.text,
            is_const ? CONSTANT : (self.in_global ? GLOBAL_VAR : LOCAL_VAR),
            span,
            storage_id,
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
        case BINARY: return self.resolve_expr_binary(&expr.data.binary_expr)!;
        case TERNARY: return self.resolve_expr_ternary(&expr.data.ternary_expr)!;
        case LOGICAL: return self.resolve_expr_logical(&expr.data.logical_expr)!;
        case CALL: return self.resolve_call(expr.data.call_expr.id, expr.data.call_expr.args, &expr.data.call_expr.symbol_id)!;
        case CAST: return self.resolve_expr(expr.data.cast_expr.value)!;
        case INDEX: return self.resolve_expr_index(&expr.data.index_expr)!;
        case GROUP: return self.resolve_expr(expr.data.group_expr.expr)!;
        case LITERAL: return;
        case PI: return;
        case UNARY: return self.resolve_expr(expr.data.unary_expr.rhs)!;
        case VAR: return self.resolve_expr_var(expr.data.var_expr.id, &expr.data.var_expr.symbol_id)!;
        default:
            self.diagnostics.report_resolver_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_binary(Resolver* self, ExprBinary* expr) {
    self.resolve_expr(expr.lhs)!;
    self.resolve_expr(expr.rhs)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_index(Resolver* self, ExprIndex* expr) {
    self.resolve_expr(expr.base)!;
    self.resolve_expr(expr.index)!;
}



//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_logical(Resolver* self, ExprLogical* expr) {
    self.resolve_expr(expr.lhs)!;
    self.resolve_expr(expr.rhs)!;
}


//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_ternary(Resolver* self, ExprTernary* expr) {
    self.resolve_expr(expr.condition)!;
    self.resolve_expr(expr.then_expr)!;
    return self.resolve_expr(expr.else_expr)!;
}

//-----------------------------------------------------------------------------
fn void? Resolver.resolve_expr_var(Resolver* self, Token name, SymbolId* sym_id) {
    SymbolId id = self.table.lookup(name.text);
    // io::printfn("resolver looking up: %s = %d", expr.id.text, id);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(name);
        return SRC_ERROR~;
    }
    *sym_id = id;
}

