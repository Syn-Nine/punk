module punk::testing::lang;

fn SuiteResult run_drawing_suite() {
    String[*] cases = {
        "screen_bounds",
        "screen_tile_origin",
        "screen_camera_translation",
        "screen_region_clamp",
        "palette_red",
        "palette_conditional",
        "palette_blank",
        "primitive_line_geometry",
        "primitive_circle_geometry",
        "rect_hit_edges",
        "rect_overlap",
        "text_score",
        "text_message",
        "sprite_frame_ticks",
        "sprite_idle_animation",
        "sprite_anchor",
        "sprite_facing",
        "draw_layer_sequence",
        "draw_depth_order",
    };
    RuntimeErrorSpec[*] runtime_errors = {
        { "clear_requires_draw_handler", "drawing commands may only run during draw.", { 202, 5, 5 } },
        { "rect_requires_draw_handler", "drawing commands may only run during draw.", { 206, 5, 9 } },
        { "vector_rectangle_requires_draw_handler", "drawing commands may only run during draw.", { 217, 5, 9 } },
        { "sprite_loading_requires_game", "sprite loading requires a game and may not run during draw.", { 210, 5, 60 } },
    };
    CompilerErrorSpec[*] errors = {
        { "enum_color_rejected", CHECKER, "assignment type is incompatible with target type `int`.", { 2, 17, 4 } },
        { "rectangle_position_must_be_list", CHECKER, "expected argument type `list or two-component vector`.", { 2, 15, 1 } },
        { "rectangle_position_wrong_vector_size", CHECKER, "expected argument type `list or two-component vector`.", { 3, 15, 5 } },
        { "text_alignment_must_be_enum", CHECKER, "expected argument type `enum`.", { 2, 40, 7 } },
        { "sprite_flip_must_be_bool", CHECKER, "expected argument type `bool`.", { 2, 49, 5 } },
    };
    return run_suite("drawing", &cases, &runtime_errors, &errors);
}
