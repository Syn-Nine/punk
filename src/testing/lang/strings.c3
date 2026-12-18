module punk::testing::lang;

fn bool run_strings_suite() {
    CaseSpec[*] cases = {
        value_case("strings/character-name"),
        value_case("strings/empty-entry"),
        value_case("strings/international-title"),
        value_case("strings/access-word"),
        value_case("strings/empty-versus-space"),
        value_case("strings/exact-answer"),
        value_case("strings/welcome-message"),
        value_case("strings/build-entry"),
        value_case("strings/match-banner"),
        value_case("strings/remaining-slots"),
        value_case("strings/unicode-length"),
        value_case("strings/name-edges"),
        value_case("strings/unicode-index"),
        value_case("strings/guard-empty-entry"),
        value_case("strings/correct-name"),
        value_case("strings/accented-replacement"),
        value_case("strings/independent-draft"),
        value_case("strings/message-snapshot"),
        value_case("strings/copy-constant"),
        value_case("strings/score-label"),
        value_case("strings/round-label"),
        value_case("strings/completed-meter-label"),
        value_case("strings/constant-index"),
        value_case("strings/parallel-index-swap"),
        value_case("strings/parallel-index-target-order"),
        value_case("strings/list-copy-and-unicode-swap"),

        runtime_error_case("strings/index-past-end", "string index is out of bounds."),
        runtime_error_case("strings/negative-index", "string has negative index value."),
        runtime_error_case("strings/multiple-character-replacement", "invalid string replacement scalar."),
        runtime_error_case("strings/empty-character-replacement", "invalid string replacement scalar."),
        runtime_error_case("strings/parallel-invalid-target", "string index is out of bounds."),
        runtime_error_case("strings/parallel-resized-target", "string index is out of bounds."),
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "mixed-concatenation", CHECKER, "binary operation has incompatible types `string` and `int`." },
        { "constant-character-write", CHECKER, "cannot assign to constant `TITLE`." },
        { "invalid-numeric-cast", CHECKER, "cannot cast `string` to `int`." },
        { "constant-index-past-end", CHECKER, "string index is out of bounds." },
        { "constant-negative-index", CHECKER, "string has negative index value." },
    };
    return run_suite("strings", &cases, &compiler_errors);
}
