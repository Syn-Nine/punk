module punk::testing::lang;

fn SuiteResult run_strings_suite() {
    String[*] cases = {
        "character-name",
        "empty-entry",
        "international-title",
        "access-word",
        "empty-versus-space",
        "exact-answer",
        "welcome-message",
        "build-entry",
        "match-banner",
        "remaining-slots",
        "unicode-length",
        "name-edges",
        "unicode-index",
        "guard-empty-entry",
        "correct-name",
        "accented-replacement",
        "independent-draft",
        "message-snapshot",
        "copy-constant",
        "score-label",
        "round-label",
        "completed-meter-label",
        "constant-index",
        "parallel-index-swap",
        "parallel-index-target-order",
        "list-copy-and-unicode-swap",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "index-past-end", "string index is out of bounds." },
        { "negative-index", "string has negative index value." },
        { "multiple-character-replacement", "invalid string replacement scalar." },
        { "empty-character-replacement", "invalid string replacement scalar." },
        { "parallel-invalid-target", "string index is out of bounds." },
        { "parallel-resized-target", "string index is out of bounds." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "mixed-concatenation", CHECKER, "binary operation has incompatible types `string` and `int`." },
        { "constant-character-write", CHECKER, "cannot assign to constant `TITLE`." },
        { "invalid-numeric-cast", CHECKER, "cannot cast `string` to `int`." },
        { "constant-index-past-end", CHECKER, "string index is out of bounds." },
        { "constant-negative-index", CHECKER, "string has negative index value." },
    };
    return run_suite("strings", &cases, &runtime_errors, &compiler_errors);
}
