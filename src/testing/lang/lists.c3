module punk::testing::lang;

fn SuiteResult run_lists_suite() {
    String[*] cases = {
        "checkpoint-times",
        "menu-options",
        "empty-inventory",
        "clear-wave",
        "typed-health",
        "typed-keys",
        "numeric-promotion",
        "mixed-reward",
        "mixed-choice",
        "read-spawn",
        "select-menu-label",
        "damage-enemy",
        "change-loadout",
        "collect-item",
        "append-score",
        "capacity-check",
        "replacement-length",
        "gate-key",
        "duplicate-reward",
        "wave-complete",
        "zero-is-not-empty",
        "practice-loadout",
        "snapshot-scores",
        "independent-map",
        "nested-push-and-self-copy",
        "parallel-index-replacement",
        "typed-copy-and-dynamic-read",
        "dynamic-element-casts",
        "mixed-numeric-comparison",
        "read-before-push",
        "index-read-before-push",
        "predicate-before-push",
        "nested-ternary-and-promotion",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "past-end", "list index is out of bounds.", { 388, 23, 12 } },
        { "negative-index", "negative list index.", { 397, 18, 15 } },
        { "append-by-index", "list index is out of bounds.", { 406, 5, 18 } },
        { "dynamic-elements-keep-type", "value is incompatible with the destination type.", { 414, 5, 11 } },
        { "dynamic-copy-checks-type", "value is incompatible with the destination type.", { 421, 24, 6 } },
        { "invalid-dynamic-cast", "cannot convert value to int.", { 428, 17, 17 } },
        { "dynamic-cast-out-of-range", "float to int conversion out of range.", { 435, 17, 17 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "wrong-element-type", CHECKER, "assignment type is incompatible with target type `int`.", { 2, 29, 4 } },
        { "incompatible-replacement", CHECKER, "assignment type is incompatible with target type `int`.", { 3, 17, 10 } },
        { "wrong-push-type", CHECKER, "assignment type is incompatible with target type `int`.", { 3, 17, 4 } },
        { "noninteger-index", CHECKER, "index must have type int.", { 3, 24, 3 } },
        { "nested-element-type", CHECKER, "assignment type is incompatible with target type `int`.", { 2, 36, 9 } },
    };
    return run_suite("lists", &cases, &runtime_errors, &compiler_errors);
}
