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
        { "string-not-enum", CHECKER, "assignment type is incompatible with target type `enum`." },
        { "ordering", CHECKER, "binary operation has incompatible types `enum` and `enum`." },
        { "mixed-comparison", CHECKER, "binary operation has incompatible types `enum` and `int`." },
        { "numeric-cast", CHECKER, "cannot cast `enum` to `int`." },
        { "missing-initializer", CHECKER, "enum declarations require an initializer." },
        { "numeric-negation", CHECKER, "negation requires a numeric operand." },
    };
    return run_suite("enums", &cases, {}, &compiler_errors);
}
