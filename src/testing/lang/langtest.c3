//-----------------------------------------------------------------------------
// punk language test cases
//-----------------------------------------------------------------------------
module punk::testing::lang;
import std::io;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum CaseKind { VALUE, RUNTIME_ERROR }

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct CaseSpec {
    String name;
    CaseKind kind;
    String expected_error;
}

struct TestSession {
    inline Session session;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn CaseSpec value_case(String name) {
    return { .name = name, .kind = VALUE };
}


//-----------------------------------------------------------------------------
fn CaseSpec runtime_error_case(String name, String message) {
    return { .name = name, .kind = RUNTIME_ERROR, .expected_error = message };
}


//-----------------------------------------------------------------------------
fn bool has_error(Diagnostics* diagnostics, DiagnosticComponent component, String message) {
    foreach (entry : diagnostics.entries) {
        if (entry.severity == ERROR && entry.component == component && entry.message == message) return true;
    }
    return false;
}


//-----------------------------------------------------------------------------
fn int run_lang_tests() {
    String math = "test/lang/math.punk";
    String basics = "test/lang/basics.punk";
    String variables = "test/lang/variables.punk";
    String constants = "test/lang/constants.punk";
    String expressions = "test/lang/expressions.punk";
    String decisions = "test/lang/decisions.punk";
    String strings = "test/lang/strings.punk";
    String enums = "test/lang/enums.punk";
    String lists = "test/lang/lists.punk";
    
    // CaseSpec[*] cases = {
    //     // value_case("math/basic"),
    //     value_case("math/numeric-separators"),
    //     // value_case("math/modulus"),
    //     // value_case("math/abs"),
    //     // value_case("math/trig"),
    //     // value_case("math/utils"),
    // };

    // if (catch err = execute_cases(math, &cases)) {
    //     return 1;
    // }

    // CaseSpec[*] cases = {
    //     // value_case("storage/global-read"),
    //     // value_case("storage/unicode-strings"),
    //     // value_case("storage/runtime-concat"),
    //     value_case("basics/checkpoint-tile"),
    //     value_case("basics/newlines"),
    //     value_case("basics/semicolon"),
    //     value_case("basics/two-checks"),
    //     value_case("basics/time-units"),
    //     value_case("basics/stage-note"),
    //     value_case("basics/comment-end"),
    //     value_case("basics/block-note"),
    //     value_case("basics/old-setting"),
    //     value_case("basics/equipment"),
    //     value_case("basics/dialogue"),
    //     value_case("basics/bonus-threshold"),
    //     value_case("basics/jackpot"),
    //     value_case("basics/duplicate-score"),
    //     value_case("basics/spawn-position"),

    //     // compile time error checks
    //     // value_case("basics/comma-error"),
    //     // value_case("basics/unknown-score"),
        
    // };

    // if (catch err = execute_cases(basics, &cases)) {
    //     return 1;
    // }


    // CaseSpec[*] cases = {
    //     value_case("variables/checkpoint-room"),
    //     value_case("variables/explicit-zero"),
    //     value_case("variables/ticket-count"),
    //     value_case("variables/health-after-hit"),
    //     value_case("variables/checkpoint-history"),
    //     value_case("variables/rescue-beacon"),
    //     value_case("variables/boss-title"),
    //     value_case("variables/team-tickets"),
    //     value_case("variables/swap-leaders"),
    //     value_case("variables/lost-leader"),
    //     value_case("variables/trail-step"),
    //     value_case("variables/treasure"),
    //     value_case("variables/dash-cost"),
    //     value_case("variables/combo-award"),
    //     value_case("variables/round-limit"),
    //     value_case("variables/title-screen"),
    //     value_case("variables/respawn"),
    //     value_case("variables/timer-names"),
    //     value_case("variables/gate-name"),

    //     // compile time error tests
    //     // value_case("variables/quoted-count"),
    //     // value_case("variables/unseen-room"),
    //     // value_case("variables/invalid-flag"),
    //     // value_case("variables/missing-count"),
    //     // value_case("variables/room-order"),
    //     // value_case("variables/constant-write"),
    //     // value_case("variables/missing-constant-type"),
        
    // };

    // if (catch err = execute_cases(variables, &cases)) {
    //     return 1;
    // }


    // CaseSpec[*] cases = {
    //     value_case("constants/scalar-literals"),
    //     value_case("constants/earlier-constant-chain"),
    //     value_case("constants/grouped-initializers"),
    //     value_case("constants/integer-arithmetic"),
    //     value_case("constants/signed-remainder"),
    //     value_case("constants/integer-powers"),
    //     value_case("constants/integer-bounds"),
    //     value_case("constants/division-and-promotion"),
    //     value_case("constants/float-arithmetic"),
    //     value_case("constants/pi"),
    //     value_case("constants/utf8-concatenation"),
    //     value_case("constants/empty-concatenation"),
    //     value_case("constants/mutable-copy"),
    //     value_case("constants/local-name-first-handler"),
    //     value_case("constants/local-name-second-handler"),
    //     value_case("constants/logical-folding"),
    //     value_case("constants/logical-short-circuit"),

    //     // compile time error cases
    //     // value_case("constants/missing-type"),
    //     // value_case("constants/missing-initializer"),
    //     // value_case("constants/group-arity"),
    //     // value_case("constants/dynamic-type"),
    //     // value_case("constants/container-type"),
    //     // value_case("constants/implicit-narrowing"),
    //     // value_case("constants/mutable-source"),
    //     // value_case("constants/forward-reference"),
    //     // value_case("constants/group-source-scope"),
    //     // value_case("constants/leaking-local-source"),
    //     // value_case("constants/write-constant"),
    //     // value_case("constants/compound-write-constant"),
    //     // value_case("constants/parallel-write-constant"),
    //     // value_case("constants/literal-overflow"),
    //     // value_case("constants/addition-overflow"),
    //     // value_case("constants/power-overflow"),
    //     // value_case("constants/negation-overflow"),
    //     // value_case("constants/remainder-by-zero"),

    // };

    // if (catch err = execute_cases(constants, &cases)) {
    //     return 1;
    // }

    
    // CaseSpec[*] cases = {
    //     value_case("expressions/treasure-reward"),
    //     value_case("expressions/shield-damage"),
    //     value_case("expressions/fractional-movement"),
    //     value_case("expressions/reverse-direction"),
    //     value_case("expressions/average-points"),
    //     value_case("expressions/course-progress"),
    //     value_case("expressions/full-crates"),
    //     value_case("expressions/signed-quotient"),
    //     value_case("expressions/loose-potions"),
    //     value_case("expressions/cycling-frames"),
    //     value_case("expressions/signed-remainder"),
    //     value_case("expressions/square-area"),
    //     value_case("expressions/chained-powers"),
    //     value_case("expressions/chained-powers-float"),
    //     value_case("expressions/objective-equality"),
    //     value_case("expressions/affordable-dash"),
    //     value_case("expressions/countdown-boundary"),
    //     value_case("expressions/dash-requirements"),
    //     value_case("expressions/door-access"),
    //     value_case("expressions/negated-pause"),
    //     value_case("expressions/short-circuit-and"),
    //     value_case("expressions/short-circuit-or"),
    //     value_case("expressions/reward-grouping"),
    //     value_case("expressions/negative-power"),
    //     value_case("expressions/combined-requirements"),
    //     value_case("expressions/logical-branch-layout"),
    //     value_case("expressions/signed-exponents"),
        
    //     // compile time error cases
    //     // value_case("expressions/division-narrowing"),
    //     // value_case("expressions/non-boolean-operand"),
        
    //     // runtime error cases
    //     // value_case("expressions/zero-integer-divisor"),
    //     // value_case("expressions/zero-remainder-divisor"),
    // };

    
    // if (catch err = execute_cases(expressions, &cases)) {
    //     return 1;
    // }


    CaseSpec[*] cases = {
        value_case("decisions/key-gate"),
        value_case("decisions/dash-cost"),
        value_case("decisions/finish-message"),
        value_case("decisions/target-result"),
        value_case("decisions/medal-thresholds"),
        value_case("decisions/independent-versus-exclusive"),
        value_case("decisions/optional-fallback"),
        value_case("decisions/chest-distance"),
        value_case("decisions/scanner-messages"),
        value_case("decisions/block-local-reward"),
        value_case("decisions/separate-blocks"),
        value_case("decisions/shadow-speed"),
        value_case("decisions/update-outer-speed"),
        value_case("decisions/pause-label"),
        value_case("decisions/shield-damage-value"),
        value_case("decisions/selected-branch"),
        value_case("decisions/branch-continuation"),
        value_case("decisions/nested-ternary"),

    };

    
    if (catch err = execute_cases(decisions, &cases)) {
        return 1;
    }
    
    if (!expect_compile_error("decisions", "non-boolean-condition", CHECKER, "condition must have type bool.")) return 1;
    if (!expect_compile_error("decisions", "missing-braces", PARSER, "expected '{' to start block.")) return 1;
    if (!expect_compile_error("decisions", "out-of-scope-damage", RESOLVER, "failed to resolve identifier `damage`.")) return 1;
    if (!expect_compile_error("decisions", "ternary-assignment", PARSER, "expected ')' after expression.")) return 1;



    // CaseSpec[*] cases = {
    //     value_case("strings/character-name"),
    //     value_case("strings/empty-entry"),
    //     value_case("strings/international-title"),
    //     value_case("strings/access-word"),
    //     value_case("strings/empty-versus-space"),
    //     value_case("strings/exact-answer"),
    //     value_case("strings/welcome-message"),
    //     value_case("strings/build-entry"),
    //     value_case("strings/match-banner"),
    //     value_case("strings/remaining-slots"),
    //     value_case("strings/unicode-length"),
    //     value_case("strings/name-edges"),
    //     value_case("strings/unicode-index"),
    //     value_case("strings/guard-empty-entry"),
    //     value_case("strings/correct-name"),
    //     value_case("strings/accented-replacement"),
    //     value_case("strings/independent-draft"),
    //     value_case("strings/message-snapshot"),
    //     value_case("strings/copy-constant"),
    //     value_case("strings/score-label"),
    //     value_case("strings/round-label"),
    //     value_case("strings/completed-meter-label"),

    //     value_case("strings/constant-index"),
    //     value_case("strings/parallel-index-swap"),
    //     value_case("strings/parallel-index-target-order"),

    //     runtime_error_case("strings/index-past-end", "string index is out of bounds."),
    //     runtime_error_case("strings/negative-index", "string has negative index value."),
    //     runtime_error_case("strings/multiple-character-replacement", "invalid string replacement scalar."),
    //     runtime_error_case("strings/empty-character-replacement", "invalid string replacement scalar."),
    //     runtime_error_case("strings/parallel-invalid-target", "string index is out of bounds."),
    //     runtime_error_case("strings/parallel-resized-target", "string index is out of bounds."),
    // };
    // if (catch err = execute_cases(strings, &cases)) return 1;

    // if (!expect_checker_error("strings", "mixed-concatenation", "binary operation has incompatible types `string` and `int`.")) return 1;
    // if (!expect_checker_error("strings", "constant-character-write", "cannot assign to constant `TITLE`.")) return 1;
    // if (!expect_checker_error("strings", "invalid-numeric-cast", "cannot cast `string` to `int`.")) return 1;
    // if (!expect_checker_error("strings", "constant-index-past-end", "string index is out of bounds.")) return 1;
    // if (!expect_checker_error("strings", "constant-negative-index", "string has negative index value.")) return 1;


    // CaseSpec[*] cases = {
    //     value_case("enums/starting-signal"),
    //     value_case("enums/literal-versus-name"),
    //     value_case("enums/palette-integer"),
    //     value_case("enums/door-state"),
    //     value_case("enums/saved-direction"),
    //     value_case("enums/compare-equipment"),
    //     value_case("enums/matching-destination"),
    //     value_case("enums/start-race"),
    //     value_case("enums/pause-simulation"),
    //     value_case("enums/results-banner"),
    //     value_case("enums/conditional-state"),
    //     value_case("enums/compact-conditional"),
    //     value_case("enums/constant-values"),
    //     value_case("enums/global-value-copy"),
    // };
    // if (catch err = execute_cases(enums, &cases)) return 1;

    // if (!expect_checker_error("enums", "string-not-enum", "assignment type is incompatible with target type `enum`.")) return 1;
    // if (!expect_checker_error("enums", "ordering", "binary operation has incompatible types `enum` and `enum`.")) return 1;
    // if (!expect_checker_error("enums", "mixed-comparison", "binary operation has incompatible types `enum` and `int`.")) return 1;
    // if (!expect_checker_error("enums", "numeric-cast", "cannot cast `enum` to `int`.")) return 1;
    // if (!expect_checker_error("enums", "missing-initializer", "enum declarations require an initializer.")) return 1;
    // if (!expect_checker_error("enums", "numeric-negation", "negation requires a numeric operand.")) return 1;


    // CaseSpec[*] cases = {
    //     value_case("lists/checkpoint-times"),
    //     value_case("lists/menu-options"),
    //     value_case("lists/empty-inventory"),
    //     value_case("lists/clear-wave"),
    //     value_case("lists/typed-health"),
    //     value_case("lists/typed-keys"),
    //     value_case("lists/numeric-promotion"),
    //     value_case("lists/mixed-reward"),
    //     value_case("lists/mixed-choice"),
    //     value_case("lists/read-spawn"),
    //     value_case("lists/select-menu-label"),
    //     value_case("lists/damage-enemy"),
    //     value_case("lists/change-loadout"),
    //     value_case("lists/collect-item"),
    //     value_case("lists/append-score"),
    //     value_case("lists/capacity-check"),
    //     value_case("lists/replacement-length"),
    //     value_case("lists/gate-key"),
    //     value_case("lists/duplicate-reward"),
    //     value_case("lists/wave-complete"),
    //     value_case("lists/zero-is-not-empty"),
    //     value_case("lists/practice-loadout"),
    //     value_case("lists/snapshot-scores"),
    //     value_case("lists/independent-map"),
    //     value_case("lists/typed-copy-and-dynamic-read"),
    //     value_case("lists/nested-push-and-self-copy"),
    //     value_case("lists/parallel-index-replacement"),

    //     runtime_error_case("lists/past-end", "list index is out of bounds."),
    //     runtime_error_case("lists/negative-index", "negative list index."),
    //     runtime_error_case("lists/append-by-index", "list index is out of bounds."),
    //     runtime_error_case("lists/dynamic-elements-keep-type", "value is incompatible with the destination type."),
    //     runtime_error_case("lists/dynamic-copy-checks-type", "value is incompatible with the destination type."),
    // };
    // if (catch err = execute_cases(lists, &cases)) return 1;

    // if (!expect_checker_error("lists", "wrong-element-type", "assignment type is incompatible with target type `int`.")) return 1;
    // if (!expect_checker_error("lists", "incompatible-replacement", "assignment type is incompatible with target type `int`.")) return 1;
    // if (!expect_checker_error("lists", "wrong-push-type", "assignment type is incompatible with target type `int`.")) return 1;
    // if (!expect_checker_error("lists", "noninteger-index", "index must have type int.")) return 1;

    return 0;
}


//-----------------------------------------------------------------------------
fn bool expect_checker_error(String suite, String name, String message) {
    String path = string::tformat("test/lang/%s-errors/%s.punk", suite, name);
    Diagnostics diagnostics;
    defer diagnostics.destroy();
    diagnostics.file_path = path;
    diagnostics.info(string::tformat("Running Case: %s/%s", suite, name));

    Platform platform;
    Cart cart;
    defer if (cart.image != null) cart.destroy();
    if (catch err = platform.init_headless(&diagnostics)) return false;
    if (catch err = platform.load_cart(&cart, path)) {
        if (err == punk::SRC_ERROR && has_error(&diagnostics, CHECKER, message)) return true;
        diagnostics.report();
    } else {
        platform.vm.destroy();
    }
    io::printfn("Expected checker error in %s: %s", path, message);
    return false;
}


//-----------------------------------------------------------------------------
fn bool expect_compile_error(String suite, String name, DiagnosticComponent component, String message) {
    String path = string::tformat("test/lang/%s-errors/%s.punk", suite, name);
    Diagnostics diagnostics;
    defer diagnostics.destroy();
    diagnostics.file_path = path;

    Platform platform;
    ByteBuffer input;
    defer punk::byte_buffer_release(&input);
    if (catch err = platform.init_headless(&diagnostics)) return false;
    if (catch err = platform.read_file(path, &input)) {
        diagnostics.report();
        return false;
    }
    diagnostics.file_bytes = &input;

    ProgramImage image;
    image.init(&diagnostics);
    defer image.destroy();
    Compiler compiler;
    compiler.init(&diagnostics, &image);
    defer compiler.destroy();

    diagnostics.info(string::tformat("Running Case: %s/%s", suite, name));
    if (catch err = compiler.compile(input)) {
        foreach (entry : diagnostics.entries) {
            if (entry.severity == ERROR && entry.component == component && entry.message == message) return true;
        }
        diagnostics.report();
    }

    io::printfn("Expected %s error in %s: %s", component, path, message);
    return false;
}

//-----------------------------------------------------------------------------
fn void? execute_cases(String path, CaseSpec[] cases) {

    // init session
    TestSession s;
    defer s.diagnostics.destroy();
    s.diagnostics.info("Initializing Test Session");
    s.platform.init_headless(&s.diagnostics)!;

    s.diagnostics.file_path = path;
    defer if (s.cart.image != null) s.cart.destroy();
    if (catch err = s.platform.load_cart(&s.cart, path)) {
        s.diagnostics.report();
        return punk::TEST_ERROR~;
    }
    defer s.platform.vm.destroy();

    bool success = true;
    foreach (c : cases) {
        s.diagnostics.info(string::tformat("Running Case: %s", c.name));
        if (!execute_case(&s, c)) {
            success = false;
            s.diagnostics.report();
        }
        s.diagnostics.clear();
    }
    if (!success) return punk::TEST_ERROR~;
}


//-----------------------------------------------------------------------------
fn bool execute_case(TestSession* s, CaseSpec c) {
    if (catch err = s.platform.vm.dispatch_global()) return false;
    if (catch err = s.platform.vm.dispatch_if_defined("start")) return false;
    if (s.diagnostics.has_errors) return false;

    fault result = @catch(s.platform.vm.dispatch_test(c.name));
    if (c.kind == VALUE) return !result && !s.diagnostics.has_errors;
    if (result == punk::VM_ERROR && has_error(&s.diagnostics, VM, c.expected_error)) return true;
    io::printfn("Expected runtime error in %s: %s", c.name, c.expected_error);
    return false;
}
