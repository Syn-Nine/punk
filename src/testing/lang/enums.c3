module punk::testing::lang;

fn bool run_enums_suite() {
    CaseSpec[*] cases = {
        value_case("enums/starting-signal"),
        value_case("enums/literal-versus-name"),
        value_case("enums/palette-integer"),
        value_case("enums/door-state"),
        value_case("enums/saved-direction"),
        value_case("enums/compare-equipment"),
        value_case("enums/matching-destination"),
        value_case("enums/start-race"),
        value_case("enums/pause-simulation"),
        value_case("enums/results-banner"),
        value_case("enums/conditional-state"),
        value_case("enums/compact-conditional"),
        value_case("enums/constant-values"),
        value_case("enums/global-value-copy"),
        value_case("enums/typed-inventory-selects-palette"),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "string-not-enum", CHECKER, "assignment type is incompatible with target type `enum`." },
        { "ordering", CHECKER, "binary operation has incompatible types `enum` and `enum`." },
        { "mixed-comparison", CHECKER, "binary operation has incompatible types `enum` and `int`." },
        { "numeric-cast", CHECKER, "cannot cast `enum` to `int`." },
        { "missing-initializer", CHECKER, "enum declarations require an initializer." },
        { "numeric-negation", CHECKER, "negation requires a numeric operand." },
    };
    return run_suite("enums", &cases, &compiler_errors);
}
