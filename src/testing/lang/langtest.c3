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

    CaseSpec[*] cases = {
        value_case("storage/global-read"),
        // value_case("basics/checkpoint-tile"),
        // value_case("basics/long-course"),
        // value_case("basics/newlines"),
        // value_case("basics/semicolon"),
        // value_case("basics/two-checks"),
        // value_case("basics/comma-error"),
        // value_case("basics/time-units"),
        // value_case("basics/stage-note"),
        // value_case("basics/comment-end"),
        // value_case("basics/block-note"),
        // value_case("basics/old-setting"),
        // value_case("basics/rank"),
        // value_case("basics/race-title"),
        // value_case("basics/starting-lives"),
        // value_case("basics/two-scores"),
        // value_case("basics/unknown-score"),
        // value_case("basics/arrows"),
        // value_case("basics/full-turn"),
        // value_case("basics/flash"),
        // value_case("basics/lap"),
        // value_case("basics/door"),
        // value_case("basics/equipment"),
        // value_case("basics/menu"),
        // value_case("basics/jersey"),
        // value_case("basics/dialogue"),
        // value_case("basics/bonus-threshold"),
        // value_case("basics/jackpot"),
    };

    if (catch err = execute_cases(basics, &cases)) {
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