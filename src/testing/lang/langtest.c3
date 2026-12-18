//-----------------------------------------------------------------------------
 // language test entry point and fixture execution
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

struct CompilerErrorSpec {
    String name;
    DiagnosticComponent component;
    String message;
}

struct TestSession {
    inline Session session;
}

alias LanguageSuite = fn bool();


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn int run_lang_tests() {
    LanguageSuite[] suites = {
        &run_basics_suite,
        &run_storage_suite,
        &run_variables_suite,
        &run_constants_suite,
        &run_math_suite,
        &run_expressions_suite,
        &run_decisions_suite,
        &run_strings_suite,
        &run_enums_suite,
        &run_lists_suite,
    };
    int failures = 0;
    foreach (suite : suites) {
        if (!suite()) failures++;
    }
    if (failures) io::printfn("%d language suite(s) failed.", failures);
    return failures ? 1 : 0;
}


//-----------------------------------------------------------------------------
fn bool run_suite(String suite, CaseSpec[] cases, CompilerErrorSpec[] compiler_errors = {}) {
    String path = string::tformat("test/lang/%s.punk", suite);
    bool success = true;
    if (catch err = execute_cases(path, cases)) success = false;
    foreach (expected : compiler_errors) {
        if (!expect_compiler_error(suite, expected)) success = false;
    }
    return success;
}


//-----------------------------------------------------------------------------
fn CaseSpec value_case(String name) {
    return { .name = name, .kind = VALUE };
}

//-----------------------------------------------------------------------------
fn CaseSpec runtime_error_case(String name, String message) {
    return { .name = name, .kind = RUNTIME_ERROR, .expected_error = message };
}

//-----------------------------------------------------------------------------
fn bool has_expected_error(Diagnostics* diagnostics, DiagnosticComponent component, String message) {
    bool matched = false;
    foreach (entry : diagnostics.entries) {
        if (entry.severity != ERROR) continue;
        if (entry.component != component || entry.message != message) return false;
        matched = true;
    }
    return matched;
}

fn bool expect_compiler_error(String suite, CompilerErrorSpec expected) {
    String path = string::tformat("test/lang/%s-errors/%s.punk", suite, expected.name);
    Diagnostics diagnostics;
    defer diagnostics.destroy();
    diagnostics.file_path = path;
    diagnostics.info(string::tformat("Running Case: %s/%s", suite, expected.name));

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

    if (catch err = compiler.compile(input)) {
        if (has_expected_error(&diagnostics, expected.component, expected.message)) return true;
    }
    diagnostics.report();
    io::printfn("Expected %s error in %s: %s", expected.component, path, expected.message);
    return false;
}


//-----------------------------------------------------------------------------
fn void? execute_cases(String path, CaseSpec[] cases) {
    TestSession session;
    defer session.diagnostics.destroy();
    session.platform.init_headless(&session.diagnostics)!;
    session.diagnostics.file_path = path;

    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path)) {
        session.diagnostics.report();
        return punk::TEST_ERROR~;
    }
    defer session.platform.vm.destroy();

    bool success = true;
    foreach (test : cases) {
        session.diagnostics.info(string::tformat("Running Case: %s", test.name));
        if (!execute_case(&session, test)) {
            success = false;
            io::printfn("Failed Case: %s", test.name);
            session.diagnostics.report();
        }
        session.diagnostics.clear();
    }
    if (!success) return punk::TEST_ERROR~;
}

//-----------------------------------------------------------------------------
fn bool execute_case(TestSession* session, CaseSpec test) {
    if (catch err = session.platform.vm.dispatch_global()) return false;
    if (catch err = session.platform.vm.dispatch_if_defined("start")) return false;
    if (session.diagnostics.has_errors) return false;

    fault result = @catch(session.platform.vm.dispatch_test(test.name));
    if (test.kind == VALUE) return !result && !session.diagnostics.has_errors;

    // Native functions can report a VM diagnostic without returning a fault.
    if ((!result || result == punk::VM_ERROR) &&
        has_expected_error(&session.diagnostics, VM, test.expected_error)) return true;
    io::printfn("Expected runtime error in %s: %s", test.name, test.expected_error);
    return false;
}
