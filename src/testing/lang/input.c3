module punk::testing::lang;

fn SuiteResult run_input_suite() {
    String[*] cases = {
        "keyboard_horizontal",
        "keyboard_held_movement",
        "keyboard_menu",
        "mouse_button_edges",
        "mouse_viewport_mapping",
        "mouse_viewport_guard",
        "mouse_click_policy",
        "gamepad_deadzone",
        "gamepad_analog_speed",
        "gamepad_shared_action",
        "gamepad_disconnect",
        "input_rising_edges",
        "input_release_edges",
        "input_pending_direction",
        "native_queries_are_neutral_outside_a_running_game",
        "game_rules_can_reuse_native_names_as_local_bindings",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "unknown_action_at_runtime", "unknown input action.", { 195, 5, 4 } },
        { "unknown_gamepad_axis_at_runtime", "gamepad axis must be :X or :Y.", { 200, 5, 12 } },
        { "action_type_check_for_dynamic_values", "value is incompatible with the destination type.", { 205, 13, 6 } },
    };
    CompilerErrorSpec[*] errors = {
        { "action_must_be_enum", CHECKER, "expected argument type `enum`.", { 2, 10, 6 } },
        { "unknown_mouse_binding", PARSER, "unknown input action.", { 1, 13, 13 } },
        { "direction_rejects_arguments", CHECKER, "parameter count mismatch for function `direction`.", { 2, 5, 9 } },
    };
    return run_suite("input", &cases, &runtime_errors, &errors);
}
