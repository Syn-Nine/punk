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
        "negated-constant-return-paths",
        "constant-comparison-return-paths",
        "global-copy-remains-writable",
        "callee-can-mutate-sibling-and-value-copy",
        "guard-released-after-return-and-break",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "outer-guard-survives-callee-return", "cannot structurally modify a list during its for loop.", { 318, 5, 21 } },
        { "callee-mutates-active-global-list", "cannot structurally modify a list during its for loop.", { 318, 5, 21 } },
        { "callee-mutates-active-global-path", "cannot structurally modify a list during its for loop.", { 322, 5, 27 } },
        { "callee-replaces-active-global-ancestor", "cannot structurally modify a list during its for loop.", { 326, 5, 12 } },
        { "depth-limit", "call frame limit exceeded.", { 212, 16, 9 } },
        { "fault-inside-callee-loop", "runtime error modulus by zero.", { 265, 27, 1 } },
        { "runtime-argument-type", "value is incompatible with the destination type.", { 274, 22, 5 } },
        { "runtime-return-type", "value is incompatible with the destination type.", { 278, 5, 12 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "function-as-value", CHECKER, "a function name requires a call.", { 4, 18, 6 } },
        { "reject-a-missing-argument", CHECKER, "parameter count mismatch for function `purchase_cost`.", { 6, 16, 13 } },
        { "reject-text-as-a-count", CHECKER, "expected argument type `int`.", { 6, 30, 3 } },
        { "catch-an-incomplete-reward-rule", CHECKER, "function `win_reward` can reach its end without returning int.", { 5, 1, 1 } },
        { "reject-an-incompatible-return", CHECKER, "return has type float but the function requires int.", { 2, 12, 3 } },
        { "reject-a-value-from-a-procedure", CHECKER, "a procedure cannot return a value.", { 2, 5, 8 } },
        { "keep-a-calculation-private", RESOLVER, "failed to resolve identifier `loss`.", { 8, 15, 4 } },
        { "extra-argument", CHECKER, "parameter count mismatch for function `rule`.", { 2, 36, 4 } },
        { "procedure-in-expression", CHECKER, "function `rule` has no return type.", { 2, 57, 4 } },
        { "missing-return-value", CHECKER, "return requires a value of type int.", { 1, 20, 6 } },
        { "return-outside-function", CHECKER, "return requires an enclosing function or game handler.", { 1, 45, 6 } },
        { "duplicate-parameter", RESOLVER, "parameter name conflicts with an existing declaration.", { 1, 20, 1 } },
        { "duplicate-function", RESOLVER, "function name is already declared.", { 2, 4, 4 } },
        { "nested-function", PARSER, "functions must be declared at module scope.", { 1, 14, 2 } },
        { "possibly-empty-loop", CHECKER, "function `rule` can reach its end without returning int.", { 3, 1, 1 } },
        { "reachable-loop-break", CHECKER, "function `rule` can reach its end without returning int.", { 6, 1, 1 } },
        { "negated-constant-false-return", CHECKER, "function `rule` can reach its end without returning int.", { 3, 1, 1 } },
        { "constant-false-comparison-return", CHECKER, "function `rule` can reach its end without returning int.", { 5, 1, 1 } },
        { "literal-range-still-exits", CHECKER, "function `rule` can reach its end without returning int.", { 5, 1, 1 } },
        { "constant-false-return", CHECKER, "function `rule` can reach its end without returning int.", { 3, 1, 1 } },
    };
    SuiteResult result = run_suite("functions", &cases, &runtime_errors, &compiler_errors,
        "guard-released-after-return-and-break");
    run_startup_error(&result, "test/lang/functions-startup/initialization.punk",
        GLOBAL_INIT, "global variable was read before initialization.", { 5, 12, 5 });
    run_startup_error(&result, "test/lang/functions-startup/start-handler.punk",
        START_HANDLER, "runtime error modulus by zero.", { 2, 14, 1 });
    return result;
}
