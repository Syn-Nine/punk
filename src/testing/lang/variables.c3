module punk::testing::lang;

fn bool run_variables_suite() {
    CaseSpec[*] cases = {
        value_case("variables/checkpoint-room"),
        value_case("variables/explicit-zero"),
        value_case("variables/ticket-count"),
        value_case("variables/health-after-hit"),
        value_case("variables/checkpoint-history"),
        value_case("variables/rescue-beacon"),
        value_case("variables/boss-title"),
        value_case("variables/team-tickets"),
        value_case("variables/swap-leaders"),
        value_case("variables/lost-leader"),
        value_case("variables/trail-step"),
        value_case("variables/treasure"),
        value_case("variables/dash-cost"),
        value_case("variables/combo-award"),
        value_case("variables/round-limit"),
        value_case("variables/title-screen"),
        value_case("variables/respawn"),
        value_case("variables/timer-names"),
        value_case("variables/gate-name"),
        value_case("variables/redeclared-list-snapshot"),

        runtime_error_case("variables/dynamic-assignment-type-fault", "value is incompatible with the destination type."),
        runtime_error_case("variables/redeclaration-feeds-runtime-index", "list index is out of bounds."),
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
    return run_suite("variables", &cases, &compiler_errors);
}
