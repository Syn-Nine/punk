//-----------------------------------------------------------------------------
// compiler context and utilities
//-----------------------------------------------------------------------------
module punk;
import std::collections;
import std::io;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct Compiler {
    Ast ast;
    IrBuilder ir_builder;
    BcBuilder bc_builder;
    ProgramImage* image;
    Diagnostics* diagnostics;
    Resolver resolver;
    Checker checker;
    int active_frame_root;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

fn void Compiler.init(Compiler* self, Diagnostics* diagnostics, ProgramImage* image) {
    self.diagnostics = diagnostics;
    self.image = image;
}

//-----------------------------------------------------------------------------
fn void? Compiler.compile(Compiler* self, ByteBuffer bytes) {

    Parser p;
    StmtId global_block = p.parse_module(&self.ast, self.diagnostics, bytes)!;
    if (self.ast.statements.is_empty()) {
        self.diagnostics.report_compiler_module_is_empty();
    }
    
    bool debug = false;
    if (debug) {
        io::printn("AST:");
        io::printn(self.ast);

        io::printn("\nStatements:");
        foreach (s : self.ast.statements) {
            io::printn(s.kind);
        }

        io::printn("\nExpressions:");
        foreach (e : self.ast.expressions) {
            io::printn(e.kind);
        }
    }

    self.resolver.init(self.diagnostics);
    self.checker.init(self.diagnostics, &self.resolver.table);

    self.image.symbols = &self.resolver.table;
    self.register_punk_natives();

    self.resolver.resolve(&self.ast, self.image, global_block)!;
    self.checker.check(&self.ast, self.image, global_block)!;

    self.ir_builder.init(self.diagnostics, &self.resolver.table, self.image);  
    self.bc_builder.init(self.diagnostics, &self.ir_builder, self.image);
    
    self.diagnostics.info("Compiling Game");

    // codegen handlers
    for (int s = 0; s < self.ast.statements.len(); s++) {
        if (self.ast.statements[s].kind == HANDLER) {
            self.handler_codegen(s)!;
        }
    }

    self.global_codegen(global_block)!;
    self.ir_builder.dump()!;

    self.bc_builder.codegen()!;
    self.image.reserve_globals(self.resolver.table.storage.alloca_count.get(global_block)!!);
    self.image.dump()!;
}


//-----------------------------------------------------------------------------
fn void Compiler.destroy(Compiler* self) {
    self.ast.destroy();
    self.resolver.destroy();
    self.checker.destroy();
}


//-----------------------------------------------------------------------------
fn void? Compiler.global_codegen(Compiler* self, int idx) {
    SourceSpan span = self.ast.statements[idx].span;
    int ftn = self.ir_builder.make_function(span, "__global");
    self.ir_builder.set_function(ftn);

    int bb = self.ir_builder.make_basic_block(ftn);
    self.ir_builder.set_block(bb);

    self.active_frame_root = idx;
    self.stmt_codegen(idx)!;
    
    SourceSpan temp = span;
    temp.start = temp.end;
    self.ir_builder.make_ret_void(temp);
    self.ir_builder.verify_func(ftn)!;
}


//-----------------------------------------------------------------------------
fn void? Compiler.handler_codegen(Compiler* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].data.handler_stmt;
    SourceSpan span = self.ast.statements[idx].span;
    
    String name = stmt.name;
    if (stmt.kind == TEST) name = string::format(mem, "__test_%s", stmt.test_name);

    int ftn = self.ir_builder.make_function(span, name);
    self.ir_builder.set_function(ftn);

    self.ir_builder.reserve_slots(self.resolver.table.storage.alloca_count.get(idx)!!);

    int bb = self.ir_builder.make_basic_block(ftn);
    self.ir_builder.set_block(bb);

    self.active_frame_root = idx;
    self.stmt_codegen(stmt.body)!;
    
    SourceSpan temp = self.ast.statements[stmt.body].span;
    temp.start = temp.end;
    self.ir_builder.make_ret_void(temp);
    self.ir_builder.verify_func(ftn)!;
}


//-----------------------------------------------------------------------------
fn void? Compiler.stmt_codegen(Compiler* self, int idx) {
    // io::printn("stmt_codegen");
    Statement* stmt = &self.ast.statements[idx];
    SourceSpan span = stmt.span;
    switch (stmt.kind) {
        case BLOCK:          self.stmt_codegen_block(stmt.data.block_stmt)!;
        case CALL:           self.codegen_call(span, stmt.data.call_stmt.id, stmt.data.call_stmt.symbol_id, stmt.data.call_stmt.args, false)!;
        case EXPRESSION:     self.expr_codegen(stmt.data.expr_stmt.expr)!;
        case VAR_DECL_GROUP: self.stmt_var_decl_group(stmt.data.var_decl_group_stmt)!;
        default:
            self.diagnostics.report_compiler_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Compiler.stmt_codegen_block(Compiler* self, StmtBlock stmt) {
    foreach (s : stmt.body) {
        self.stmt_codegen(s)!;
    }
}


//-----------------------------------------------------------------------------
fn void? Compiler.stmt_var_decl_group(Compiler* self, StmtVarDeclGroup stmt) {
    List{int} values; defer values.free();

    foreach (i, id : stmt.symbols) {
        TypeId expected = self.resolver.table.symbols[id].type_id;

        if (stmt.exprs.is_empty()) {
            SourceSpan span = self.resolver.table.symbols[id].declare_span;
            values.push(self.codegen_default_value(span, expected)!);
        } else {
            ExprId src = stmt.exprs[i];
            int value = self.expr_codegen(src)!;
            Expression* expr = &self.ast.expressions[src];
            TypeId actual = expr.type_id;
            SourceSpan span = expr.span;
            values.push(self.codegen_store_coercion(span, value, actual, expected)!);
        }
    }

    foreach (i, id : stmt.symbols) {
        Symbol*? symbol = self.ir_builder.symbols.get_symbol_by_ref(id);
        if (catch err = symbol) {
            self.diagnostics.report_symbol_failed_to_get_symbol_ref(stmt.ids[i]);
            return SRC_ERROR~;
        }

        StorageLocation loc = self.resolver.table.storage.locations[symbol.storage_id];
        
        IrOp op;
        switch (loc.kind) {
            case GLOBAL_SLOT: op = STORE_GLOBAL;
            case FRAME_SLOT:
                if (loc.frame_root != self.active_frame_root) {
                    return IR_ERROR~;
                }
                op = STORE_LOCAL;
            default:
            return IR_ERROR~;
        }

        self.ir_builder.make_store_var(op, stmt.ids[i].span, loc.slot, values[i]);
    }
}


//-----------------------------------------------------------------------------
fn int? Compiler.codegen_default_value(Compiler* self, SourceSpan span, TypeId type) {
    switch (self.checker.table.types[type].kind) {
        case BOOL:   return self.ir_builder.make_bool(span, false);
        case FLOAT:  return self.ir_builder.make_float(span, 0.0);
        case INT:    return self.ir_builder.make_int(span, 0);
        case STRING: return self.ir_builder.make_empty_string(span);
        default:
            self.diagnostics.report_compiler_cannot_make_default_value(span);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? Compiler.codegen_store_coercion(Compiler* self, SourceSpan span, int value, TypeId src, TypeId dst) {
    if (src == dst) return value;

    Type* src_type = &self.checker.table.types[src];
    Type* dst_type = &self.checker.table.types[dst];
    
    if (src_type.kind == INT && dst_type.kind == FLOAT) {
        return self.ir_builder.make_cast_int_to_float(span, value);
    }

    self.diagnostics.report_compiler_cannot_coerce_types(span, src_type.full_name, dst_type.full_name);
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? Compiler.codegen_call(Compiler* self, SourceSpan span, Token name, SymbolId sym_id, ExprIdList args, bool has_return) {
    Symbol*? callee = self.ir_builder.symbols.get_symbol_by_ref(sym_id);
    if (catch err = callee) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(name);
        return SRC_ERROR~;
    }
    
    List{int} values;
    foreach (arg : args) {
        values.push(self.expr_codegen(arg)!);
    }
    return self.ir_builder.make_call_native(span, callee.func_id, values, has_return);
}


//-----------------------------------------------------------------------------
fn int? Compiler.expr_codegen(Compiler* self, int idx) {
    Expression* expr = &self.ast.expressions[idx];
    SourceSpan span = expr.span;
    // io::printn(span);

    switch (expr.kind) {
        case BINARY:  return self.expr_codegen_binary(span, expr.data.binary_expr)!;
        case CALL:    return self.codegen_call(span, expr.data.call_expr.id, expr.data.call_expr.symbol_id, expr.data.call_expr.args, true)!;
        case GROUP:   return self.expr_codegen(expr.data.group_expr.expr)!;
        case LITERAL: return self.expr_codegen_literal(span, expr.data.literal_expr)!;
        // case LOGICAL: return self.expr_codegen_logical(span, expr.data.logical_expr)!;
        case PI:      return self.ir_builder.make_float(span, PI);
        case UNARY:   return self.expr_codegen_unary(span, expr.data.unary_expr)!;
        case VAR:     return self.expr_codegen_var(span, expr.data.var_expr)!;
        default:
            self.diagnostics.report_compiler_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? Compiler.expr_codegen_binary(Compiler* self, SourceSpan span, ExprBinary expr) {
    // io::printn("expr_codegen_binary");
    int lhs = self.expr_codegen(expr.lhs)!;
    int rhs = self.expr_codegen(expr.rhs)!;
    switch (expr.op.kind) {
        case PLUS:
            TypeId lhs_type = self.ast.expressions[expr.lhs].type_id;
            IrOp op = lhs_type == self.checker.basic_types.type_string ? CONCAT_STRING : ADD;
            return self.ir_builder.make_binary(expr.op.span, op, lhs, rhs);
        case MINUS:   return self.ir_builder.make_binary(expr.op.span, SUB, lhs, rhs);
        case STAR:    return self.ir_builder.make_binary(expr.op.span, MUL, lhs, rhs);
        case SLASH:   return self.ir_builder.make_binary(expr.op.span, DIV, lhs, rhs);
        case HAT:     return self.ir_builder.make_binary(expr.op.span, POW, lhs, rhs);
        case PERCENT: return self.ir_builder.make_binary(expr.op.span, MOD, lhs, rhs);
        default:
            self.diagnostics.report_compiler_unexpected_binary_kind(expr.op);
            break;
    }
    return IR_ERROR~;
}




//-----------------------------------------------------------------------------
fn int? Compiler.expr_codegen_literal(Compiler* self, SourceSpan span, ExprLiteral expr) {
    // io::printn("expr_codegen_literal");
    switch (expr.value.kind) {
        case FALSE:   return self.ir_builder.make_bool(span, false);
        case TRUE:    return self.ir_builder.make_bool(span, true);
        case INTEGER: return self.ir_builder.make_int(span, expr.value.text.to_int()!);
        case FLOAT:   return self.ir_builder.make_float(span, expr.value.text.to_float()!);
        case STRING:  return self.ir_builder.make_static_string(span, expr.value.text);
        default:
            self.diagnostics.report_compiler_unexpected_value_kind(expr.value);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? Compiler.expr_codegen_unary(Compiler* self, SourceSpan span, ExprUnary expr) {
    // io::printn("expr_codegen_unary");
    int rhs = self.expr_codegen(expr.rhs)!;
    switch (expr.op.kind) {
        case BANG:  return self.ir_builder.make_not(span, rhs);
        case MINUS: return self.ir_builder.make_neg(span, rhs);
        default:
            self.diagnostics.report_compiler_unexpected_unary_kind(expr.op);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? Compiler.expr_codegen_var(Compiler* self, SourceSpan span, ExprVar expr) {
    Symbol*? symbol = self.ir_builder.symbols.get_symbol_by_ref(expr.symbol_id);
    if (catch err = symbol) {
        self.diagnostics.report_symbol_failed_to_get_symbol_ref(expr.id);
        return SRC_ERROR~;
    }

    StorageLocation loc = self.resolver.table.storage.locations[symbol.storage_id];
    TypeKind type_kind = self.checker.table.types[symbol.type_id].kind;

    IrValueKind kind;
    switch (type_kind) {
        case BOOL:   kind = BOOL;
        case INT:    kind = INT;
        case FLOAT:  kind = FLOAT;
        case STRING: kind = STRING;
        default:
            self.diagnostics.report_compiler_unexpected_ir_type_kind(span, type_kind);
            return IR_ERROR~;
    }

    IrOp op;
    switch (loc.kind) {
        case GLOBAL_SLOT: op = LOAD_GLOBAL;
        case FRAME_SLOT:
            if (loc.frame_root != self.active_frame_root) {
                self.diagnostics.report_compiler_storage_root_doesnt_match_frame_root(span, loc.frame_root, self.active_frame_root);
                return IR_ERROR~;
            }
            op = LOAD_LOCAL;
        default:
            self.diagnostics.report_compiler_unexpected_storage_location_kind(span, loc.kind);
            return IR_ERROR~;
    }

    return self.ir_builder.make_load_var(op, kind, span, loc.slot);
}


