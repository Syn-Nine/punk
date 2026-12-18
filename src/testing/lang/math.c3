module punk::testing::lang;

fn bool run_math_suite() {
    CaseSpec[*] cases = {
        value_case("math/basic"),
        value_case("math/numeric-separators"),
        value_case("math/modulus"),
        value_case("math/power-cast-and-typed-list"),
        value_case("math/abs"),
        value_case("math/trig"),
        value_case("math/utils"),
        value_case("math/integer-division-and-rounding"),
        value_case("math/numeric-native-types"),
        value_case("math/native-composition"),
        value_case("math/interpolation-boundaries"),

        runtime_error_case("math/divide-by-zero", "runtime error divide by zero."),
        runtime_error_case("math/divide-overflow", "div result is out of range for int."),
        runtime_error_case("math/abs-overflow", "abs result is out of range for int."),
        runtime_error_case("math/sqrt-domain", "sqrt requires a nonnegative value."),
        runtime_error_case("math/asin-domain", "asin requires a value in [-1, 1]."),
        runtime_error_case("math/acos-domain", "acos requires a value in [-1, 1]."),
        runtime_error_case("math/log-domain", "log requires a positive value."),
        runtime_error_case("math/log10-domain", "log10 requires a positive value."),
        runtime_error_case("math/clamp-integer-bounds", "clamp lower bound exceeds upper bound."),
        runtime_error_case("math/clamp-float-bounds", "clamp lower bound exceeds upper bound."),
        runtime_error_case("math/smoothstep-equal-bounds", "smoothstep requires increasing bounds."),
        runtime_error_case("math/smootherstep-reversed-bounds", "smootherstep requires increasing bounds."),
        runtime_error_case("math/dynamic-float-argument", "value is incompatible with the destination type."),
        runtime_error_case("math/dynamic-abs-argument", "abs requires a number."),
        runtime_error_case("math/dynamic-clamp-argument", "clamp requires numeric arguments."),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "too-few-arguments", CHECKER, "parameter count mismatch for function `pow`." },
        { "too-many-arguments", CHECKER, "parameter count mismatch for function `sin`." },
        { "wrong-float-argument", CHECKER, "expected argument type `float`." },
        { "wrong-numeric-argument", CHECKER, "expected argument type `numeric`." },
        { "wrong-div-argument", CHECKER, "expected argument type `int`." },
        { "wrong-return-target", CHECKER, "assignment type is incompatible with target type `int`." },
    };
    return run_suite("math", &cases, &compiler_errors);
}
