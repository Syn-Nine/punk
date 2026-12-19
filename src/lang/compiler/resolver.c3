//---------------------------------------------------------
// resolves expression names to symbol table and types to type table
//---------------------------------------------------------
module punk;
import std::collections;
import std::io;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


struct Resolver {
    Ast* ast;
    Diagnostics* diagnostics;
    ProgramImage* image;
    SymbolTable table;
    StmtId storage_root;
    StmtId global_root;
    bool in_global;
    bool in_nested_block;
    bool inspecting_type;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn void Resolver.destroy(Resolver* self) {
    self.table.destroy();
}


//---------------------------------------------------------
fn void Resolver.init(Resolver* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
    self.table.init();
}


//---------------------------------------------------------
fn void? Resolver.resolve(Resolver* self, Ast* ast, ProgramImage* image, StmtId global_block) {
    self.ast = ast;
    self.image = image;

    self.diagnostics.info("Resolving Symbols");

    foreach (id, &stmt : ast.statements) {
        if (stmt.kind == FUNCTION) self.declare_function((StmtId)id, &stmt.data.function_stmt)!;
    }

    self.in_global = true;

    // global block
    self.global_root = global_block;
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
        } else if (ast.statements[s].kind == FUNCTION) {
            self.resolve_function(s)!;
        }
    }
}


//---------------------------------------------------------
fn void Resolver.leave_scope(Resolver* self, SourceSpan span) {
    if (catch err = self.table.leave_scope()) {
        self.diagnostics.error(RESOLVER, span, "cannot leave the current symbol scope.");
    }
}


//---------------------------------------------------------
fn void? Resolver.resolve_handler(Resolver* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].data.handler_stmt;
    if (stmt.kind == EVERY) self.resolve_expr(stmt.period)!;
    self.table.enter_scope();
    defer self.leave_scope(self.ast.statements[idx].span);
    self.resolve_block(&self.ast.statements[stmt.body].data.block_stmt)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_stmt(Resolver* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];

    switch (stmt.kind) {
        case BLOCK:
            if (self.in_global) {
                self.resolve_block(&stmt.data.block_stmt)!;
            } else {
                self.resolve_nested_block(&stmt.data.block_stmt)!;
            }
        case RETURN:
            if (stmt.data.return_expr != EXPR_INVALID) self.resolve_expr(stmt.data.return_expr)!;
        case IF: self.resolve_stmt_if(&stmt.data.if_stmt)!;
        case WHILE:
            StmtWhile* loop_stmt = &stmt.data.while_stmt;
            loop_stmt.borrows.start = self.ast.borrowed_roots.len();
            if (loop_stmt.condition != EXPR_INVALID) self.resolve_expr(loop_stmt.condition)!;
            self.resolve_stmt(loop_stmt.body)!;
            loop_stmt.borrows.count = self.ast.borrowed_roots.len() - loop_stmt.borrows.start;
        case FOR: self.resolve_for(&stmt.data.for_stmt)!;
        case BREAK:
        case CONTINUE: return;
        case CALL: self.resolve_call(stmt.data.call_stmt.id, stmt.data.call_stmt.args, &stmt.data.call_stmt.symbol_id)!;
        case EXPRESSION: self.resolve_expr(stmt.data.expr_stmt.expr)!;
        case ASSIGN: self.resolve_stmt_assign(&stmt.data.assign_stmt)!;
        case COMPOUND_ASSIGN: self.resolve_smt_compound_assign(&stmt.data.compound_assign_stmt)!;
        case CONST:
        case STATIC_DECL_GROUP:
        case VAR_DECL_GROUP:
            self.resolve_stmt_var_decl_group(stmt.span, &stmt.data.var_decl_group_stmt, stmt.kind)!;
        default:
            self.diagnostics.report_resolver_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Resolver.resolve_block(Resolver* self, StmtBlock* stmt) {
    foreach (s : stmt.body) {
        self.resolve_stmt(s)!;
    }    
}


//---------------------------------------------------------
fn void? Resolver.resolve_nested_block(Resolver* self, StmtBlock* stmt) {
    bool prev_nested = self.in_nested_block;
    self.in_nested_block = true;
    self.table.enter_scope();
    defer {
        self.leave_scope({});
        self.in_nested_block = prev_nested;
    }
    self.resolve_block(stmt)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_call(Resolver* self, Token name, List{CallArgument} args, SymbolId* sym_id,
    bool uses_result = false, String qualifier = "") {
    // resolve symbol of function
    
    if (qualifier.len) name.text = string::tformat("%s::%s", qualifier, name.text);
    SymbolId id = self.table.lookup(name.text);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(name);
        return SRC_ERROR~;
    }

    // is it a function?
    Symbol* sym = self.table.require_symbol(id, name, self.diagnostics)!;
    if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
        self.diagnostics.report_symbol_symbol_is_not_callable(name);
        return SRC_ERROR~;
    }

    *sym_id = id;
    Statement* caller = &self.ast.statements[self.storage_root];
    if (uses_result && caller.kind == FUNCTION && sym.kind == FUNCTION) {
        StmtId callee = sym.location.function_stmt;
        ExprId result = self.ast.statements[callee].data.function_stmt.result;
        if (result != EXPR_INVALID && self.ast.expressions[result].data.type_expr.family.kind == VAR_OBJ) {
            caller.data.function_stmt.object_callees.push(callee);
        }
    }

    // resolve symbols in arguments
    foreach (arg : args) self.resolve_expr(arg.value)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_stmt_if(Resolver* self, StmtIf* stmt) {
    self.resolve_expr(stmt.condition)!;
    self.resolve_stmt(stmt.then_branch)!;
    if (stmt.else_branch != STMT_INVALID) self.resolve_stmt(stmt.else_branch)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_stmt_assign(Resolver* self, StmtAssign* stmt) {
    // resolve sources
    foreach (source : stmt.sources) {
        self.resolve_expr(source)!;
    }

    // resolve targets
    foreach (target : stmt.targets) {
        self.resolve_expr(target)!;
    }
}


//---------------------------------------------------------
fn void? Resolver.resolve_smt_compound_assign(Resolver* self, StmtCompoundAssign* stmt) {
    self.resolve_expr(stmt.source)!;
    self.resolve_expr(stmt.target)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_stmt_var_decl_group(Resolver* self, SourceSpan span, StmtVarDeclGroup* stmt, StmtKind kind) {
    bool is_const = kind == CONST;
    bool is_static = kind == STATIC_DECL_GROUP;
    bool persistent = is_static || self.in_global;
    if (stmt.reference && persistent) {
        self.diagnostics.error(RESOLVER, span, "reference bindings are only allowed as locals and parameters.");
        return SRC_ERROR~;
    }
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
                persistent ? GLOBAL_SLOT : FRAME_SLOT, persistent ? self.global_root : self.storage_root
            );
        }
    
        SymbolDeclareResult result = self.table.declare(
            t.text,
            is_const ? CONSTANT : (is_static ? STATIC_VAR : (self.in_global ? GLOBAL_VAR : LOCAL_VAR)),
            span,
            storage_id,
        );

        if (result.success) {
            stmt.symbols[i] = result.id;
            self.table.symbols[result.id].reference = stmt.reference;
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


//---------------------------------------------------------
fn void? Resolver.resolve_for(Resolver* self, StmtFor* stmt) {
    self.resolve_expr(stmt.source)!;
    self.table.enter_scope();
    defer self.leave_scope(stmt.binding.span);
    StorageId slot = self.table.make_storage(FRAME_SLOT, self.storage_root);
    SymbolDeclareResult result = self.table.declare(stmt.binding.text, LOCAL_VAR, stmt.binding.span, slot);
    if (!result.success) {
        switch (result.status) {
            case SHADOWS_CONSTANT: self.diagnostics.report_resolver_attempted_to_shadow_constant(stmt.binding);
            case SHADOWS_FUNCTION: self.diagnostics.report_resolver_attempted_to_shadow_function(stmt.binding);
            default: self.diagnostics.report_resolver_failed_to_declare_var(stmt.binding);
        }
        return SRC_ERROR~;
    }
    stmt.symbol_id = result.id;
    if (stmt.pair) {
        Token name = stmt.value_binding;
        if (name.text == stmt.binding.text) {
            self.diagnostics.error(RESOLVER, name.span, "object loop bindings must have distinct names.");
            return SRC_ERROR~;
        }
        StorageId value_slot = self.table.make_storage(FRAME_SLOT, self.storage_root);
        SymbolDeclareResult declared = self.table.declare(name.text, LOCAL_VAR, name.span, value_slot);
        if (!declared.success) {
            self.diagnostics.report_resolver_failed_to_declare_var(name);
            return SRC_ERROR~;
        }
        stmt.value_symbol = declared.id;
    }
    stmt.borrows.start = self.ast.borrowed_roots.len();
    self.resolve_block(&self.ast.statements[stmt.body].data.block_stmt)!;
    stmt.borrows.count = self.ast.borrowed_roots.len() - stmt.borrows.start;
}



//---------------------------------------------------------
fn void? Resolver.resolve_expr(Resolver* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    
    switch (expr.kind) {
        case BINARY: return self.resolve_expr_binary(&expr.data.binary_expr)!;
        case RANGE: return self.resolve_range(expr.data.range_expr);
        case SLICE:
            self.resolve_expr(expr.data.slice_expr.base)!;
            return self.resolve_range(expr.data.slice_expr.range);
        case TERNARY: return self.resolve_expr_ternary(&expr.data.ternary_expr)!;
        case LOGICAL: return self.resolve_expr_logical(&expr.data.logical_expr)!;
        case CALL:
            return self.resolve_call(expr.data.call_expr.id, expr.data.call_expr.args,
                &expr.data.call_expr.symbol_id, true, expr.data.call_expr.qualifier);
        case CAST: return self.resolve_expr(expr.data.cast_expr.value)!;
        case TYPEOF:
            bool previous = self.inspecting_type;
            self.inspecting_type = true;
            defer self.inspecting_type = previous;
            return self.resolve_expr(expr.data.type_inspection.subject);
        case TYPE_VALUE: return;
        case OBJECT_LITERAL:
            foreach (field : expr.data.object_expr.fields) self.resolve_expr(field.value)!;
            return;
        case LIST_LITERAL:
            foreach (item : expr.data.list_expr.items) self.resolve_expr(item)!;
            return;
        case LIST_METHOD:
            ExprListMethod* method = &expr.data.list_method_expr;
            if (!method.qualified()) self.resolve_expr(method.receiver)!;
            foreach (arg : method.args) self.resolve_expr(arg.value)!;
            return;
        case COORDINATE:
            self.resolve_expr(expr.data.coordinate_expr.column)!;
            return self.resolve_expr(expr.data.coordinate_expr.row);
        case INDEX: return self.resolve_expr_index(&expr.data.index_expr)!;
        case GROUP: return self.resolve_expr(expr.data.group_expr.expr)!;
        case LITERAL: return;
        case PI: return;
        case UNARY:
            ExprUnary unary = expr.data.unary_expr;
            self.resolve_expr(unary.rhs)!;
            if (unary.op.kind == AMPERSAND && !self.inspecting_type) {
                Expression* root = &self.ast.expressions[self.ast.index_root(unary.rhs)];
                if (root.kind == VAR) self.ast.borrowed_roots.push(root.data.var_expr.symbol_id);
            }
            return;
        case VAR: return self.resolve_expr_var(expr.data.var_expr.id, &expr.data.var_expr.symbol_id)!;
        default:
            self.diagnostics.report_resolver_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//---------------------------------------------------------
fn void? Resolver.resolve_range(Resolver* self, ExprRange range) {
    foreach (id : (ExprId[3]) { range.lo, range.hi, range.step }) {
        if (id != EXPR_INVALID) self.resolve_expr(id)!;
    }
}


//---------------------------------------------------------
fn void? Resolver.resolve_expr_binary(Resolver* self, ExprBinary* expr) {
    self.resolve_expr(expr.lhs)!;
    self.resolve_expr(expr.rhs)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_expr_index(Resolver* self, ExprIndex* expr) {
    self.resolve_expr(expr.base)!;
    self.resolve_expr(expr.index)!;
}



//---------------------------------------------------------
fn void? Resolver.resolve_expr_logical(Resolver* self, ExprLogical* expr) {
    self.resolve_expr(expr.lhs)!;
    self.resolve_expr(expr.rhs)!;
}


//---------------------------------------------------------
fn void? Resolver.resolve_expr_ternary(Resolver* self, ExprTernary* expr) {
    self.resolve_expr(expr.condition)!;
    self.resolve_expr(expr.then_expr)!;
    return self.resolve_expr(expr.else_expr)!;
}

//---------------------------------------------------------
fn void? Resolver.resolve_expr_var(Resolver* self, Token name, SymbolId* sym_id) {
    SymbolId id = self.table.lookup(name.text);
    // io::printfn("resolver looking up: %s = %d", expr.id.text, id);
    if (id == SYMBOL_INVALID) {
        self.diagnostics.report_resolver_failed_to_resolve_identifier(name);
        return SRC_ERROR~;
    }
    *sym_id = id;
}

