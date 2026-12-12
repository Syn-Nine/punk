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
    List{Ast} modules;
    ProgramImage* image;
    Diagnostics* diagnostics;
    Resolver resolver;
    Checker checker;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void? Compiler.compile(Compiler* self, ProgramImage* image, ByteBuffer bytes) {

    Ast ast; defer ast.destroy();
    Parser p;
    StmtId global_block = p.parse_module(&ast, self.diagnostics, bytes)!;
    if (ast.statements.is_empty()) {
        self.diagnostics.report_compiler_module_is_empty();
    }
    
    bool debug = false;
    if (debug) {
        io::printn("AST:");
        io::printn(ast);

        io::printn("\nStatements:");
        foreach (s : ast.statements) {
            io::printn(s.kind);
        }

        io::printn("\nExpressions:");
        foreach (e : ast.expressions) {
            io::printn(e.kind);
        }
    }

    self.resolver.resolve(&ast, self.diagnostics, global_block)!;
    self.checker.check(&ast, self.diagnostics, &self.resolver, global_block)!;

    self.image = image;
    self.image.register_native("expect_eq", 2, &native_expect_eq, false);
    self.image.register_native("print", 0, &native_print, false);
    self.image.register_native("abs", 1, &native_abs, true);
    self.image.register_native("deg2rad", 1, &native_deg2rad, true);
    self.image.register_native("rad2deg", 1, &native_rad2deg, true);
    self.image.register_native("cos", 1, &native_cos, true);
    self.image.register_native("sin", 1, &native_sin, true);
    self.image.register_native("tan", 1, &native_tan, true);
    self.image.register_native("acos", 1, &native_acos, true);
    self.image.register_native("asin", 1, &native_asin, true);
    self.image.register_native("atan", 1, &native_atan, true);
    self.image.register_native("atan2", 2, &native_atan2, true);
    self.image.register_native("pow", 2, &native_pow, true);
    self.image.register_native("min", 2, &native_min, true);
    self.image.register_native("max", 2, &native_max, true);
    self.image.register_native("sgn", 1, &native_sgn, true);
    self.image.register_native("floor", 1, &native_floor, true);
    self.image.register_native("ceil", 1, &native_ceil, true);
    self.image.register_native("round", 1, &native_round, true);
    self.image.register_native("fract", 1, &native_fract, true);
    self.image.register_native("sqrt", 1, &native_sqrt, true);
    self.image.register_native("exp", 1, &native_exp, true);
    self.image.register_native("log", 1, &native_log, true);
    self.image.register_native("log10", 1, &native_log10, true);
    self.image.register_native("mix", 3, &native_mix, true);
    self.image.register_native("smoothstep", 3, &native_smoothstep, true);
    self.image.register_native("smootherstep", 3, &native_smootherstep, true);
    self.image.register_native("clamp", 3, &native_clamp, true);
    
    

    IrBuilder b;
    b.init(self.diagnostics, self.image);

    self.diagnostics.info("Compiling Game");

    // codegen handlers
    for (int s = 0; s < ast.statements.len(); s++) {
        if (ast.statements[s].kind == HANDLER) {
            handler_codegen(&ast, &b, s)!;
        }
    }

    global_codegen(&ast, &b, global_block)!;
    b.dump()!;

    bc_codegen(&b, self.image)!;
    self.image.dump()!;
}


//-----------------------------------------------------------------------------
fn void Compiler.destroy(Compiler* self) {
    foreach (m : self.modules) {
        m.destroy();
    }
    self.modules.free();
    self.resolver.destroy();
    self.checker.destroy();
}


//-----------------------------------------------------------------------------
fn void? global_codegen(Ast* ast, IrBuilder* b, int idx) {
    SourceSpan span = ast.statements[idx].span;
    int ftn = b.make_function(span, "__global");
    b.set_function(ftn);

    int bb = b.make_basic_block("entry", ftn);
    b.set_block(bb);

    stmt_codegen(ast, b, idx)!;
    
    SourceSpan temp = span;
    temp.start = temp.end;
    b.make_ret_void(temp);
    b.verify_func(ftn)!;
}


//-----------------------------------------------------------------------------
fn void? handler_codegen(Ast* ast, IrBuilder* b, int idx) {
    StmtHandler* stmt = &ast.statements[idx].data.handler_stmt;
    SourceSpan span = ast.statements[idx].span;
    
    String name = stmt.name;
    if (stmt.kind == TEST) name = string::format(mem, "__test_%s", stmt.test_name);

    int ftn = b.make_function(span, name);
    b.set_function(ftn);

    int bb = b.make_basic_block("entry", ftn);
    b.set_block(bb);

    stmt_codegen(ast, b, stmt.body)!;
    
    SourceSpan temp = ast.statements[stmt.body].span;
    temp.start = temp.end;
    b.make_ret_void(temp);
    b.verify_func(ftn)!;
}


//-----------------------------------------------------------------------------
fn void? stmt_codegen(Ast* ast, IrBuilder* b, int idx) {
    // io::printn("stmt_codegen");
    Statement* stmt = &ast.statements[idx];
    SourceSpan span = stmt.span;
    switch (stmt.kind) {
        case BLOCK: stmt_codegen_block(ast, b, stmt.data.block_stmt)!;
        case CALL_NATIVE: stmt_codegen_call_native(ast, b,span,  stmt.data.call_native_stmt)!;
        case EXPRESSION: expr_codegen(ast, b, stmt.data.expr_stmt.expr)!;
        default:
            b.diagnostics.report_compiler_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? stmt_codegen_block(Ast* ast, IrBuilder* b, StmtBlock stmt) {
    foreach (s : stmt.body) {
        stmt_codegen(ast, b, s)!;
    }
}


//-----------------------------------------------------------------------------
fn void? stmt_codegen_call_native(Ast* ast, IrBuilder* b, SourceSpan span, StmtCallNative stmt) {
    int? id = b.image.native_lookup.get(stmt.id);
    if (catch err = id) {
        b.diagnostics.report_compiler_unknown_function_definition(span, stmt.id);
        return IR_ERROR~;
    }
    List{int} values;
    foreach (p : stmt.params) {
        values.push(expr_codegen(ast, b, p)!);
    }
    b.make_call_native(span, id, values, false);
}


//-----------------------------------------------------------------------------
fn int? expr_codegen(Ast* ast, IrBuilder* b, int idx) {
    Expression* expr = &ast.expressions[idx];
    SourceSpan span = expr.span;
    // io::printn(span);

    switch (expr.kind) {
        case BINARY: return expr_codegen_binary(ast, b, span, expr.data.binary_expr)!;
        case CALL_NATIVE: return expr_codegen_call_native(ast, b, span, expr.data.call_native_expr)!;
        case GROUP: return expr_codegen_group(ast, b, expr.data.group_expr)!;
        case LITERAL: return expr_codegen_literal(ast, b, span, expr.data.literal_expr)!;
        // case LOGICAL: return expr_codegen_logical(ast, b, span, expr.data.logical_expr)!;
        case PI: return b.make_float(span, PI);
        case UNARY: return expr_codegen_unary(ast, b, span, expr.data.unary_expr)!;
        default:
            b.diagnostics.report_compiler_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? expr_codegen_binary(Ast* ast, IrBuilder* b, SourceSpan span, ExprBinary expr) {
    // io::printn("expr_codegen_binary");
    int lhs = expr_codegen(ast, b, expr.lhs)!;
    int rhs = expr_codegen(ast, b, expr.rhs)!;
    switch (expr.op.kind) {
        case PLUS: return b.make_binary(expr.op.span, ADD, lhs, rhs);
        case MINUS: return b.make_binary(expr.op.span, SUB, lhs, rhs);
        case STAR: return b.make_binary(expr.op.span, MUL, lhs, rhs);
        case SLASH: return b.make_binary(expr.op.span, DIV, lhs, rhs);
        case HAT: return b.make_binary(expr.op.span, POW, lhs, rhs);
        case PERCENT: return b.make_binary(expr.op.span, MOD, lhs, rhs);
        default:
            b.diagnostics.report_compiler_unexpected_binary_kind(expr.op);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? expr_codegen_call_native(Ast* ast, IrBuilder* b, SourceSpan span, ExprCallNative expr) {
    int? id = b.image.native_lookup.get(expr.id);
    if (catch err = id) {
        b.diagnostics.report_compiler_unknown_function_definition(span, expr.id);
        return IR_ERROR~;
    }

    List{int} values;
    foreach (p : expr.params) {
        values.push(expr_codegen(ast, b, p)!);
    }
    return b.make_call_native(span, id, values, true);
}


//-----------------------------------------------------------------------------
fn int? expr_codegen_group(Ast* ast, IrBuilder* b, ExprGroup expr) {
    // io::printn("expr_codegen_group");
    return expr_codegen(ast, b, expr.expr)!;
}


//-----------------------------------------------------------------------------
fn int? expr_codegen_literal(Ast* ast, IrBuilder* b, SourceSpan span, ExprLiteral expr) {
    // io::printn("expr_codegen_literal");
    switch (expr.value.kind) {
        case INTEGER: return b.make_int(span, expr.value.text.to_int()!);
        case FLOAT: return b.make_float(span, expr.value.text.to_float()!);
        default:
            b.diagnostics.report_compiler_unexpected_value_kind(expr.value);
            break;
    }
    return IR_ERROR~;
}


//-----------------------------------------------------------------------------
fn int? expr_codegen_unary(Ast* ast, IrBuilder* b, SourceSpan span, ExprUnary expr) {
    // io::printn("expr_codegen_unary");
    int rhs = expr_codegen(ast, b, expr.rhs)!;
    switch (expr.op.kind) {
        case BANG: return b.make_not(span, rhs);
        case MINUS: return b.make_neg(span, rhs);
        default:
            b.diagnostics.report_compiler_unexpected_unary_kind(expr.op);
            break;
    }
    return IR_ERROR~;
}