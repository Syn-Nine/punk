module punk;
import std::collections;

struct LoopTargets {
    int next;
    int exit;
}

struct ForPath {
    SymbolId root;
    int start;
    int count;
    bool object;
}

fn void Compiler.jump_if_open(Compiler* self, SourceSpan span, int target) {
    if (self.ir_builder.get_bp().term.kind == OPEN) self.ir_builder.end_jump(span, target);
}

fn void? Compiler.codegen_loop_body(Compiler* self, SourceSpan span, StmtId body, LoopTargets targets) {
    LoopTargets outer = self.loop_targets;
    self.loop_targets = targets;
    defer self.loop_targets = outer;
    self.stmt_codegen(body)!;
    self.jump_if_open(span, targets.next);
}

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

fn int? Compiler.codegen_range_bound(Compiler* self, ExprId id) {
    Expression* expr = &self.ast.expressions[id];
    int value = self.expr_codegen(id)!;
    return self.codegen_store_coercion(expr.span, value, expr.type_id, self.checker.basic_types.type_int);
}

fn int? Compiler.codegen_range(Compiler* self, SourceSpan span, TypeId type, ExprRange range) {
    int lo = self.codegen_range_bound(range.lo)!;
    int hi = self.codegen_range_bound(range.hi)!;
    return self.ir_builder.emit_value(LIST, {
        .op = RANGE_LIST, .span = span, .src1 = lo, .src2 = hi,
        // Complement the type ID to mark an inclusive upper endpoint.
        .src3 = range.inclusive ? ~type : type,
    });
}

fn void? Compiler.codegen_for(Compiler* self, SourceSpan span, StmtFor stmt) {
    IrBuilder* b = &self.ir_builder;
    int first = b.get_fp().next_addr();
    int source_id = self.ast.ungroup(stmt.source);
    Expression* source = &self.ast.expressions[source_id];
    bool is_range = source.kind == RANGE;
    bool inclusive = is_range && source.data.range_expr.inclusive;
    int cursor, end, list_register;

    List{int} indices;
    defer indices.free();
    bool protect_path = false;
    int global_slot = -1;
    ExprId source_root = EXPR_INVALID;
    if (is_range) {
        // Direct range iteration captures both bounds without allocating a list.
        cursor = self.codegen_range_bound(source.data.range_expr.lo)!;
        end = self.codegen_range_bound(source.data.range_expr.hi)!;
    } else {
        int root = source_id;
        while (self.ast.expressions[root].kind == INDEX) {
            root = self.ast.ungroup(self.ast.expressions[root].data.index_expr.base);
        }
        source_root = root;
        Expression* base = &self.ast.expressions[root];
        protect_path = base.kind == VAR && (source_id != root || stmt.pair);
        if (base.kind == VAR) global_slot = self.global_for_slot(base.data.var_expr.symbol_id);
        if (protect_path) {
            list_register = self.codegen_for_path(source_id, &indices)!;
        } else {
            list_register = self.expr_codegen(source_id)!;
        }
        IrOp length_op = stmt.pair ? OBJECT_LENGTH : LIST_LENGTH;
        end = b.emit_value(INT, { .op = length_op, .span = span, .src1 = list_register });
        cursor = b.make_int(span, 0);
        if (global_slot >= 0) {
            b.get_bp().inst.push({
                .op = ENTER_GLOBAL_FOR, .span = span, .dst = global_slot, .src1 = (int)stmt.pair,
                .src2 = b.pack_operands(indices.array_view()), .src3 = (int)indices.len(),
            });
        } else if (protect_path) {
            int start = b.pack_operands(indices.array_view());
            self.for_paths.push({ base.data.var_expr.symbol_id, start, (int)indices.len(), stmt.pair });
        }
    }
    defer if (protect_path && global_slot < 0) self.for_paths.pop()!!;

    int one = b.make_int(span, 1);
    int check = b.make_basic_block(b.func_ptr);
    int body = b.make_basic_block(b.func_ptr);
    int advance = b.make_basic_block(b.func_ptr);
    int exit = b.make_basic_block(b.func_ptr);
    b.end_jump(span, check);

    b.set_block(check);
    int condition = b.make_binary(span, inclusive ? CMP_LE : CMP_LT, cursor, end);
    b.end_branch(span, condition, body, exit);

    b.set_block(body);
    int element = cursor;
    if (stmt.pair) {
        element = b.emit_value(DYNAMIC, { .op = OBJECT_KEY, .span = span, .src1 = list_register, .src2 = cursor });
        // Keep the original keys, but read current member values after compatible replacements.
        int first_read = b.get_fp().next_addr();
        int live = list_register;
        if (protect_path) {
            live = self.expr_codegen(source_root)!;
            foreach (index : indices) {
                live = b.emit_value(DYNAMIC, { .op = INDEX_VALUE, .span = span, .src1 = live, .src2 = index });
            }
        }
        int value = b.emit_value(DYNAMIC, { .op = INDEX_VALUE, .span = span, .src1 = live, .src2 = element });
        b.release_temps(span, first_read, value);
        self.store_variable(stmt.value_binding, stmt.value_symbol, value)!;
        b.release_temps(span, value, value + 1);
    } else if (!is_range) {
        Symbol*? binding = self.resolver.table.get_symbol_by_ref(stmt.symbol_id);
        if (catch err = binding) {
            self.diagnostics.report_symbol_failed_to_get_symbol_ref(stmt.binding);
            return SRC_ERROR~;
        }
        IrValueKind kind = self.ir_value_kind(stmt.binding.span, self.checker.table.types[binding.type_id].kind)!;
        element = b.emit_value(kind, { .op = INDEX_VALUE, .span = span, .src1 = list_register, .src2 = cursor });
    }
    self.store_variable(stmt.binding, stmt.symbol_id, element)!;
    if (!is_range) b.release_temps(span, element, element + 1);
    self.codegen_loop_body(span, stmt.body, { advance, exit })!;

    b.set_block(advance);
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

    b.set_block(exit);
    if (global_slot >= 0) b.get_bp().inst.push({ .op = LEAVE_GLOBAL_FOR, .span = span });
    StorageLocation binding = self.variable_storage(stmt.binding, stmt.symbol_id)!;
    b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = binding.slot, .src2 = 1 });
    if (stmt.pair) {
        StorageLocation value_slot = self.variable_storage(stmt.value_binding, stmt.value_symbol)!;
        b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = value_slot.slot, .src2 = 1 });
    }
    b.release_temps(span, first, end + 1);
}

fn int? Compiler.codegen_for_path(Compiler* self, ExprId id, List{int}* indices) {
    id = self.ast.ungroup(id);
    Expression* expr = &self.ast.expressions[id];
    if (expr.kind != INDEX) return self.expr_codegen(id);

    int base = self.codegen_for_path(expr.data.index_expr.base, indices)!;
    int index = self.expr_codegen(expr.data.index_expr.index)!;
    indices.push(index);
    IrValueKind kind = self.ir_value_kind(expr.span, self.checker.table.types[expr.type_id].kind)!;
    return self.ir_builder.emit_value(kind, { .op = INDEX_VALUE, .span = expr.span, .src1 = base, .src2 = index });
}

fn int Compiler.global_for_slot(Compiler* self, SymbolId id) {
    Symbol* symbol = &self.resolver.table.symbols[id];
    if (symbol.kind != GLOBAL_VAR && symbol.kind != STATIC_VAR) return -1;
    return self.resolver.table.storage.locations[symbol.location.storage_id].slot;
}

fn void Compiler.check_for_write(Compiler* self, SourceSpan span, SymbolId root, int[] indices, bool push) {
    IrBuilder* b = &self.ir_builder;
    int global_slot = self.global_for_slot(root);
    if (global_slot >= 0) {
        b.get_bp().inst.push({
            .op = CHECK_GLOBAL_FOR_WRITE, .span = span, .dst = global_slot,
            .src1 = (int)push, .src2 = b.pack_operands(indices), .src3 = (int)indices.len,
        });
        return;
    }
    foreach (path : self.for_paths) {
        if (path.root != root) continue;
        // A push only changes the list at the exact path. Assignment can also
        // replace an ancestor of that list.
        if (push ? indices.len != path.count : indices.len > path.count) continue;
        int start = (int)b.operands.len();
        foreach (i, index : indices) {
            int original = b.operands[path.start + i];
            b.operands.push(original);
            b.operands.push(index);
        }
        b.get_bp().inst.push({
            .op = CHECK_FOR_WRITE, .span = span, .src1 = (int)path.object, .src2 = start, .src3 = 2 * (int)indices.len,
        });
    }
}
