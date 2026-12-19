module punk::testing::lang;

fn SuiteResult run_storage_suite() {
    String[*] cases = {
        "global-read",
        "unicode-strings",
        "runtime-concat",
        "mutate-global-nested-list",
        "global-list-reinitialized",
        "global-initializer-order",
        "default-global-slots",
        "update-global-slots",
        "reset-global-slots",
        "branch-locals-and-global-shadowing",
        "owned-global-string-and-list-copies",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "invalid-global-write", "value is incompatible with the destination type.", { 144, 19, 8 } },
        { "global-reset-after-error", "list index is out of bounds.", { 150, 5, 13 } },
    };
    return run_suite("storage", &cases, &runtime_errors);
}
