module punk;
import std::math::ease;

alias EaseCurve = fn float(float);

fn VmValue evaluate_easing(Vm* vm, VmValue[]* args, EaseCurve curve) {
    float t = (*args)[0].data.fval;
    if (!(t >= 0.0f && t <= 1.0f)) {
        return math_error(vm, "easing progress must be finite and between 0 and 1.");
    }
    if (t == 0.0f || t == 1.0f) return math_float(t);
    return math_float(curve(t));
}

fn void Compiler.register_easing_natives(Compiler* self) {
    TypeId real = self.checker.basic_types.type_float;
    CallParameter[] progress = { { .type = real, .name = "t" } };
    self.register_named_builtin("math::easing::linear", progress, real, &native_ease_linear);
    self.register_named_builtin("math::easing::in_quad", progress, real, &native_ease_in_quad);
    self.register_named_builtin("math::easing::out_quad", progress, real, &native_ease_out_quad);
    self.register_named_builtin("math::easing::in_out_quad", progress, real, &native_ease_in_out_quad);
    self.register_named_builtin("math::easing::in_cubic", progress, real, &native_ease_in_cubic);
    self.register_named_builtin("math::easing::out_cubic", progress, real, &native_ease_out_cubic);
    self.register_named_builtin("math::easing::in_out_cubic", progress, real, &native_ease_in_out_cubic);
    self.register_named_builtin("math::easing::in_quart", progress, real, &native_ease_in_quart);
    self.register_named_builtin("math::easing::out_quart", progress, real, &native_ease_out_quart);
    self.register_named_builtin("math::easing::in_out_quart", progress, real, &native_ease_in_out_quart);
    self.register_named_builtin("math::easing::in_quint", progress, real, &native_ease_in_quint);
    self.register_named_builtin("math::easing::out_quint", progress, real, &native_ease_out_quint);
    self.register_named_builtin("math::easing::in_out_quint", progress, real, &native_ease_in_out_quint);
    self.register_named_builtin("math::easing::in_sine", progress, real, &native_ease_in_sine);
    self.register_named_builtin("math::easing::out_sine", progress, real, &native_ease_out_sine);
    self.register_named_builtin("math::easing::in_out_sine", progress, real, &native_ease_in_out_sine);
    self.register_named_builtin("math::easing::in_expo", progress, real, &native_ease_in_expo);
    self.register_named_builtin("math::easing::out_expo", progress, real, &native_ease_out_expo);
    self.register_named_builtin("math::easing::in_out_expo", progress, real, &native_ease_in_out_expo);
    self.register_named_builtin("math::easing::in_circ", progress, real, &native_ease_in_circ);
    self.register_named_builtin("math::easing::out_circ", progress, real, &native_ease_out_circ);
    self.register_named_builtin("math::easing::in_out_circ", progress, real, &native_ease_in_out_circ);
    self.register_named_builtin("math::easing::in_back", progress, real, &native_ease_in_back);
    self.register_named_builtin("math::easing::out_back", progress, real, &native_ease_out_back);
    self.register_named_builtin("math::easing::in_out_back", progress, real, &native_ease_in_out_back);
    self.register_named_builtin("math::easing::in_elastic", progress, real, &native_ease_in_elastic);
    self.register_named_builtin("math::easing::out_elastic", progress, real, &native_ease_out_elastic);
    self.register_named_builtin("math::easing::in_out_elastic", progress, real, &native_ease_in_out_elastic);
    self.register_named_builtin("math::easing::in_bounce", progress, real, &native_ease_in_bounce);
    self.register_named_builtin("math::easing::out_bounce", progress, real, &native_ease_out_bounce);
    self.register_named_builtin("math::easing::in_out_bounce", progress, real, &native_ease_in_out_bounce);
}

fn VmValue native_ease_linear(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::linear);
}

fn VmValue native_ease_in_quad(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quad_in);
}

fn VmValue native_ease_out_quad(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quad_out);
}

fn VmValue native_ease_in_out_quad(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quad_inout);
}

fn VmValue native_ease_in_cubic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::cubic_in);
}

fn VmValue native_ease_out_cubic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::cubic_out);
}

fn VmValue native_ease_in_out_cubic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::cubic_inout);
}

fn VmValue native_ease_in_quart(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quart_in);
}

fn VmValue native_ease_out_quart(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quart_out);
}

fn VmValue native_ease_in_out_quart(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quart_inout);
}

fn VmValue native_ease_in_quint(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quint_in);
}

fn VmValue native_ease_out_quint(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quint_out);
}

fn VmValue native_ease_in_out_quint(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::quint_inout);
}

fn VmValue native_ease_in_sine(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::sine_in);
}

fn VmValue native_ease_out_sine(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::sine_out);
}

fn VmValue native_ease_in_out_sine(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::sine_inout);
}

fn VmValue native_ease_in_expo(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::expo_in);
}

fn VmValue native_ease_out_expo(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::expo_out);
}

fn VmValue native_ease_in_out_expo(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::expo_inout);
}

fn VmValue native_ease_in_circ(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::circ_in);
}

fn VmValue native_ease_out_circ(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::circ_out);
}

fn VmValue native_ease_in_out_circ(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::circ_inout);
}

fn VmValue native_ease_in_back(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &back_in);
}

fn VmValue native_ease_out_back(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &back_out);
}

fn VmValue native_ease_in_out_back(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &back_inout);
}

fn VmValue native_ease_in_elastic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::elastic_in);
}

fn VmValue native_ease_out_elastic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::elastic_out);
}

fn VmValue native_ease_in_out_elastic(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::elastic_inout);
}

fn VmValue native_ease_in_bounce(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::bounce_in);
}

fn VmValue native_ease_out_bounce(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::bounce_out);
}

fn VmValue native_ease_in_out_bounce(Vm* vm, VmValue[]* args) {
    return evaluate_easing(vm, args, &ease::bounce_inout);
}

// Keep the standard overshoot parameter internal to these curves.
fn float back_in(float t) => ease::back_in(t);
fn float back_out(float t) => ease::back_out(t);
fn float back_inout(float t) => ease::back_inout(t);
