//---------------------------------------------------------
// data structure for a module's abstract syntax tree
//---------------------------------------------------------
module punk;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Ast {
    List{Expression} expressions;
    List{Statement} statements;
    List{SymbolId} borrowed_roots;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

fn void Ast.destroy(Ast* ast) {
    ast.borrowed_roots.free();
    
    // expressions
    foreach (&expr : ast.expressions) {
        switch (expr.kind) {
            case CALL: expr.call_expr.args.free();
            case OBJECT_LITERAL: expr.object_expr.fields.free();
            case LIST_LITERAL: expr.list_expr.items.free();
            case LIST_METHOD: expr.list_method_expr.args.free();
            default: break;
        }
    }
    ast.expressions.free();
    
    // statements
    foreach (&stmt : ast.statements) {
        switch (stmt.kind) {
            case FUNCTION:
                stmt.function_stmt.params.free();
                stmt.function_stmt.object_callees.free();
            case BLOCK:
                stmt.block_stmt.body.free();
            case ASSIGN:
                stmt.assign_stmt.targets.free();
                stmt.assign_stmt.sources.free();

            case CONST:
            case STATIC_DECL_GROUP:
            case VAR_DECL_GROUP:
                stmt.var_decl_group_stmt.ids.free();
                stmt.var_decl_group_stmt.symbols.free();
                stmt.var_decl_group_stmt.exprs.free();
                
            default:
                break;
        }
    }
    ast.statements.free();
}


//---------------------------------------------------------
fn ExprId Ast.ungroup(&self, ExprId id) {
    while (self.expressions[id].kind == GROUP) {
        id = self.expressions[id].grouped;
    }
    return id;
}


//---------------------------------------------------------
// The signed minimum has a magnitude one larger than int::max.
fn bool Ast.is_int_min_magnitude(&self, ExprId id) {
    Expression* operand = &self.expressions[self.ungroup(id)];
    return operand.kind == LITERAL &&
        operand.literal.kind == INTEGER &&
        operand.literal.text == "2147483648";
}


//---------------------------------------------------------
fn ExprId Ast.index_root(&self, ExprId id) {
    id = self.ungroup(id);
    while (self.expressions[id].kind == INDEX) {
        id = self.ungroup(self.expressions[id].index_expr.base);
    }
    return id;
}


//---------------------------------------------------------
fn bool? Ast.type_comparison(&self, ExprBinary expr) {
   if (expr.op.kind != EQUAL_EQUAL && expr.op.kind != BANG_EQUAL) return IR_ERROR~;
   TypeId lhs = self.inspected_type(expr.lhs);
   TypeId rhs = self.inspected_type(expr.rhs);
   if (lhs == TYPE_INVALID || rhs == TYPE_INVALID) return IR_ERROR~;
   return expr.op.kind == EQUAL_EQUAL ? lhs == rhs : lhs != rhs;
}


//---------------------------------------------------------
fn TypeId Ast.inspected_type(&self, ExprId id) {
   Expression* expr = &self.expressions[self.ungroup(id)];
   if (expr.kind != TYPEOF && expr.kind != TYPE_VALUE) return TYPE_INVALID;
   return expr.type_inspection.inspected;
}

fn Expression* Ast.expression_at(&self, ExprId id) @inline => &self.expressions[id];

fn Expression* Ast.ungrouped_expression(&self, ExprId id) => self.expression_at(self.ungroup(id));

fn SourceSpan Ast.expression_span(&self, ExprId id) @inline => self.expressions[id].span;
