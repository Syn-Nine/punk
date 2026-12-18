module punk::testing::lang;

fn SuiteResult run_functions_suite() {
    String[*] cases = {
        "define-a-checkpoint-reward",
        "define-a-gate-rule",
        "combine-two-checkpoint-awards",
        "use-a-result-as-another-argument",
        "calculate-remaining-health",
        "return-a-race-classification",
        "record-a-lap-completion",
        "calculate-a-combo-in-stages",
        "change-a-health-parameter-independently",
        "preview-a-modified-inventory",
        "avoid-damage-to-an-invulnerable-player",
        "skip-an-unavailable-reward",
        "nested-loop-search",
        "while-break-and-loop-return",
        "nested-list-value-semantics",
        "recursive-frame-growth",
        "evaluation-order-and-coercion",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "depth-limit", "call frame limit exceeded." },
        { "fault-inside-callee-loop", "runtime error modulus by zero." },
        { "runtime-argument-type", "value is incompatible with the destination type." },
        { "runtime-return-type", "value is incompatible with the destination type." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "function-as-value", CHECKER, "a function name requires a call." },
        { "reject-a-missing-argument", CHECKER, "parameter count mismatch for function `purchase_cost`." },
        { "reject-text-as-a-count", CHECKER, "expected argument type `int`." },
        { "catch-an-incomplete-reward-rule", CHECKER, "function `win_reward` can reach its end without returning int." },
        { "reject-an-incompatible-return", CHECKER, "return has type float but the function requires int." },
        { "reject-a-value-from-a-procedure", CHECKER, "a procedure cannot return a value." },
        { "keep-a-calculation-private", RESOLVER, "failed to resolve identifier `loss`." },
        { "extra-argument", CHECKER, "parameter count mismatch for function `rule`." },
        { "procedure-in-expression", CHECKER, "function `rule` has no return type." },
        { "missing-return-value", CHECKER, "return requires a value of type int." },
        { "return-outside-function", CHECKER, "return requires an enclosing function." },
        { "duplicate-parameter", RESOLVER, "parameter name conflicts with an existing declaration." },
        { "duplicate-function", RESOLVER, "function name is already declared." },
        { "nested-function", PARSER, "functions must be declared at module scope." },
        { "possibly-empty-loop", CHECKER, "function `rule` can reach its end without returning int." },
        { "reachable-loop-break", CHECKER, "function `rule` can reach its end without returning int." },
        { "constant-false-return", CHECKER, "function `rule` can reach its end without returning int." },
    };
    return run_suite("functions", &cases, &runtime_errors, &compiler_errors);
}
