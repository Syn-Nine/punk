//---------------------------------------------------------
// compile time constant literal and expression evaluator
//---------------------------------------------------------
module punk;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct ConstValue {
    TypeKind kind;
    union {
        long ival;
        double fval;
        bool bval;
        String sval;
        VmValue* aggregate; // borrowed from Checker.constant_aggregates
    }
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn ConstValue? Checker.const_error(Checker* self, SourceSpan span, String message) {
    self.diagnostics.report_checker_const_eval_error(span, message);
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn ConstValue? Checker.const_int(Checker* self, SourceSpan span, long value) {
    if (!fits_int(value)) {
        return self.const_error(span, "integer constant is outside the range of int.");
    }
    return { .kind = INT, .ival = value };
}


//---------------------------------------------------------
fn ConstValue? Checker.eval_constant(Checker* self, ExprId id) {
    Expression* expr = &self.ast.expressions[id];
    switch (expr.kind) {
        case LITERAL:
            Token token = expr.literal;
            switch (token.kind) {
                case INTEGER:
                    long? value = token.text.to_long();
                    if (catch err = value) {
                        return self.const_error(token.span, "integer constant is outside the range of int.");
                    }
                    return self.const_int(token.span, value);
                case FLOAT:
                    float? value = token.text.to_float();
                    if (catch err = value) {
                        return self.const_error(token.span, "invalid float constant.");
                    }
                    return { .kind = FLOAT, .fval = value };
                case TRUE:
                case FALSE:
                    return { .kind = BOOL, .bval = token.kind == TRUE };
                case ENUM:
                    return { .kind = ENUM, .sval = token.text };
                case STRING:
                    return { .kind = STRING, .sval = token.text };
                default:
                    return self.const_error(token.span, "unsupported constant literal.");
            }

        case LIST_LITERAL:
            Type type = self.table.types[expr.type_id];
            if (!type.kind.matrix_like() || !type.matrix_shape().valid()) {
                return self.const_error(expr.span, "expression is not supported in a constant initializer.");
            }
            return self.eval_aggregate_literal(expr.span, type.matrix_shape(), expr.list_expr);

        case PI:
            return { .kind = FLOAT, .fval = PI };

        case GROUP:
            return self.eval_constant(expr.grouped);

        case VAR:
            ExprVar var_expr = expr.var_expr;
            Symbol* symbol = self.symbols.require_symbol(var_expr.symbol_id, var_expr.id, self.diagnostics)!;
            if (symbol.kind != CONSTANT || symbol.location.const_id == CONST_INVALID) {
                return self.const_error(expr.span, "constant initializer requires an earlier constant.");
            }
            return self.constants[symbol.location.const_id];

        case UNARY:
            ExprUnary unary = expr.unary_expr;
            if (unary.op.kind == BANG) {
                ConstValue operand = self.eval_constant(unary.rhs)!;
                return { .kind = BOOL, .bval = !operand.bval };
            }
            if (unary.op.kind != MINUS) {
                return self.const_error(unary.op.span, "unsupported unary operator in constant initializer.");
            }
            if (self.ast.is_int_min_magnitude(unary.rhs)) {
                return self.const_int(unary.op.span, (long)int::min);
            }
            ConstValue value = self.eval_constant(unary.rhs)!;
            if (value.kind.matrix_like()) {
                return self.eval_aggregate_arithmetic(unary.op.span, MUL, value, { .kind = INT, .ival = -1 });
            }
            if (value.kind == INT) {
                if (value.ival == long::min) return self.const_error(unary.op.span, INTEGER_INTERMEDIATE_OVERFLOW);
                return { .kind = INT, .ival = -value.ival };
            }
            if (value.kind == FLOAT) {
                return { .kind = FLOAT, .fval = -value.fval };
            }
            return self.const_error(unary.op.span, "negation in a constant requires a numeric operand.");

        case INDEX:
            ExprIndex indexed = expr.index_expr;
            ConstValue base = self.eval_constant(indexed.base)!;
            if (base.kind.matrix_like()) return self.eval_aggregate_index(expr.span, base, indexed.index);
            if (base.kind != STRING) return self.const_error(expr.span, "expression is not supported in a constant initializer.");
            ConstValue index = self.eval_constant(indexed.index)!;
            SourceSpan index_span = self.ast.expressions[indexed.index].span;
            self.const_int(index_span, index.ival)!;
            String? scalar = string_scalar_at(base.sval, (int)index.ival);
            if (catch err = scalar) {
                switch (err) {
                    case NEGATIVE_STRING_INDEX: return self.const_error(index_span, "string has negative index value.");
                    case STRING_INDEX_OUT_OF_BOUNDS: return self.const_error(index_span, "string index is out of bounds.");
                    default: return self.const_error(expr.span, "string contains invalid UTF-8.");
                }
            }
            // The image already owns the literal or folded string behind this slice.
            return { .kind = STRING, .sval = scalar };

        case CAST:
            ExprCast cast = expr.cast_expr;
            ConstValue value = self.eval_constant(cast.value)!;
            TypeKind result = self.table.types[expr.type_id].kind;
            if (result.matrix_like()) return self.convert_const_aggregate(expr.span, value, expr.type_id, true);
            if (value.kind.matrix_like()) return self.const_error(expr.span, "unsupported constant conversion.");
            if (value.kind == result) return self.store_constant(expr.span, value, result);
            if (result == INT) {
                int? integral = checked_float_to_int(value.fval);
                if (catch err = integral) return self.const_error(expr.span, "float is outside the range of int.");
                return { .kind = INT, .ival = integral };
            }
            if (result == FLOAT) return self.store_constant(expr.span, value, result);
            String text;
            switch (value.kind) {
                case ENUM: return { .kind = STRING, .sval = value.sval };
                case BOOL: return { .kind = STRING, .sval = value.bval ? "true" : "false" };
                case INT:
                    self.const_int(expr.span, value.ival)!;
                    text = string::format(mem, "%d", (int)value.ival);
                case FLOAT: text = string::format(mem, "%.9g", (float)value.fval);
                default: return self.const_error(expr.span, "value cannot be converted to string.");
            }
            self.image.folded_const_strings.push(text);
            return { .kind = STRING, .sval = text };

        case TERNARY:
            ExprTernary branch = expr.ternary_expr;
            ConstValue condition = self.eval_constant(branch.condition)!;
            ExprId selected = condition.bval ? branch.then_expr : branch.else_expr;
            ConstValue value = self.eval_constant(selected)!;
            if (self.table.types[expr.type_id].kind.matrix_like()) {
                return self.convert_const_aggregate(expr.span, value, expr.type_id, false);
            }
            if (self.table.types[expr.type_id].kind == FLOAT && value.kind == INT) {
                return { .kind = FLOAT, .fval = (double)value.ival };
            }
            return value;

        case LOGICAL:
            ExprBinary logical = expr.logical_expr;
            ConstValue left = self.eval_constant(logical.lhs)!;
            // both operands were type-checked before folding.
            if (logical.op.kind == AND ? !left.bval : left.bval) return left;
            return self.eval_constant(logical.rhs);

        case BINARY:
            ExprBinary binary = expr.binary_expr;
            bool? inspected = self.ast.type_comparison(binary);
            if (try inspected) return { .kind = BOOL, .bval = inspected };
            ConstValue left = self.eval_constant(binary.lhs)!;
            ConstValue right = self.eval_constant(binary.rhs)!;
            if (left.kind.matrix_like() || right.kind.matrix_like()) {
                if (binary.op.kind == EQUAL_EQUAL || binary.op.kind == BANG_EQUAL) {
                    bool equal = left.kind.matrix_like() && right.kind.matrix_like() &&
                        VmValue.content_equals(*left.aggregate, *right.aggregate);
                    return { .kind = BOOL, .bval = binary.op.kind == EQUAL_EQUAL ? equal : !equal };
                }
                VmOp operation = numeric_opcode(binary.op.kind) ?? CALL;
                return self.eval_aggregate_arithmetic(binary.op.span, operation, left, right);
            }
            return self.eval_constant_binary(binary.op, self.table.types[expr.type_id].kind, left, right);

        default:
            return self.const_error(expr.span, "expression is not supported in a constant initializer.");
    }
}


//---------------------------------------------------------
fn ConstValue? Checker.eval_constant_binary(Checker* self, Token op, TypeKind kind, ConstValue left, ConstValue right) {
    
    if ((op.kind == EQUAL_EQUAL || op.kind == BANG_EQUAL) && left.kind == right.kind &&
        (left.kind == BOOL || left.kind == STRING || left.kind == ENUM)) {
        bool equal = left.kind == BOOL ? left.bval == right.bval : left.sval == right.sval;
        return { .kind = BOOL, .bval = op.kind == EQUAL_EQUAL ? equal : !equal };
    }

    if (kind == BOOL && (left.kind == INT || left.kind == FLOAT) &&
        (right.kind == INT || right.kind == FLOAT)) {
        VmOp opcode = comparison_opcode(op.kind) ?? CALL;
        bool? result;
        if (left.kind == INT && right.kind == INT) {
            result = compare_integers(opcode, left.ival, right.ival);
        } else {
            double lhs = left.kind == INT ? comparison_float(left.ival) : left.fval;
            double rhs = right.kind == INT ? comparison_float(right.ival) : right.fval;
            result = compare_numbers(opcode, lhs, rhs);
        }
        if (catch err = result) return self.const_error(op.span, "unsupported constant operation.");
        return { .kind = BOOL, .bval = result };
    }

    // string concatenation
    if (kind == STRING && op.kind == PLUS) {
        String lhs = left.sval;
        String rhs = right.sval;
        if (!lhs.len) return right;
        if (!rhs.len) return left;

        // check size
        usz limit = (usz)int::max;
        if (lhs.len > limit || rhs.len > limit - lhs.len) {
            return self.const_error(op.span, "constant string is too large.");
        }

        // alloc storage
        usz size = lhs.len + rhs.len;
        char*? bytes = (char*)alloc::malloc_try(mem, (sz)size);
        if (catch err = bytes) {
            return self.const_error(op.span, "could not allocate constant string.");
        }

        // merge
        foreach (i, byte : lhs) bytes[i] = byte;
        foreach (i, byte : rhs) bytes[lhs.len + i] = byte;

        // store
        String text = (String)bytes[:size];
        self.image.folded_const_strings.push(text);
        return { .kind = STRING, .sval = text };
    }

    VmOp opcode = numeric_opcode(op.kind) ?? CALL;
    if (kind == INT) {
        long? value = integer_arithmetic(opcode, left.ival, right.ival);
        if (catch err = value) {
            switch (err) {
                case NUMERIC_OVERFLOW: return self.const_error(op.span, INTEGER_INTERMEDIATE_OVERFLOW);
                case NUMERIC_ZERO_DIVISOR: return self.const_error(op.span, "integer remainder by zero in constant initializer.");
                case NUMERIC_ZERO_NEGATIVE_POWER: return self.const_error(op.span, "zero raised to a negative exponent.");
                default: return self.const_error(op.span, "unsupported constant operation.");
            }
        }
        return { .kind = INT, .ival = value };
    }

    if (kind == FLOAT) {
        double lhs = left.kind == INT ? (double)left.ival : left.fval;
        double rhs = right.kind == INT ? (double)right.ival : right.fval;
        double? value = float_arithmetic(opcode, lhs, rhs);
        if (catch err = value) return self.const_error(op.span, "unsupported float constant operation.");
        return { .kind = FLOAT, .fval = value };
    }

    return self.const_error(op.span, "unsupported constant operation.");
}



//---------------------------------------------------------
fn ConstValue? Checker.store_constant(Checker* self, SourceSpan span, ConstValue value, TypeKind kind) {
    if (kind == INT) return self.const_int(span, value.ival);
    if (kind == FLOAT) {
        float narrowed = value.kind == INT ? (float)value.ival : (float)value.fval;
        return { .kind = FLOAT, .fval = narrowed };
    }
    return value;
}


//---------------------------------------------------------
// Aggregates use the VM's checked numeric operations, but are owned by the
// checker during folding. A ProgramImage retains the values that are emitted.
fn ConstValue Checker.save_const_aggregate(Checker* self, VmValue value) {
    VmValue* saved = mem::new(VmValue);
    *saved = value;
    self.constant_aggregates.push(saved);
    return { .kind = value.kind == VECTOR ? VECTOR : MATRIX, .aggregate = saved };
}

fn ConstValue scalar_constant_from_vm(VmValue value) {
    if (value.kind == INT) return { .kind = INT, .ival = value.ival };
    return { .kind = FLOAT, .fval = value.fval };
}

fn VmValue? Checker.constant_numeric_value(Checker* self, SourceSpan span, ConstValue value) {
    if (value.kind.matrix_like()) return *value.aggregate;
    if (value.kind == INT) {
        self.const_int(span, value.ival)!;
        return int_value((int)value.ival);
    }
    if (value.kind == FLOAT) return float_value((float)value.fval);
    self.diagnostics.report_checker_const_eval_error(span, "constant component requires a numeric value.");
    return SRC_ERROR~;
}

fn ConstValue? Checker.eval_aggregate_literal(Checker* self, SourceSpan span, MatrixShape shape, ExprList expr) {
    VmValue aggregate = new_matrix_value(shape);
    defer (catch err) aggregate.clear_value();
    foreach (i, item : expr.items) {
        SourceSpan item_span = self.ast.expressions[item].span;
        ConstValue value = self.eval_constant(item)!;
        if (value.kind != INT && value.kind != FLOAT) {
            return self.const_error(item_span, "constant component requires a numeric value.");
        }
        TypeKind kind = shape.integral ? INT : FLOAT;
        ConstValue stored = self.store_constant(item_span, value, kind)!;
        VmValue cell = self.constant_numeric_value(item_span, stored)!;
        set_matrix_component(&aggregate, (int)i, cell);
    }
    return self.save_const_aggregate(aggregate);
}

// The arithmetic routines report VM errors. Translate them to checker errors
// so invalid constant expressions fail compilation, never game startup.
fn ConstValue? Checker.aggregate_fold_error(Checker* self, SourceSpan span, Diagnostics* diagnostics) {
    foreach (entry : diagnostics.entries) {
        if (entry.severity == ERROR) return self.const_error(span, entry.message);
    }
    return self.const_error(span, "unsupported constant aggregate operation.");
}

fn ConstValue? Checker.eval_aggregate_arithmetic(Checker* self, SourceSpan span, VmOp operation,
    ConstValue left, ConstValue right) {
    VmValue lhs = self.constant_numeric_value(span, left)!;
    VmValue rhs = self.constant_numeric_value(span, right)!;
    Diagnostics diagnostics = { .quiet = true };
    defer diagnostics.destroy();
    Vm evaluator = { .diagnostics = &diagnostics };
    bool matrix = lhs.kind == MATRIX || rhs.kind == MATRIX ||
        (operation == MUL && lhs.kind == VECTOR && rhs.kind == VECTOR);
    VmValue? result;
    if (matrix) {
        result = evaluator.matrix_arithmetic(span, operation, lhs, rhs);
    }
    else {
        result = evaluator.vector_arithmetic(span, operation, lhs, rhs);
    }
    if (catch err = result) return self.aggregate_fold_error(span, &diagnostics);
    return self.save_const_aggregate(result);
}

fn ConstValue? Checker.convert_const_aggregate(Checker* self, SourceSpan span, ConstValue value,
    TypeId target, bool explicit_cast) {
    if (!value.kind.matrix_like()) return self.const_error(span, "constant initializer requires a fixed aggregate value.");
    Type type = self.table.types[target];
    Diagnostics diagnostics = { .quiet = true };
    defer diagnostics.destroy();
    Vm evaluator = { .diagnostics = &diagnostics };
    VmType destination = { .kind = type.kind, .child_id = type.child_id, .vector = type.vector, .matrix = type.matrix };
    VmValue? result = evaluator.convert_matrix(span, *value.aggregate, destination, explicit_cast);
    if (catch err = result) return self.aggregate_fold_error(span, &diagnostics);
    return self.save_const_aggregate(result);
}

fn ConstValue? Checker.eval_aggregate_index(Checker* self, SourceSpan span, ConstValue base, ExprId key) {
    VmValue value = *base.aggregate;
    Expression* selector = &self.ast.expressions[key];
    MatrixShape shape = value.matrix_shape();
    if (selector.kind == COORDINATE) {
        ConstValue column = self.eval_constant(selector.coordinate_expr.column)!;
        ConstValue row = self.eval_constant(selector.coordinate_expr.row)!;
        if (column.kind != INT || row.kind != INT ||
            column.ival < 0 || column.ival >= shape.columns || row.ival < 0 || row.ival >= shape.rows) {
            return self.const_error(selector.span, "constant matrix coordinate is out of bounds.");
        }
        return scalar_constant_from_vm(matrix_component(value, (int)(row.ival * shape.columns + column.ival)));
    }

    ConstValue index = self.eval_constant(key)!;
    if (value.kind != VECTOR) return self.const_error(span, "matrix indexing requires a column and row.");
    if (index.kind == INT) {
        if (index.ival < 0 || index.ival >= value.vector.lanes) {
            return self.const_error(selector.span, "constant vector index is out of bounds.");
        }
        return scalar_constant_from_vm(vector_lane_value(value, (int)index.ival));
    }
    if (index.kind == STRING && valid_vector_selector(index.sval, value.vector.lanes)) {
        if (index.sval.len == 1) return scalar_constant_from_vm(vector_lane_value(value, vector_component(index.sval[0])));
        VmValue[4] items;
        foreach (i, name : index.sval) items[i] = vector_lane_value(value, vector_component(name));
        VectorShape swizzle = value.vector;
        swizzle.lanes = (char)index.sval.len;
        return self.save_const_aggregate(make_vector(swizzle, items[:index.sval.len]));
    }
    return self.const_error(selector.span, "invalid constant vector selector.");
}

fn ConstValue? Checker.store_typed_constant(Checker* self, SourceSpan span, ConstValue value, TypeId target) {
    TypeKind kind = self.table.types[target].kind;
    if (kind.matrix_like()) return self.convert_const_aggregate(span, value, target, false);
    return self.store_constant(span, value, kind);
}
