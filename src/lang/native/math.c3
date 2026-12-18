module punk;
import std::math;

fn void Compiler.register_math_natives(Compiler* self) {
    TypeId integer = self.checker.basic_types.type_int;
    TypeId real = self.checker.basic_types.type_float;
    TypeId numeric = self.checker.basic_types.type_numeric;

    self.register_builtin("div", { integer, integer }, integer, &native_div);
    self.register_builtin("abs", { numeric }, numeric, &native_abs);
    self.register_named_builtin("math::abs", { { .type = numeric, .name = "x" } }, numeric, &native_abs);
    self.register_builtin("deg2rad", { real }, real, &native_deg2rad);
    self.register_builtin("rad2deg", { real }, real, &native_rad2deg);
    self.register_builtin("cos", { real }, real, &native_cos);
    self.register_builtin("sin", { real }, real, &native_sin);
    self.register_builtin("tan", { real }, real, &native_tan);
    self.register_builtin("acos", { real }, real, &native_acos);
    self.register_builtin("asin", { real }, real, &native_asin);
    self.register_builtin("atan", { real }, real, &native_atan);
    self.register_builtin("atan2", { real, real }, real, &native_atan2);
    self.register_builtin("pow", { real, real }, real, &native_pow);
    self.register_builtin("min", { real, real }, real, &native_min);
    self.register_builtin("max", { real, real }, real, &native_max);
    self.register_builtin("sgn", { real }, real, &native_sgn);
    self.register_builtin("floor", { real }, real, &native_floor);
    self.register_builtin("ceil", { real }, real, &native_ceil);
    self.register_builtin("round", { real }, real, &native_round);
    self.register_builtin("fract", { real }, real, &native_fract);
    self.register_builtin("sqrt", { real }, real, &native_sqrt);
    self.register_builtin("exp", { real }, real, &native_exp);
    self.register_builtin("log", { real }, real, &native_log);
    self.register_builtin("log10", { real }, real, &native_log10);
    self.register_builtin("mix", { real, real, real }, real, &native_mix);
    self.register_builtin("smoothstep", { real, real, real }, real, &native_smoothstep);
    self.register_builtin("smootherstep", { real, real, real }, real, &native_smootherstep);
    self.register_builtin("clamp", { numeric, numeric, numeric }, numeric, &native_clamp);
}

fn VmValue math_float(float value) => { .kind = FLOAT, .data.fval = value };
fn VmValue math_int(int value) => { .kind = INT, .data.ival = value };

// todo - move this into vm diagnostics
fn VmValue math_error(Vm* vm, String message) {
    vm.diagnostics.push({
        .severity = ERROR,
        .component = VM,
        .span = *vm.cursor_span,
        .message = message,
    });
    return { .kind = INVALID };
}

fn VmValue native_div(Vm* vm, VmValue[]* args) {
    int dividend = (*args)[0].data.ival;
    int divisor = (*args)[1].data.ival;
    if (divisor == 0) {
        vm.diagnostics.report_vm_runtime_divide_by_zero(vm.cursor_span);
        return { .kind = INVALID };
    }
    if (dividend == int::min && divisor == -1) {
        return math_error(vm, "div result is out of range for int.");
    }
    return math_int(dividend / divisor);
}

fn VmValue native_abs(Vm* vm, VmValue[]* args) {
    VmValue value = (*args)[0];
    switch (value.kind) {
        case INT:
            if (value.data.ival == int::min) return math_error(vm, "abs result is out of range for int.");
            return math_int(math::abs(value.data.ival));
        case FLOAT:
            return math_float(math::abs(value.data.fval));
        default:
            return math_error(vm, "abs requires a number.");
    }
}

fn VmValue native_deg2rad(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(x * (float)(math::PI / 180.0));
}

fn VmValue native_rad2deg(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(x * (float)(180.0 / math::PI));
}

fn VmValue native_cos(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::cos(x));
}

fn VmValue native_sin(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::sin(x));
}

fn VmValue native_tan(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::tan(x));
}

fn VmValue native_acos(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    if (x < -1.0f || x > 1.0f) return math_error(vm, "acos requires a value in [-1, 1].");
    return math_float(math::acos(x));
}

fn VmValue native_asin(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    if (x < -1.0f || x > 1.0f) return math_error(vm, "asin requires a value in [-1, 1].");
    return math_float(math::asin(x));
}

fn VmValue native_atan(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::atan(x));
}

fn VmValue native_sgn(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::sign(x));
}

fn VmValue native_floor(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::floor(x));
}

fn VmValue native_ceil(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::ceil(x));
}

fn VmValue native_round(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::round(x));
}

fn VmValue native_fract(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(x - math::floor(x));
}

fn VmValue native_sqrt(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    if (x < 0.0f) return math_error(vm, "sqrt requires a nonnegative value.");
    return math_float(math::sqrt(x));
}

fn VmValue native_exp(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    return math_float(math::exp(x));
}

fn VmValue native_log(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    if (x <= 0.0f) return math_error(vm, "log requires a positive value.");
    return math_float(math::ln(x));
}

fn VmValue native_log10(Vm* vm, VmValue[]* args) {
    float x = (*args)[0].data.fval;
    if (x <= 0.0f) return math_error(vm, "log10 requires a positive value.");
    return math_float(math::log10(x));
}

fn VmValue native_atan2(Vm* vm, VmValue[]* args) {
    float y = (*args)[0].data.fval;
    float x = (*args)[1].data.fval;
    return math_float(math::atan2(y, x));
}

fn VmValue native_pow(Vm* vm, VmValue[]* args) {
    return math_float(math::pow((*args)[0].data.fval, (*args)[1].data.fval));
}

fn VmValue native_min(Vm* vm, VmValue[]* args) {
    return math_float(min((*args)[0].data.fval, (*args)[1].data.fval));
}

fn VmValue native_max(Vm* vm, VmValue[]* args) {
    return math_float(max((*args)[0].data.fval, (*args)[1].data.fval));
}

fn VmValue native_mix(Vm* vm, VmValue[]* args) {
    float a = (*args)[0].data.fval;
    float b = (*args)[1].data.fval;
    float ratio = (*args)[2].data.fval;
    return math_float(a + (b - a) * ratio);
}

fn VmValue native_smoothstep(Vm* vm, VmValue[]* args) {
    float lo = (*args)[0].data.fval;
    float hi = (*args)[1].data.fval;
    float x = (*args)[2].data.fval;
    if (lo >= hi) return math_error(vm, "smoothstep requires increasing bounds.");
    float t = (x - lo) / (hi - lo);
    t = min(max(t, 0.0f), 1.0f);
    return math_float(t * t * (3.0f - 2.0f * t));
}

fn VmValue native_smootherstep(Vm* vm, VmValue[]* args) {
    float lo = (*args)[0].data.fval;
    float hi = (*args)[1].data.fval;
    float x = (*args)[2].data.fval;
    if (lo >= hi) return math_error(vm, "smootherstep requires increasing bounds.");
    float t = (x - lo) / (hi - lo);
    t = min(max(t, 0.0f), 1.0f);
    return math_float(t * t * t * (t * (6.0f * t - 15.0f) + 10.0f));
}

fn VmValue native_clamp(Vm* vm, VmValue[]* args) {
    bool all_int = true;
    foreach (value : *args) {
        if (value.kind != INT && value.kind != FLOAT) {
            return math_error(vm, "clamp requires numeric arguments.");
        }
        if (value.kind == FLOAT) all_int = false;
    }

    if (all_int) {
        int x = (*args)[0].data.ival;
        int lo = (*args)[1].data.ival;
        int hi = (*args)[2].data.ival;
        if (lo > hi) return math_error(vm, "clamp lower bound exceeds upper bound.");
        return math_int(min(max(x, lo), hi));
    }

    float x = math_as_float((*args)[0]);
    float lo = math_as_float((*args)[1]);
    float hi = math_as_float((*args)[2]);
    if (lo > hi) return math_error(vm, "clamp lower bound exceeds upper bound.");
    return math_float(min(max(x, lo), hi));
}

fn float math_as_float(VmValue value) {
    return value.kind == INT ? (float)value.data.ival : value.data.fval;
}
