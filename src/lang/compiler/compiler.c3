//---------------------------------------------------------
// compiler context and utilities
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Compiler {
    Ast ast;
    IrBuilder ir_builder;
    BcBuilder bc_builder;
    ProgramImage* image;
    Diagnostics* diagnostics;
    Resolver resolver;
    Checker checker;
    int active_frame_root;
    LoopTargets loop_targets;
}


struct AssignmentRegisters {
    int source;
    int path_start;
    int path_count;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

fn void Compiler.init(Compiler* self, Diagnostics* diagnostics, ProgramImage* image) {
    self.diagnostics = diagnostics;
    self.image = image;
}

//---------------------------------------------------------
fn void? Compiler.compile(Compiler* self, ByteBuffer bytes) {

    Parser p = { .image = self.image };
    StmtId global_block = p.parse_module(&self.ast, self.diagnostics, bytes)!;
    if (self.ast.statements.is_empty()) {
        self.diagnostics.report_compiler_module_is_empty();
    }
    
    self.resolver.init(self.diagnostics);
    self.checker.init(self.diagnostics, &self.resolver.table);

    self.image.symbols = &self.resolver.table;
    self.register_palette_constants();
    self.register_timestep();
    self.register_punk_natives();

    BasicTypeIds types = self.checker.basic_types;
    TypeTable* table = &self.checker.table;
    ProgramImage* image = self.image;
    image.integer_type = types.type_int;
    image.integer_list_type = table.list_of(types.type_int);
    image.string_list_type = table.list_of(types.type_string);
    image.dynamic_list_type = types.type_list;
    image.grid_type = table.list_of(image.integer_list_type);

    self.resolver.resolve(&self.ast, self.image, global_block)!;
    if (self.diagnostics.has_errors) return SRC_ERROR~;
    self.checker.check(&self.ast, self.image, global_block)!;
    foreach (type : self.checker.table.types) {
        self.image.value_types.push({ .kind = type.kind, .child_id = type.child_id, .vector = type.vector, .matrix = type.matrix });
    }

    self.ir_builder.init(self.diagnostics);
    self.bc_builder.init(self.diagnostics, &self.ir_builder, self.image);
    
    self.diagnostics.info("Compiling Game");

    // Assign every target before emitting calls, including forward and recursive calls.
    foreach (&stmt : self.ast.statements) {
        if (stmt.kind != FUNCTION) continue;
        StmtFunction* function = &stmt.function_stmt;
        Symbol* symbol = self.resolver.table.get_symbol_by_ref(function.symbol)!!;
        symbol.func_id = self.ir_builder.make_function(function.name.text);
        IrFunction* ir_func = &self.ir_builder.funcs[symbol.func_id];
        ir_func.user_defined = true;
        ir_func.param_count = (int)function.params.len();
    }

    // codegen handlers
    for (int s = 0; s < self.ast.statements.len(); s++) {
        if (self.ast.statements[s].kind == HANDLER) {
            self.handler_codegen(s)!;
        } else if (self.ast.statements[s].kind == FUNCTION) {
            self.function_codegen(s)!;
        }
    }

    self.global_codegen(global_block)!;

    self.bc_builder.codegen()!;
    self.image.reserve_globals(self.resolver.table.storage.alloca_count.get(global_block)!!);
    foreach (symbol : self.resolver.table.symbols) {
        if (symbol.kind != GLOBAL_VAR) continue;
        StorageLocation location = self.resolver.table.storage.locations[symbol.location.storage_id];
        self.image.global_names.set(symbol.name, location.slot);
    }
}


//---------------------------------------------------------
fn void Compiler.register_palette_constants(Compiler* self) {
    foreach (index, name : Palette::names) {
        SymbolDeclareResult result = self.resolver.table.declare(name, CONSTANT, {});
        assert(result.success);
        Symbol* symbol = &self.resolver.table.symbols[result.id];
        symbol.type_id = self.checker.basic_types.type_int;
        symbol.location.const_id = (ConstId)self.checker.constants.len();
        self.checker.constants.push({ .kind = INT, .ival = (int)index });
    }
}


//---------------------------------------------------------
fn void Compiler.register_timestep(Compiler* self) {
    SymbolDeclareResult result = self.resolver.table.declare("dt", CONSTANT, {});
    assert(result.success);
    Symbol* symbol = &self.resolver.table.symbols[result.id];
    symbol.type_id = self.checker.basic_types.type_float;
    symbol.location.const_id = (ConstId)self.checker.constants.len();
    self.checker.constants.push({ .kind = FLOAT, .fval = CLOCK_STEP_SECONDS });
}


//---------------------------------------------------------
fn void Compiler.destroy(Compiler* self) {
    self.ast.destroy();
    self.resolver.destroy();
    self.checker.destroy();
}


//---------------------------------------------------------
fn void? Compiler.global_codegen(Compiler* self, int idx) {
    SourceSpan span = self.ast.statements[idx].span;
    int ftn = self.ir_builder.make_function("__global");
    self.ir_builder.set_function(ftn);

    int bb = self.ir_builder.make_basic_block();
    self.ir_builder.set_block(bb);

    self.active_frame_root = idx;
    self.stmt_codegen(idx)!;
    
    SourceSpan temp = span;
    temp.start = temp.end;
    self.ir_builder.make_ret_void(temp);
    self.ir_builder.verify_func(ftn)!;
}


//---------------------------------------------------------
fn void? Compiler.handler_codegen(Compiler* self, int idx) {
    StmtHandler* stmt = &self.ast.statements[idx].handler_stmt;

    String name = stmt.name;
    if (stmt.kind == TEST || stmt.kind == EVERY || stmt.kind == ON) {
        name = stmt.kind == TEST ? string::format(mem, "__test_%s", stmt.test_name) : string::format(mem, "__handler_%d", idx);
        self.image.folded_const_strings.push(name);
    }

    int ftn = self.ir_builder.make_function(name);
    if (stmt.kind == START || stmt.kind == UPDATE || stmt.kind == DRAW) {
        self.image.game_handlers[stmt.kind] = ftn + 1;
    }
    if (stmt.kind == EVERY) self.image.timers.push({ .function = ftn, .period_ns = stmt.period_ns });
    if (stmt.kind == ON) self.image.bindings.push({ .function = ftn, .action = stmt.action, .edge = stmt.input_edge });
    self.ir_builder.set_function(ftn);

    self.ir_builder.reserve_slots(self.resolver.table.storage.alloca_count.get(idx)!!);

    int bb = self.ir_builder.make_basic_block();
    self.ir_builder.set_block(bb);

    self.active_frame_root = idx;
    self.stmt_codegen(stmt.body)!;

    // A bare return or game-control statement may already have terminated
    // the final block. Add an implicit return only on a fallthrough path.
    if (self.ir_builder.get_bp().term.kind == OPEN) {
        SourceSpan temp = self.ast.statements[stmt.body].block_stmt.closing;
        self.ir_builder.make_ret_void(temp);
    }
    self.ir_builder.verify_func(ftn)!;
}


//---------------------------------------------------------
fn void? Compiler.stmt_codegen(Compiler* self, int idx) {
    // io::printn("stmt_codegen");
    Statement* stmt = &self.ast.statements[idx];
    SourceSpan span = stmt.span;
    int first_temp = self.ir_builder.get_fp().next_addr();
    switch (stmt.kind) {
        case RETURN:          return self.return_codegen(span, stmt.return_expr);
        case BLOCK:           return self.stmt_codegen_block(&stmt.block_stmt);
        case IF:              return self.stmt_codegen_if(span, stmt.if_stmt);
        case WHILE:           return self.codegen_while(span, stmt.while_stmt);
        case FOR:             return self.codegen_for(span, stmt.for_stmt);
        case BREAK:           self.ir_builder.end_jump(span, self.loop_targets.exit); return;
        case CONTINUE:        self.ir_builder.end_jump(span, self.loop_targets.next); return;
        case RESTART:         self.ir_builder.end_control(span, RESTART); return;
        case STOP:            self.ir_builder.end_control(span, STOP); return;
        case QUIT:            self.ir_builder.end_control(span, QUIT); return;
        case EXPRESSION:      self.stmt_codegen_expr(span, stmt)!;
        case ASSIGN:          self.stmt_codegen_assign(&stmt.assign_stmt)!;
        case COMPOUND_ASSIGN: self.stmt_codegen_compound_assign(&stmt.compound_assign_stmt)!;
        case CONST: return;
        case STATIC_DECL_GROUP:
            return self.stmt_static_decl_group(span, stmt.var_decl_group_stmt);
        case VAR_DECL_GROUP: self.stmt_var_decl_group(stmt.var_decl_group_stmt)!;
        default:
            self.diagnostics.report_compiler_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
    self.ir_builder.release_temps(span, first_temp, self.ir_builder.get_fp().next_addr());
}


//---------------------------------------------------------
fn void? Compiler.stmt_codegen_expr(Compiler* self, SourceSpan span, Statement* stmt) {
    ExprId id = stmt.expression;
    Expression* expr = &self.ast.expressions[id];

    if (expr.kind == LIST_METHOD) {
        ExprListMethod method = expr.list_method_expr;
        if (method.native_symbol != SYMBOL_INVALID) {
            self.codegen_call(span, method.name, method.native_symbol, method.args, TYPE_INVALID)!;
            return;
        }
        StorageWriteKind operation = collection_write_kind(method.name.text);
        if (operation != REPLACE) return self.codegen_collection_mutation(span, method, operation);
    }
    self.expr_codegen(id)!;
}




//---------------------------------------------------------
fn void? Compiler.stmt_codegen_if(Compiler* self, SourceSpan span, StmtIf branch) {
    IrBuilder* b = &self.ir_builder;
    int first_temp = b.get_fp().next_addr();
    int condition = self.expr_codegen(branch.condition)!;

    // the branch consumes the bool, all other condition temporaries are dead here.
    b.release_temps(span, first_temp, condition);
    b.release_temps(span, condition + 1, b.get_fp().next_addr());
    int then_block = b.make_basic_block();
    int join_block = b.make_basic_block();
    bool has_else = branch.else_branch != STMT_INVALID;
    int else_block = has_else ? b.make_basic_block() : join_block;
    b.end_branch(self.ast.expressions[branch.condition].span, condition, then_block, else_block);

    b.set_block(then_block);
    self.stmt_codegen(branch.then_branch)!;
    self.jump_if_open(span, join_block);
    if (has_else) {
        b.set_block(else_block);
        self.stmt_codegen(branch.else_branch)!;
        self.jump_if_open(span, join_block);
    }
    b.set_block(join_block);
}


//---------------------------------------------------------
fn void? Compiler.stmt_codegen_block(Compiler* self, StmtBlock* stmt) {
    if (self.codegen_split_length_block(stmt)!) return;
    foreach (s : stmt.body) {
        if (self.ir_builder.get_bp().term.kind != OPEN) break;
        self.stmt_codegen(s)!;
    }
}


//---------------------------------------------------------
fn void? Compiler.stmt_static_decl_group(Compiler* self, SourceSpan span, StmtVarDeclGroup stmt) {
    int slot = self.variable_storage(stmt.ids[0], stmt.symbols[0])!.slot;
    IrBuilder* b = &self.ir_builder;
    int ready = b.emit_value(BOOL, BEGIN_STATIC, span, slot);
    int initialize = b.make_basic_block();
    int done = b.make_basic_block();
    b.end_branch(span, ready, done, initialize);

    b.set_block(initialize);
    int first_temp = b.get_fp().next_addr();
    self.stmt_var_decl_group(stmt)!;
    b.get_bp().inst.push({ .op = END_STATIC, .span = span });
    b.release_temps(span, first_temp, b.get_fp().next_addr());
    b.end_jump(span, done);
    b.set_block(done);
}


//---------------------------------------------------------
fn void? Compiler.stmt_var_decl_group(Compiler* self, StmtVarDeclGroup stmt) {
    if (stmt.reference && stmt.symbols.len() == 1 && self.emit_list_reference_binding(stmt)!) return;
    List{int} values; defer values.free();

    foreach (i, id : stmt.symbols) {
        TypeId expected = self.resolver.table.symbols[id].type_id;

        if (stmt.exprs.is_empty()) {
            SourceSpan span = self.resolver.table.symbols[id].declare_span;
            values.push(self.codegen_default_value(span, expected)!);
        } else {
            ExprId src = stmt.exprs[i];
            Expression* expr = &self.ast.expressions[src];
            if (stmt.reference) {
                Expression* marker = &self.ast.expressions[self.ast.ungroup(src)];
                values.push(self.codegen_reference(marker.unary_expr.rhs, marker.span, expected)!);
                continue;
            }
            int value = stmt.symbols.len() == 1 ? self.plain_local(src)! : -1;
            if (value < 0) value = self.expr_codegen(src)!;
            TypeId actual = expr.type_id;
            SourceSpan span = expr.span;
            values.push(self.codegen_store_coercion(span, value, actual, expected)!);
        }
    }

    foreach (i, id : stmt.symbols) {
        if (stmt.reference) {
            int slot = self.variable_storage(stmt.ids[i], id)!.slot;
            self.ir_builder.emit_mov(stmt.ids[i].span, slot, values[i]);
            self.ir_builder.release_temps(stmt.ids[i].span, values[i], values[i] + 1);
        } else {
            self.store_variable(stmt.ids[i], id, values[i])!;
        }
    }
}


//---------------------------------------------------------
fn void? Compiler.stmt_codegen_assign(Compiler* self, StmtAssign* stmt) {
    List{AssignmentRegisters} registers;
    defer registers.free();

    // Evaluate sources, capture destinations, then commit stores.
    foreach (i, source : stmt.sources) {
        Expression* expr = &self.ast.expressions[source];
        TypeId expected = self.ast.expressions[stmt.targets[i]].type_id;
        Expression* target = &self.ast.expressions[self.ast.ungroup(stmt.targets[i])];
        bool fixed_target = target.kind == VAR || (target.kind == INDEX &&
            self.ast.expressions[self.ast.ungroup(target.index_expr.base)].kind == VAR &&
            self.read_only_selector(target.index_expr.index));
        int stored_local = stmt.targets.len() == 1 && fixed_target ? self.plain_number_local(source)! : -1;
        if (stored_local < 0 && stmt.targets.len() == 1 && fixed_target) {
            int source_slot = self.plain_local(source)!;
            if (target.kind == VAR) {
                stored_local = source_slot;
            } else {
                int base_slot = self.plain_local(target.index_expr.base)!;
                // Distinct ordinary slots keep their own ownership throughout the store.
                if (base_slot >= 0 && base_slot != source_slot) stored_local = source_slot;
            }
        }
        int value = stored_local >= 0 ? stored_local : self.expr_codegen(source)!;
        int captured = self.codegen_store_coercion(expr.span, value, expr.type_id, expected)!;
        TypeKind kind = self.checker.table.types[expr.type_id].kind;
        // Conversion faults belong to source evaluation, before any later source or selector runs.
        bool store_can_round = kind == FLOAT && stmt.targets.len() == 1 &&
            self.ast.expressions[self.ast.ungroup(stmt.targets[i])].kind == VAR;
        if (stored_local < 0 && captured == value && (kind == INT || kind == FLOAT || kind == VAR) && !store_can_round &&
            !(kind == INT && self.ir_builder.known_stored_int(value))) {
            IrBuilder* b = &self.ir_builder;
            IrValueKind result = self.ir_value_kind(expr.span, kind)!;
            captured = b.emit_value(result, COERCE_VALUE, expr.span, value, expected);
        }
        registers.push({ .source = captured });
    }

    if (stmt.targets.len() == 1 && self.emit_static_member_store(stmt.targets[0], registers[0].source)!) return;

    List{int} indices;
    defer indices.free();
    bool protect_writes = stmt.targets.len() > 1;
    foreach (i, id : stmt.targets) {
        indices.clear();
        Expression* target = &self.ast.expressions[self.ast.ungroup(id)];
        if (target.kind == INDEX) {
            if (!protect_writes) {
                ExprId root = self.ast.index_root(id);
                ExprVar variable = self.ast.expressions[root].var_expr;
                if (self.resolver.table.symbols[variable.symbol_id].reference) {
                    // A stale receiver must fail before selector expressions run.
                    StorageLocation loc = self.variable_storage(variable.id, variable.symbol_id)!;
                    self.ir_builder.get_bp().inst.push({
                        .op = VALIDATE_REFERENCE, .span = self.ast.expressions[root].span,
                        .src1 = loc.kind == GLOBAL_SLOT ? ~loc.slot : loc.slot,
                    });
                }
            }
            self.codegen_index_path(id, &indices, protect_writes)!;
        }
        registers[i].path_start = self.ir_builder.pack_operands(indices.array_view());
        registers[i].path_count = (int)indices.len();
    }

    // Address and source expressions have already run. Only the destination
    // writes belong to this transaction.
    IrBuilder* builder = &self.ir_builder;
    SourceSpan span = self.ast.expressions[stmt.targets[0]].span;
    if (protect_writes) builder.get_bp().inst.push({ .op = BEGIN_ASSIGNMENT, .span = span });
    foreach (i, id : stmt.targets) {
        AssignmentRegisters captured = registers[i];
        Expression* target = &self.ast.expressions[self.ast.ungroup(id)];
        if (captured.path_count == 0) {
            ExprVar variable = target.var_expr;
            self.store_variable(variable.id, variable.symbol_id, captured.source)!;
        } else {
            self.emit_path_write(INDEX_STORE, target.span, id, captured)!;
        }
    }
    if (protect_writes) builder.get_bp().inst.push({ .op = END_ASSIGNMENT, .span = span });
}


//---------------------------------------------------------
fn bool? Compiler.emit_static_member_store(Compiler* self, ExprId id, int source) {
    Expression* target = &self.ast.expressions[self.ast.ungroup(id)];
    if (target.kind != INDEX) return false;
    Expression* receiver = &self.ast.expressions[self.ast.ungroup(target.index_expr.base)];
    Expression* key = &self.ast.expressions[self.ast.ungroup(target.index_expr.index)];
    if (receiver.kind != VAR || self.checker.table.types[receiver.type_id].kind != OBJ ||
        key.kind != LITERAL || key.literal.kind != STRING) return false;
    int base = self.plain_local(target.index_expr.base, allow_reference: true)!;
    if (base < 0) return false;

    IrBuilder* builder = &self.ir_builder;
    int literal = (int)builder.statics.len();
    builder.statics.push({ .kind = STRING, .sval = key.literal.text });
    int receiver_span = -1;
    if (self.resolver.table.symbols[receiver.var_expr.symbol_id].reference) {
        receiver_span = (int)self.image.index_receivers.len();
        self.image.index_receivers.push(receiver.span);
    }
    builder.get_bp().inst.push({
        .op = INDEX_STORE_STATIC, .span = target.span, .dst = base, .src1 = source,
        .src2 = literal, .src3 = receiver_span,
    });
    return true;
}

fn void? Compiler.codegen_index_path(Compiler* self, ExprId id, List{int}* indices, bool validate_leaf) {
    List{ExprId} path;
    defer path.free();
    ExprId root = self.ast.ungroup(id);
    while (self.ast.expressions[root].kind == INDEX) {
        path.push(root);
        root = self.ast.ungroup(self.ast.expressions[root].index_expr.base);
    }
    int base = -1;
    if (path.len() > 1 || (validate_leaf && path.len())) base = self.expr_codegen(root)!;
    for (sz i = (sz)path.len(); i > 0; i--) {
        Expression* step = &self.ast.expressions[path[i - 1]];
        int index = self.expr_codegen(step.index_expr.index)!;
        indices.push(index);
        // Intermediate receivers must exist before any later selector can run.
        if (i > 1 || validate_leaf) {
            IrValueKind kind = self.ir_value_kind(step.span, self.checker.table.types[step.type_id].kind)!;
            base = self.ir_builder.emit_value(kind, INDEX_VALUE, step.span, base, index);
        }
    }
}


//---------------------------------------------------------
fn void? Compiler.emit_path_write(Compiler* self, IrOp op, SourceSpan span, ExprId receiver, AssignmentRegisters args) {
    ExprId root = self.ast.index_root(receiver);
    ExprVar variable = self.ast.expressions[root].var_expr;
    StorageLocation loc = self.variable_storage(variable.id, variable.symbol_id)!;

    // globals use the bitwise complement of their slot, keeping local registers nonnegative.
    int address = loc.kind == GLOBAL_SLOT ? ~loc.slot : loc.slot;
    self.ir_builder.get_bp().inst.push({
        .op = op, .span = span, .dst = address,
        .src1 = args.source, .src2 = args.path_start, .src3 = args.path_count,
    });
}


//---------------------------------------------------------
fn void? Compiler.stmt_codegen_compound_assign(Compiler* self, StmtCompoundAssign* stmt) {
    Expression* target = &self.ast.expressions[self.ast.ungroup(stmt.target)];
    TypeKind kind = self.checker.table.types[target.type_id].kind;
    int old_value = (kind == VECTOR || kind == INT || kind == FLOAT) ? self.plain_local(stmt.target)! : -1;
    int rhs = old_value >= 0 ? self.plain_local(stmt.source)! : -1;
    if (rhs < 0) rhs = self.expr_codegen(stmt.source)!;
    if (self.emit_indexed_integer_update(target, stmt, rhs)!) return;
    int fast_update = self.begin_member_update(target, stmt, rhs)!;
    List{int} path;
    defer path.free();
    if (old_value >= 0 && (kind == INT || kind == FLOAT) && stmt.op.kind == PLUS && stmt.result_type == target.type_id) {
        // The following store is the only consumer of this result.
        IrValueKind result_kind = kind == INT ? INT : FLOAT;
        int result = self.ir_builder.emit_value(result_kind, ADD_STORE_LOCAL, stmt.op.span, old_value, rhs);
        return self.store_variable(target.var_expr.id, target.var_expr.symbol_id, result);
    }
    if (old_value < 0) old_value = self.codegen_for_path(stmt.target, &path)!;
    int result = self.codegen_binary_operation(stmt.op, target.type_id, old_value, rhs)!;
    int value = self.codegen_store_coercion(stmt.op.span, result, stmt.result_type, target.type_id)!;
    if (target.kind == VAR) {
        return self.store_variable(target.var_expr.id, target.var_expr.symbol_id, value);
    }
    int start = self.ir_builder.pack_operands(path.array_view());
    self.emit_path_write(INDEX_STORE, stmt.op.span, stmt.target, {
        .source = value, .path_start = start, .path_count = (int)path.len(),
    })!;
    if (fast_update >= 0) {
        List{IrInst}* instructions = &self.ir_builder.get_bp().inst;
        (*instructions)[fast_update].src3 = (int)instructions.len() - fast_update - 1;
    }
}

fn int? Compiler.begin_member_update(Compiler* self, Expression* target, StmtCompoundAssign* stmt, int operand) {
    if (target.kind != INDEX) return -1;
    Expression* receiver = &self.ast.expressions[self.ast.ungroup(target.index_expr.base)];
    Expression* key = &self.ast.expressions[self.ast.ungroup(target.index_expr.index)];
    if (receiver.kind != VAR || self.checker.table.types[receiver.type_id].kind != OBJ ||
        key.kind != LITERAL || key.literal.kind != STRING) return -1;
    int base = self.plain_local(target.index_expr.base, allow_reference: true)!;
    if (base < 0) return -1;
    IrOp op;
    switch (stmt.op.kind) {
        case PLUS: op = TRY_MEMBER_ADD;
        case MINUS: op = TRY_MEMBER_SUB;
        case STAR: op = TRY_MEMBER_MUL;
        default: return -1;
    }
    // The following fallback uses only fixed-width bytecodes for a local,
    // a literal selector, scalar arithmetic, and a one-key store.
    IrBuilder* builder = &self.ir_builder;
    int literal = (int)builder.statics.len();
    builder.statics.push({ .kind = STRING, .sval = key.literal.text });
    List{IrInst}* instructions = &builder.get_bp().inst;
    int marker = (int)instructions.len();
    instructions.push({ .op = op, .span = stmt.op.span, .dst = base, .src1 = operand, .src2 = literal });
    return marker;
}


//---------------------------------------------------------
fn bool? Compiler.emit_indexed_integer_update(Compiler* self, Expression* target, StmtCompoundAssign* stmt, int source) {
    if (target.kind != INDEX || target.type_id != self.checker.basic_types.type_int ||
        stmt.result_type != target.type_id || !self.read_only_selector(target.index_expr.index)) return false;
    VmOp? operation = numeric_opcode(stmt.op.kind);
    if (catch err = operation) return false;
    if (operation != ADD && operation != SUB && operation != MUL) return false;
    int list = self.plain_local(target.index_expr.base)!;
    if (list < 0) return false;
    TypeId list_type = self.ast.expressions[target.index_expr.base].type_id;
    if (self.checker.table.types[list_type].kind != LIST) return false;
    int key = self.plain_int_local(target.index_expr.index)!;
    if (key < 0) key = self.expr_codegen(target.index_expr.index)!;
    int update = (int)self.image.integer_updates.len();
    self.image.integer_updates.push({ .index_span = target.span, .operation = operation });
    self.ir_builder.get_bp().inst.push({
        .op = INDEX_UPDATE_INT, .span = stmt.op.span, .dst = list, .src1 = source, .src2 = key, .src3 = update,
    });
    return true;
}

fn StorageLocation? Compiler.variable_storage(Compiler* self, Token target, SymbolId id) {
    Symbol* symbol = self.resolver.table.require_symbol(id, target, self.diagnostics)!;
    return self.checked_storage_location(target, symbol);
}


//---------------------------------------------------------
fn StorageLocation? Compiler.checked_storage_location(Compiler* self, Token target, Symbol* symbol) {
    if (symbol.location.storage_id < 0 || symbol.location.storage_id >= self.resolver.table.storage.locations.len()) {
        self.diagnostics.error(COMPILER, target.span, "variable has no storage location.");
        return IR_ERROR~;
    }
    StorageLocation loc = self.resolver.table.storage.locations[symbol.location.storage_id];
    if (loc.kind != GLOBAL_SLOT && loc.kind != FRAME_SLOT) {
        self.diagnostics.report_compiler_unexpected_storage_location_kind(target.span, loc.kind);
        return IR_ERROR~;
    }
    if (loc.kind == FRAME_SLOT && loc.frame_root != self.active_frame_root) {
        self.diagnostics.report_compiler_storage_root_doesnt_match_frame_root(target.span, loc.frame_root, self.active_frame_root);
        return IR_ERROR~;
    }
    return loc;
}


//---------------------------------------------------------
fn void? Compiler.store_variable(Compiler* self, Token target, SymbolId id, int value) {
    StorageLocation loc = self.variable_storage(target, id)!;
    IrOp op = loc.kind == GLOBAL_SLOT ? STORE_GLOBAL : STORE_LOCAL;
    self.ir_builder.make_store_var(op, target.span, loc.slot, value);
}


//---------------------------------------------------------
fn int? Compiler.codegen_default_value(Compiler* self, SourceSpan span, TypeId type) {
    switch (self.checker.table.types[type].kind) {
        case BOOL:   return self.ir_builder.make_bool(span, false);
        case FLOAT:  return self.ir_builder.make_float(span, 0.0);
        case INT:    return self.ir_builder.make_int(span, 0);
        case STRING: return self.ir_builder.make_static_string(span, "");
        case OBJ:    return self.codegen_object_literal(span, {});
        case LIST: return self.ir_builder.emit_value(LIST, LIST_NEW, span, type);
        case VECTOR: return self.ir_builder.emit_value(VECTOR, VECTOR_NEW, span, type);
        case MATRIX: return self.ir_builder.emit_value(MATRIX, MATRIX_NEW, span, type);
        default:
            self.diagnostics.report_compiler_cannot_make_default_value(span);
            break;
    }
    return IR_ERROR~;
}


//---------------------------------------------------------
fn int? Compiler.codegen_store_coercion(Compiler* self, SourceSpan span, int value, TypeId src, TypeId dst) {
    if (src == dst) return value;

    Type* src_type = &self.checker.table.types[src];
    Type* dst_type = &self.checker.table.types[dst];
    
    if (src_type.kind == INT && dst_type.kind == FLOAT) {
        return self.ir_builder.emit_value(FLOAT, CAST_INT_TO_FLOAT, span, value);
    }

    if (dst_type.kind == VAR || dst_type.kind == NUMERIC ||
        dst_type.kind == SIZED || dst_type.kind == LIST_INPUT || dst_type.kind == DRAW_PAIR) return value;
    if (src_type.kind == VAR || (src_type.kind == LIST && dst_type.kind == LIST) ||
        (src_type.kind.matrix_like() && dst_type.kind.matrix_like())) {
        IrValueKind kind = self.ir_value_kind(span, dst_type.kind)!;
        return self.ir_builder.emit_value(kind, COERCE_VALUE, span, value, dst);
    }
    self.diagnostics.report_compiler_cannot_coerce_types(span, src_type.full_name, dst_type.full_name);
    return IR_ERROR~;
}


//---------------------------------------------------------
fn int? Compiler.codegen_call(Compiler* self, SourceSpan span, Token name, SymbolId sym_id, List{CallArgument} args, TypeId result_type) {
    Symbol* callee = self.resolver.table.require_symbol(sym_id, name, self.diagnostics)!;
    
    int first_temp = self.ir_builder.get_fp().next_addr();
    List{int} values;
    defer values.free();
    Signature signature = self.checker.signatures.sigs[callee.sig_id];
    bool user_call = callee.kind == FUNCTION;
    NativeFnPtr native = user_call ? null : self.image.native_funcs[callee.func_id].func;
    if (native == &native_dot && args.len() == 2 && result_type != TYPE_INVALID) {
        int[2] slots = { -1, -1 };
        foreach (arg : args) {
            TypeId type = self.ast.expressions[arg.value].type_id;
            if (self.checker.table.types[type].kind != VECTOR) break;
            slots[arg.parameter] = self.plain_local(arg.value)!;
        }
        if (slots[0] >= 0 && slots[1] >= 0) {
            IrValueKind result = self.ir_value_kind(span, self.checker.table.types[result_type].kind)!;
            return self.ir_builder.emit_value(result, DOT_VECTOR, span, slots[0], slots[1]);
        }
    }
    if (native == &native_str_starts_with && args.len() == 2) {
        ExprId source = args[args[0].parameter == 0 ? 0 : 1].value;
        ExprId prefix = args[args[0].parameter == 1 ? 0 : 1].value;
        Expression* literal = &self.ast.expressions[self.ast.ungroup(prefix)];
        int slot = self.plain_local(source)!;
        if (slot >= 0 && self.ast.expressions[source].type_id == self.checker.basic_types.type_string &&
            literal.kind == LITERAL && literal.literal.kind == STRING) {
            int constant = (int)self.ir_builder.statics.len();
            self.ir_builder.statics.push({ .kind = STRING, .sval = literal.literal.text });
            return self.ir_builder.emit_value(BOOL, STRING_PREFIX_LITERAL, span, slot, constant);
        }
    }
    if (native == &native_str_split || native == &native_str_lines || native == &native_str_replace) {
        bool borrow = true;
        foreach (arg : args) borrow = borrow && self.read_only_selector(arg.value);
        if (borrow) return self.codegen_readonly_string_call(span, callee.func_id, args, result_type);
    }
    if (native == &native_str_try_as_int && args.len() == 2) {
        CallArgument output = args[args[0].parameter == 1 ? 0 : 1];
        if (output.reference_type == self.checker.basic_types.type_int) {
            Expression* marker = &self.ast.expressions[self.ast.ungroup(output.value)];
            int slot = self.plain_int_local(marker.unary_expr.rhs)!;
            if (slot >= 0) {
                ExprId input = args[args[0].parameter == 0 ? 0 : 1].value;
                Expression* text = &self.ast.expressions[input];
                int value = self.expr_codegen(input)!;
                int string_value = self.codegen_store_coercion(text.span, value, text.type_id,
                    self.checker.basic_types.type_string)!;
                int result = self.ir_builder.emit_value(BOOL, PARSE_INT_LOCAL, span, string_value, slot);
                self.ir_builder.release_temps(span, first_temp, result);
                return result;
            }
        }
    }
    if (native == &native_div && args.len() == 2) {
        ExprId dividend = args[args[0].parameter == 0 ? 0 : 1].value;
        ExprId divisor = args[args[0].parameter == 1 ? 0 : 1].value;
        int slot = self.plain_int_local(dividend)!;
        Expression* literal = &self.ast.expressions[self.ast.ungroup(divisor)];
        if (slot >= 0 && literal.kind == LITERAL && literal.literal.kind == INTEGER) {
            int? value = literal.literal.text.to_int();
            if (try value && value > 0) return self.codegen_constant_divide(span, slot, value);
        }
    }
    if (!user_call && args.len() == 1 && signature.param_count == 1 && signature.infer_result == null &&
        self.checker.signatures.params[signature.param_start].type == self.ast.expressions[args[0].value].type_id &&
        result_type != TYPE_INVALID) {
        int slot = self.plain_number_local(args[0].value)!;
        if (slot >= 0) {
            IrValueKind result = self.ir_value_kind(span, self.checker.table.types[result_type].kind)!;
            return self.ir_builder.emit_value(result, CALL_NATIVE_LOCAL_NUMBER, span, callee.func_id, slot, 1);
        }
    }
    if (signature.binds_arguments) {
        // An unwritten frame register carries an omitted argument to the callee.
        int unset = args.len() < signature.param_count ? self.ir_builder.reserve_value(INVALID) : -1;
        for (int i = 0; i < signature.param_count; i++) values.push(unset);
    }
    foreach (i, arg : args) {
        int parameter = signature.binds_arguments ? arg.parameter : (int)i;
        if (arg.reference_type != TYPE_INVALID) {
            Expression* marker = &self.ast.expressions[self.ast.ungroup(arg.value)];
            values[parameter] = self.codegen_reference(marker.unary_expr.rhs, marker.span, arg.reference_type)!;
            continue;
        }
        int value = self.expr_codegen(arg.value)!;
        if (parameter < signature.param_count) {
            Expression* expr = &self.ast.expressions[arg.value];
            TypeId expected = self.checker.signatures.params[signature.param_start + (sz)parameter].type;
            value = self.codegen_store_coercion(expr.span, value, expr.type_id, expected)!;
        }
        if (signature.binds_arguments) {
            values[parameter] = value;
        } else {
            values.push(value);
        }
    }
    IrValueKind kind = INVALID;
    if (result_type != TYPE_INVALID) {
        kind = self.ir_value_kind(span, self.checker.table.types[result_type].kind)!;
    }
    int end_temp = self.ir_builder.get_fp().next_addr();
    if (!user_call && kind != INVALID && values.len()) {
        IrFunction* function = self.ir_builder.get_fp();
        IrOp? intrinsic = IR_ERROR~;
        IrValueKind first = function.values[values[0]].kind;
        if (values.len() == 2) {
            IrValue divisor = function.values[values[1]];
            if (native == &native_div && first == INT && divisor.kind == INT && divisor.constant && divisor.ival > 0) {
                int result = self.codegen_constant_divide(span, values[0], divisor.ival);
                self.ir_builder.release_temps(span, first_temp, end_temp);
                return result;
            }
            IrValueKind second = divisor.kind;
            if (native == &native_dot && first == VECTOR && second == VECTOR) intrinsic = DOT_VECTOR;
            if (native == &native_str_starts_with && first == STRING && second == STRING) intrinsic = STRING_PREFIX;
        }
        if (values.len() == 1 && native == &native_len && (first == STRING || first == LIST)) intrinsic = COLLECTION_LENGTH;
        if (try intrinsic) {
            int second = values.len() == 2 ? values[1] : 0;
            int result = self.ir_builder.emit_value(kind, intrinsic, span, values[0], second);
            self.ir_builder.release_temps(span, first_temp, end_temp);
            return result;
        }
    }
    IrOp call_op = user_call ? CALL_USER : CALL_NATIVE;
    if (values.len() && values[0] >= first_temp) {
        // A consecutive run of fresh temporaries is already an argument window.
        // Only the cleanup below can observe these registers after the call.
        bool contiguous = true;
        foreach (i, reg : values) {
            if (reg == values[0] + (int)i) continue;
            contiguous = false;
            break;
        }
        if (contiguous) call_op = user_call ? CALL_USER_TEMP : CALL_NATIVE_TEMP;
    }
    int result = self.ir_builder.make_call(span, call_op, callee.func_id, values, kind);
    self.ir_builder.release_temps(span, first_temp, end_temp);
    if (signature.infer_result != null && kind == LIST) {
        // A native may retain a dynamic input's concrete list type. Enforce the checked result type.
        self.ir_builder.get_bp().inst.push({ .op = COERCE_VALUE, .span = span, .dst = result, .src1 = result, .src2 = result_type });
    }
    return result;
}


//---------------------------------------------------------
fn int Compiler.codegen_constant_divide(Compiler* self, SourceSpan span, int dividend, int divisor) {
    int shift = -1;
    if ((divisor & (divisor - 1)) == 0) {
        shift = 0;
        for (int power = divisor; power > 1; power >>= 1) shift++;
    }
    return self.ir_builder.emit_value(INT, INT_DIV_CONST, span, dividend, divisor, shift);
}

fn int? Compiler.codegen_readonly_string_call(Compiler* self, SourceSpan span, int function,
    List{CallArgument} args, TypeId result_type) {
    IrBuilder* builder = &self.ir_builder;
    TypeId string_type = self.checker.basic_types.type_string;
    int first = builder.get_fp().next_addr();
    int[3] operands;
    foreach (arg : args) {
        Expression* expr = &self.ast.expressions[self.ast.ungroup(arg.value)];
        if (expr.kind == LITERAL && expr.literal.kind == STRING) {
            operands[arg.parameter] = ~(int)builder.statics.len();
            builder.statics.push({ .kind = STRING, .sval = expr.literal.text });
            continue;
        }
        int value = expr.type_id == string_type ? self.plain_local(arg.value)! : -1;
        if (value < 0) {
            value = self.expr_codegen(arg.value)!;
            value = self.codegen_store_coercion(expr.span, value, expr.type_id, string_type)!;
        }
        operands[arg.parameter] = value;
    }
    int end = builder.get_fp().next_addr();
    IrValueKind kind = result_type == TYPE_INVALID ? INVALID : self.ir_value_kind(span, self.checker.table.types[result_type].kind)!;
    int register = kind == INVALID ? -1 : builder.reserve_value(kind);
    builder.get_bp().inst.push({
        .op = CALL_READONLY_STRINGS, .span = span, .dst = register, .src1 = function,
        .src2 = builder.pack_operands(operands[:args.len()]), .src3 = (int)args.len(),
    });
    builder.release_temps(span, first, end);
    return register;
}

fn int? Compiler.expr_codegen(Compiler* self, int idx) {
    Expression* expr = &self.ast.expressions[idx];
    SourceSpan span = expr.span;
    // io::printn(span);

    switch (expr.kind) {
        case TYPEOF:
        case TYPE_VALUE: return self.expr_codegen_inspection(span, expr)!;
        case BINARY:  return self.expr_codegen_binary(span, expr.binary_expr)!;
        case RANGE:   return self.codegen_range(span, expr.type_id, expr.range_expr);
        case SLICE:   return self.codegen_slice(span, expr.type_id, expr.slice_expr);
        case CALL:    return self.codegen_call(span, expr.call_expr.id, expr.call_expr.symbol_id, expr.call_expr.args, expr.type_id)!;
        case CAST:    return self.expr_codegen_cast(span, expr.cast_expr, expr.type_id)!;
        case INDEX:   return self.expr_codegen_index(span, expr.type_id, &expr.index_expr)!;
        case COORDINATE:
            int column = self.expr_codegen(expr.coordinate_expr.column)!;
            int row = self.expr_codegen(expr.coordinate_expr.row)!;
            return self.ir_builder.emit_value(INT, MATRIX_COORDINATE, span, column, row);
        case OBJECT_LITERAL: return self.codegen_object_literal(span, expr.object_expr);
        case LIST_LITERAL: return self.codegen_list_literal(span, expr.type_id, expr.list_expr)!;
        case LIST_METHOD: return self.codegen_list_method(span, expr.list_method_expr)!;
        case GROUP:   return self.expr_codegen(expr.grouped)!;
        case LITERAL: return self.expr_codegen_literal(span, expr.literal)!;
        case TERNARY: return self.expr_codegen_ternary(span, expr.ternary_expr, expr.type_id)!;
        case LOGICAL: return self.expr_codegen_logical(span, expr.logical_expr)!;
        case PI:      return self.ir_builder.make_float(span, PI);
        case UNARY:   return self.expr_codegen_unary(span, expr.unary_expr)!;
        case VAR:     return self.expr_codegen_var(span, expr.var_expr)!;
        default:
            self.diagnostics.report_compiler_unexpected_expression_kind(*expr);
            break;
    }
    return IR_ERROR~;
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_cast(Compiler* self, SourceSpan span, ExprCast expr, TypeId type) {
    int value = self.expr_codegen(expr.value)!;
    TypeId source = self.ast.expressions[expr.value].type_id;
    if (source == type) {
        TypeKind kind = self.checker.table.types[type].kind;
        if (kind != INT && kind != FLOAT) return value;
        IrValueKind ir_kind = self.ir_value_kind(span, kind)!;
        return self.ir_builder.emit_value(ir_kind, COERCE_VALUE, span, value, type);
    }
    switch (self.checker.table.types[type].kind) {
        case INT:    return self.ir_builder.emit_value(INT, CAST_TO_INT, span, value);
        case BOOL:
        case ENUM:
        case LIST:
        case OBJ:
        case FLOAT:  return self.codegen_store_coercion(span, value, source, type);
        case VECTOR:
        case MATRIX:
            IrValueKind kind = self.ir_value_kind(span, self.checker.table.types[type].kind)!;
            return self.ir_builder.emit_value(kind, COERCE_VALUE, span, value, type, 1);
        case STRING: return self.ir_builder.emit_value(STRING, CAST_TO_STRING, span, value);
        default:
            self.diagnostics.report_compiler_unexpected_ir_type_kind(span, self.checker.table.types[type].kind);
            return IR_ERROR~;
    }
}


//---------------------------------------------------------
fn bool Compiler.read_only_selector(Compiler* self, ExprId id) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(id)];
    switch (expr.kind) {
        case LITERAL:
        case VAR: return true;
        case INDEX: return self.read_only_selector(expr.index_expr.base) && self.read_only_selector(expr.index_expr.index);
        case BINARY: return self.read_only_selector(expr.binary_expr.lhs) && self.read_only_selector(expr.binary_expr.rhs);
        default: return false;
    }
}

fn int? Compiler.expr_codegen_index(Compiler* self, SourceSpan span, TypeId type, ExprIndex* expr) {
    IrBuilder* b = &self.ir_builder;
    int first_temp = b.get_fp().next_addr();
    ExprId selector = self.ast.ungroup(expr.index);
    int index_local = self.plain_int_local(selector)!;
    int base = -1;
    IrOp op = INDEX_VALUE;
    int receiver = 0;
    // A read-only selector cannot change the receiver.
    if (index_local >= 0 || self.read_only_selector(selector)) {
        base = self.plain_local(expr.base, allow_reference: true)!;
        ExprId id = self.ast.ungroup(expr.base);
        if (base >= 0 && self.resolver.table.symbols[self.ast.expressions[id].var_expr.symbol_id].reference) {
            op = INDEX_REFERENCE;
            receiver = (int)self.image.index_receivers.len();
            SourceSpan receiver_span = self.ast.expressions[id].span;
            self.image.index_receivers.push(receiver_span);
            // Reads can fault, so validate the receiver before evaluating a
            // selector that is more than a literal or ordinary local.
            if (index_local < 0 && self.ast.expressions[selector].kind != LITERAL) {
                b.get_bp().inst.push({ .op = VALIDATE_REFERENCE, .span = receiver_span, .src1 = base });
            }
        }
    }
    bool borrowed_base = base >= 0;
    if (!borrowed_base) base = self.expr_codegen(expr.base)!;
    int index = index_local >= 0 ? index_local : self.expr_codegen(expr.index)!;
    IrValueKind kind = self.ir_value_kind(span, self.checker.table.types[type].kind)!;
    if (borrowed_base && index >= first_temp && self.ast.expressions[selector].kind == LITERAL) {
        List{IrInst}* instructions = &b.get_bp().inst;
        IrInst last = (*instructions)[instructions.len() - 1];
        if (last.op == LOAD_STRING && last.dst == index) {
            instructions.pop()!!;
            int reference_span = op == INDEX_REFERENCE ? receiver : -1;
            return b.emit_value(kind, INDEX_STATIC_KEY, span, base, last.src1, reference_span);
        }
    }
    int result = b.emit_value(kind, op, span, base, index, receiver);
    // The result owns its value, so the base and index temporaries can be released.
    b.release_temps(span, first_temp, result);
    return result;
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_inspection(Compiler* self, SourceSpan span, Expression* expr) {
    TypeId inspected = expr.type_inspection.inspected;
    String name = string::format(mem, "%s", self.checker.table.types[inspected].full_name);
    self.image.folded_const_strings.push(name);
    return self.ir_builder.load_static(span, LOAD_TYPE, { .kind = TYPE_VALUE, .sval = name });
}


//---------------------------------------------------------
fn int? Compiler.codegen_list_literal(Compiler* self, SourceSpan span, TypeId type, ExprList expr) {
    List{int} items;
    defer items.free();
    TypeId element = self.checker.table.types[type].child_id;
    IrBuilder* builder = &self.ir_builder;
    int block = builder.block_ptr;
    sz first = builder.get_bp().inst.len();
    foreach (id : expr.items) {
        Expression* item = &self.ast.expressions[id];
        int value = self.expr_codegen(id)!;
        items.push(self.codegen_store_coercion(item.span, value, item.type_id, element)!);
    }
    int start = self.ir_builder.pack_operands(items.array_view());
    TypeKind type_kind = self.checker.table.types[type].kind;
    IrValueKind kind = self.ir_value_kind(span, type_kind)!;
    IrOp op = type_kind == VECTOR ? VECTOR_NEW : (type_kind == MATRIX ? MATRIX_NEW : LIST_NEW);
    int result = builder.emit_value(kind, op, span, type, start, (int)items.len());
    // Only expression-local temporaries belong to this candidate region.
    if (op == VECTOR_NEW && items.len() == 2 && block == builder.block_ptr &&
        builder.get_bp().inst.len() - first == 15) {
        IrInst* initial = &builder.get_bp().inst[first];
        if (initial.op == INDEX_STATIC_KEY) initial.first_op = VECTOR_PRODUCT_PAIR;
    }
    return result;
}


//---------------------------------------------------------
fn int? Compiler.codegen_list_method(Compiler* self, SourceSpan span, ExprListMethod expr) {
    if (expr.native_symbol != SYMBOL_INVALID) {
        TypeId result = self.checker.signatures.sigs[self.resolver.table.symbols[expr.native_symbol].sig_id].result_type;
        return self.codegen_call(span, expr.name, expr.native_symbol, expr.args, result);
    }
    IrBuilder* b = &self.ir_builder;
    int first_temp = b.get_fp().next_addr();
    int receiver = self.expr_codegen(expr.receiver)!;
    int result = expr.name.text == "is_empty"
        ? b.emit_value(BOOL, LIST_IS_EMPTY, span, receiver)
        : b.emit_value(BOOL, LIST_CONTAINS, span, receiver, self.expr_codegen(expr.operands[0])!);
    b.release_temps(span, first_temp, result);
    return result;
}


//---------------------------------------------------------
fn void? Compiler.codegen_collection_mutation(Compiler* self, SourceSpan span, ExprListMethod expr,
    StorageWriteKind operation) {
    bool qualified = expr.qualified();
    int address = -1;
    if (!qualified) {
        ExprId receiver = self.ast.ungroup(expr.receiver);
        ExprId root = self.ast.index_root(receiver);
        ExprVar variable = self.ast.expressions[root].var_expr;
        Symbol* symbol = &self.resolver.table.symbols[variable.symbol_id];
        if (receiver == root && !symbol.reference) {
            StorageLocation loc = self.variable_storage(variable.id, variable.symbol_id)!;
            address = loc.kind == GLOBAL_SLOT ? ~loc.slot : loc.slot;
        } else {
            address = self.codegen_reference(receiver, span, TYPE_INVALID)!;
        }
    }

    // Binding selects the VM operand slots; evaluation stays in source order.
    int[2] registers = { -1, -1 };
    foreach (arg : expr.args) {
        if (qualified && arg.parameter == 0) {
            address = self.codegen_reference(expr.receiver, span, TYPE_INVALID)!;
        } else {
            registers[arg.parameter - (int)qualified] = self.expr_codegen(arg.value)!;
        }
    }

    IrBuilder* builder = &self.ir_builder;
    if (operation != INSERT_MEMBER) {
        bool indexed = operation == INSERT_AT || operation == ERASE_AT;
        int index = indexed ? registers[0] : -1;
        int value = operation == ERASE_AT ? -1 : registers[(int)indexed];
        builder.get_bp().inst.push({
            .op = LIST_MUTATE, .span = span, .dst = address, .src1 = value, .src2 = index, .src3 = (int)operation,
        });
        return;
    }
    int key = registers[0];
    int value = registers[1];
    int type = builder.make_int(span, self.ast.expressions[expr.operands[1]].type_id);
    builder.get_bp().inst.push({
        .op = OBJECT_INSERT, .span = span, .dst = address, .src1 = value,
        .src2 = builder.pack_operands({ key, type }), .src3 = 2,
    });
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_ternary(Compiler* self, SourceSpan span, ExprTernary branch, TypeId type) {
    IrBuilder* b = &self.ir_builder;
    int condition = self.expr_codegen(branch.condition)!;
    IrValueKind kind = self.ir_value_kind(span, self.checker.table.types[type].kind)!;
    int result = b.reserve_value(kind);
    int then_block = b.make_basic_block();
    int else_block = b.make_basic_block();
    int join_block = b.make_basic_block();
    b.end_branch(self.ast.expressions[branch.condition].span, condition, then_block, else_block);

    ExprId[2] arms = { branch.then_expr, branch.else_expr };
    int[2] blocks = { then_block, else_block };
    int[2] results;
    foreach (i, arm : arms) {
        b.set_block(blocks[i]);
        int value = self.expr_codegen(arm)!;
        Expression* expr = &self.ast.expressions[arm];
        if (type == self.checker.basic_types.type_float && expr.type_id == self.checker.basic_types.type_int) {
            value = b.emit_value(FLOAT, CAST_INT_TO_FLOAT, expr.span, value, 1);
        } else {
            value = self.codegen_store_coercion(expr.span, value, expr.type_id, type)!;
        }
        results[i] = value;
        b.emit_mov(expr.span, result, value);
        b.end_jump(span, join_block);
    }
    b.set_block(join_block);

    // Keep both arms checked and emitted. Reachability can use a known Boolean
    // result when the selected arm is known or both arms yield the same value.
    if (kind == BOOL) {
        IrFunction* function = b.get_fp();
        IrValue test = function.values[condition];
        IrValue yes = function.values[results[0]];
        IrValue no = function.values[results[1]];
        if (test.constant) {
            function.values[result] = test.ival ? yes : no;
        } else if (yes.constant && no.constant && yes.ival == no.ival) {
            function.values[result] = yes;
        }
    }
    return result;
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_logical(Compiler* self, SourceSpan span, ExprBinary expr) {
    IrBuilder* b = &self.ir_builder;
    int lhs = self.expr_codegen(expr.lhs)!;
    int result = b.reserve_value(BOOL);
    b.emit_mov(span, result, lhs);

    int rhs_block = b.make_basic_block();
    int join_block = b.make_basic_block();
    if (expr.op.kind == AND) {
        b.end_branch(expr.op.span, lhs, rhs_block, join_block);
    } else {
        b.end_branch(expr.op.span, lhs, join_block, rhs_block);
    }

    b.set_block(rhs_block);
    int rhs = self.expr_codegen(expr.rhs)!;
    // Nested logical expressions leave their own join block active.
    b.emit_mov(span, result, rhs);
    b.end_jump(span, join_block);
    b.set_block(join_block);
    return result;
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_binary(Compiler* self, SourceSpan span, ExprBinary expr) {
    bool? inspected = self.ast.type_comparison(expr);
    if (try inspected) return self.ir_builder.make_bool(expr.op.span, inspected);
    TypeId lhs_type = self.ast.expressions[expr.lhs].type_id;
    ExprId rhs_id = self.ast.ungroup(expr.rhs);
    Expression* right = &self.ast.expressions[rhs_id];
    int rhs_slot = self.plain_number_local(expr.rhs)!;
    int lhs = -1;
    // Direct ordinary-local reads are safe when the right side cannot write.
    if (rhs_slot >= 0 || self.read_only_selector(rhs_id)) lhs = self.plain_number_local(expr.lhs)!;
    if (lhs < 0) lhs = self.expr_codegen(expr.lhs)!;
    int rhs = rhs_slot >= 0 ? rhs_slot : self.expr_codegen(expr.rhs)!;

    if (lhs_type == self.checker.basic_types.type_int && right.type_id == lhs_type) {
        IrBuilder* builder = &self.ir_builder;
        IrValue value = builder.get_fp().values[rhs];
        List{IrInst}* code = &builder.get_bp().inst;
        if (value.constant && value.kind == INT && !builder.get_fp().values[lhs].constant && !code.is_empty()) {
            IrInst last = (*code)[code.len() - 1];
            if (last.op == LOAD_INT && last.dst == rhs) {
                VmOp? op = numeric_opcode(expr.op.kind);
                if (try op) {
                    if (op == ADD || op == SUB || op == MUL || op == MOD) {
                        code.pop()!!;
                        return builder.emit_value(INT, INT_RIGHT_CONST, expr.op.span, lhs, (int)op, value.ival);
                    }
                }
                op = comparison_opcode(expr.op.kind);
                if (try op) {
                    code.pop()!!;
                    return builder.emit_value(BOOL, INT_RIGHT_COMPARE, expr.op.span, lhs, (int)op, value.ival);
                }
            }
        }
    }
    if ((lhs_type == self.checker.basic_types.type_int || lhs_type == self.checker.basic_types.type_float) &&
        right.type_id == self.checker.basic_types.type_float) {
        IrBuilder* builder = &self.ir_builder;
        IrValue value = builder.get_fp().values[rhs];
        List{IrInst}* code = &builder.get_bp().inst;
        if (value.constant && value.kind == FLOAT && !code.is_empty()) {
            IrInst last = (*code)[code.len() - 1];
            if (last.op == LOAD_FLOAT && last.dst == rhs) {
                VmOp? op = numeric_opcode(expr.op.kind);
                if (try op) {
                    if (op == ADD || op == SUB || op == MUL || op == DIV) {
                        code.pop()!!;
                        return builder.emit_value(FLOAT, FLOAT_CONST, expr.op.span, lhs, (int)op, bitcast(value.fval, int));
                    }
                }
            }
        }
    }
    return self.codegen_binary_operation(expr.op, lhs_type, lhs, rhs);
}


//---------------------------------------------------------
fn int? Compiler.plain_number_local(Compiler* self, ExprId id) {
    TypeId type = self.ast.expressions[self.ast.ungroup(id)].type_id;
    if (type != self.checker.basic_types.type_int && type != self.checker.basic_types.type_float) return -1;
    return self.plain_local(id);
}

fn int? Compiler.plain_int_local(Compiler* self, ExprId id) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(id)];
    if (expr.type_id != self.checker.basic_types.type_int) return -1;
    return self.plain_local(id);
}

fn int? Compiler.plain_local(Compiler* self, ExprId id, bool allow_reference = false) {
    Expression* expr = &self.ast.expressions[self.ast.ungroup(id)];
    if (expr.kind != VAR) return -1;
    ExprVar variable = expr.var_expr;
    Symbol* symbol = self.resolver.table.require_symbol(variable.symbol_id, variable.id, self.diagnostics)!;
    if ((!allow_reference && symbol.reference) || (symbol.kind != LOCAL_VAR && symbol.kind != FUNCTION_PARAM)) return -1;
    StorageLocation location = self.checked_storage_location(variable.id, symbol)!;
    return location.kind == FRAME_SLOT ? location.slot : -1;
}


//---------------------------------------------------------
fn int? Compiler.codegen_binary_operation(Compiler* self, Token op, TypeId lhs_type, int lhs, int rhs) {
    if (op.kind == PLUS && lhs_type == self.checker.basic_types.type_string) {
        return self.ir_builder.make_binary(op.span, CONCAT_STRING, lhs, rhs);
    }
    VmOp? arithmetic = numeric_opcode(op.kind);
    if (try arithmetic) return self.ir_builder.make_binary(op.span, arithmetic, lhs, rhs);
    VmOp? comparison = comparison_opcode(op.kind);
    if (try comparison) return self.ir_builder.make_comparison(op.span, comparison, lhs, rhs);
    self.diagnostics.report_compiler_unexpected_binary_kind(op);
    return IR_ERROR~;
}


//---------------------------------------------------------
fn IrOp? comparison_opcode(TokenKind op) {
    switch (op) {
        case EQUAL_EQUAL: return CMP_EQ;
        case BANG_EQUAL: return CMP_NE;
        case LESS: return CMP_LT;
        case LESS_EQUAL: return CMP_LE;
        case GREATER: return CMP_GT;
        case GREATER_EQUAL: return CMP_GE;
        default: return IR_ERROR~;
    }
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_literal(Compiler* self, SourceSpan span, Token literal) {
    // io::printn("expr_codegen_literal");
    switch (literal.kind) {
        case FALSE:   return self.ir_builder.make_bool(span, false);
        case TRUE:    return self.ir_builder.make_bool(span, true);
        case INTEGER:
            int? integer = literal.text.to_int();
            if (catch err = integer) {
                self.diagnostics.error(COMPILER, literal.span, "integer literal is outside the range of int.");
                return SRC_ERROR~;
            }
            return self.ir_builder.make_int(span, integer);
        case FLOAT:
            float? real = literal.text.to_float();
            if (catch err = real) {
                self.diagnostics.error(COMPILER, literal.span, "could not convert float literal.");
                return SRC_ERROR~;
            }
            return self.ir_builder.make_float(span, real);
        case ENUM:    return self.ir_builder.make_enum(span, literal.text);
        case STRING:  return self.ir_builder.make_static_string(span, literal.text);
        default:
            self.diagnostics.report_compiler_unexpected_value_kind(literal);
            break;
    }
    return IR_ERROR~;
}


//---------------------------------------------------------
fn int? Compiler.expr_codegen_unary(Compiler* self, SourceSpan span, ExprUnary expr) {
    if (expr.op.kind == MINUS && self.ast.is_int_min_magnitude(expr.rhs)) {
        return self.ir_builder.make_int(span, int::min);
    }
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


//---------------------------------------------------------
fn int? Compiler.expr_codegen_var(Compiler* self, SourceSpan span, ExprVar expr) {
    Symbol* symbol = self.resolver.table.require_symbol(expr.symbol_id, expr.id, self.diagnostics)!;

    if (symbol.kind == CONSTANT) {
        ConstId id = symbol.location.const_id;
        if (id == CONST_INVALID) {
            self.diagnostics.report_compiler_invalid_constant_location(span);
            return IR_ERROR~;
        }
    
        ConstValue value = self.checker.constants[id];
        switch (value.kind) {
            case INT: return self.ir_builder.make_int(span, (int)value.ival);
            case FLOAT: return self.ir_builder.make_float(span, (float)value.fval);
            case BOOL: return self.ir_builder.make_bool(span, value.bval);
            case ENUM: return self.ir_builder.make_enum(span, value.sval);
            case STRING: return self.ir_builder.make_static_string(span, value.sval);
            case VECTOR:
            case MATRIX:
                IrValueKind kind = self.ir_value_kind(span, value.kind)!;
                return self.ir_builder.load_static(span, LOAD_AGGREGATE, { .kind = kind, .aggregate = value.aggregate });
            default: 
                self.diagnostics.report_compiler_invalid_constant_value_kind(span);
                return IR_ERROR~;
        }
    }

    StorageLocation loc = self.checked_storage_location(expr.id, symbol)!;
    TypeKind type_kind = self.checker.table.types[symbol.type_id].kind;

    IrValueKind kind = self.ir_value_kind(span, type_kind)!;

    IrOp op = loc.kind == GLOBAL_SLOT ? LOAD_GLOBAL : LOAD_LOCAL;
    return self.ir_builder.make_load_var(op, kind, span, loc.slot);
}



//---------------------------------------------------------
fn IrValueKind? Compiler.ir_value_kind(Compiler* self, SourceSpan span, TypeKind type_kind) {
    switch (type_kind) {
        case TYPE_VALUE: return TYPE_VALUE;
        case BOOL: return BOOL;
        case INT: return INT;
        case FLOAT: return FLOAT;
        case STRING: return STRING;
        case ENUM: return ENUM;
        case LIST: return LIST;
        case VECTOR: return VECTOR;
        case MATRIX: return MATRIX;
        case OBJ: return OBJ;
        case VAR: return DYNAMIC;
        default:
            self.diagnostics.report_compiler_unexpected_ir_type_kind(span, type_kind);
            return IR_ERROR~;
    }
}
