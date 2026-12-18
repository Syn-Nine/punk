module punk::testing::lang;

fn bool run_decisions_suite() {
    CaseSpec[*] cases = {
        value_case("decisions/key-gate"),
        value_case("decisions/dash-cost"),
        value_case("decisions/finish-message"),
        value_case("decisions/target-result"),
        value_case("decisions/medal-thresholds"),
        value_case("decisions/independent-versus-exclusive"),
        value_case("decisions/optional-fallback"),
        value_case("decisions/chest-distance"),
        value_case("decisions/scanner-messages"),
        value_case("decisions/block-local-reward"),
        value_case("decisions/separate-blocks"),
        value_case("decisions/shadow-speed"),
        value_case("decisions/update-outer-speed"),
        value_case("decisions/pause-label"),
        value_case("decisions/shield-damage-value"),
        value_case("decisions/selected-branch"),
        value_case("decisions/branch-continuation"),
        value_case("decisions/nested-ternary"),
        value_case("decisions/branch-updates-only-selected-copy"),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "non-boolean-condition", CHECKER, "condition must have type bool." },
        { "missing-braces", PARSER, "expected '{' to start block." },
        { "out-of-scope-damage", RESOLVER, "failed to resolve identifier `damage`." },
        { "ternary-assignment", PARSER, "expected ')' after expression." },
    };
    return run_suite("decisions", &cases, &compiler_errors);
}
