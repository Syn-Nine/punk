module punk::testing::lang;
import std::io;

fn SuiteResult run_scope_and_static_suite() {
    String[*] cases = {
        "start-each-reward-calculation-fresh",
        "reuse-a-local-name-in-separate-functions",
        "share-a-score-between-operations",
        "separate-two-persistent-counters",
        "apply-a-temporary-armor-bonus",
        "keep-a-practice-score-separate",
        "redeclare-a-score-as-display-text",
        "count-successive-encounters",
        "retain-a-dynamic-announcement",
        "capture-the-first-difficulty-setting",
        "delay-initialization-until-a-branch-is-visited",
        "separate-a-rule-from-a-counter",
        "restore-selected-game-state",
        "distinguish-manual-reset-from-engine-restart",
        "independent-static-bindings",
        "static-in-loop-and-local-lifetimes",
        "recursive-calls-share-initialized-static",
        "static-list-value-semantics",
        "static-group-initializes-once",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "recursive-static-initializer", "static initializer re-entered its own declaration.", { 268, 5, 42 } },
        { "runtime-static-type-mismatch", "value is incompatible with the destination type.", { 273, 24, 8 } },
        { "recursive-write-to-traversed-static", "cannot structurally modify a list during its for loop.", { 280, 9, 13 } },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "reject-a-name-outside-its-block", RESOLVER, "failed to resolve identifier `reward`.", { 5, 15, 6 } },
        { "reject-a-runtime-constant-initializer", CHECKER, "constant initializer requires an earlier constant.", { 2, 23, 10 } },
        { "protect-a-constant-from-redeclaration", RESOLVER, "attempted to shadow constant in declaration `LIMIT`.", { 3, 9, 5 } },
        { "module-static", PARSER, "static declarations require a local scope.", { 1, 1, 22 } },
        { "static-without-type", PARSER, "expected an explicit static type.", { 1, 21, 7 } },
        { "dynamic-static-without-initializer", CHECKER, "a static var requires an initializer.", { 1, 14, 18 } },
        { "incompatible-static-initializer", CHECKER, "assignment type is incompatible with target type `int`.", { 1, 35, 4 } },
        { "read-another-functions-static", RESOLVER, "failed to resolve identifier `hidden`.", { 2, 27, 6 } },
        { "constant-from-static", CHECKER, "constant initializer requires an earlier constant.", { 3, 23, 7 } },
        { "static-shadows-constant", RESOLVER, "attempted to shadow constant in declaration `LIMIT`.", { 2, 25, 5 } },
        { "static-cannot-see-new-binding", RESOLVER, "failed to resolve identifier `seed`.", { 1, 32, 4 } },
        { "restart-has-no-result", PARSER, "expected expression.", { 1, 58, 7 } },
        { "restart-call-syntax", PARSER, "expected end of line.", { 1, 17, 1 } },
    };
    SuiteResult result = run_suite("scope_and_static", &cases, &runtime_errors, &compiler_errors);
    result.cases_run++;
    if (!verify_scope_lifecycle()) result.failures++;
    result.cases_run += 2;
    if (!verify_restart_interruption("test/lang/scope_and_static-lifecycle.punk",
        "restart interrupted the test body.", { 67, 5, 7 })) result.failures++;
    if (!verify_restart_interruption("test/lang/scope_and_static-restart-in-start.punk",
        "restart interrupted test startup.", { 2, 5, 7 })) result.failures++;
    return result;
}

fn bool verify_scope_lifecycle() {
    TestSession session;
    defer session.diagnostics.destroy();
    String path = "test/lang/scope_and_static-lifecycle.punk";
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path, 0)) {
        session.diagnostics.report();
        return false;
    }
    defer session.platform.vm.destroy();
    if (catch err = check_scope_lifecycle(&session)) {
        io::printn("Failed Case: scope_and_static/restart-and-initializer-retry");
        session.diagnostics.report();
        return false;
    }
    return true;
}

fn void? check_scope_lifecycle(TestSession* session) {
    Vm* vm = &session.platform.vm;
    vm.initialize_game()!;
    fault result = @catch(vm.dispatch_test("scope_and_static/initializer-fault"));
    if (result != punk::VM_ERROR ||
        !has_expected_error(&session.diagnostics, VM, "runtime error modulus by zero.", { 5, 42, 1 })) return punk::VM_ERROR~;
    session.diagnostics.clear();

    result = @catch(vm.dispatch_test("scope_and_static/nested-initializer-fault"));
    if (result != punk::VM_ERROR ||
        !has_expected_error(&session.diagnostics, VM, "runtime error modulus by zero.", { 47, 26, 1 })) return punk::VM_ERROR~;
    session.diagnostics.clear();
    vm.dispatch_test("scope_and_static/nested-initializer-retry")!;
    if (session.diagnostics.has_errors) return punk::VM_ERROR~;

    vm.dispatch_test("scope_and_static/retry-and-request-restart")!;
    if (vm.control != RESTART || session.diagnostics.has_errors) return punk::VM_ERROR~;
    vm.initialize_game()!;
    vm.dispatch_test("scope_and_static/verify-restarted-state")!;
    if (vm.control == RESTART || session.diagnostics.has_errors) return punk::VM_ERROR~;
}

fn bool verify_restart_interruption(String path, String expected, ExpectedSpan expected_span) {
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path, 0)) {
        session.diagnostics.report();
        return false;
    }
    defer session.platform.vm.destroy();

    bool passed = execute_case(&session, "scope_and_static/unexpected-restart", "");
    if (!passed && has_expected_error(&session.diagnostics, LANG_TEST, expected, expected_span)) return true;
    io::printfn("Expected restart interruption in %s: %s", path, expected);
    session.diagnostics.report();
    return false;
}
