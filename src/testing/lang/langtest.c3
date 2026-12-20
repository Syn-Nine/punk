//---------------------------------------------------------
// language test entry point and fixture execution
//---------------------------------------------------------
module punk::testing::lang;
import std::io;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

// Byte columns and lengths match SourceSpan's half-open byte offsets.
struct ExpectedSpan {
    int line;
    int byte_column;
    int byte_length;
}

struct RuntimeErrorSpec {
    String name;
    String message;
    ExpectedSpan span;
}

struct CompilerErrorSpec {
    String name;
    DiagnosticComponent component;
    String message;
    ExpectedSpan span;
}

struct TestSession {
    inline Session session;
}

struct SuiteResult {
    String name;
    usz cases_run;
    usz failures;
    usz skipped;
}

alias LanguageSuite = fn SuiteResult();


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn int run_lang_tests() {
    LanguageSuite[*] suites = {
        &run_basics_suite,
        &run_storage_suite,
        &run_variables_suite,
        &run_constants_suite,
        &run_math_suite,
        &run_vectors_suite,
        &run_matrices_suite,
        &run_expressions_suite,
        &run_decisions_suite,
        &run_strings_suite,
        &run_enums_suite,
        &run_lists_suite,
        &run_loops_suite,
        &run_functions_suite,
        &run_scope_and_static_suite,
        &run_stop_suite,
        &run_quit_suite,
        &run_inference_suite,
        &run_conversion_suite,
        &run_objects_suite,
        &run_factories_suite,
        &run_reftypes_suite,
        &run_lifetimes_suite,
        &run_traversal_suite,
        &run_ranges_slices_suite,
        &run_namespaces_suite,
        &run_str_utils_suite,
        &run_list_obj_utils_suite,
        &run_random_suite,
        &run_chrono_suite,
        &run_input_suite,
        &run_drawing_suite,
    };
    SuiteResult[suites.len] results;
    foreach (i, suite : suites) {
        results[i] = suite();
    }

    io::printn("\nLanguage test summary");
    io::printn("------------------------------------------------");
    io::printfn("%-20s %8s %8s %8s", "Suite", "Run", "Failed", "Skipped");
    SuiteResult total = { .name = "Total" };
    foreach (result : results) {
        print_suite_result(result);
        total.cases_run += result.cases_run;
        total.failures += result.failures;
        total.skipped += result.skipped;
    }
    io::printn("------------------------------------------------");
    print_suite_result(total);
    return total.failures || total.skipped ? 1 : 0;
}


//---------------------------------------------------------
fn void print_suite_result(SuiteResult result) {
    io::printfn("%-20s %8d %8d %8d", result.name, result.cases_run, result.failures, result.skipped);
}


//---------------------------------------------------------
fn SuiteResult run_suite(String suite, String[] cases, RuntimeErrorSpec[] runtime_errors = {}, CompilerErrorSpec[] compiler_errors = {}, String recovery_case = "") {
    SuiteResult result = { .name = suite };
    if (cases.len || runtime_errors.len) {
        if (catch err = execute_cases(&result, cases, runtime_errors, recovery_case)) {
            result.skipped = cases.len + runtime_errors.len;
            if (recovery_case.len) result.skipped += runtime_errors.len;
        }
    }

    foreach (expected : compiler_errors) {
        result.cases_run++;
        if (!expect_compiler_error(suite, expected)) result.failures++;
    }
    return result;
}


//---------------------------------------------------------
fn bool has_expected_error(Diagnostics* diagnostics, DiagnosticComponent component, String message, ExpectedSpan expected) {
    bool matched = false;
    foreach (entry : diagnostics.entries) {
        if (entry.severity != ERROR) continue;
        if (entry.component != component || entry.message != message) return false;
        if (!matches_span(diagnostics, entry.span, expected)) return false;
        matched = true;
    }
    return matched;
}


// The test fixture owns file ID 0. Check both the reported line and the byte range.
fn bool matches_span(Diagnostics* diagnostics, SourceSpan actual, ExpectedSpan expected) {
    if (diagnostics.file_bytes == null || expected.line < 1 || expected.byte_column < 1 ||
        expected.byte_length < 0) return false;

    char[] source = diagnostics.file_bytes.bytes;
    int line_start = 0;
    for (int line = 1; line < expected.line; line++) {
        while (line_start < source.len && source[line_start] != '\n') line_start++;
        if (line_start == source.len) return false;
        line_start++;
    }
    int start = line_start + expected.byte_column - 1;
    int end = start + expected.byte_length;
    if (end <= source.len && actual.file_id == 0 && actual.line == expected.line &&
        actual.start == start && actual.end == end) return true;

    io::printfn("Expected %s:%d:%d (byte width %d, offsets %d..%d), got file ID %d, line %d, offsets %d..%d.",
        diagnostics.file_path, expected.line, expected.byte_column, expected.byte_length, start, end,
        actual.file_id, actual.line, actual.start, actual.end);
    return false;
}


//---------------------------------------------------------
fn bool expect_compiler_error(String suite, CompilerErrorSpec expected) {
    String path = string::tformat("test/lang/%s-errors/%s.punk", suite, expected.name);
    Diagnostics diagnostics;
    defer diagnostics.destroy();
    diagnostics.file_path = path;
    diagnostics.info(string::tformat("Running Case: %s/%s", suite, expected.name));

    Platform platform;
    ByteBuffer input;
    defer punk::byte_buffer_release(&input);
    platform.init_headless(&diagnostics);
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
        if (has_expected_error(&diagnostics, expected.component, expected.message, expected.span)) return true;
    }
    diagnostics.report();
    io::printfn("Expected %s error in %s: %s", expected.component, path, expected.message);
    return false;
}


//---------------------------------------------------------
fn void? execute_cases(SuiteResult* result, String[] cases, RuntimeErrorSpec[] runtime_errors, String recovery_case) {
    String path = string::tformat("test/lang/%s.punk", result.name);
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = path;
    defer if (session.cart.image != null) session.cart.destroy();
    session.platform.init_headless(&session.diagnostics);
    if (catch err = session.platform.load_cart(&session.cart, path)) {
        session.diagnostics.report();
        return err~;
    }
    defer session.platform.vm.destroy();

    foreach (name : cases) {
        run_case(result, &session, name);
    }
    foreach (expected : runtime_errors) {
        run_case(result, &session, expected.name, expected.message, expected.span);
        if (recovery_case.len) run_case(result, &session, recovery_case);
    }
}


//---------------------------------------------------------
fn void run_case(SuiteResult* result, TestSession* session, String name, String expected_error = "", ExpectedSpan expected_span = {}) {
    String full_name = string::tformat("%s/%s", result.name, name);
    session.diagnostics.info(string::tformat("Running Case: %s", full_name));
    result.cases_run++;
    if (!execute_case(session, full_name, expected_error, expected_span)) {
        result.failures++;
        io::printfn("Failed Case: %s", full_name);
        session.diagnostics.report();
    }
    session.diagnostics.clear();
}

//---------------------------------------------------------
fn bool execute_case(TestSession* session, String name, String expected_error, ExpectedSpan expected_span = {}) {
    Vm* vm = &session.platform.vm;
    vm.control = RUNNING;
    if (catch err = vm.initialize_game()) return false;
    if (session.diagnostics.has_errors) return false;
    if (vm.control != RUNNING) {
        session.diagnostics.error(LANG_TEST, *vm.cursor_span,
            string::tformat("%s interrupted test startup.", vm.control.keyword()));
        return false;
    }

    fault result = @catch(vm.dispatch_test(name));
    if (vm.control != RUNNING) {
        session.diagnostics.error(LANG_TEST, *vm.cursor_span,
            string::tformat("%s interrupted the test body.", vm.control.keyword()));
        return false;
    }
    if (!expected_error.len) return !result && !session.diagnostics.has_errors;

    // Native functions can report a VM diagnostic without returning a fault.
    if ((!result || result == punk::VM_ERROR) &&
        has_expected_error(&session.diagnostics, VM, expected_error, expected_span)) return true;
    io::printfn("Expected runtime error in %s: %s", name, expected_error);
    return false;
}

// Dispatch every case on the same VM so follow-up checks observe state after a fault.
fn void run_lifecycle_cases(SuiteResult* result, String path, RuntimeErrorSpec[] cases) {
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = path;
    session.platform.init_headless(&session.diagnostics);
    defer if (session.cart.image != null) session.cart.destroy();
    if (catch err = session.platform.load_cart(&session.cart, path)) {
        session.diagnostics.report();
        result.skipped += cases.len;
        return;
    }
    defer session.platform.vm.destroy();
    if (catch err = session.platform.vm.initialize_game()) {
        session.diagnostics.report();
        result.skipped += cases.len;
        return;
    }

    foreach (test : cases) {
        String name = string::tformat("%s/%s", result.name, test.name);
        result.cases_run++;
        fault observed = @catch(session.platform.vm.dispatch_test(name));
        // Like isolated cases, accept a native VM diagnostic with no fault code.
        bool passed = test.message.len
            ? (!observed || observed == punk::VM_ERROR) && has_expected_error(&session.diagnostics, VM, test.message, test.span)
            : !observed && !session.diagnostics.has_errors;
        if (!passed) {
            result.failures++;
            session.diagnostics.error(LANG_TEST, {}, string::format(mem, "lifecycle case %s failed.", name));
            session.diagnostics.report();
        }
        session.diagnostics.clear();
    }
}


// Startup fixtures are isolated because a failing initializer runs before any @test.
enum StartupPhase {
    GLOBAL_INIT, START_HANDLER,
}

fn void run_startup_error(SuiteResult* result, String fixture, StartupPhase phase, String message, ExpectedSpan expected_span) {
    result.cases_run++;
    if (!expect_startup_error(fixture, phase, message, expected_span)) result.failures++;
}

fn bool expect_startup_error(String fixture, StartupPhase phase, String message, ExpectedSpan expected_span) {
    TestSession session;
    defer session.diagnostics.destroy();
    session.diagnostics.file_path = fixture;
    defer if (session.cart.image != null) session.cart.destroy();
    session.platform.init_headless(&session.diagnostics);
    if (catch err = session.platform.load_cart(&session.cart, fixture)) {
        session.diagnostics.report();
        return false;
    }
    defer session.platform.vm.destroy();

    fault observed = @catch(session.platform.vm.dispatch_global());
    if (phase == START_HANDLER) {
        if (observed || session.diagnostics.has_errors) {
            session.diagnostics.report();
            return false;
        }
        observed = @catch(session.platform.vm.dispatch_game_handler(START));
    }
    if ((!observed || observed == punk::VM_ERROR) && has_expected_error(&session.diagnostics, VM, message, expected_span)) {
        return true;
    }
    io::printfn("Expected %s error in %s: %s", phase, fixture, message);
    session.diagnostics.report();
    return false;
}
