module punk;
import std::math;

fn void Compiler.register_math_natives(Compiler* self) {
    TypeId integer = self.checker.basic_types.type_int;
    TypeId real = self.checker.basic_types.type_float;
    TypeId numeric = self.checker.basic_types.type_numeric;

    CallParameter[] scalar = { { .type = real, .name = "x" } };
    CallParameter[] pair = { { .type = real, .name = "a" }, { .type = real, .name = "b" } };
    CallParameter[] edges = {
        { .type = real, .name = "low" }, { .type = real, .name = "high" }, { .type = real, .name = "x" },
    };

    self.register_easing_natives();

    self.register_named_builtin("math::div", {
        { .type = integer, .name = "dividend" },
        { .type = integer, .name = "divisor" },
    }, integer, &native_div);
    self.register_named_builtin("math::abs", {
        { .type = numeric, .name = "x" },
    }, numeric, &native_abs);
    self.register_named_builtin("math::deg2rad", scalar, real, &native_deg2rad);
    self.register_named_builtin("math::rad2deg", scalar, real, &native_rad2deg);
    self.register_named_builtin("math::cos", scalar, real, &native_cos);
    self.register_named_builtin("math::sin", scalar, real, &native_sin);
    self.register_named_builtin("math::tan", scalar, real, &native_tan);
    self.register_named_builtin("math::acos", scalar, real, &native_acos);
    self.register_named_builtin("math::asin", scalar, real, &native_asin);
    self.register_named_builtin("math::atan", scalar, real, &native_atan);
    self.register_named_builtin("math::atan2", {
        { .type = real, .name = "y" },
        { .type = real, .name = "x" },
    }, real, &native_atan2);
    self.register_named_builtin("math::pow", {
        { .type = real, .name = "base" },
        { .type = real, .name = "exponent" },
    }, real, &native_pow);
    self.register_named_builtin("math::min", pair, real, &native_min);
    self.register_named_builtin("math::max", pair, real, &native_max);
    self.register_named_builtin("math::sgn", scalar, real, &native_sgn);
    self.register_named_builtin("math::floor", scalar, real, &native_floor);
    self.register_named_builtin("math::ceil", scalar, real, &native_ceil);
    self.register_named_builtin("math::round", scalar, real, &native_round);
    self.register_named_builtin("math::fract", scalar, real, &native_fract);
    self.register_named_builtin("math::sqrt", scalar, real, &native_sqrt);
    self.register_named_builtin("math::exp", scalar, real, &native_exp);
    self.register_named_builtin("math::log", scalar, real, &native_log);
    self.register_named_builtin("math::log10", scalar, real, &native_log10);
    self.register_named_builtin("math::mix", {
        { .type = real, .name = "a" },
        { .type = real, .name = "b" },
        { .type = real, .name = "ratio" },
    }, real, &native_mix);
    self.register_named_builtin("math::easing::smoothstep", edges, real, &native_smoothstep);
    self.register_named_builtin("math::easing::smootherstep", edges, real, &native_smootherstep);
    self.register_named_builtin("math::clamp", {
        { .type = numeric, .name = "x" },
        { .type = numeric, .name = "low" },
        { .type = numeric, .name = "high" },
    }, numeric, &native_clamp);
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
    if (ratio == 0.0f) return math_float(a);
    if (ratio == 1.0f) return math_float(b);
    return math_float((float)((double)a + ((double)b - a) * ratio));
}

fn VmValue native_smoothstep(Vm* vm, VmValue[]* args) {
    float lo = (*args)[0].data.fval;
    float hi = (*args)[1].data.fval;
    float x = (*args)[2].data.fval;
    if (lo >= hi) return math_error(vm, "smoothstep requires increasing bounds.");
    double t = min(max(((double)x - lo) / ((double)hi - lo), 0.0), 1.0);
    return math_float((float)(t * t * (3.0 - 2.0 * t)));
}

fn VmValue native_smootherstep(Vm* vm, VmValue[]* args) {
    float lo = (*args)[0].data.fval;
    float hi = (*args)[1].data.fval;
    float x = (*args)[2].data.fval;
    if (lo >= hi) return math_error(vm, "smootherstep requires increasing bounds.");
    double t = min(max(((double)x - lo) / ((double)hi - lo), 0.0), 1.0);
    return math_float((float)(t * t * t * (t * (6.0 * t - 15.0) + 10.0)));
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
