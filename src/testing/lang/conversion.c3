module punk::testing::lang;

fn SuiteResult run_conversion_suite() {
    String[*] cases = {
        "measure-a-whole-starting-distance",
        "combine-speed-and-a-boost",
        "convert-a-timer-deliberately",
        "keep-an-existing-integer-type",
        "award-completed-meters",
        "convert-a-negative-offset",
        "compute-a-fractional-lap-ratio",
        "pass-a-whole-speed-to-a-float-parameter",
        "build-a-score-label",
        "format-a-truncated-distance",
        "choose-which-calculation-to-truncate",
        "read-a-dynamic-numeric-reward",
        "distinguish-a-label-from-a-count",
        "keep-a-fallback-until-parsing-succeeds",
        "promotion-at-return-and-overwrite",
        "float-precision-and-int-boundaries",
        "scalar-cast-before-comparison",
        "constant-and-runtime-casts-agree",
        "dynamic-identity-and-promotion",
        "redundant-typed-list-cast-copies",
        "checked-dynamic-list-cast",
        "container-to-debug-text",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "reject-an-oversized-conversion", "float to int conversion out of range." },
        { "reject-a-text-reward-as-a-number", "cannot convert value to int." },
        { "below-minimum-int", "float to int conversion out of range." },
        { "infinity-to-int", "float to int conversion out of range." },
        { "nan-to-int", "float to int conversion out of range." },
        { "dynamic-bool-to-float", "value is incompatible with the destination type." },
        { "dynamic-int-to-bool", "value is incompatible with the destination type." },
        { "dynamic-string-to-enum", "value is incompatible with the destination type." },
        { "nested-dynamic-cast-element-failure", "value is incompatible with the destination type." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "reject-an-implicit-narrowing", CHECKER, "assignment type is incompatible with target type `int`." },
        { "reject-mixed-concatenation", CHECKER, "binary operation has incompatible types `string` and `int`." },
        { "keep-a-flag-separate-from-points", CHECKER, "cannot cast `bool` to `int`." },
        { "reject-numeric-text-casting", CHECKER, "cannot cast `string` to `int`." },
        { "constant-narrowing-overflow", CHECKER, "float is outside the range of int." },
        { "no-numeric-to-bool", CHECKER, "cannot cast `int` to `bool`." },
        { "typed-list-narrowing", CHECKER, "cannot cast `list<float>` to `list<int>`." },
        { "missing-cast-type", PARSER, "expected a type after 'as'." },
    };
    return run_suite("conversion", &cases, &runtime_errors, &compiler_errors);
}
