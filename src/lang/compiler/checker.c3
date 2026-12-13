//-----------------------------------------------------------------------------
// checks expression type compatability
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


struct Checker {
    Ast* ast;
    Diagnostics* diagnostics;
    SymbolTable* symbols;
    TypeTable table;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void Checker.destroy(Checker* self) {
    self.table.destroy();
}


//-----------------------------------------------------------------------------
fn void? Checker.check(Checker* self, Ast* ast, Diagnostics* diagnostics, Resolver* resolver, StmtId global_block) {
    self.ast = ast;
    self.diagnostics = diagnostics;
    self.symbols = &resolver.table;

    self.diagnostics.info("Checking Type Compatability");

    // check global block
    self.check_stmt(global_block)!;

    // check handler blocks
    for (int s = 0; s < ast.statements.len(); s++) {
        if (ast.statements[s].kind == HANDLER) {
            self.check_handler(s)!;
        }
    }

    bool dump = false;

    if (dump) {
        io::printn("\nType Dump:");
        foreach (t : self.table.types) {
            io::printfn("%s, %s", t.kind, t.full_name);
        }

        io::printn("\nSymbol Dump:");
        foreach (t : self.symbols.symbols) {
            TypeId tid = t.type_id;
            String tname = self.table.types[tid].full_name;
            io::printfn("%s, %s, %s", tname, t.kind, t.name);
        }
    }
}


//-----------------------------------------------------------------------------
fn void? Checker.check_handler(Checker* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].data.handler_stmt;    
    self.check_stmt(stmt.body)!;
}


//-----------------------------------------------------------------------------
fn void? Checker.check_stmt(Checker* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];

    switch (stmt.kind) {
        case BLOCK: self.check_block(stmt.data.block_stmt)!;
        // case CALL: self.check_stmt_call(idx)!;
        case EXPRESSION: self.check_expr(stmt.data.expr_stmt.expr)!;
        case VAR_DECL_GROUP: self.check_var_decl_group(idx)!;
        default:
            self.diagnostics.report_checker_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Checker.check_block(Checker* self, StmtBlock stmt) {
    foreach (s : stmt.body) {
        self.check_stmt(s)!;
    }    
}


//-----------------------------------------------------------------------------
// fn void? Checker.check_stmt_call(Checker* self, StmtId idx) {
//     // check symbol of function
//     Statement* stmt = &self.ast.statements[idx];
//     StmtCall* call_stmt = &stmt.data.call_stmt;
//     String name = call_stmt.id.text;
//     SourceSpan span = call_stmt.id.span;

//     // does symbol exist
//     SymbolId id = self.table.lookup(name);
//     if (id == SYMBOL_INVALID) {
//         self.diagnostics.report_checker_failed_to_check_identifier(span, name);
//         return SRC_ERROR~;
//     }

//     // is it a function?
//     Symbol*? sym = self.table.get_symbol_by_ref(id);
//     if (catch err = sym) {
//         self.diagnostics.report_symbol_failed_to_get_symbol_ref(span);
//         return SRC_ERROR~;
//     }
//     if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
//         self.diagnostics.report_symbol_symbol_is_not_callable(span, name);
//         return SRC_ERROR~;
//     }

//     stmt.symbol_id = id;
    
//     // check symbols in arguments
//     foreach (a : call_stmt.args) {
//         self.check_expr(a)!;
//     }
// }



//-----------------------------------------------------------------------------
fn void? Checker.check_var_decl_group(Checker* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];
    StmtVarDeclGroup vdg = stmt.data.var_decl_group_stmt;

    // get target type
    TypeId tgt = self.check_expr(vdg.type)!;
    
    // get source types
    foreach (e : vdg.exprs) {
        TypeId src = self.check_expr(e)!;
        if (!self.can_coerce(src, tgt)) {
            Expression* expr = &self.ast.expressions[e];
            self.diagnostics.report_checker_assignment_has_incompatible_types(expr.span, self.table.types[tgt].full_name);
            return SRC_ERROR~;
        }
    }

    // update targets
    for (int i = 0; i < vdg.symbols.len(); i++) {
        Symbol*? sym = self.symbols.get_symbol_by_ref(vdg.symbols[i]);
        if (catch err = sym) {
            self.diagnostics.report_symbol_failed_to_get_symbol_ref(vdg.ids[i]);
            return SRC_ERROR~;
        }
        sym.type_id = tgt;
    }
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr(Checker* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    SourceSpan span = expr.span;
    TypeId type_id = TYPE_INVALID;
    
    switch (expr.kind) {
        case BINARY: type_id = self.check_expr_binary(span, expr.data.binary_expr)!;
        // case CALL: type_id = self.check_expr_call(idx)!;
        case GROUP: type_id = self.check_expr(expr.data.group_expr.expr)!;
        case LITERAL: type_id = self.check_expr_literal(expr.data.literal_expr)!;
        case PI: type_id = self.make_basic_type(span, FLOAT)!;
        case UNARY: type_id = self.check_expr(expr.data.unary_expr.rhs)!;
        case VAR: type_id = self.check_expr_var(expr.data.var_expr)!;
        case TYPE: type_id = self.check_expr_type(span, expr.data.type_expr)!;
        default:
            self.diagnostics.report_checker_unexpected_expression_kind(*expr);
            return IR_ERROR~;
    }
    
    expr.type_id = type_id;
    return type_id;
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr_binary(Checker* self, SourceSpan span, ExprBinary expr) {
    TypeId lhs_id = self.check_expr(expr.lhs)!;
    TypeId rhs_id = self.check_expr(expr.rhs)!;
    TypeKind kind = INVALID;

    Type* lhs = &self.table.types[lhs_id];
    Type* rhs = &self.table.types[rhs_id];

    if (lhs.kind == INT && rhs.kind == INT) kind = INT;
    if ((lhs.kind == INT && rhs.kind == FLOAT) ||
        (lhs.kind == FLOAT && rhs.kind == INT)) kind = FLOAT;
    if (lhs.kind == STRING && rhs.kind == STRING) kind = STRING;

    if (kind == INVALID) {
        self.diagnostics.report_checker_binary_has_incompatible_types(span, lhs.full_name, rhs.full_name);
        return SRC_ERROR~;
    }

    return self.make_basic_type(span, kind);
}



//-----------------------------------------------------------------------------
// fn void? Checker.check_expr_call(Checker* self, ExprId idx) {
//     // check symbol of function
//     Expression* expr = &self.ast.expressions[idx];
//     ExprCall* call_expr = &expr.data.call_expr;
//     String name = call_expr.id.text;
//     SourceSpan span = call_expr.id.span;

//     // does symbol exist
//     SymbolId id = self.table.lookup(name);
//     if (id == SYMBOL_INVALID) {
//         self.diagnostics.report_checker_failed_to_check_identifier(span, name);
//         return SRC_ERROR~;
//     }

//     // is it a function?
//     Symbol*? sym = self.table.get_symbol_by_ref(id);
//     if (catch err = sym) {
//         self.diagnostics.report_symbol_failed_to_get_symbol_ref(span);
//         return SRC_ERROR~;
//     }
//     if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
//         self.diagnostics.report_symbol_symbol_is_not_callable(span, name);
//         return SRC_ERROR~;
//     }

//     expr.symbol_id = id;
    
//     // check symbols in arguments
//     foreach (a : call_expr.args) {
//         self.check_expr(a)!;
//     }
// }


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr_literal(Checker* self, ExprLiteral expr) {
    
    TypeKind kind;
    switch (expr.value.kind) {
        case FALSE: nextcase;
        case TRUE: kind = BOOL;
        case ENUM: kind = ENUM;
        case FLOAT: kind = FLOAT;
        case INTEGER: kind = INT;
        case STRING: kind = STRING;
        default:
            self.diagnostics.report_checker_type_not_recognized(expr.value);
            return SRC_ERROR~;
    }

    return self.make_basic_type(expr.value.span, kind);
}



//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr_type(Checker* self, SourceSpan span, ExprType expr) {
    
    TypeKind kind = INVALID;

    switch (expr.family.kind) {
        case VAR_BOOL: kind = BOOL;
        case VAR_ENUM: kind = ENUM;
        case VAR_FLOAT: kind = FLOAT;
        case VAR_INT: kind = INT;
        case VAR_LIST: kind = LIST;
        case VAR_OBJ: kind = OBJ;
        case VAR_STRING: kind = STRING;
        case VAR_VAR: kind = VAR;
        default:
            self.diagnostics.report_checker_type_not_recognized(expr.family);
            return SRC_ERROR~;
    }

    Type type = {
        .kind = kind,
        .name = expr.family.text,
        .full_name = expr.full_name,
        .child_id = TYPE_INVALID,
        .child_kind = INVALID,
        .span = span,
    };

    if (expr.child != EXPR_INVALID) {
        Expression* e = &self.ast.expressions[expr.child];
        if (e.kind != TYPE) {
            self.diagnostics.report_checker_expected_type_expression(e.span);
            return SRC_ERROR~;
        }
        TypeId child_id = self.check_expr_type(e.span, e.data.type_expr)!;
        type.child_id = child_id;
        type.child_kind = self.table.types[child_id].kind;
    }

    return self.table.insert(type);
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr_var(Checker* self, ExprVar expr) {
    Symbol*? sym = self.symbols.get_symbol_by_ref(expr.symbol_id);
    if (catch err = sym) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(expr.id);
        return SRC_ERROR~;
    }    
    return sym.type_id;
}


//-----------------------------------------------------------------------------
fn bool Checker.can_coerce(Checker* self, TypeId src_id, TypeId dst_id) {
    Type* src = &self.table.types[src_id];
    Type* dst = &self.table.types[dst_id];

    if (src.full_name == dst.full_name) return true;
    if (src.kind == INT && dst.kind == FLOAT) return true;
    if (dst.kind == VAR) return true;

    return false;
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.make_basic_type(Checker* self, SourceSpan span, TypeKind kind) {

    String name;
    switch (kind) {
        case BOOL: name = "bool";
        case ENUM: name = "enum";
        case FLOAT: name = "float";
        case INT: name = "int";
        case STRING: name = "string";
        default:
            self.diagnostics.report_checker_type_not_basic(span, kind);
            return SRC_ERROR~;
    }

    Type type = {
        .kind = kind,
        .name = name,
        .full_name = name,
        .child_id = TYPE_INVALID,
        .child_kind = INVALID,
        .span = span,
    };
    return self.table.insert(type);
}