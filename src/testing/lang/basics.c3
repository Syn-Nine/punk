module punk::testing::lang;

fn bool run_basics_suite() {
    CaseSpec[*] cases = {
        value_case("basics/checkpoint-tile"),
        value_case("basics/newlines"),
        value_case("basics/semicolon"),
        value_case("basics/two-checks"),
        value_case("basics/time-units"),
        value_case("basics/stage-note"),
        value_case("basics/comment-end"),
        value_case("basics/block-note"),
        value_case("basics/old-setting"),
        value_case("basics/equipment"),
        value_case("basics/dialogue"),
        value_case("basics/bonus-threshold"),
        value_case("basics/jackpot"),
        value_case("basics/duplicate-score"),
        value_case("basics/spawn-position"),
        value_case("basics/comment-text-and-separators"),

        runtime_error_case("basics/semicolon-divide-by-zero", "runtime error divide by zero."),
        runtime_error_case("basics/separated-literal-index-fault", "string index is out of bounds."),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "comma-error", PARSER, "expected end of line." },
        { "unknown-score", RESOLVER, "failed to resolve identifier `scroe`." },
    };
    return run_suite("basics", &cases, &compiler_errors);
}
