//-----------------------------------------------------------------------------
// checks expression type compatability
//-----------------------------------------------------------------------------
module punk;
import std::io;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


struct Checker {
    Ast* ast;
    Diagnostics* diagnostics;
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
fn void? Checker.check(Checker* self, Ast* ast, Diagnostics* diagnostics, StmtId global_block) {
    self.ast = ast;
    self.diagnostics = diagnostics;

    self.diagnostics.info("Checking Type Compatability");

    self.check_stmt(global_block)!;

    // for (int s = 0; s < ast.statements.len(); s++) {
    //     self.check_stmt(s)!;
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
        // case LITERAL: return self.check_expr_literal(expr.data.literal_expr)!;
        // case PI: return;
        // case UNARY: return self.check_expr_unary(expr.data.unary_expr)!;
        // case VAR: return self.check_expr_var(idx)!;
        case TYPE: type_id = self.check_expr_type(span, expr.data.type_expr)!;
        default:
            self.diagnostics.report_checker_unexpected_expression_kind(*expr);
            return IR_ERROR~;
    }
    
    expr.type_id = type_id;
    return type_id;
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


// //-----------------------------------------------------------------------------
// fn void? Checker.check_expr_var(Checker* self, ExprId idx) {
//     Expression* expr = &self.ast.expressions[idx];
//     SourceSpan span = expr.span;
//     String name = expr.data.var_expr.id;

//     SymbolId id = self.table.lookup(name);
//     if (id == SYMBOL_INVALID) {
//         self.diagnostics.report_checker_failed_to_check_identifier(expr.span, name);
//         return SRC_ERROR~;
//     }
//     expr.symbol_id = id;    
// }


//-----------------------------------------------------------------------------
fn void? Checker.check_var_decl_group(Checker* self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];
    StmtVarDeclGroup vdg = stmt.data.var_decl_group_stmt;

    // get target type
    TypeId tgt = self.check_expr(vdg.type)!;

    // Type type = {
    //     .name = vdg.type.text,
    //     .full_name = vdg.type.text,
    //     .kind = INVALID,
    //     .child_kind = INVALID,
    //     .child_id = TYPE_INVALID,
    //     .span = vdg.type.span,
    // };

    // io::printn(type);
    
    
    // check initializers
    // foreach (e : stmt.exprs) {
    //     self.check_expr(e)!;
    // }


}