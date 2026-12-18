//-----------------------------------------------------------------------------
// data structure for a module's abstract syntax tree
//-----------------------------------------------------------------------------
module punk;
import std::collections;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct Global { Token id; ExprId expr; }


struct Ast {
    List{Global} globals;
    List{Expression} expressions;
    List{Statement} statements;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

fn void Ast.destroy(Ast* ast) {
    ast.globals.free();
    
    // expressions
    foreach (&expr : ast.expressions) {
        switch (expr.kind) {
            case CALL: expr.data.call_expr.args.free();
            case OBJECT_LITERAL: expr.data.object_expr.fields.free();
            case LIST_LITERAL: expr.data.list_expr.items.free();
            case LIST_METHOD: expr.data.list_method_expr.args.free();
            default: break;
        }
    }
    ast.expressions.free();
    
    // statements
    foreach (&stmt : ast.statements) {
        switch (stmt.kind) {
            case CALL: stmt.data.call_stmt.args.free();
            case FUNCTION: stmt.data.function_stmt.params.free();
            case BLOCK:
                stmt.data.block_stmt.body.free();
            case ASSIGN:
                stmt.data.assign_stmt.targets.free();
                stmt.data.assign_stmt.sources.free();

            case CONST:
            case STATIC_DECL_GROUP:
            case VAR_DECL_GROUP:
                stmt.data.var_decl_group_stmt.ids.free();
                stmt.data.var_decl_group_stmt.symbols.free();
                stmt.data.var_decl_group_stmt.exprs.free();
                
            default:
                break;
        }
    }
    ast.statements.free();
}


//-----------------------------------------------------------------------------
fn ExprId Ast.ungroup(Ast* self, ExprId id) {
    while (self.expressions[id].kind == GROUP) {
        id = self.expressions[id].data.group_expr.expr;
    }
    return id;
}


//-----------------------------------------------------------------------------
// The signed minimum has a magnitude one larger than int::max.
fn bool Ast.is_int_min_magnitude(Ast* self, ExprId id) {
    Expression* operand = &self.expressions[self.ungroup(id)];
    return operand.kind == LITERAL &&
        operand.data.literal_expr.value.kind == INTEGER &&
        operand.data.literal_expr.value.text == "2147483648";
}


//-----------------------------------------------------------------------------
fn ExprId Ast.index_root(Ast* self, ExprId id) {
    id = self.ungroup(id);
    while (self.expressions[id].kind == INDEX) {
        id = self.ungroup(self.expressions[id].data.index_expr.base);
    }
    return id;
}


//-----------------------------------------------------------------------------
fn bool? Ast.type_comparison(Ast* self, ExprBinary expr) {
   if (expr.op.kind != EQUAL_EQUAL && expr.op.kind != BANG_EQUAL) return IR_ERROR~;
   TypeId lhs = self.inspected_type(expr.lhs);
   TypeId rhs = self.inspected_type(expr.rhs);
   if (lhs == TYPE_INVALID || rhs == TYPE_INVALID) return IR_ERROR~;
   return expr.op.kind == EQUAL_EQUAL ? lhs == rhs : lhs != rhs;
}


//-----------------------------------------------------------------------------
fn TypeId Ast.inspected_type(Ast* self, ExprId id) {
   Expression* expr = &self.expressions[self.ungroup(id)];
   if (expr.kind != TYPEOF && expr.kind != TYPE_VALUE) return TYPE_INVALID;
   return expr.data.type_inspection.inspected;
}
