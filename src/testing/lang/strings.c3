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
        { "index-past-end", "string index is out of bounds.", { 301, 24, 11 } },
        { "negative-index", "string has negative index value.", { 310, 24, 11 } },
        { "multiple-character-replacement", "invalid string replacement scalar.", { 319, 5, 7 } },
        { "empty-character-replacement", "invalid string replacement scalar.", { 328, 5, 7 } },
        { "parallel-invalid-target", "string index is out of bounds.", { 335, 14, 7 } },
        { "parallel-resized-target", "string index is out of bounds.", { 342, 11, 7 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "mixed-concatenation", CHECKER, "binary operation has incompatible types `string` and `int`.", { 3, 20, 16 } },
        { "constant-character-write", CHECKER, "cannot assign to constant `TITLE`.", { 3, 5, 5 } },
        { "invalid-numeric-cast", CHECKER, "cannot cast `string` to `int`.", { 3, 17, 14 } },
        { "constant-index-past-end", CHECKER, "string index is out of bounds.", { 2, 29, 1 } },
        { "constant-negative-index", CHECKER, "string has negative index value.", { 1, 30, 1 } },
    };
    return run_suite("strings", &cases, &runtime_errors, &compiler_errors);
}
