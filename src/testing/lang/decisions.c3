module punk::testing::lang;

fn SuiteResult run_decisions_suite() {
    String[*] cases = {
        "key-gate",
        "dash-cost",
        "finish-message",
        "target-result",
        "medal-thresholds",
        "independent-versus-exclusive",
        "optional-fallback",
        "chest-distance",
        "scanner-messages",
        "block-local-reward",
        "separate-blocks",
        "shadow-speed",
        "update-outer-speed",
        "pause-label",
        "shield-damage-value",
        "selected-branch",
        "branch-continuation",
        "nested-ternary",
        "branch-updates-only-selected-copy",
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "non-boolean-condition", CHECKER, "condition must have type bool." },
        { "missing-braces", PARSER, "expected '{' to start block." },
        { "out-of-scope-damage", RESOLVER, "failed to resolve identifier `damage`." },
        { "ternary-assignment", PARSER, "expected ')' after expression." },
    };
    return run_suite("decisions", &cases, {}, &compiler_errors);
}
