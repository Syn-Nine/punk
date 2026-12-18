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
        { "recursive-static-initializer", "static initializer re-entered its own declaration." },
        { "runtime-static-type-mismatch", "value is incompatible with the destination type." },
        { "recursive-write-to-traversed-static", "cannot structurally modify a list during its for loop." },
    };
    CompilerErrorSpec[*] compiler_errors = {
        { "reject-a-name-outside-its-block", RESOLVER, "failed to resolve identifier `reward`." },
        { "reject-a-runtime-constant-initializer", CHECKER, "constant initializer requires an earlier constant." },
        { "protect-a-constant-from-redeclaration", RESOLVER, "attempted to shadow constant in declaration `LIMIT`." },
        { "module-static", PARSER, "static declarations require a local scope." },
        { "static-without-type", PARSER, "expected an explicit static type." },
        { "dynamic-static-without-initializer", CHECKER, "a static var requires an initializer." },
        { "incompatible-static-initializer", CHECKER, "assignment type is incompatible with target type `int`." },
        { "read-another-functions-static", RESOLVER, "failed to resolve identifier `hidden`." },
        { "constant-from-static", CHECKER, "constant initializer requires an earlier constant." },
        { "static-shadows-constant", RESOLVER, "attempted to shadow constant in declaration `LIMIT`." },
        { "static-cannot-see-new-binding", RESOLVER, "failed to resolve identifier `seed`." },
        { "restart-has-no-result", CHECKER, "function `restart` has no return type." },
    };
    SuiteResult result = run_suite("scope_and_static", &cases, &runtime_errors, &compiler_errors);
    result.cases_run++;
    if (!verify_scope_lifecycle()) result.failures++;
    result.cases_run += 2;
    if (!verify_restart_interruption("test/lang/scope_and_static-lifecycle.punk",
        "restart interrupted the test body.")) result.failures++;
    if (!verify_restart_interruption("test/lang/scope_and_static-restart-in-start.punk",
        "restart interrupted test startup.")) result.failures++;
    return result;
}

fn bool verify_scope_lifecycle() {
    TestSession session;
    defer session.diagnostics.destroy();
    String path = "test/lang/scope_and_static-lifecycle.punk";
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path)) {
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
        !has_expected_error(&session.diagnostics, VM, "runtime error modulus by zero.")) return punk::VM_ERROR~;
    session.diagnostics.clear();

    result = @catch(vm.dispatch_test("scope_and_static/nested-initializer-fault"));
    if (result != punk::VM_ERROR ||
        !has_expected_error(&session.diagnostics, VM, "runtime error modulus by zero.")) return punk::VM_ERROR~;
    session.diagnostics.clear();
    vm.dispatch_test("scope_and_static/nested-initializer-retry")!;
    if (session.diagnostics.has_errors) return punk::VM_ERROR~;

    vm.dispatch_test("scope_and_static/retry-and-request-restart")!;
    if (!vm.restart_requested || session.diagnostics.has_errors) return punk::VM_ERROR~;
    vm.initialize_game()!;
    vm.dispatch_test("scope_and_static/verify-restarted-state")!;
    if (vm.restart_requested || session.diagnostics.has_errors) return punk::VM_ERROR~;
}

fn bool verify_restart_interruption(String path, String expected) {
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path)) {
        session.diagnostics.report();
        return false;
    }
    defer session.platform.vm.destroy();

    bool passed = execute_case(&session, "scope_and_static/unexpected-restart", "");
    if (!passed && has_expected_error(&session.diagnostics, LANG_TEST, expected)) return true;
    io::printfn("Expected restart interruption in %s: %s", path, expected);
    session.diagnostics.report();
    return false;
}
