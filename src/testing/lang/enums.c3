module punk::testing::lang;

fn SuiteResult run_enums_suite() {
    String[*] cases = {
        "starting-signal",
        "literal-versus-name",
        "palette-integer",
        "door-state",
        "saved-direction",
        "compare-equipment",
        "matching-destination",
        "start-race",
        "pause-simulation",
        "results-banner",
        "conditional-state",
        "compact-conditional",
        "constant-values",
        "global-value-copy",
        "typed-inventory-selects-palette",
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "string-not-enum", CHECKER, "assignment type is incompatible with target type `enum`.", { 3, 13, 9 } },
        { "ordering", CHECKER, "binary operation has incompatible types `enum` and `enum`.", { 1, 15, 14 } },
        { "mixed-comparison", CHECKER, "binary operation has incompatible types `enum` and `int`.", { 1, 15, 11 } },
        { "numeric-cast", CHECKER, "cannot cast `enum` to `int`.", { 1, 17, 12 } },
        { "missing-initializer", CHECKER, "enum declarations require an initializer.", { 1, 1, 14 } },
        { "numeric-negation", CHECKER, "negation requires a numeric operand.", { 1, 18, 1 } },
    };
    return run_suite("enums", &cases, {}, &compiler_errors);
}
