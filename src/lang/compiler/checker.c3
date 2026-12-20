//---------------------------------------------------------
// checks expression type compatability
//---------------------------------------------------------
module punk;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


// The benchmark harness uses this view in builds of both engine revisions.
struct BasicTypeIds {
    TypeId type_bool;
    TypeId type_enum;
    TypeId type_float;
    TypeId type_int;
    TypeId type_string;
    TypeId type_var;
    TypeId type_numeric;
    TypeId type_list;
    TypeId type_list_input;
    TypeId type_sized;
    TypeId type_obj;
    TypeId type_matrix;
    TypeId type_inspection;
    TypeId type_draw_pair;
}

struct FunctionCheckFrame {
    StmtId id;
    sz next_callee;
}

struct Checker {
    Ast* ast;
    Diagnostics* diagnostics;
    SymbolTable* symbols;
    ProgramImage* image;
    TypeTable table;
    BasicTypeIds basic_types;
    SignatureTable signatures;
    List{ConstValue} constants;
    List{VmValue*} constant_aggregates; // owns all folded aggregate temporaries
    List{ObjectShape} object_shapes;
    List{SymbolId} direct_object_loops;
    int return_shape;
    bool saw_return;
    bool reachable;
    int loop_depth;
    bool inspecting_type;
    StmtId active_function;
    bool in_game_handler;
    List{SymbolId} direct_for_sources;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn void Checker.destroy(&self) {
    self.constants.free();
    foreach (value : self.constant_aggregates) {
        value.clear_value();
        mem::free(value);
    }
    self.constant_aggregates.free();
    foreach (&shape : self.object_shapes) shape.fields.free();
    self.object_shapes.free();
    self.direct_object_loops.free();
    self.direct_for_sources.free();
    self.signatures.sigs.free();
    self.signatures.params.free();
    self.table.destroy();
}


//---------------------------------------------------------
fn void Checker.init(&self, Diagnostics* diagnostics, SymbolTable* symbols) {
    
    self.diagnostics = diagnostics;
    self.symbols = symbols;
    

    self.table.init_builtin_types();
    self.basic_types = {
        .type_bool = TYPE_BOOL,
        .type_enum = TYPE_ENUM,
        .type_float = TYPE_FLOAT,
        .type_int = TYPE_INT,
        .type_string = TYPE_STRING,
        .type_var = TYPE_VAR,
        .type_numeric = TYPE_NUMERIC,
        .type_list = TYPE_LIST_DYNAMIC,
        .type_list_input = TYPE_LIST_INPUT,
        .type_sized = TYPE_SIZED,
        .type_obj = TYPE_OBJ,
        .type_matrix = TYPE_MATRIX,
        .type_inspection = TYPE_INSPECTION,
        .type_draw_pair = TYPE_DRAW_PAIR,
    };
}


//---------------------------------------------------------
fn void? Checker.check(&self, Ast* ast, ProgramImage* image, StmtId global_block) {
    self.ast = ast;
    self.image = image;

    self.diagnostics.info("Checking Type Compatability");

    self.active_function = STMT_INVALID;
    foreach (&stmt : ast.statements) {
        if (stmt.kind == FUNCTION) self.check_function_signature(&stmt.function_stmt)!;
    }

    // check global block
    self.reachable = true;
    self.check_stmt(global_block)!;
    self.check_function_bodies()!;

    foreach (s, stmt : ast.statements) {
        if (stmt.kind == HANDLER) self.check_handler((int)s)!;
    }

}


//---------------------------------------------------------
fn void? Checker.check_function_bodies(&self) {
    // Finish object-returning callees before checking their callers. Back edges
    // keep an unknown return shape while a recursive function is being checked.
    List{FunctionCheckFrame} pending;
    defer pending.free();
    bool[] scheduled = mem::new_array(bool, self.ast.statements.len());
    defer mem::free(scheduled.ptr);
    foreach (id, &stmt : self.ast.statements) {
        if (stmt.kind != FUNCTION || scheduled[id]) continue;
        scheduled[id] = true;
        pending.push({ .id = (StmtId)id });
        while (pending.len()) {
            FunctionCheckFrame* frame = &pending[pending.len() - 1];
            StmtFunction* function = &self.ast.statements[frame.id].function_stmt;
            if (frame.next_callee < function.object_callees.len()) {
                StmtId callee = function.object_callees[frame.next_callee++];
                if (!scheduled[callee]) {
                    scheduled[callee] = true;
                    pending.push({ .id = callee });
                }
                continue;
            }
            self.check_function_body(frame.id, function)!;
            pending.pop()!!;
        }
    }
}


//---------------------------------------------------------
fn void? Checker.check_function_body(&self, StmtId id, StmtFunction* function) {
    self.active_function = id;
    defer self.active_function = STMT_INVALID;
    self.reachable = true;
    self.return_shape = 0;
    self.saw_return = false;
    foreach (param : function.params) {
        if (param.default_value == EXPR_INVALID) continue;
        TypeId expected = self.ast.expression_at(param.type).type_id;
        TypeId actual = self.check_expr(param.default_value, expected)!;
        self.check_assignment_store(param.default_value, actual, expected)!;
    }
    self.check_stmt(function.body)!;
    self.symbols.symbols[function.symbol].return_shape = self.return_shape;
}


//---------------------------------------------------------
fn void? Checker.check_handler(&self, int idx) {
    self.reachable = true;
    StmtHandler* stmt = &self.ast.statements[idx].handler_stmt;
    // Game callbacks are void execution frames. Test bodies retain their
    // existing restriction so an early return cannot skip assertions.
    self.in_game_handler = stmt.kind == START || stmt.kind == UPDATE ||
        stmt.kind == DRAW || stmt.kind == EVERY || stmt.kind == ON;
    defer self.in_game_handler = false;
    if (stmt.kind == EVERY) {
        TypeId type = self.check_expr(stmt.period)!;
        SourceSpan span = self.ast.expression_span(stmt.period);
        if (type != TYPE_INT && type != TYPE_FLOAT) {
            return self.type_error(span, "every requires a constant numeric period in seconds.")~;
        }
        ConstValue period = self.eval_constant(stmt.period)!;
        double seconds = period.kind == INT ? (double)period.ival : (double)period.fval;
        double ns = seconds * 1_000_000_000.0;
        if (!(ns >= 1.0 && ns < (double)long::max)) {
            return self.type_error(span, "every period must be positive, finite, and representable in nanoseconds.")~;
        }
        stmt.period_ns = (long)ns;
    }
    self.check_stmt(stmt.body)!;
}


//---------------------------------------------------------
fn void? Checker.check_stmt(&self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];

    switch (stmt.kind) {
        case RETURN:
            self.check_return(stmt.span, stmt.return_expr)!;
            ExprId value = stmt.return_expr;
            if (self.reachable && value != EXPR_INVALID) {
                int shape = self.loop_depth ? 0 : self.ast.expression_at(value).shape;
                self.return_shape = self.saw_return ? self.merge_object_shapes(self.return_shape, shape) : shape;
                self.saw_return = true;
            }
            self.reachable = false;
        case BLOCK: self.check_block(&stmt.block_stmt)!;
        case IF: self.check_if(stmt.if_stmt)!;
        case WHILE:
            StmtWhile loop_stmt = stmt.while_stmt;
            self.check_loop_body(loop_stmt.body, loop_stmt.borrows, loop_stmt.condition)!;
        case FOR: self.check_for(stmt.for_stmt)!;
        case BREAK:
        case CONTINUE:
            if (!self.loop_depth) {
                self.diagnostics.report_checker_loop_error(stmt.span, stmt.kind == BREAK
                    ? "break requires an enclosing loop." : "continue requires an enclosing loop.");
                return SRC_ERROR~;
            }
            self.reachable = false;
        case RESTART:
        case STOP:
        case QUIT: self.reachable = false;
        case EXPRESSION:
            ExprId id = stmt.expression;
            Expression* expr = self.ast.expression_at(id);
            if (expr.kind == LIST_METHOD) {
                expr.type_id = self.check_list_method(&expr.list_method_expr, false)!;
            } else if (expr.kind == CALL) {
                ExprCall call = expr.call_expr;
                self.check_call(stmt.span, call.id, call.symbol_id, call.args, false)!;
                expr.type_id = TYPE_INVALID;
            } else {
                self.check_expr(id)!;
            }
        case ASSIGN: self.check_stmt_assign(&stmt.assign_stmt)!;
        case COMPOUND_ASSIGN: self.check_stmt_compound_assign(&stmt.compound_assign_stmt)!;
        case CONST:
        case STATIC_DECL_GROUP:
        case VAR_DECL_GROUP: self.check_var_decl_group(idx)!;
        default:
            self.diagnostics.report_checker_unexpected_statement_kind(*stmt);
            return IR_ERROR~;
    }
}


//---------------------------------------------------------
fn bool? Checker.known_condition(&self, ExprId id) {
    Expression* expr = self.ast.ungrouped_expression(id);
    switch (expr.kind) {
        case LITERAL:
            TokenKind kind = expr.literal.kind;
            if (kind == TRUE || kind == FALSE) return kind == TRUE;
        case VAR:
            Symbol* symbol = &self.symbols.symbols[expr.var_expr.symbol_id];
            if (symbol.kind == CONSTANT && symbol.type_id == TYPE_BOOL) {
                return self.constants[symbol.location.const_id].bval;
            }
        case UNARY:
            ExprUnary unary = expr.unary_expr;
            if (unary.op.kind == BANG) return !self.known_condition(unary.rhs)!;
        case LOGICAL:
            ExprBinary logical = expr.logical_expr;
            bool left = self.known_condition(logical.lhs)!;
            if (logical.op.kind == AND ? !left : left) return left;
            return self.known_condition(logical.rhs);
        case BINARY: return self.ast.type_comparison(expr.binary_expr);
        default: break;
    }
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn void? Checker.check_if(&self, StmtIf branch) {
    self.check_condition(branch.condition)!;
    // Still type-check dead branches, but take shape facts only from live paths.
    bool? known = self.known_condition(branch.condition);
    bool entry = self.reachable;
    List{int} before = self.snapshot_object_shapes();
    defer before.free();
    self.reachable = entry && (known ?? true);
    self.check_stmt(branch.then_branch)!;
    bool then_falls_through = self.reachable;
    List{int} then_shapes = self.snapshot_object_shapes();
    defer then_shapes.free();

    self.restore_object_shapes(&before);
    self.reachable = entry && !(known ?? false);
    if (branch.else_branch != STMT_INVALID) self.check_stmt(branch.else_branch)!;
    if (then_falls_through && !self.reachable) {
        self.restore_object_shapes(&then_shapes);
    } else if (then_falls_through || !self.reachable) {
        self.join_object_shapes(&then_shapes);
    }
    self.reachable |= then_falls_through;
}


//---------------------------------------------------------
fn void? Checker.check_loop_body(&self, StmtId body, LoopBorrows borrows, ExprId condition = EXPR_INVALID) {
    bool entry = self.reachable;
    defer self.reachable = entry;
    List{int} before = self.snapshot_object_shapes();
    defer before.free();
    // The condition and body share facts that are safe on every loop entry.
    self.forget_loop_writes(body);
    foreach (root : self.ast.borrowed_roots.array_view()[borrows.start:borrows.count]) {
        self.symbols.symbols[root].object_shape = 0;
    }
    bool can_enter = true;
    if (condition != EXPR_INVALID) {
        self.check_condition(condition)!;
        can_enter = self.known_condition(condition) ?? true;
    }
    self.reachable = entry && can_enter;
    self.loop_depth++;
    defer self.loop_depth--;
    self.check_stmt(body)!;
    if (can_enter) {
        self.join_object_shapes(&before);
    } else {
        self.restore_object_shapes(&before);
    }
}


//---------------------------------------------------------
fn void? Checker.check_for(&self, StmtFor stmt) {
    TypeId source_id = self.check_expr(stmt.source)!;
    Type source = self.table.types[source_id];
    if (stmt.pair && source.kind != OBJ && source.kind != VAR) {
        self.diagnostics.error(CHECKER, self.ast.expression_span(stmt.source),
            "a two-variable for loop requires an object.");
        return SRC_ERROR~;
    }
    if (!stmt.pair && source.kind != LIST && source.kind != VAR) {
        self.diagnostics.report_checker_loop_error(self.ast.expression_span(stmt.source),
            "for source must be a list or an integer range.");
        return SRC_ERROR~;
    }
    Symbol* binding = self.symbols.require_symbol(stmt.symbol_id, stmt.binding, self.diagnostics)!;
    binding.type_id = source.kind == LIST ? source.child_id : TYPE_VAR;
    if (stmt.pair) self.symbols.symbols[stmt.value_symbol].type_id = TYPE_VAR;

    Expression* iterable = self.ast.ungrouped_expression(stmt.source);
    if (iterable.kind == VAR) {
        if (stmt.pair) {
            self.direct_object_loops.push(iterable.var_expr.symbol_id);
        } else {
            self.direct_for_sources.push(iterable.var_expr.symbol_id);
        }
    }
    defer if (iterable.kind == VAR) {
        if (stmt.pair) {
            self.direct_object_loops.pop()!!;
        } else {
            self.direct_for_sources.pop()!!;
        }
    }
    self.check_loop_body(stmt.body, stmt.borrows)!;
}


//---------------------------------------------------------
fn void? Checker.check_structural_write(&self, ExprId target) {
    Expression* expr = self.ast.ungrouped_expression(target);
    if (expr.kind != VAR) return;
    foreach (source : self.direct_object_loops) {
        if (source != expr.var_expr.symbol_id) continue;
        return self.type_error(expr.span, "cannot structurally modify an object during its for loop.")~;
    }
    foreach (source : self.direct_for_sources) {
        if (source != expr.var_expr.symbol_id) continue;
        self.diagnostics.report_checker_loop_error(expr.span, "cannot structurally modify a list during its for loop.");
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Checker.check_block(&self, StmtBlock* stmt) {
    foreach (s : stmt.body) {
        self.check_stmt(s)!;
    }    
}


//---------------------------------------------------------
fn TypeId? Checker.check_call(&self, SourceSpan span, Token callee, SymbolId callee_id, List{CallArgument} args, bool has_return) {
    
    // is it a function?
    Symbol* sym = self.symbols.require_symbol(callee_id, callee, self.diagnostics)!;
    if (sym.kind != FUNCTION && sym.kind != FUNCTION_NATIVE) {
        self.diagnostics.report_symbol_symbol_is_not_callable(callee);
        return SRC_ERROR~;
    }
    

    // does it have a valid signature
    if (sym.sig_id == SIGNATURE_INVALID) {
        self.diagnostics.report_checker_missing_signature(callee);
        return SRC_ERROR~;
    }

    Signature sig = self.signatures.sigs[sym.sig_id];
    int count = (int)args.len();

    CallParameter[] params = self.signatures.params.array_view()[sig.param_start:sig.param_count];
    callee.text = sym.name;
    if (sig.binds_arguments) {
        self.bind_arguments(span, callee, params, args.array_view())!;
    } else if (count < sig.param_count || (count > sig.param_count && !sig.has_varargs)) {
        self.diagnostics.report_checker_parameter_count_mismatch(span, callee);
        return SRC_ERROR~;
    }

    // make sure function has a return type
    if (has_return && sig.result_type == TYPE_INVALID) {
        self.diagnostics.report_checker_function_has_no_return_type(callee);
        return SRC_ERROR~;
    }

    // Numeric native results follow their numeric arguments.
    bool numeric_result = sig.result_type == TYPE_NUMERIC;
    TypeId result = numeric_result ? TYPE_INT : sig.result_type;

    // check symbols in arguments
    foreach (i, &arg : args) {
        if (!sig.binds_arguments && arg.name.text.len) {
            return self.type_error(arg.name.span, "native functions do not accept named arguments.")~;
        }
        int parameter = sig.binds_arguments ? arg.parameter : (int)i;
        TypeId expected = parameter < sig.param_count ? params[parameter].type : TYPE_INVALID;
        if (parameter < sig.param_count && params[parameter].reference) {
            self.check_reference(arg.value, expected)!;
            if (params[parameter].check == STRUCTURAL_WRITE) {
                Expression* marker = self.ast.ungrouped_expression(arg.value);
                self.check_structural_write(marker.unary_expr.rhs)!;
            }
            arg.reference_type = expected;
            continue;
        }
        TypeId found = self.check_expr(arg.value, expected)!;
        if (parameter < sig.param_count) {
            switch (params[parameter].check) {
                case OBJECT_KEY: self.check_object_key(arg.value, found)!;
                case ORDERABLE_LIST: self.check_list_order(self.ast.expression_span(arg.value), self.table.types[found])!;
                case NUMERIC_WEIGHTS: self.check_weight_types(self.ast.expression_span(arg.value), self.table.types[found])!;
                default: break;
            }
        }
        if (expected == TYPE_INVALID) continue;
        if (!self.can_coerce(found, expected)) {
            self.diagnostics.report_checker_expected_argument_type(
                self.ast.expression_span(arg.value),
                self.table.types[expected].name);
            return SRC_ERROR~;
        }
        if (numeric_result && expected == TYPE_NUMERIC) {
            if (found == TYPE_FLOAT) result = found;
            if (found == TYPE_VAR && result != TYPE_FLOAT) result = found;
        }
    }

    if (sig.infer_result != null) return sig.infer_result(self, args.array_view());
    return result;
}


// check if target is a writable type
//---------------------------------------------------------
fn TypeId? Checker.writable_target_type(&self, Token target, SymbolId id) {
    Symbol* sym = self.symbols.require_symbol(id, target, self.diagnostics)!;

    switch (sym.kind) {
        case GLOBAL_VAR:
        case LOCAL_VAR:
        case STATIC_VAR:
        case FUNCTION_PARAM:
            return sym.type_id;
        case CONSTANT:
            self.diagnostics.report_checker_cannot_assign_to_constant(target);
            return SRC_ERROR~;
        default:
            self.diagnostics.report_checker_invalid_assignment_target(target);
            return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn void? Checker.check_assignment_store(&self, ExprId source, TypeId actual, TypeId expected) {
    if (!self.can_coerce(actual, expected)) {
        self.diagnostics.report_checker_assignment_has_incompatible_types(
            self.ast.expression_span(source), self.table.types[expected].full_name
        );
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
// Read contextual types without executing the checker's analysis of selectors.
fn TypeId Checker.assignment_context(&self, ExprId id, int* shape) {
    Expression* expr = self.ast.ungrouped_expression(id);
    *shape = 0;
    if (expr.kind == VAR) {
        Symbol* symbol = &self.symbols.symbols[expr.var_expr.symbol_id];
        *shape = symbol.known_object_shape();
        return symbol.type_id;
    }
    if (expr.kind != INDEX) return TYPE_INVALID;

    ExprIndex index = expr.index_expr;
    int parent;
    TypeId base = self.assignment_context(index.base, &parent);
    if (base == TYPE_INVALID) return TYPE_INVALID;
    Type container = self.table.types[base];
    if (container.kind == LIST) return container.child_id;
    if (container.kind == OBJ && parent) {
        ObjectKeyFact? key = self.ast.literal_object_key(index.index);
        if (try key) {
            ObjectShape* facts = &self.object_shapes[(sz)parent - 1];
            int field = facts.find(key);
            if (field >= 0) {
                *shape = facts.fields[field].shape;
                return facts.fields[field].type_id;
            }
        }
    }
    return TYPE_INVALID;
}


//---------------------------------------------------------
fn void? Checker.check_stmt_assign(&self, StmtAssign* stmt) {
    foreach (i, source : stmt.sources) {
        ExprId destination = stmt.targets[i];
        Expression* target = self.ast.ungrouped_expression(destination);
        Expression* input = self.ast.ungrouped_expression(source);
        if (target.kind == VAR && self.symbols.symbols[target.var_expr.symbol_id].reference &&
            input.kind == UNARY && input.unary_expr.op.kind == AMPERSAND) {
            return self.type_error(input.span, "reference bindings cannot be rebound.")~;
        }
        int shape;
        self.check_expr(source, self.assignment_context(destination, &shape))!;
    }

    // Selector effects follow source effects. Check all targets before tracking stores.
    foreach (i, target : stmt.targets) {
        TypeId expected = self.check_writable_target(target)!;
        self.check_structural_write(target)!;
        ExprId source = stmt.sources[i];
        self.check_assignment_store(source, self.ast.expression_at(source).type_id, expected)!;
    }
    foreach (i, target : stmt.targets) {
        self.set_object_shape(target, self.ast.expression_at(stmt.sources[i]).shape);
    }
}


//---------------------------------------------------------
fn void? Checker.check_stmt_compound_assign(&self, StmtCompoundAssign* stmt) {
    // check rhs
    TypeId rhs_type = self.check_expr(stmt.source)!;

    // check binary op
    TypeId target_type = self.check_writable_target(stmt.target)!;
    TypeId result;
    bool indexed = self.ast.expressions[self.ast.ungroup(stmt.target)].kind == INDEX;
    bool dynamic_index_update = indexed &&
        (target_type == TYPE_VAR || rhs_type == TYPE_VAR);
    bool dynamic_numeric_update = rhs_type == TYPE_VAR &&
        (target_type == TYPE_INT || target_type == TYPE_FLOAT);
    if (dynamic_index_update || dynamic_numeric_update) {
        result = TYPE_VAR;
    } else {
        result = self.check_binary_types(stmt.op.span, stmt.op.kind, target_type, rhs_type)!;
    }

    // check binary result store
    self.check_assignment_store(stmt.source, result, target_type)!;
    stmt.result_type = result;
}


//---------------------------------------------------------
fn void? Checker.check_var_decl_group(&self, StmtId idx) {
    Statement* stmt = &self.ast.statements[idx];
    StmtVarDeclGroup vdg = stmt.var_decl_group_stmt;

    if (vdg.type == EXPR_INVALID) {
        foreach (i, id : vdg.exprs) {
            TypeId type = self.check_expr(id)!;
            if (type == TYPE_INSPECTION) {
                self.diagnostics.error(CHECKER, self.ast.expression_span(id),
                    "auto cannot store a type inspection result.");
                return SRC_ERROR~;
            }
            Symbol* symbol = self.symbols.get_symbol_by_ref(vdg.symbols[i])!!;
            symbol.type_id = type;
            symbol.object_shape = self.ast.expression_at(id).shape;
        }
        return;
    }

    // get target type
    TypeId tgt = self.check_expr(vdg.type)!;
    TypeKind kind = self.kind_of(tgt);
    if (stmt.kind == STATIC_DECL_GROUP && kind == VAR && vdg.exprs.is_empty()) {
        return self.type_error(stmt.span, "a static var requires an initializer.")~;
    }
    if (tgt == TYPE_MATRIX && vdg.exprs.is_empty()) {
        return self.type_error(stmt.span, "a runtime-shaped matrix requires an initializer.")~;
    }
    if (kind == ENUM && vdg.exprs.is_empty()) {
        self.diagnostics.report_checker_enum_requires_initializer(stmt.span);
        return SRC_ERROR~;
    }
    if (stmt.kind == CONST) {
        if (kind != INT && kind != FLOAT && kind != BOOL && kind != STRING && kind != ENUM &&
            !(kind.matrix_like() && self.table.types[tgt].matrix_shape().valid())) {
            self.diagnostics.report_checker_invalid_constant_type(stmt.span);
            return SRC_ERROR~;
        }
    }
    
    // get source types
    foreach (e : vdg.exprs) {
        if (vdg.reference) {
            self.check_reference(e, tgt)!;
        } else {
            TypeId src = self.check_expr(e, tgt)!;
            self.check_assignment_store(e, src, tgt)!;
        }
    }

    // update targets
    for (int i = 0; i < vdg.symbols.len(); i++) {
        Symbol* sym = self.symbols.require_symbol(vdg.symbols[i], vdg.ids[i], self.diagnostics)!;
        sym.type_id = tgt;
        if (kind == OBJ && !vdg.reference && stmt.kind != STATIC_DECL_GROUP) {
            sym.object_shape = vdg.exprs.is_empty() ? self.save_object_shape({ .complete = true }) :
                self.ast.expression_at(vdg.exprs[i]).shape;
        }
        if (stmt.kind == CONST) {
            ConstValue value = self.eval_constant(vdg.exprs[i])!;
            value = self.store_typed_constant(self.ast.expression_span(vdg.exprs[i]), value, tgt)!;
            sym.location.const_id = (ConstId)self.constants.len();
            self.constants.push(value);
        }
    }
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr(&self, ExprId idx, TypeId expected = TYPE_INVALID) {
    Expression* expr = self.ast.expression_at(idx);
    SourceSpan span = expr.span;
    TypeId type_id = TYPE_INVALID;
    
    switch (expr.kind) {
        case BINARY: type_id = self.check_expr_binary(span, expr.binary_expr)!;
        case RANGE:
            ExprRange range = expr.range_expr;
            if (range.lo == EXPR_INVALID || range.hi == EXPR_INVALID) {
                self.diagnostics.report_checker_loop_error(span, "a standalone range requires both bounds.");
                return SRC_ERROR~;
            }
            self.check_range_parts(range, false)!;
            type_id = self.table.list_of(TYPE_INT);
        case SLICE:
            ExprSlice slice = expr.slice_expr;
            type_id = self.check_expr(slice.base)!;
            TypeKind kind = self.kind_of(type_id);
            if (kind != STRING && kind != LIST && kind != VAR) {
                self.diagnostics.report_checker_list_error(span, "slice source must be a list or string.");
                return SRC_ERROR~;
            }
            self.check_range_parts(slice.range, true)!;
        case TERNARY:
            ExprTernary branch = expr.ternary_expr;
            type_id = self.check_expr_ternary(span, branch, expected)!;
            if (type_id == TYPE_OBJ) {
                int then_shape = self.ast.expression_at(branch.then_expr).shape;
                int else_shape = self.ast.expression_at(branch.else_expr).shape;
                bool? known = self.known_condition(branch.condition);
                if (try known) {
                    expr.shape = known ? then_shape : else_shape;
                } else {
                    expr.shape = self.merge_object_shapes(then_shape, else_shape);
                }
            }
        case LOGICAL: type_id = self.check_expr_logical(span, expr.logical_expr)!;
        case CALL:
            type_id = self.check_call(
            span,
            expr.call_expr.id,
            expr.call_expr.symbol_id,
            expr.call_expr.args,
            true
        )!;
            if (type_id == TYPE_OBJ) {
                expr.shape = self.symbols.symbols[expr.call_expr.symbol_id].return_shape;
            }
        case OBJECT_LITERAL: type_id = self.check_object_literal(expr)!;
        case CAST:
            type_id = self.check_cast(span, expr.cast_expr)!;
            if (type_id == TYPE_OBJ) {
                expr.shape = self.ast.expression_at(expr.cast_expr.value).shape;
            }
        case LIST_LITERAL: type_id = self.check_list_literal(span, expr.list_expr, expected)!;
        case LIST_METHOD: type_id = self.check_list_method(&expr.list_method_expr, true)!;
        case INDEX: type_id = self.check_index(expr)!;
        case GROUP:
            type_id = self.check_expr(expr.grouped, expected)!;
            expr.shape = self.ast.expression_at(expr.grouped).shape;
        case LITERAL: type_id = self.check_expr_literal(expr.literal)!;
        case PI: type_id = TYPE_FLOAT;
        case UNARY: type_id = self.check_expr_unary(expr.unary_expr)!;
        case VAR:
            type_id = self.check_expr_var(expr.var_expr)!;
            Symbol* symbol = &self.symbols.symbols[expr.var_expr.symbol_id];
            expr.shape = symbol.known_object_shape();
        case TYPEOF:
            expr.type_inspection.inspected = self.inspect_expression(expr.type_inspection.subject)!;
            type_id = TYPE_INSPECTION;
        case TYPE_VALUE:
            expr.type_inspection.inspected = self.check_expr(expr.type_inspection.subject)!;
            type_id = TYPE_INSPECTION;
        case TYPE: type_id = self.check_expr_type(span, expr.type_expr)!;
        default:
            self.diagnostics.report_checker_unexpected_expression_kind(*expr);
            return IR_ERROR~;
    }
    
    expr.type_id = type_id;
    return type_id;
}


//---------------------------------------------------------
fn void? Checker.check_range_parts(&self, ExprRange range, bool slice) {
    TypeId integer = TYPE_INT;
    foreach (i, part : (ExprId[3]) { range.lo, range.hi, range.step }) {
        if (part == EXPR_INVALID) continue;
        TypeId found = self.check_expr(part, integer)!;
        if (!self.can_coerce(found, integer)) {
            String message = slice
                ? (i == 2 ? "slice step must have type int." : "slice bound must have type int.")
                : (i == 2 ? "range step must have type int." : "range bound must have type int.");
            self.diagnostics.report_checker_loop_error(self.ast.expression_span(part), message);
            return SRC_ERROR~;
        }
    }
}


//---------------------------------------------------------
fn void? Checker.check_condition(&self, ExprId id) {
    TypeId type = self.check_expr(id)!;
    if (type != TYPE_BOOL && type != TYPE_VAR) {
        self.diagnostics.report_checker_condition_not_bool(self.ast.expression_span(id));
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_ternary(&self, SourceSpan span, ExprTernary branch, TypeId expected) {
    self.check_condition(branch.condition)!;
    bool? known = self.known_condition(branch.condition);
    bool entry = self.reachable;
    defer self.reachable = entry;
    self.reachable = entry && (known ?? true);
    TypeId then_type = self.check_expr(branch.then_expr, expected)!;
    self.reachable = entry && !(known ?? false);
    TypeId else_type = self.check_expr(branch.else_expr, expected)!;
    if (then_type == else_type) return then_type;
    if (self.kind_of(then_type) == LIST && self.kind_of(else_type) == LIST) {
        if (expected != TYPE_INVALID && self.kind_of(expected) == LIST &&
            self.can_coerce(then_type, expected) && self.can_coerce(else_type, expected)) return expected;
        return TYPE_LIST_DYNAMIC;
    }
    if (self.kind_of(then_type).matrix_like() && self.kind_of(else_type).matrix_like()) {
        if (expected == TYPE_MATRIX ||
            then_type == TYPE_MATRIX || else_type == TYPE_MATRIX) return TYPE_MATRIX;
        if (self.can_coerce(then_type, else_type)) return else_type;
        if (self.can_coerce(else_type, then_type)) return then_type;
    }
    TypeId int_type = TYPE_INT;
    TypeId float_type = TYPE_FLOAT;
    if ((then_type == int_type && else_type == float_type) ||
        (then_type == float_type && else_type == int_type)) return float_type;

    self.diagnostics.report_checker_ternary_branch_types(
        span, self.table.types[then_type].full_name, self.table.types[else_type].full_name
    );
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn void? Checker.check_bool_operand(&self, ExprId id) {
    TypeId type = self.check_expr(id)!;
    if (type != TYPE_BOOL) {
        self.diagnostics.report_checker_boolean_operand_required(self.ast.expression_span(id));
        return SRC_ERROR~;
    }
}


//---------------------------------------------------------
fn TypeId? Checker.check_list_literal(&self, SourceSpan span, ExprList expr, TypeId expected) {
    if (expected != TYPE_INVALID && self.kind_of(expected) == VECTOR) {
        return self.check_vector_literal(span, expr, expected);
    }
    if (expected != TYPE_INVALID && self.kind_of(expected) == MATRIX) {
        return self.check_matrix_literal(span, expr, expected);
    }
    TypeId type = TYPE_LIST_DYNAMIC;
    if (expected != TYPE_INVALID && self.kind_of(expected) == LIST) type = expected;
    TypeId element = self.table.types[type].child_id;
    foreach (id : expr.items) {
        TypeId actual = self.check_expr(id, element)!;
        self.check_assignment_store(id, actual, element)!;
    }
    return type;
}


// todo - make this more generic and put in a standard library section
//---------------------------------------------------------
fn TypeId? Checker.check_list_method(&self, ExprListMethod* expr, bool value_required) {
    if (expr.qualified()) self.bind_collection_arguments(expr, expr.namespace_kind == VAR_OBJ)!;
    TypeId type = self.check_expr(expr.receiver)!;
    Type owner = self.table.types[type];
    if ((expr.namespace_kind == VAR_LIST && owner.kind != LIST && owner.kind != VAR) ||
        (expr.namespace_kind == VAR_OBJ && owner.kind != OBJ && owner.kind != VAR)) {
        return self.type_error(expr.name.span, "collection namespace does not match the reference target type.")~;
    }
    if (!expr.qualified()) {
        self.bind_native_collection_method(expr, owner.kind);
        if (expr.native_symbol != SYMBOL_INVALID) {
            return self.check_call(expr.name.span, expr.name, expr.native_symbol, expr.args, value_required);
        }
    }
    if (owner.kind == STRING) {
        return self.type_error(expr.name.span, "unknown string method.")~;
    }
    if (expr.namespace_kind == VAR_OBJ && owner.kind == VAR) return self.check_object_method(expr, value_required);
    if (owner.kind == OBJ || (owner.kind == VAR && expr.name.text == "insert")) {
        return self.check_object_method(expr, value_required);
    }
    if (owner.kind != LIST && owner.kind != VAR) {
        self.diagnostics.report_checker_list_error(expr.name.span, "list method requires a list receiver.");
        return SRC_ERROR~;
    }
    StorageWriteKind operation = collection_write_kind(expr.name.text);
    int arity = collection_write_arity(operation);
    if (operation == REPLACE || operation == INSERT_MEMBER) {
        switch (expr.name.text) {
            case "contains": arity = 1;
            case "is_empty": arity = 0;
            default:
                self.diagnostics.report_checker_list_error(expr.name.span, "unknown list method.");
                return SRC_ERROR~;
        }
    }
    if (!expr.qualified()) self.bind_collection_arguments(expr, false, arity)!;
    if (operation != REPLACE) {
        if (value_required) {
            self.diagnostics.report_checker_function_has_no_return_type(expr.name);
            return SRC_ERROR~;
        }
        self.check_writable_target(expr.receiver)!;
        self.check_structural_write(expr.receiver)!;
        if (operation == INSERT_AT || operation == ERASE_AT) {
            ExprId index = expr.operands[0];
            TypeId found = self.check_expr(index)!;
            if (found != TYPE_INT && found != TYPE_VAR) {
                self.diagnostics.report_checker_list_error(self.ast.expression_span(index), "index must have type int.");
                return SRC_ERROR~;
            }
        }
        if (operation == PUSH || operation == PUSH_FRONT || operation == INSERT_AT) {
            ExprId value = expr.operands[operation == INSERT_AT ? 1 : 0];
            TypeId element = owner.kind == LIST ? owner.child_id : TYPE_VAR;
            TypeId actual = self.check_expr(value, element)!;
            self.check_assignment_store(value, actual, element)!;
        }
        if (operation == SORT) self.check_list_order(expr.name.span, owner)!;
        return TYPE_INVALID;
    }
    if (arity == 1) self.check_expr(expr.operands[0])!;
    return TYPE_BOOL;
}


//---------------------------------------------------------
fn TypeId? Checker.check_index(&self, Expression* expression) {
    ExprIndex expr = expression.index_expr;
    TypeId base = self.check_expr(expr.base)!;
    Type container = self.table.types[base];
    Expression* selector = self.ast.expression_at(expr.index);
    if (selector.kind == COORDINATE) {
        self.check_coordinate(selector.coordinate_expr)!;
        if (container.kind == VAR || base == TYPE_MATRIX) return TYPE_VAR;
        if (container.kind.matrix_like()) return container.child_id;
        return self.type_error(expression.span, "two-coordinate indexing requires a matrix.")~;
    }
    if (container.kind == MATRIX) {
        return self.type_error(expression.span, "matrix indexing requires a column and row.")~;
    }
    TypeId index = self.check_expr(expr.index)!;
    if (container.kind == VECTOR) return self.check_vector_index(expression, container, index);
    if (container.kind == OBJ) return self.check_object_index(expression, index);
    if (container.kind == VAR) return base;
    if (container.kind != STRING && container.kind != LIST) {
        self.diagnostics.report_checker_cannot_index_type(self.ast.expression_span(expr.base));
        return SRC_ERROR~;
    }
    if (index != TYPE_INT && index != TYPE_VAR) {
        self.diagnostics.report_checker_list_error(self.ast.expression_span(expr.index), "index must have type int.");
        return SRC_ERROR~;
    }
    return container.kind == LIST ? container.child_id : base;
}


//---------------------------------------------------------
fn TypeId? Checker.check_writable_target(&self, ExprId id) {
    Expression* base = &self.ast.expressions[self.ast.index_root(id)];
    if (base.kind != VAR) {
        self.diagnostics.report_checker_expression_not_writeable(base.span);
        return SRC_ERROR~;
    }
    ExprVar variable = base.var_expr;
    self.writable_target_type(variable.id, variable.symbol_id)!;
    TypeId type = self.check_expr(id)!;
    ExprId place = self.ast.ungroup(id);
    while (self.ast.expression_at(place).kind == INDEX) {
        ExprIndex access = self.ast.expression_at(place).index_expr;
        if (self.table.types[self.ast.expression_at(access.base).type_id].kind == VECTOR &&
            self.table.types[self.ast.expression_at(place).type_id].kind == VECTOR) {
            return self.type_error(self.ast.expression_span(place), "a vector swizzle is a value and cannot be written through.")~;
        }
        place = self.ast.ungroup(access.base);
    }
    return type;
}


//---------------------------------------------------------
fn TypeId? Checker.check_cast(&self, SourceSpan span, ExprCast expr) {
    TypeId target = self.check_expr(expr.target)!;
    bool vector_literal = self.kind_of(target).matrix_like() &&
        self.ast.expressions[self.ast.ungroup(expr.value)].kind == LIST_LITERAL;
    TypeId input = self.check_expr(expr.value, vector_literal ? target : TYPE_INVALID)!;
    if (input == target) return target;

    TypeKind from = self.kind_of(input);
    TypeKind to = self.kind_of(target);
    switch (to) {
        case INT:
        case FLOAT:
            if (from == INT || from == FLOAT || from == VAR) return target;
        case STRING:
            if (from == BOOL || from == INT || from == FLOAT ||
                from == ENUM || from == LIST || from == VAR) return target;
        case BOOL:
        case ENUM:
        case LIST:
        case OBJ:
            if (from == VAR) return target;
        case VECTOR:
        case MATRIX:
            if (from == VAR || matrix_can_convert(self.table.types[input], self.table.types[target], true)) return target;
        default: break;
    }
    self.diagnostics.report_checker_invalid_cast(span,
        self.table.types[input].full_name, self.table.types[target].full_name);
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_binary(&self, SourceSpan span, ExprBinary expr) {
    TypeId lhs_id = self.check_expr(expr.lhs)!;
    TypeId rhs_id = self.check_expr(expr.rhs)!;
    return self.check_binary_types(span, expr.op.kind, lhs_id, rhs_id);
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_logical(&self, SourceSpan span, ExprBinary expr) {
    self.check_bool_operand(expr.lhs)!;
    bool? known = self.known_condition(expr.lhs);
    bool entry = self.reachable;
    defer self.reachable = entry;
    self.reachable = entry && (expr.op.kind == AND ? (known ?? true) : !(known ?? false));
    self.check_bool_operand(expr.rhs)!;
    return TYPE_BOOL;
}


//---------------------------------------------------------
fn TypeId? Checker.check_binary_types(&self, SourceSpan span, TokenKind op, TypeId lhs_id, TypeId rhs_id) {
    Type* lhs = &self.table.types[lhs_id];
    Type* rhs = &self.table.types[rhs_id];
    if (lhs.kind == MATRIX || rhs.kind == MATRIX ||
        (op == STAR && lhs.kind == VECTOR && rhs.kind == VECTOR)) {
        return self.check_matrix_binary(span, op, *lhs, *rhs);
    }
    if (lhs.kind == VECTOR || rhs.kind == VECTOR) {
        return self.check_vector_binary(span, op, *lhs, *rhs);
    }
    bool lhs_numeric = lhs.kind == INT || lhs.kind == FLOAT;
    bool rhs_numeric = rhs.kind == INT || rhs.kind == FLOAT;
    bool numeric = lhs_numeric && rhs_numeric;

    switch (op) {
        case EQUAL_EQUAL:
        case BANG_EQUAL:
            if (lhs.kind == rhs.kind &&
                (lhs.kind == BOOL || lhs.kind == STRING || lhs.kind == ENUM || lhs.kind == LIST || lhs.kind == OBJ || lhs.kind == TYPE_VALUE)) {
                return TYPE_BOOL;
            }
            nextcase;
        case LESS:
        case LESS_EQUAL:
        case GREATER:
        case GREATER_EQUAL:
            // Object fields without a known shape are var. The VM checks their
            // actual numeric kinds before comparing them.
            if ((lhs_numeric || lhs.kind == VAR) && (rhs_numeric || rhs.kind == VAR)) {
                return TYPE_BOOL;
            }
        default:
            if (numeric) {
                return op == SLASH || lhs.kind == FLOAT || rhs.kind == FLOAT
                    ? TYPE_FLOAT : TYPE_INT;
            }
            if (op == PLUS && lhs.kind == STRING && rhs.kind == STRING) return TYPE_STRING;
            // A var can supply a numeric operand or, for addition, a string.
            // Keep the result dynamic until the VM sees the actual operand kinds.
            if ((lhs.kind == VAR || rhs.kind == VAR) &&
                (lhs_numeric || lhs.kind == VAR || (op == PLUS && lhs.kind == STRING)) &&
                (rhs_numeric || rhs.kind == VAR || (op == PLUS && rhs.kind == STRING))) {
                return TYPE_VAR;
            }
    }

    self.diagnostics.report_checker_binary_has_incompatible_types(span, lhs.full_name, rhs.full_name);
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn TypeId? Checker.inspect_expression(&self, ExprId subject) {
    bool previous = self.inspecting_type;
    self.inspecting_type = true;
    defer self.inspecting_type = previous;
    return self.check_expr(subject);
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_literal(&self, Token literal) {
    switch (literal.kind) {
        case FALSE: nextcase;
        case TRUE: return TYPE_BOOL;
        case ENUM: return TYPE_ENUM;
        case FLOAT: return TYPE_FLOAT;
        case INTEGER:
            // Type inspection skips lowering, where ordinary integer literals are validated.
            if (self.inspecting_type) {
                if (catch err = literal.text.to_int()) {
                    self.diagnostics.error(COMPILER, literal.span, "integer literal is outside the range of int.");
                    return SRC_ERROR~;
                }
            }
            return TYPE_INT;
        case STRING: return TYPE_STRING;
        default:
            self.diagnostics.report_checker_type_not_recognized(literal);
            break;
    }
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_unary(&self, ExprUnary expr) {
    if (expr.op.kind == AMPERSAND) {
        return self.type_error(expr.op.span, "a reference may only initialize a reference binding or supply a reference argument.")~;
    }
    if (expr.op.kind == BANG) {
        self.check_bool_operand(expr.rhs)!;
        return TYPE_BOOL;
    }
    if (self.inspecting_type && expr.op.kind == MINUS && self.ast.is_int_min_magnitude(expr.rhs)) {
        return TYPE_INT;
    }
    TypeId operand = self.check_expr(expr.rhs)!;
    TypeKind kind = self.kind_of(operand);
    if (kind != INT && kind != FLOAT && !kind.matrix_like()) {
        self.diagnostics.report_checker_expected_numeric_negation(expr.op.span);
        return SRC_ERROR~;
    }
    return operand;
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_type(&self, SourceSpan span, ExprType expr) {
    
    TypeKind kind = INVALID;

    switch (expr.family.kind) {
        case VAR_VECTOR: return self.matrix_type(expr.matrix);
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

    if (expr.child == EXPR_INVALID) {
        if (kind == LIST) return TYPE_LIST_DYNAMIC;
        return self.table.insert_leaf(kind, expr.family.text);
    }
    if (kind != LIST) {
        return self.type_error(span, "only list types accept an element type.")~;
    }
    Expression* child = self.ast.expression_at(expr.child);
    if (child.kind != TYPE) {
        self.diagnostics.report_checker_expected_type_expression(child.span);
        return SRC_ERROR~;
    }
    TypeId element = self.check_expr_type(child.span, child.type_expr)!;
    return self.table.list_of(element);
}


//---------------------------------------------------------
fn TypeId? Checker.check_expr_var(&self, ExprVar expr) {
    Symbol* sym = self.symbols.require_symbol(expr.symbol_id, expr.id, self.diagnostics)!;
    // io::printfn("%s, %s", sym.name, self.table.types[sym.type_id].full_name);
    if (sym.kind == FUNCTION || sym.kind == FUNCTION_NATIVE) {
        return self.type_error(expr.id.span, "a function name requires a call.")~;
    }
    return sym.type_id;
}


//---------------------------------------------------------
fn bool Checker.can_coerce(&self, TypeId src_id, TypeId dst_id) {
    // type table interns each full name under one ID
    if (src_id == dst_id) return true;
    Type* src = &self.table.types[src_id];
    Type* dst = &self.table.types[dst_id];

    if (src.kind == TYPE_VALUE) return false;
    if (src.kind == INT && dst.kind == FLOAT) return true;
    if (dst.kind == NUMERIC) return src.kind == INT || src.kind == FLOAT || src.kind == VAR;
    if (dst.kind == VAR) return true;
    if (dst.kind == SIZED) return src.kind == STRING || src.kind == LIST || src.kind == VAR;
    if (dst.kind == LIST_INPUT) return src.kind == LIST || src.kind == VAR;
    if (dst.kind == DRAW_PAIR) {
        return src.kind == LIST || src.kind == VAR || (src.kind == VECTOR && src.vector.lanes == 2);
    }
    if (src.kind == VAR) {
        return dst.kind == BOOL || dst.kind == ENUM || dst.kind == FLOAT ||
            dst.kind == INT || dst.kind == STRING || dst.kind == LIST || dst.kind == OBJ || dst.kind.matrix_like();
    }
    if (src.kind == LIST && dst.kind == LIST) return self.can_coerce(src.child_id, dst.child_id);
    return matrix_can_convert(*src, *dst);
}


fn TypeKind Checker.kind_of(&self, TypeId id) @inline => self.table.types[id].kind;

fn fault Checker.type_error(&self, SourceSpan span, String message) {
    self.diagnostics.error(CHECKER, span, message);
    return SRC_ERROR;
}
