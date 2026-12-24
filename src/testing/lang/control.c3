module punk::testing::lang;
import std::io;

fn SuiteResult run_stop_suite() => run_control_suite("stop", STOP);
fn SuiteResult run_quit_suite() => run_control_suite("quit", QUIT);

fn SuiteResult run_control_suite(String name, VmControl expected) {
    String[*] cases = { "untaken-branch" };
    CompilerErrorSpec[*] compiler_errors = {
        { "call-syntax", PARSER, "expected end of line.", { 1, 14, 1 } },
    };
    SuiteResult result = run_suite(name, &cases, compiler_errors: &compiler_errors);
    run_control_case(&result, expected, "start", 1, 10);
    run_control_case(&result, expected, "update", 2, 20);
    run_control_case(&result, expected, "timer", 3, 30);
    run_control_case(&result, expected, "input", 4, 40);
    run_control_case(&result, expected, "draw", 5, 50);
    run_control_case(&result, expected, "inside-function", 0, 60);
    run_control_case(&result, expected, "inside-list-loop", 0, 3);
    run_control_case(&result, expected, "inside-while-loop", 0, 2);
    return result;
}

fn void run_control_case(SuiteResult* result, VmControl expected, String name, int mode, int trace) {
    result.cases_run++;
    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    String path = string::tformat("test/lang/%s.punk", result.name);
    if (!@catch(check_control_case(&session, path, expected, name, mode, trace))) return;

    result.failures++;
    io::printfn("Failed Case: %s/%s", result.name, name);
    session.diagnostics.report();
}

fn void? check_control_case(Session* session, String path, VmControl expected, String name, int mode, int trace) {
    session.launch_headless(path, 0)!;
    Vm* vm = &session.platform.vm;
    vm.inspect_global("mode")!.ival = mode;
    switch (mode) {
        case 0: vm.dispatch_test(string::tformat("%s/%s", expected.keyword(), name))!;
        case 1: vm.dispatch_game_handler(START)!;
        case 2:
        case 3: session.game.run_headless(5)!;
        case 4:
            TimedInput[*] events = { { .tick = 1, .action = START, .down = true } };
            session.game.run_headless(5, &events)!;
        case 5: session.game.build_draw_frame()!;
    }
    if (vm.control != expected || vm.simulation_ticks != 0 || vm.inspect_global("trace")!.ival != trace ||
        vm.frame_ptr != -1 || vm.stack.count != 0 || !vm.for_storage_guards.is_empty() ||
        session.diagnostics.has_errors) return punk::VM_ERROR~;

    session.game.run_headless(5)!;
    session.game.build_draw_frame()!;
    vm.dispatch_game_handler(UPDATE)!;
    if (vm.control != expected || vm.simulation_ticks != 0 || vm.inspect_global("trace")!.ival != trace ||
        session.diagnostics.has_errors) return punk::VM_ERROR~;
}
