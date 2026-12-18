module punk::testing::lang;

fn SuiteResult run_variables_suite() {
    String[*] cases = {
        "checkpoint-room",
        "explicit-zero",
        "ticket-count",
        "health-after-hit",
        "checkpoint-history",
        "rescue-beacon",
        "boss-title",
        "team-tickets",
        "swap-leaders",
        "lost-leader",
        "trail-step",
        "treasure",
        "dash-cost",
        "combo-award",
        "round-limit",
        "title-screen",
        "respawn",
        "timer-names",
        "gate-name",
        "redeclared-list-snapshot",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "dynamic-assignment-type-fault", "value is incompatible with the destination type." },
        { "redeclaration-feeds-runtime-index", "list index is out of bounds." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "quoted-count", CHECKER, "assignment type is incompatible with target type `int`." },
        { "unseen-room", RESOLVER, "failed to resolve identifier `current_room`." },
        { "invalid-flag", CHECKER, "assignment type is incompatible with target type `bool`." },
        { "missing-count", PARSER, "assignment count mismatch." },
        { "room-order", RESOLVER, "failed to resolve identifier `start_room`." },
        { "constant-write", CHECKER, "cannot assign to constant `STARTING_LIVES`." },
        { "missing-constant-type", PARSER, "expected an explicit constant type." },
    };
    return run_suite("variables", &cases, &runtime_errors, &compiler_errors);
}
