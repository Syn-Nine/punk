module punk;
import std::math::ease;

alias EaseCurve = fn float(float);

fn VmValue evaluate_easing(Vm* vm, VmValue[] args, EaseCurve curve) {
    float t = args[0].fval;
    if (!(t >= 0.0f && t <= 1.0f)) {
        return vm.native_error("easing progress must be finite and between 0 and 1.");
    }
    if (t == 0.0f || t == 1.0f) return float_value(t);
    return float_value(curve(t));
}

struct EasingBinding {
    String name;
    EaseCurve curve;
}

fn void Compiler.register_easing_natives(Compiler* self) {
    TypeId real = self.checker.basic_types.type_float;
    CallParameter[] progress = { { .type = real, .name = "t" } };
    EasingBinding[*] bindings = {
        { "math::easing::linear", &ease::linear },
        { "math::easing::in_quad", &ease::quad_in },
        { "math::easing::out_quad", &ease::quad_out },
        { "math::easing::in_out_quad", &ease::quad_inout },
        { "math::easing::in_cubic", &ease::cubic_in },
        { "math::easing::out_cubic", &ease::cubic_out },
        { "math::easing::in_out_cubic", &ease::cubic_inout },
        { "math::easing::in_quart", &ease::quart_in },
        { "math::easing::out_quart", &ease::quart_out },
        { "math::easing::in_out_quart", &ease::quart_inout },
        { "math::easing::in_quint", &ease::quint_in },
        { "math::easing::out_quint", &ease::quint_out },
        { "math::easing::in_out_quint", &ease::quint_inout },
        { "math::easing::in_sine", &ease::sine_in },
        { "math::easing::out_sine", &ease::sine_out },
        { "math::easing::in_out_sine", &ease::sine_inout },
        { "math::easing::in_expo", &ease::expo_in },
        { "math::easing::out_expo", &ease::expo_out },
        { "math::easing::in_out_expo", &ease::expo_inout },
        { "math::easing::in_circ", &ease::circ_in },
        { "math::easing::out_circ", &ease::circ_out },
        { "math::easing::in_out_circ", &ease::circ_inout },
        { "math::easing::in_back", &back_in },
        { "math::easing::out_back", &back_out },
        { "math::easing::in_out_back", &back_inout },
        { "math::easing::in_elastic", &ease::elastic_in },
        { "math::easing::out_elastic", &ease::elastic_out },
        { "math::easing::in_out_elastic", &ease::elastic_inout },
        { "math::easing::in_bounce", &ease::bounce_in },
        { "math::easing::out_bounce", &ease::bounce_out },
        { "math::easing::in_out_bounce", &ease::bounce_inout },
    };
    foreach (binding : bindings) {
        self.register_named_builtin(binding.name, progress, real, null, curve: binding.curve);
    }
}

// Keep the standard overshoot parameter internal to these curves.
fn float back_in(float t) => ease::back_in(t);
fn float back_out(float t) => ease::back_out(t);
fn float back_inout(float t) => ease::back_inout(t);
