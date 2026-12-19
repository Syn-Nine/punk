module punk::testing::lang;

fn SuiteResult run_basics_suite() {
    String[*] cases = {
        "checkpoint-tile",
        "newlines",
        "semicolon",
        "two-checks",
        "time-units",
        "stage-note",
        "comment-end",
        "block-note",
        "old-setting",
        "equipment",
        "dialogue",
        "bonus-threshold",
        "jackpot",
        "duplicate-score",
        "spawn-position",
        "comment-text-and-separators",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "semicolon-divide-by-zero", "runtime error divide by zero.", { 135, 20, 22 } },
        { "separated-literal-index-fault", "string index is out of bounds.", { 142, 24, 10 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "comma-error", PARSER, "expected end of line.", { 4, 24, 1 } },
        { "unknown-score", RESOLVER, "failed to resolve identifier `scroe`.", { 3, 15, 5 } },
    };
    return run_suite("basics", &cases, &runtime_errors, &compiler_errors);
}
