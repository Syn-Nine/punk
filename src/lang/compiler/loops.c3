module punk;
import std::collections;

struct LoopTargets {
    int next;
    int exit;
}



//---------------------------------------------------------
fn void Compiler.jump_if_open(Compiler* self, SourceSpan span, int target) {
    if (self.ir_builder.get_bp().term.kind == OPEN) self.ir_builder.end_jump(span, target);
}


//---------------------------------------------------------
fn void? Compiler.codegen_loop_body(Compiler* self, SourceSpan span, StmtId body, LoopTargets targets) {
    LoopTargets outer = self.loop_targets;
    self.loop_targets = targets;
    defer self.loop_targets = outer;
    self.stmt_codegen(body)!;
    self.jump_if_open(span, targets.next);
}


//---------------------------------------------------------
fn void? Compiler.codegen_while(Compiler* self, SourceSpan span, StmtWhile stmt) {
    IrBuilder* b = &self.ir_builder;
    int check = b.make_basic_block(b.func_ptr);
    int body = b.make_basic_block(b.func_ptr);
    int exit = b.make_basic_block(b.func_ptr);
    b.end_jump(span, check);

    b.set_block(check);
    if (stmt.condition == EXPR_INVALID) {
        b.end_jump(span, body);
    } else {
        int first = b.get_fp().next_addr();
        int condition = self.expr_codegen(stmt.condition)!;
        // The bool stays live through the branch.
        b.release_temps(span, first, condition);
        b.release_temps(span, condition + 1, b.get_fp().next_addr());
        b.end_branch(span, condition, body, exit);
    }

    b.set_block(body);
    self.codegen_loop_body(span, stmt.body, { check, exit })!;
    b.set_block(exit);
}


//---------------------------------------------------------
fn int? Compiler.codegen_range_bound(Compiler* self, ExprId id) {
    Expression* expr = &self.ast.expressions[id];
    int value = self.expr_codegen(id)!;
    TypeId type = self.checker.basic_types.type_int;
    return self.ir_builder.emit_value(INT, { .op = COERCE_VALUE, .span = expr.span, .src1 = value, .src2 = type });
}


//---------------------------------------------------------
fn int? Compiler.codegen_range(Compiler* self, SourceSpan span, TypeId type, ExprRange range) {
    int lo = self.codegen_range_bound(range.lo)!;
    int hi = self.codegen_range_bound(range.hi)!;
    int step = self.codegen_range_step(span, range.step)!;
    IrBuilder* b = &self.ir_builder;
    return b.emit_value(LIST, {
        .op = RANGE_LIST, .span = span,
        .src1 = range.inclusive ? ~type : type,
        .src2 = b.pack_operands({ lo, hi, step }), .src3 = 3,
    });
}


//---------------------------------------------------------
fn int? Compiler.codegen_range_step(Compiler* self, SourceSpan span, ExprId step) {
    if (step == EXPR_INVALID) return self.ir_builder.make_int(span, 1);
    return self.codegen_range_bound(step);
}


//---------------------------------------------------------
fn int? Compiler.codegen_slice(Compiler* self, SourceSpan span, TypeId type, ExprSlice slice) {
    IrBuilder* b = &self.ir_builder;
    int first = b.get_fp().next_addr();
    int base = self.expr_codegen(slice.base)!;
    ExprRange range = slice.range;
    // A register that is never written carries an omitted endpoint.
    int omitted = -1;
    if (range.lo == EXPR_INVALID || range.hi == EXPR_INVALID) omitted = b.reserve_value(INVALID);
    int lo = range.lo == EXPR_INVALID ? omitted : self.codegen_range_bound(range.lo)!;
    int hi = range.hi == EXPR_INVALID ? omitted : self.codegen_range_bound(range.hi)!;
    int step = self.codegen_range_step(span, range.step)!;
    IrValueKind kind = self.ir_value_kind(span, self.checker.table.types[type].kind)!;
    int result = b.emit_value(kind, {
        .op = SLICE_VALUE, .span = span, .src1 = (int)range.inclusive,
        .src2 = b.pack_operands({ base, lo, hi, step }), .src3 = 4,
    });
    b.release_temps(span, first, result);
    return result;
}


//---------------------------------------------------------
fn void? Compiler.codegen_for(Compiler* self, SourceSpan span, StmtFor stmt) {
    IrBuilder* b = &self.ir_builder;
    int first = b.get_fp().next_addr();
    int source_id = self.ast.ungroup(stmt.source);
    Expression* source = &self.ast.expressions[source_id];
    bool is_range = source.kind == RANGE;
    bool inclusive = is_range && source.data.range_expr.inclusive;
    int cursor, end, list_register;
    int step = -1;

    List{int} captured_path;
    defer captured_path.free();
    bool guard_storage = false;
    if (is_range) {
        // Direct range iteration captures both bounds without allocating a list.
        cursor = self.codegen_range_bound(source.data.range_expr.lo)!;
        end = self.codegen_range_bound(source.data.range_expr.hi)!;
        if (source.data.range_expr.step != EXPR_INVALID) {
            step = self.codegen_range_bound(source.data.range_expr.step)!;
        }
    } else {
        int root = source_id;
        while (self.ast.expressions[root].kind == INDEX) {
            root = self.ast.ungroup(self.ast.expressions[root].data.index_expr.base);
        }
        Expression* base = &self.ast.expressions[root];
        guard_storage = base.kind == VAR;
        if (guard_storage && source_id != root) {
            list_register = self.codegen_for_path(source_id, &captured_path, capture_parents: true)!;
        } else {
            list_register = self.expr_codegen(source_id)!;
        }
        IrOp length_op = stmt.pair ? OBJECT_LENGTH : LIST_LENGTH;
        end = b.emit_value(INT, { .op = length_op, .span = span, .src1 = list_register });
        cursor = b.make_int(span, 0);
        if (guard_storage) {
            ExprVar variable = base.data.var_expr;
            StorageLocation loc = self.variable_storage(variable.id, variable.symbol_id)!;
            b.get_bp().inst.push({
                .op = ENTER_FOR_STORAGE, .span = span, .dst = loc.kind == GLOBAL_SLOT ? ~loc.slot : loc.slot,
                .src1 = list_register, .src2 = b.pack_operands(captured_path.array_view()), .src3 = (int)captured_path.len(),
            });
        }
    }

    int one = step < 0 ? b.make_int(span, 1) : -1;
    int check = b.make_basic_block(b.func_ptr);
    int body = b.make_basic_block(b.func_ptr);
    int advance = b.make_basic_block(b.func_ptr);
    int exit = b.make_basic_block(b.func_ptr);
    b.end_jump(span, check);

    b.set_block(check);
    int condition = step < 0
        ? b.make_binary(span, inclusive ? CMP_LE : CMP_LT, cursor, end)
        : b.emit_value(BOOL, { .op = RANGE_TEST, .span = span, .src1 = cursor,
            .src2 = end, .src3 = inclusive ? ~step : step });
    b.end_branch(span, condition, body, exit);

    b.set_block(body);
    int element = cursor;
    if (!is_range) {
        if (stmt.pair) {
            element = b.emit_value(DYNAMIC, { .op = OBJECT_KEY, .span = span, .src1 = list_register, .src2 = cursor });
        }
        // Keep the original indices or keys. Addressable sources may have new
        // values at those positions, without re-evaluating any index expression.
        int first_read = b.get_fp().next_addr();
        int live = list_register;
        if (guard_storage) live = b.emit_value(DYNAMIC, { .op = FOR_STORAGE_VALUE, .span = span });
        SymbolId symbol = stmt.pair ? stmt.value_symbol : stmt.symbol_id;
        Token name = stmt.pair ? stmt.value_binding : stmt.binding;
        TypeId type = self.resolver.table.symbols[symbol].type_id;
        IrValueKind kind = self.ir_value_kind(name.span, self.checker.table.types[type].kind)!;
        int value = b.emit_value(kind, { .op = INDEX_VALUE, .span = span, .src1 = live, .src2 = element });
        b.release_temps(span, first_read, value);
        if (stmt.pair) {
            self.store_variable(name, symbol, value)!;
            b.release_temps(span, value, value + 1);
        } else {
            element = value;
        }
    }
    self.store_variable(stmt.binding, stmt.symbol_id, element)!;
    if (!is_range) b.release_temps(span, element, element + 1);
    self.codegen_loop_body(span, stmt.body, { advance, exit })!;

    b.set_block(advance);
    if (step >= 0) {
        int more = b.emit_value(BOOL, { .op = RANGE_ADVANCE, .span = span, .src1 = cursor,
            .src2 = end, .src3 = inclusive ? ~step : step });
        b.end_branch(span, more, body, exit);
    } else {
        if (inclusive) {
            // Exit before incrementing an inclusive endpoint at int::max.
            int at_end = b.make_binary(span, CMP_EQ, cursor, end);
            int increment = b.make_basic_block(b.func_ptr);
            b.end_branch(span, at_end, exit, increment);
            b.set_block(increment);
        }
        int next = b.make_binary(span, ADD, cursor, one);
        b.emit_mov(span, cursor, next);
        b.end_jump(span, check);
    }

    b.set_block(exit);
    if (guard_storage) b.get_bp().inst.push({ .op = LEAVE_FOR_STORAGE, .span = span });
    StorageLocation binding = self.variable_storage(stmt.binding, stmt.symbol_id)!;
    b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = binding.slot, .src2 = 1 });
    if (stmt.pair) {
        StorageLocation value_slot = self.variable_storage(stmt.value_binding, stmt.value_symbol)!;
        b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = value_slot.slot, .src2 = 1 });
    }
    b.release_temps(span, first, end + 1);
}


//---------------------------------------------------------
fn int? Compiler.codegen_for_path(Compiler* self, ExprId id, List{int}* indices, bool capture_parents = false) {
    id = self.ast.ungroup(id);
    Expression* expr = &self.ast.expressions[id];
    if (expr.kind != INDEX) return self.expr_codegen(id);

    int base = self.codegen_for_path(expr.data.index_expr.base, indices, capture_parents)!;
    int index = self.expr_codegen(expr.data.index_expr.index)!;
    if (capture_parents) indices.push(base);
    indices.push(index);
    IrValueKind kind = self.ir_value_kind(expr.span, self.checker.table.types[expr.type_id].kind)!;
    return self.ir_builder.emit_value(kind, { .op = INDEX_VALUE, .span = expr.span, .src1 = base, .src2 = index });
}
