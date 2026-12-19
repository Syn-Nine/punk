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
            Token token = expr.literal_expr.value;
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

        case PI:
            return { .kind = FLOAT, .fval = PI };

        case GROUP:
            return self.eval_constant(expr.group_expr.expr);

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
            if (self.table.types[expr.type_id].kind == FLOAT && value.kind == INT) {
                return { .kind = FLOAT, .fval = (double)value.ival };
            }
            return value;

        case LOGICAL:
            ExprLogical logical = expr.logical_expr;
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
