module punk::testing::lang;

fn bool run_storage_suite() {
    CaseSpec[*] cases = {
        value_case("storage/global-read"),
        value_case("storage/unicode-strings"),
        value_case("storage/runtime-concat"),
        value_case("storage/mutate-global-nested-list"),
        value_case("storage/global-list-reinitialized"),
    };
    return run_suite("storage", &cases);
}
