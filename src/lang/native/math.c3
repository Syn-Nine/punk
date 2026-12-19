module punk;
import std::math;

struct MathBinding {
    String name;
    NativeFnPtr fn_ptr;
}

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
    MathBinding[*] unary = {
        { "math::deg2rad", &native_deg2rad },
        { "math::rad2deg", &native_rad2deg },
        { "math::cos", &native_cos },
        { "math::sin", &native_sin },
        { "math::tan", &native_tan },
        { "math::acos", &native_acos },
        { "math::asin", &native_asin },
        { "math::atan", &native_atan },
        { "math::sgn", &native_sgn },
        { "math::floor", &native_floor },
        { "math::ceil", &native_ceil },
        { "math::round", &native_round },
        { "math::fract", &native_fract },
        { "math::sqrt", &native_sqrt },
        { "math::exp", &native_exp },
        { "math::log", &native_log },
        { "math::log10", &native_log10 },
    };
    foreach (binding : unary) self.register_named_builtin(binding.name, scalar, real, binding.fn_ptr);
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

// todo - move this into vm diagnostics
fn VmValue? native_div(Vm* vm, VmValue[] args) {
    int dividend = args[0].ival;
    int divisor = args[1].ival;
    if (divisor == 0) {
        vm.diagnostics.report_vm_runtime_divide_by_zero(vm.cursor_span);
        return { .kind = INVALID };
    }
    if (dividend == int::min && divisor == -1) {
        return vm.native_error("div result is out of range for int.");
    }
    return int_value(dividend / divisor);
}

fn VmValue? native_abs(Vm* vm, VmValue[] args) {
    VmValue value = args[0];
    switch (value.kind) {
        case INT:
            if (value.ival == int::min) return vm.native_error("abs result is out of range for int.");
            return int_value(math::abs(value.ival));
        case FLOAT:
            return float_value(math::abs(value.fval));
        default:
            return vm.native_error("abs requires a number.");
    }
}

fn VmValue? native_deg2rad(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    return float_value(x * (float)(math::PI / 180.0));
}

fn VmValue? native_rad2deg(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    return float_value(x * (float)(180.0 / math::PI));
}

fn VmValue? native_cos(Vm* vm, VmValue[] args) => float_value(math::cos(args[0].fval));

fn VmValue? native_sin(Vm* vm, VmValue[] args) => float_value(math::sin(args[0].fval));

fn VmValue? native_tan(Vm* vm, VmValue[] args) => float_value(math::tan(args[0].fval));

fn VmValue? native_acos(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    if (x < -1.0f || x > 1.0f) return vm.native_error("acos requires a value in [-1, 1].");
    return float_value(math::acos(x));
}

fn VmValue? native_asin(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    if (x < -1.0f || x > 1.0f) return vm.native_error("asin requires a value in [-1, 1].");
    return float_value(math::asin(x));
}

fn VmValue? native_atan(Vm* vm, VmValue[] args) => float_value(math::atan(args[0].fval));

fn VmValue? native_sgn(Vm* vm, VmValue[] args) => float_value(math::sign(args[0].fval));

fn VmValue? native_floor(Vm* vm, VmValue[] args) => float_value(math::floor(args[0].fval));

fn VmValue? native_ceil(Vm* vm, VmValue[] args) => float_value(math::ceil(args[0].fval));

fn VmValue? native_round(Vm* vm, VmValue[] args) => float_value(math::round(args[0].fval));

fn VmValue? native_fract(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    return float_value(x - math::floor(x));
}

fn VmValue? native_sqrt(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    if (x < 0.0f) return vm.native_error("sqrt requires a nonnegative value.");
    return float_value(math::sqrt(x));
}

fn VmValue? native_exp(Vm* vm, VmValue[] args) => float_value(math::exp(args[0].fval));

fn VmValue? native_log(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    if (x <= 0.0f) return vm.native_error("log requires a positive value.");
    return float_value(math::ln(x));
}

fn VmValue? native_log10(Vm* vm, VmValue[] args) {
    float x = args[0].fval;
    if (x <= 0.0f) return vm.native_error("log10 requires a positive value.");
    return float_value(math::log10(x));
}

fn VmValue? native_atan2(Vm* vm, VmValue[] args) {
    float y = args[0].fval;
    float x = args[1].fval;
    return float_value(math::atan2(y, x));
}

fn VmValue? native_pow(Vm* vm, VmValue[] args) {
    return float_value(math::pow(args[0].fval, args[1].fval));
}

fn VmValue? native_min(Vm* vm, VmValue[] args) {
    return float_value(min(args[0].fval, args[1].fval));
}

fn VmValue? native_max(Vm* vm, VmValue[] args) {
    return float_value(max(args[0].fval, args[1].fval));
}

fn VmValue? native_mix(Vm* vm, VmValue[] args) {
    float a = args[0].fval;
    float b = args[1].fval;
    float ratio = args[2].fval;
    if (ratio == 0.0f) return float_value(a);
    if (ratio == 1.0f) return float_value(b);
    return float_value((float)((double)a + ((double)b - a) * ratio));
}

fn VmValue? native_smoothstep(Vm* vm, VmValue[] args) {
    float lo = args[0].fval;
    float hi = args[1].fval;
    float x = args[2].fval;
    if (lo >= hi) return vm.native_error("smoothstep requires increasing bounds.");
    double t = min(max(((double)x - lo) / ((double)hi - lo), 0.0), 1.0);
    return float_value((float)(t * t * (3.0 - 2.0 * t)));
}

fn VmValue? native_smootherstep(Vm* vm, VmValue[] args) {
    float lo = args[0].fval;
    float hi = args[1].fval;
    float x = args[2].fval;
    if (lo >= hi) return vm.native_error("smootherstep requires increasing bounds.");
    double t = min(max(((double)x - lo) / ((double)hi - lo), 0.0), 1.0);
    return float_value((float)(t * t * t * (t * (6.0 * t - 15.0) + 10.0)));
}

fn VmValue? native_clamp(Vm* vm, VmValue[] args) {
    bool all_int = true;
    foreach (value : args) {
        if (value.kind != INT && value.kind != FLOAT) {
            return vm.native_error("clamp requires numeric arguments.");
        }
        if (value.kind == FLOAT) all_int = false;
    }

    if (all_int) {
        int x = args[0].ival;
        int lo = args[1].ival;
        int hi = args[2].ival;
        if (lo > hi) return vm.native_error("clamp lower bound exceeds upper bound.");
        return int_value(min(max(x, lo), hi));
    }

    float x = math_as_float(args[0]);
    float lo = math_as_float(args[1]);
    float hi = math_as_float(args[2]);
    if (lo > hi) return vm.native_error("clamp lower bound exceeds upper bound.");
    return float_value(min(max(x, lo), hi));
}

fn float math_as_float(VmValue value) {
    return value.kind == INT ? (float)value.ival : value.fval;
}
