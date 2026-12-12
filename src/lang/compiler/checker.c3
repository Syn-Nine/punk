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

    self.check_stmt(global_block)!;

    // for (int s = 0; s < ast.statements.len(); s++) {
    //     self.check_stmt(s)!;
    // }

    // io::printn("\nType Dump:");
    // foreach (t : self.table.types) {
    //     io::printfn("%s, %s", t.kind, t.full_name);
    // }

    // io::printn("\nSymbol Dump:");
    // foreach (t : self.symbols.symbols) {
    //     TypeId tid = t.type_id;
    //     String tname = self.table.types[tid].full_name;
    //     io::printfn("%s, %s, %s", tname, t.kind, t.name);
    // }
}


//-----------------------------------------------------------------------------
fn void? Checker.check_stmt(Checker* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];
    stmt.type_id = TYPE_INVALID;

    switch (stmt.kind) {
        case BLOCK: self.check_block(stmt.data.block_stmt)!;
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
fn TypeId? Checker.check_expr(Checker* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    SourceSpan span = expr.span;
    TypeId type_id = TYPE_INVALID;
    
    switch (expr.kind) {
        // case BINARY: return self.check_expr_binary(expr.data.binary_expr)!;
        // case GROUP: return self.check_expr_group(expr.data.group_expr)!;
        case LITERAL: type_id = self.check_expr_literal(expr.data.literal_expr)!;
        // case PI: return;
        // case UNARY: return self.check_expr_unary(expr.data.unary_expr)!;
        case VAR: type_id = self.check_expr_var(idx)!;
        case TYPE: type_id = self.check_expr_type(span, expr.data.type_expr)!;
        default:
            self.diagnostics.report_checker_unexpected_expression_kind(*expr);
            return IR_ERROR~;
    }
    
    expr.type_id = type_id;
    return type_id;
}


//-----------------------------------------------------------------------------
fn TypeId? Checker.check_expr_literal(Checker* self, ExprLiteral expr) {
    TypeKind kind = INVALID;
    String name;

    switch (expr.value.kind) {
        case FALSE: nextcase;
        case TRUE: {
            kind = BOOL;
            name = "bool";
        }
        case ENUM: {
            kind = ENUM;
            name = "enum";
        }
        case FLOAT: {
            kind = FLOAT;
            name= "float";
        }
        case INTEGER: {
            kind = INT;
            name = "int";
        }
        case STRING: {
            kind = STRING;
            name = "string";
        }
        default:
            self.diagnostics.report_checker_type_not_recognized(expr.value);
            return SRC_ERROR~;
    }

    Type type = {
        .kind = kind,
        .name = name,
        .full_name = name,
        .child_id = TYPE_INVALID,
        .child_kind = INVALID,
        .span = expr.value.span,
    };

    return self.table.insert(type);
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
fn TypeId? Checker.check_expr_var(Checker* self, ExprId idx) {
    Expression* expr = &self.ast.expressions[idx];
    
    Symbol*? sym = self.symbols.get_symbol_by_ref(expr.symbol_id);
    if (catch err = sym) {
        self.diagnostics.report_checker_failed_to_get_symbol_ref(expr.span);
        return SRC_ERROR~;
    }
    
    return sym.type_id;
}



// //-----------------------------------------------------------------------------
// fn void? Checker.check_expr_binary(Checker* self, ExprBinary expr) {
//     self.check_expr(expr.lhs)!;
//     self.check_expr(expr.rhs)!;
// }


// //-----------------------------------------------------------------------------
// fn void? Checker.check_expr_group(Checker* self, ExprGroup expr) {
//     self.check_expr(expr.expr)!;
// }


// //-----------------------------------------------------------------------------
// fn void? Checker.check_expr_unary(Checker* self, ExprUnary expr) {
//     self.check_expr(expr.rhs)!;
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
            self.diagnostics.report_checker_assignment_has_incompatable_types(expr.span, self.table.types[tgt].full_name);
            return SRC_ERROR~;
        }
    }

    // update targets
    for (int i = 0; i < vdg.symbols.len(); i++) {
        Symbol*? sym = self.symbols.get_symbol_by_ref(vdg.symbols[i]);
        if (catch err = sym) {
            self.diagnostics.report_checker_failed_to_get_symbol_ref(vdg.ids[i].span);
            return SRC_ERROR~;
        }
        sym.type_id = tgt;
    }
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