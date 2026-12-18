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
        { "past-end", "list index is out of bounds." },
        { "negative-index", "negative list index." },
        { "append-by-index", "list index is out of bounds." },
        { "dynamic-elements-keep-type", "value is incompatible with the destination type." },
        { "dynamic-copy-checks-type", "value is incompatible with the destination type." },
        { "invalid-dynamic-cast", "cannot convert value to int." },
        { "dynamic-cast-out-of-range", "float to int conversion out of range." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "wrong-element-type", CHECKER, "assignment type is incompatible with target type `int`." },
        { "incompatible-replacement", CHECKER, "assignment type is incompatible with target type `int`." },
        { "wrong-push-type", CHECKER, "assignment type is incompatible with target type `int`." },
        { "noninteger-index", CHECKER, "index must have type int." },
        { "nested-element-type", CHECKER, "assignment type is incompatible with target type `int`." },
    };
    return run_suite("lists", &cases, &runtime_errors, &compiler_errors);
}
