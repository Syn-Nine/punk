//-----------------------------------------------------------------------------
// punk language test cases
//-----------------------------------------------------------------------------
module punk::testing::lang;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum CaseKind { VALUE }

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct CaseSpec {
    String name;
    CaseKind kind;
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
fn int run_lang_tests() {
    String math = "test/lang/math.punk";
    String basics = "test/lang/basics.punk";
    String variables = "test/lang/variables.punk";
    String constants = "test/lang/constants.punk";
    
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
    //     // value_case("basics/checkpoint-tile"),
    //     // value_case("basics/newlines"),
    //     // value_case("basics/semicolon"),
    //     value_case("basics/two-checks"),
    //     // // value_case("basics/comma-error"),
    //     // value_case("basics/time-units"),
    //     // value_case("basics/stage-note"),
    //     // value_case("basics/comment-end"),
    //     // value_case("basics/block-note"),
    //     // value_case("basics/old-setting"),
    //     // // value_case("basics/unknown-score"),
    //     // value_case("basics/equipment"),
    //     value_case("basics/dialogue"),
    //     // value_case("basics/bonus-threshold"),
    //     // value_case("basics/jackpot"),
    //     value_case("basics/duplicate-score"),
    //     value_case("basics/spawn-position"),
    // };

    // if (catch err = execute_cases(basics, &cases)) {
    //     return 1;
    // }


    // CaseSpec[*] cases = {
    //     value_case("variables/checkpoint-room"),
    //     // value_case("variables/quoted-count"),
    //     // value_case("variables/unseen-room"),
    //     value_case("variables/explicit-zero"),
    //     value_case("variables/ticket-count"),
    //     value_case("variables/health-after-hit"),
    //     value_case("variables/checkpoint-history"),
    //     value_case("variables/rescue-beacon"),
    //     value_case("variables/boss-title"),
    //     // value_case("variables/invalid-flag"),
    //     value_case("variables/team-tickets"),
    //     // value_case("variables/missing-count"),
    //     // value_case("variables/room-order"),
    //     value_case("variables/swap-leaders"),
    //     value_case("variables/lost-leader"),
    //     value_case("variables/trail-step"),
    //     value_case("variables/treasure"),
    //     value_case("variables/dash-cost"),
    //     value_case("variables/combo-award"),
    //     value_case("variables/round-limit"),
    //     value_case("variables/title-screen"),
    //     // value_case("variables/constant-write"),
    //     // value_case("variables/missing-constant-type"),
    //     value_case("variables/respawn"),
    //     value_case("variables/timer-names"),
    //     value_case("variables/gate-name"),
    // };

    // if (catch err = execute_cases(variables, &cases)) {
    //     return 1;
    // }


    CaseSpec[*] cases = {
        value_case("constants/scalar-literals"),
        value_case("constants/earlier-constant-chain"),
        value_case("constants/grouped-initializers"),
        value_case("constants/integer-arithmetic"),
        value_case("constants/signed-remainder"),
        value_case("constants/integer-powers"),
        value_case("constants/integer-bounds"),
        value_case("constants/division-and-promotion"),
        value_case("constants/float-arithmetic"),
        value_case("constants/pi"),
        value_case("constants/utf8-concatenation"),
        value_case("constants/empty-concatenation"),
        value_case("constants/mutable-copy"),
        value_case("constants/local-name-first-handler"),
        value_case("constants/local-name-second-handler"),

        // compile time error cases
        // value_case("constants/missing-type"),
        // value_case("constants/missing-initializer"),
        // value_case("constants/group-arity"),
        // value_case("constants/dynamic-type"),
        // value_case("constants/container-type"),
        // value_case("constants/implicit-narrowing"),
        // value_case("constants/mutable-source"),
        // value_case("constants/forward-reference"),
        // value_case("constants/group-source-scope"),
        // value_case("constants/leaking-local-source"),
        // value_case("constants/write-constant"),
        // value_case("constants/compound-write-constant"),
        // value_case("constants/parallel-write-constant"),
        // value_case("constants/literal-overflow"),
        // value_case("constants/addition-overflow"),
        // value_case("constants/power-overflow"),
        // value_case("constants/negation-overflow"),
        // value_case("constants/remainder-by-zero"),

    };

    if (catch err = execute_cases(constants, &cases)) {
        return 1;
    }

    return 0;
}


//-----------------------------------------------------------------------------
fn void? execute_cases(String path, CaseSpec[] cases) {

    // init session
    TestSession s;
    s.diagnostics.info("Initializing Test Session");
    s.platform.init_headless(&s.diagnostics)!;

    s.diagnostics.file_path = path;
    bool loaded = true;
    if (catch err = s.platform.load_cart(&s.cart, path)) {
        loaded = false;
    }
    
    bool success = true;
    foreach (c : cases) {    
        if (loaded) {
            if (catch err = s.platform.vm.dispatch_global()) {
                success = false;
            }

            if (catch err = s.platform.vm.dispatch_if_defined("start")) {
                success = false;
            }

            s.diagnostics.info(string::format(mem, "Running Case: %s", c.name));
            if (catch err = s.platform.vm.dispatch_test(c.name)) {
                success = false;
            }
        }

        if (s.diagnostics.has_errors) success = false;

        s.diagnostics.report();
        s.diagnostics.clear();
    }

    s.diagnostics.destroy();

    if (!loaded || !success) return punk::TEST_ERROR~;

}