module punk::testing::lang;

fn SuiteResult run_math_suite() {
    String[*] cases = {
        "basic",
        "numeric-separators",
        "modulus",
        "power-cast-and-typed-list",
        "abs",
        "trig",
        "utils",
        "integer-division-and-rounding",
        "numeric-native-types",
        "native-composition",
        "interpolation-boundaries",
        "infinity-equals-itself",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "divide-by-zero", "runtime error divide by zero." },
        { "divide-overflow", "div result is out of range for int." },
        { "abs-overflow", "abs result is out of range for int." },
        { "sqrt-domain", "sqrt requires a nonnegative value." },
        { "asin-domain", "asin requires a value in [-1, 1]." },
        { "acos-domain", "acos requires a value in [-1, 1]." },
        { "log-domain", "log requires a positive value." },
        { "log10-domain", "log10 requires a positive value." },
        { "clamp-integer-bounds", "clamp lower bound exceeds upper bound." },
        { "clamp-float-bounds", "clamp lower bound exceeds upper bound." },
        { "smoothstep-equal-bounds", "smoothstep requires increasing bounds." },
        { "smootherstep-reversed-bounds", "smootherstep requires increasing bounds." },
        { "dynamic-float-argument", "value is incompatible with the destination type." },
        { "dynamic-abs-argument", "abs requires a number." },
        { "dynamic-clamp-argument", "clamp requires numeric arguments." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "too-few-arguments", CHECKER, "parameter count mismatch for function `pow`." },
        { "too-many-arguments", CHECKER, "parameter count mismatch for function `sin`." },
        { "wrong-float-argument", CHECKER, "expected argument type `float`." },
        { "wrong-numeric-argument", CHECKER, "expected argument type `numeric`." },
        { "wrong-div-argument", CHECKER, "expected argument type `int`." },
        { "wrong-return-target", CHECKER, "assignment type is incompatible with target type `int`." },
    };
    return run_suite("math", &cases, &runtime_errors, &compiler_errors);
}
