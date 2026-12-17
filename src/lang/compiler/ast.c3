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
    ast.expressions.free();
    foreach (&stmt : ast.statements) {
        switch (stmt.kind) {
            case BLOCK:
                stmt.data.block_stmt.body.free();
            case ASSIGN:
                stmt.data.assign_stmt.targets.free();
                stmt.data.assign_stmt.symbols.free();
                stmt.data.assign_stmt.sources.free();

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