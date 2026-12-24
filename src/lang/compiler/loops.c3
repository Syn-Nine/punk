module punk;
import std::collections;

struct LoopTargets {
    int next;
    int exit;
}



//---------------------------------------------------------
fn void Compiler.jump_if_open(&self, SourceSpan span, int target) {
    if (!self.ir_builder.get_bp().closed) self.ir_builder.end_jump(span, target);
}


//---------------------------------------------------------
fn void? Compiler.codegen_loop_body(&self, SourceSpan span, StmtId body, LoopTargets targets) {
    LoopTargets outer = self.loop_targets;
    self.loop_targets = targets;
    defer self.loop_targets = outer;
    self.stmt_codegen(body)!;
    self.jump_if_open(span, targets.next);
}


//---------------------------------------------------------
fn int? Compiler.codegen_branch_condition(&self, SourceSpan span, ExprId id) {
    IrBuilder* builder = &self.ir_builder;
    int first = builder.next_addr();
    int condition = self.expr_codegen(id)!;
    // The bool stays live through the branch.
    builder.release_temps(span, first, condition);
    builder.release_temps(span, condition + 1, builder.next_addr());
    return condition;
}

fn void? Compiler.codegen_while(&self, SourceSpan span, StmtWhile stmt) {
    IrBuilder* b = &self.ir_builder;
    int check = b.make_basic_block();
    int body = b.make_basic_block();
    int exit = b.make_basic_block();
    b.end_jump(span, check);

    b.set_block(check);
    if (stmt.condition == EXPR_INVALID) {
        b.end_jump(span, body);
    } else {
        int condition = self.codegen_branch_condition(span, stmt.condition)!;
        b.end_branch(self.expression_span(stmt.condition), condition, body, exit);
    }

    b.set_block(body);
    self.codegen_loop_body(span, stmt.body, { check, exit })!;
    b.set_block(exit);
}


//---------------------------------------------------------
fn int? Compiler.codegen_range_bound(&self, ExprId id) {
    Expression* expr = self.expression_at(id);
    return self.ir_builder.emit_value(INT, COERCE_VALUE, expr.span, self.expr_codegen(id)!, TYPE_INT);
}


//---------------------------------------------------------
fn int? Compiler.codegen_range(&self, SourceSpan span, TypeId type, ExprRange range) {
    int lo = self.codegen_range_bound(range.lo)!;
    int hi = self.codegen_range_bound(range.hi)!;
    int step = self.codegen_range_step(span, range.step)!;
    IrBuilder* b = &self.ir_builder;
    return b.emit_value(LIST, RANGE_LIST, span, range.inclusive ? ~type : type, b.pack_operands({ lo, hi, step }), 3);
}


//---------------------------------------------------------
fn int? Compiler.codegen_rand_range(&self, SourceSpan span, FuncId native_id, ExprRange range) {
    IrBuilder* builder = &self.ir_builder;
    int first = builder.next_addr();
    int lo = self.codegen_range_bound(range.lo)!;
    int hi = self.codegen_range_bound(range.hi)!;
    int step = self.codegen_range_step(span, range.step)!;
    int inclusive = builder.make_bool(span, range.inclusive);
    int result = builder.emit_value(INT, CALL_NATIVE, span, native_id,
        builder.pack_operands({ lo, hi, step, inclusive }), 4);
    builder.release_temps(span, first, result);
    return result;
}


fn int? Compiler.codegen_range_step(&self, SourceSpan span, ExprId step) {
    if (step == EXPR_INVALID) return self.ir_builder.make_int(span, 1);
    return self.codegen_range_bound(step);
}


//---------------------------------------------------------
fn int? Compiler.codegen_slice(&self, SourceSpan span, TypeId type, ExprSlice slice) {
    IrBuilder* b = &self.ir_builder;
    int first = b.next_addr();
    int base = self.expr_codegen(slice.base)!;
    ExprRange range = slice.range;
    // A register that is never written carries an omitted endpoint.
    int omitted = -1;
    if (range.lo == EXPR_INVALID || range.hi == EXPR_INVALID) omitted = b.reserve_value(INVALID);
    int lo = range.lo == EXPR_INVALID ? omitted : self.codegen_range_bound(range.lo)!;
    int hi = range.hi == EXPR_INVALID ? omitted : self.codegen_range_bound(range.hi)!;
    int step = self.codegen_range_step(span, range.step)!;
    TypeKind kind = self.result_kind(span, type)!;
    int result = b.emit_value(kind, SLICE_VALUE, span, (int)range.inclusive, b.pack_operands({ base, lo, hi, step }), 4);
    b.release_temps(span, first, result);
    return result;
}


//---------------------------------------------------------
fn void? Compiler.codegen_for(&self, SourceSpan span, StmtFor stmt) {
    IrBuilder* b = &self.ir_builder;
    int first = b.next_addr();
    int source_id = self.ungroup(stmt.source);
    Expression* source = self.expression_at(source_id);
    bool is_range = source.kind == RANGE;
    bool inclusive = is_range && source.range_expr.inclusive;
    int cursor, end, list_register;
    int step = -1;

    List{int} captured_path;
    defer captured_path.free();
    bool guard_storage = false;
    if (is_range) {
        // Direct range iteration captures both bounds without allocating a list.
        cursor = self.codegen_range_bound(source.range_expr.lo)!;
        end = self.codegen_range_bound(source.range_expr.hi)!;
        if (source.range_expr.step != EXPR_INVALID) {
            step = self.codegen_range_bound(source.range_expr.step)!;
        }
    } else {
        ExprId root = self.index_root(source_id);
        Expression* base = self.expression_at(root);
        guard_storage = base.kind == VAR;
        if (guard_storage && source_id != root) {
            list_register = self.codegen_for_path(source_id, &captured_path, capture_parents: true)!;
        } else {
            list_register = self.expr_codegen(source_id)!;
        }
        IrOp length_op = stmt.pair ? OBJECT_LENGTH : LIST_LENGTH;
        end = b.emit_value(INT, length_op, span, list_register);
        cursor = b.make_int(span, 0);
        if (guard_storage) {
            ExprVar variable = base.var_expr;
            StorageLocation loc = self.variable_storage(variable.id, variable.symbol_id)!;
            b.emit(ENTER_FOR_STORAGE, span, loc.encoded_address(),
                list_register, b.pack_operands(captured_path.array_view()), (int)captured_path.len());
        }
    }

    SourceSpan step_span = step < 0 ? span : self.expression_span(source.range_expr.step);
    int one = step < 0 && inclusive ? b.make_int(span, 1) : -1;
    int check = b.make_basic_block();
    int body = b.make_basic_block();
    int advance = b.make_basic_block();
    int exit = b.make_basic_block();
    b.end_jump(span, check);

    b.set_block(check);
    int condition = step < 0
        ? b.make_binary(span, inclusive ? CMP_LE : CMP_LT, cursor, end)
        : b.emit_value(BOOL, RANGE_TEST, step_span, cursor, end, inclusive ? ~step : step);
    b.end_branch(span, condition, body, exit);

    b.set_block(body);
    int element = cursor;
    if (!is_range) {
        if (stmt.pair) {
            element = b.emit_value(VAR, OBJECT_KEY, span, list_register, cursor);
        }
        // Keep the original indices or keys. Addressable sources may have new
        // values at those positions, without re-evaluating any index expression.
        int first_read = b.next_addr();
        SymbolId symbol = stmt.pair ? stmt.value_symbol : stmt.symbol_id;
        Token name = stmt.pair ? stmt.value_binding : stmt.binding;
        TypeId type = self.resolver.table.symbols[symbol].type_id;
        TypeKind kind = self.result_kind(name.span, type)!;
        int value = guard_storage
            ? b.emit_value(kind, FOR_INDEX_VALUE, span, 0, element)
            : b.emit_value(kind, INDEX_VALUE, span, list_register, element);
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
        int more = b.emit_value(BOOL, RANGE_ADVANCE, step_span, cursor, end, inclusive ? ~step : step);
        b.end_branch(span, more, body, exit);
    } else if (!inclusive) {
        b.end_range_next(span, cursor, end, body, exit);
    } else {
        // Exit before incrementing an inclusive endpoint at int::max.
        int at_end = b.make_binary(span, CMP_EQ, cursor, end);
        int increment = b.make_basic_block();
        b.end_branch(span, at_end, exit, increment);
        b.set_block(increment);
        int next = b.make_binary(span, ADD, cursor, one);
        b.emit_mov(span, cursor, next);
        b.end_jump(span, check);
    }

    b.set_block(exit);
    if (guard_storage) b.emit(LEAVE_FOR_STORAGE, span);
    StorageLocation binding = self.variable_storage(stmt.binding, stmt.symbol_id)!;
    b.emit(RELEASE_TEMPS, span, src1: binding.slot, src2: 1);
    if (stmt.pair) {
        StorageLocation value_slot = self.variable_storage(stmt.value_binding, stmt.value_symbol)!;
        b.emit(RELEASE_TEMPS, span, src1: value_slot.slot, src2: 1);
    }
    b.release_temps(span, first, end + 1);
}


//---------------------------------------------------------
fn int? Compiler.codegen_for_path(&self, ExprId id, List{int}* indices, bool capture_parents = false) {
    id = self.ungroup(id);
    Expression* expr = self.expression_at(id);
    if (expr.kind != INDEX) return self.expr_codegen(id);

    int base = -1;
    if (!capture_parents && self.read_only_selector(expr.index_expr.index)) {
        base = self.plain_local(expr.index_expr.base)!;
    }
    bool borrowed = base >= 0;
    if (!borrowed) base = self.codegen_for_path(expr.index_expr.base, indices, capture_parents)!;
    int index = self.expr_codegen(expr.index_expr.index)!;
    if (capture_parents) indices.push(base);
    indices.push(index);
    TypeKind kind = self.result_kind(expr.span, expr.type_id)!;
    int result = self.ir_builder.emit_value(kind, INDEX_VALUE, expr.span, base, index);
    if (!capture_parents && !borrowed) self.ir_builder.release_temps(expr.span, base, base + 1);
    return result;
}
