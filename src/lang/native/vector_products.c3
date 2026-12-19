module punk;
import std::math;

//---------------------------------------------------------
fn void Compiler.register_vector_natives(Compiler* self) {
    TypeId dynamic_type = self.checker.basic_types.type_var;
    CallParameter[] pair = { parameter(dynamic_type, "a"), parameter(dynamic_type, "b") };
    self.register_named_builtin("dot", pair, dynamic_type, &native_dot, &infer_dot);
    self.register_named_builtin("cross", pair, dynamic_type, &native_cross, &infer_cross);
}


//---------------------------------------------------------
fn TypeId? infer_dot(Checker* checker, CallArgument[] args) => checker.check_vector_product(args, false);
fn TypeId? infer_cross(Checker* checker, CallArgument[] args) => checker.check_vector_product(args, true);


//---------------------------------------------------------
fn TypeId? Checker.check_vector_product(Checker* self, CallArgument[] args, bool cross) {
    Type[2] operands;
    bool dynamic = false;
    foreach (arg : args) {
        Expression* expr = &self.ast.expressions[arg.value];
        Type operand = self.table.types[expr.type_id];
        if (operand.kind == VAR) {
            dynamic = true;
        } else if (operand.kind != VECTOR || (cross && operand.vector.lanes != 3)) {
            self.diagnostics.error(CHECKER, expr.span,
                cross ? "cross requires two three-component vectors." : "dot requires two vectors.");
            return SRC_ERROR~;
        }
        operands[arg.parameter] = operand;
    }
    if (dynamic) return self.basic_types.type_var;
    if (operands[0].vector.lanes != operands[1].vector.lanes) {
        self.diagnostics.error(CHECKER, self.ast.expressions[args[1].value].span, "dot requires equal vector component counts.");
        return SRC_ERROR~;
    }
    VectorShape result = operands[0].vector;
    result.integral = result.integral && operands[1].vector.integral;
    if (cross) return self.vector_type(result);
    return result.integral ? self.basic_types.type_int : self.basic_types.type_float;
}


//---------------------------------------------------------
fn VmValue? native_dot(Vm* vm, VmValue[] args) => vm.dot_values(&args[0], &args[1]);

fn VmValue Vm.dot_values(Vm* vm, VmValue* a, VmValue* b) {
    if (a.kind != VECTOR || b.kind != VECTOR) return vm.native_error("dot requires two vectors.");
    if (a.vector.lanes != b.vector.lanes) return vm.native_error("dot requires equal vector component counts.");
    if (a.vector.integral && b.vector.integral) {
        WideVectorInts products = vector_wide_ints(*a) * vector_wide_ints(*b);
        // All individual 32-bit products fit in a wide lane. The exact sum may not.
        int128 sum = (int128)products[0] + products[1] + products[2] + products[3];
        if (sum < int::min || sum > int::max) return vm.native_error("integer dot product is outside the range of int.");
        return int_value((int)sum);
    }
    return float_value(compensated_dot(vector_wide_floats(*a) * vector_wide_floats(*b), a.vector.lanes));
}

fn float dot_float_lanes(VectorFloats a, VectorFloats b, int lanes) @inline {
    return compensated_dot((WideVectorFloats)a * (WideVectorFloats)b, lanes);
}

fn float compensated_dot(WideVectorFloats products, int lanes) @inline {
    // Preserve low-order terms when large products cancel.
    double sum = products[0];
    double correction = 0.0;
    for (int i = 1; i < lanes; i++) {
        double term = products[i];
        double next = sum + term;
        correction += math::abs(sum) >= math::abs(term) ? (sum - next) + term : (term - next) + sum;
        sum = next;
    }
    // A nonfinite result follows the ordinary IEEE sum of the products.
    return (float)(math::is_inf(sum) || math::is_nan(sum) ? sum : sum + correction);
}


//---------------------------------------------------------
fn VmValue? native_cross(Vm* vm, VmValue[] args) {
    VmValue a = args[0];
    VmValue b = args[1];
    if (a.kind != VECTOR || b.kind != VECTOR || a.vector.lanes != 3 || b.vector.lanes != 3) {
        return vm.native_error("cross requires two three-component vectors.");
    }
    VectorShape shape = a.vector;
    shape.integral = shape.integral && b.vector.integral;
    if (shape.integral) {
        WideVectorInts lhs = vector_wide_ints(a);
        WideVectorInts rhs = vector_wide_ints(b);
        return vm.pack_integer_vector(*vm.cursor_span, shape, lhs.yzxw * rhs.zxyw - lhs.zxyw * rhs.yzxw);
    }
    WideVectorFloats lhs = vector_wide_floats(a);
    WideVectorFloats rhs = vector_wide_floats(b);
    return pack_float_vector(shape, lhs.yzxw * rhs.zxyw - lhs.zxyw * rhs.yzxw);
}
