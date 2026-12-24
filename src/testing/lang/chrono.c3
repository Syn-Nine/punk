module punk::testing::lang;
import std::io;

fn SuiteResult run_chrono_suite() {
    String[*] cases = {
        "one_step_damage",
        "controlled_steps",
        "nominal_step_duration",
        "render_grouping",
        "fixed_step_accumulator",
        "rate_times_dt",
        "local_time_scale",
        "movement_xy",
        "movement_fractional_position",
        "movement_acceleration",
        "movement_stop_at_target",
        "movement_crossing",
        "timer_countdown",
        "timer_expire_once",
        "timer_cooldown",
        "timer_pause_policy",
        "periodic_remainder",
        "periodic_bounded_catchup",
        "periodic_pause_policy",
        "tick_vs_frame",
        "tick_interval",
        "tick_to_seconds",
        "elapsed_active_only",
        "elapsed_nominal_tolerance",
        "elapsed_monotonic_difference",
        "elapsed_display",
        "date_metadata_copy",
        "date_challenge_key",
        "date_compare",
        "replay_motion_inputs",
        "replay_random_events",
        "replay_checkpoints",
        "replay_state_snapshot",
        "calendar_leap_boundaries_and_copy",
        "utc_fields_and_monotonic_invariants",
        "review_dt_is_available_to_global_constant_expressions",
        "review_gregorian_century_and_year_rollover",
    };
    CompilerErrorSpec[*] errors = {
        { "readonly_dt", CHECKER, "cannot assign to constant `dt`.", { 4, 5, 2 } },
        { "nonconstant_period", CHECKER, "constant initializer requires an earlier constant.", { 2, 8, 6 } },
        { "zero_period", CHECKER, "every period must be positive, finite, and representable in nanoseconds.", { 1, 8, 3 } },
        { "nonboolean_update_guard", CHECKER, "condition must have type bool.", { 1, 12, 2 } },
        { "unsupported_input_action", PARSER, "unknown input action.", { 1, 13, 8 } },
        { "duplicate_update", PARSER, "game handler is already declared.", { 3, 2, 6 } },
        { "reference_to_dt", CHECKER, "cannot assign to constant `dt`.", { 2, 20, 2 } },
        { "wrong_date_argument", CHECKER, "expected argument type `int`.", { 2, 24, 5 } },
        { "review_nested_legacy_update", PARSER, "game handlers must be declared at module scope.", { 2, 5, 1 } },
        { "review_nested_legacy_test", PARSER, "game handlers must be declared at module scope.", { 2, 5, 1 } },
        { "review_duplicate_legacy_and_plain_draw", PARSER, "game handler is already declared.", { 3, 2, 4 } },
        { "review_subnanosecond_period", CHECKER, "every period must be positive, finite, and representable in nanoseconds.", { 1, 8, 12 } },
        { "review_nonfinite_period", CHECKER, "every period must be positive, finite, and representable in nanoseconds.", { 1, 8, 11 } },
        { "review_input_guard_must_be_boolean", CHECKER, "condition must have type bool.", { 1, 24, 2 } },
        { "return_value_from_start", CHECKER, "a game handler cannot return a value.", { 1, 10, 8 } },
        { "return_value_from_update", CHECKER, "a game handler cannot return a value.", { 1, 11, 8 } },
        { "return_value_from_draw", CHECKER, "a game handler cannot return a value.", { 1, 9, 8 } },
        { "return_value_from_timer", CHECKER, "a game handler cannot return a value.", { 1, 12, 8 } },
        { "return_value_from_input", CHECKER, "a game handler cannot return a value.", { 1, 21, 8 } },
    };
    String date_error = "chrono::date requires a valid Gregorian date in years 1 through 9999.";
    RuntimeErrorSpec[*] runtime_errors = {
        { "invalid_calendar_century", date_error, { 537, 5, 25 } },
        { "invalid_calendar_month", date_error, { 541, 5, 24 } },
        { "invalid_calendar_day", date_error, { 545, 5, 25 } },
        { "out_of_range_calendar_year", date_error, { 549, 5, 25 } },
        { "review_date_rejects_zero_day", date_error, { 567, 5, 45 } },
        { "review_date_rejects_dynamic_fractional_day", "value is incompatible with the destination type.", { 572, 27, 3 } },
    };
    SuiteResult result = run_suite("chrono", &cases, &runtime_errors, &errors);
    TimedInput[*] pause = { { .tick = 8, .action = START, .down = true }, { .tick = 9, .action = START } };
    TimedInput[*] resume = {
        { .tick = 8, .action = START, .down = true }, { .tick = 9, .action = START },
        { .tick = 19, .action = START, .down = true }, { .tick = 20, .action = START },
    };
    TimedInput[*] restart = { { .tick = 5, .action = START, .down = true } };
    TimedInput[*] edges = { { .tick = 1, .action = START, .down = true }, { .tick = 3, .action = START } };
    run_chrono_game(&result, "step_counter", "step_counter_zero", 0);
    run_chrono_game(&result, "step_counter", "step_counter_sixty", 60);
    run_chrono_game(&result, "fixed_step_movement", "fixed_step_movement", 60);
    run_chrono_game(&result, "timed_challenge", "timed_challenge_active", 60);
    run_chrono_game(&result, "timed_challenge", "timed_challenge_finished", 210);
    run_chrono_game(&result, "periodic_bonus", "periodic_bonus_before_first_due", 14);
    run_chrono_game(&result, "periodic_bonus", "periodic_bonus_sustained", 61);
    run_chrono_game(&result, "guarded_patrol", "guarded_patrol_paused", 17, &pause);
    run_chrono_game(&result, "guarded_patrol", "guarded_patrol_resumed", 24, &resume);
    run_chrono_game(&result, "repeatable_run", "repeatable_run_pending", 5, &restart);
    run_chrono_game(&result, "repeatable_run", "repeatable_run_restarted", 6, &restart);
    run_chrono_game(&result, "callback_order", "callback_order", 3, &edges);
    TimedInput[*] handler_return_edges = {
        { .tick = 1, .action = UP, .down = true }, { .tick = 2, .action = UP },
    };
    run_chrono_game(&result, "handler_early_return", "handler_early_return", 3, &handler_return_edges);
    run_chrono_game(&result, "named_functions", "only_declared_handlers_dispatch", 3);
    run_chrono_game(&result, "runtime_failure", "", 6, expected_error: date_error, expected_span: { 5, 9, 25 }, completed: 2);
    run_chrono_game(&result, "instruction_limit", "", 1, expected_error: "headless instruction limit exceeded.",
        expected_span: { 3, 5, 7 }, limit: 500);
    TimedInput[*] pending_restart_input = { { .tick = 1, .action = FIRE, .down = true } };
    TimedInput[*] hold_period = {
        { .tick = 4, .action = START, .down = true }, { .tick = 5, .action = START },
        { .tick = 8, .action = START, .down = true },
    };
    TimedInput[*] restart_timer = { { .tick = 5, .action = START, .down = true } };
    TimedInput[*] same_tick_edges = {
        { .tick = 1, .action = FIRE, .down = true }, { .tick = 1, .action = FIRE },
        { .tick = 2, .action = FIRE, .down = true }, { .tick = 2, .action = FIRE, .down = true },
        { .tick = 3, .action = FIRE },
    };
    run_chrono_game(&result, "review_restart_input", "review_restart_discards_edges_without_losing_held_state",
        2, &pending_restart_input, seed: 2);
    run_chrono_game(&result, "review_timer_phase", "review_periodic_phase_survives_disabled_guard", 11, &hold_period);
    run_chrono_game(&result, "review_restart_timer", "review_restart_reinitializes_timer_phase", 10, &restart_timer);
    run_chrono_game(&result, "review_input_edges", "review_multiple_edges_in_one_tick", 3, &same_tick_edges);
    return result;
}


// Run the same scheduler as the desktop and CLI before inspecting live state.
fn void run_chrono_game(SuiteResult* result, String fixture, String test, int ticks,
    TimedInput[] events = {}, String expected_error = "", ExpectedSpan expected_span = {}, int completed = 0,
    long limit = punk::DEFAULT_HEADLESS_INSTRUCTIONS, int seed = 0) {
    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    result.cases_run++;
    String path = string::tformat("test/lang/chrono-games/%s.punk", fixture);
    fault observed = @catch(session.launch_headless(path, seed: seed, limit: limit));
    if (!observed) {
        observed = @catch(session.game.run_headless(ticks, events));
        if (expected_error.len) {
            if (observed && session.platform.vm.simulation_ticks == completed &&
                has_expected_error(&session.diagnostics, VM, expected_error, expected_span)) return;
        } else if (!observed && !session.diagnostics.has_errors) {
            String name = string::tformat("chrono/%s", test);
            if (!@catch(session.platform.vm.dispatch_test(name)) && !session.diagnostics.has_errors) return;
        }
    }
    result.failures++;
    io::printfn("Failed Case: chrono/%s", test.len ? test : fixture);
    session.diagnostics.report();
}
