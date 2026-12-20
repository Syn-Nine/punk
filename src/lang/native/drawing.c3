module punk;
import std::math;

//---------------------------------------------------------
fn void Compiler.register_drawing_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    CallParameter pos = parameter(types.type_draw_pair, "pos");
    CallParameter color = parameter(types.type_int, "color");
    CallParameter alpha = parameter(types.type_float, "alpha", optional: true);
    self.register_named_builtin("clear", { color }, TYPE_INVALID, &native_clear);
    self.register_named_builtin("screenshot", {
        parameter(types.type_string, "filename"),
    }, TYPE_INVALID, &native_screenshot);
    self.register_named_builtin("pixel", { pos, color, alpha }, TYPE_INVALID, &native_pixel);
    self.register_named_builtin("rectangle", {
        pos, parameter(types.type_draw_pair, "size"), color, alpha,
    }, TYPE_INVALID, &native_rect);
    self.register_named_builtin("line", {
        parameter(types.type_draw_pair, "from"), parameter(types.type_draw_pair, "to"), color, alpha,
    }, TYPE_INVALID, &native_line);
    self.register_named_builtin("circle", {
        pos, parameter(types.type_int, "radius"), color, alpha,
    }, TYPE_INVALID, &native_circle);
    self.register_named_builtin("text", {
        parameter(types.type_string, "label"), parameter(types.type_float, "x"),
        parameter(types.type_float, "y"), color,
        parameter(types.type_enum, "align", optional: true), alpha,
    }, TYPE_INVALID, &native_text);
    self.register_named_builtin("sprite::load", {
        parameter(types.type_string, "path"), parameter(types.type_int, "frame_width"),
        parameter(types.type_int, "frame_height"),
    }, types.type_int, &native_sprite_load);
    self.register_named_builtin("sprite::draw", {
        parameter(types.type_int, "atlas"), parameter(types.type_int, "frame"), pos,
        parameter(types.type_bool, "flip_x", optional: true), alpha,
    }, TYPE_INVALID, &native_sprite);
}


//---------------------------------------------------------
fn void? Vm.native_fault(Vm* vm, String message) {
    vm.diagnostics.error(VM, *vm.cursor_span, message);
    return VM_ERROR~;
}


//---------------------------------------------------------
fn void? Vm.require_draw(Vm* vm) {
    if (vm.game == null || !vm.game.drawing) vm.native_fault("drawing commands may only run during draw.")!;
}


//---------------------------------------------------------
fn Color? Vm.drawing_color(Vm* vm, VmValue value) {
    if (value.ival < 0 || value.ival >= Palette::len) {
        vm.native_fault("palette color is out of range.")!;
    }
    return (Color)value.ival;
}


//---------------------------------------------------------
fn bool finite_coordinate(float value) => !math::is_nan(value) && !math::is_inf(value);


//---------------------------------------------------------
fn float? Vm.drawing_alpha(Vm* self, VmValue value) {
    if (value.kind == INVALID) return 1.0f;
    float alpha = value.stored_float();
    if (!(alpha >= 0.0f && alpha <= 1.0f)) {
        self.native_fault("drawing alpha must be a finite number between 0 and 1.")!;
    }
    return alpha;
}


//---------------------------------------------------------
fn Vec2? Vm.drawing_point(Vm* vm, VmValue value) {
    // Fixed-size vectors already store numeric lanes; no temporary list is needed.
    if (value.kind == VECTOR) {
        if (value.vector.lanes != 2) vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
        float x = value.vector.integral ? (float)value.ivec[0] : value.fvec[0];
        float y = value.vector.integral ? (float)value.ivec[1] : value.fvec[1];
        if (!finite_coordinate(x) || !finite_coordinate(y)) {
            vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
        }
        return { x, y };
    }
    if (value.kind != LIST) vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
    VmList* list = vm.require_list(*vm.cursor_span, value)!;
    if (list.items.len() != 2) vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
    float[2] coordinates;
    foreach (i, item : list.items) {
        if (!item.kind.scalar_number()) vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
        coordinates[i] = item.stored_float();
        if (!finite_coordinate(coordinates[i])) vm.native_fault("drawing coordinates must be a pair of finite numbers.")!;
    }
    return { coordinates[0], coordinates[1] };
}


//---------------------------------------------------------
fn VmValue? native_screenshot(Vm* vm, VmValue[] args) {
    String filename = args[0].sval.text;
    if (vm.game == null) {
        report_screenshot_failure(filename);
    } else {
        vm.game.platform.request_screenshot(filename);
    }
    return {};
}

fn VmValue? native_clear(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Color color = vm.drawing_color(args[0])!;
    vm.game.graphics.queue.draw({ .kind = CLEAR, .data.clear = { color, 1.0f } });
    return {};
}


//---------------------------------------------------------
fn VmValue? native_pixel(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 point = vm.drawing_point(args[0])!;
    Color color = vm.drawing_color(args[1])!;
    float alpha = vm.drawing_alpha(args[2])!;
    if (alpha > 0 && color != (Color)Palette.BLANK) vm.game.graphics.draw_pixel(point.x, point.y, color, alpha);
    return {};
}


//---------------------------------------------------------
fn VmValue? native_rect(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 pos = vm.drawing_point(args[0])!;
    Vec2 size = vm.drawing_point(args[1])!;
    Color color = vm.drawing_color(args[2])!;
    float alpha = vm.drawing_alpha(args[3])!;
    if (size.x < 0 || size.y < 0) {
        vm.native_fault("rectangle extents cannot be negative.")!;
    }
    if (size.x > 0 && size.y > 0 && alpha > 0 && color != (Color)Palette.BLANK) {
        vm.game.graphics.draw_rect(pos.x, pos.y, size.x, size.y, color, alpha);
    }
    return {};
}


//---------------------------------------------------------
fn VmValue? native_line(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 from = vm.drawing_point(args[0])!;
    Vec2 to = vm.drawing_point(args[1])!;
    Color color = vm.drawing_color(args[2])!;
    float alpha = vm.drawing_alpha(args[3])!;
    if (alpha > 0 && color != (Color)Palette.BLANK) vm.game.graphics.draw_line(from.x, from.y, to.x, to.y, color, alpha);
    return {};
}


//---------------------------------------------------------
fn VmValue? native_circle(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 center = vm.drawing_point(args[0])!;
    int radius = args[1].ival;
    Color color = vm.drawing_color(args[2])!;
    float alpha = vm.drawing_alpha(args[3])!;
    if (radius < 0) {
        vm.native_fault("circle radius cannot be negative.")!;
    }
    if (alpha > 0 && color != (Color)Palette.BLANK) {
        vm.game.graphics.queue.draw({ .kind = CIRCLE, .data.circle = { center, radius, color, alpha } });
    }
    return {};
}


//---------------------------------------------------------
fn VmValue? native_text(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    String label = args[0].sval.text;
    float x = args[1].fval;
    float y = args[2].fval;
    Color color = vm.drawing_color(args[3])!;
    float alpha = vm.drawing_alpha(args[5])!;
    if (!finite_coordinate(x) || !finite_coordinate(y)) {
        vm.native_fault("text position must be finite.")!;
    }
    VmValue value = args[4];
    TextAlign align = LEFT;
    if (value.kind == ENUM) {
        switch (value.eval.spelling) {
            case ":LEFT": break;
            case ":CENTER": align = CENTER;
            case ":RIGHT": align = RIGHT;
            default:
                vm.native_fault("text alignment must be :LEFT, :CENTER, or :RIGHT.")!;
        }
    }
    if (!label.len || alpha == 0 || color == (Color)Palette.BLANK) return {};
    Scratch* scratch = &vm.game.scratch;
    int? address = scratch.clone_text(label);
    if (catch err = address) return vm.native_error("draw text buffer is full.");
    vm.game.graphics.draw_text(address, (int)label.len, x, y, color, alpha, align);
    return {};
}
