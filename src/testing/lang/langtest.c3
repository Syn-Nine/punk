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
    
    CaseSpec[*] cases = {
        value_case("math/basic"),
        value_case("math/modulus"),
        value_case("math/abs"),
        value_case("math/trig"),
        value_case("math/utils"),
    };

    if (catch err = execute_cases(math, &cases)) {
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
    
    foreach (c : cases) {    
        if (loaded) {
            if (catch err = s.platform.vm.dispatch_global()) {
            }

            if (catch err = s.platform.vm.dispatch_if_defined("start")) {
            }

            s.diagnostics.info(string::format(mem, "Running Case: %s", c.name));
            if (catch err = s.platform.vm.dispatch_test(c.name)) {
            }
        }

        s.diagnostics.report();
        s.diagnostics.clear();
    }

    s.diagnostics.destroy();

}