module punk;

//---------------------------------------------------------
fn void Compiler.register_drawing_natives(&self) {
    CallParameter pos = parameter(TYPE_DRAW_PAIR, "pos");
    CallParameter color = parameter(TYPE_INT, "color");
    CallParameter alpha = parameter(TYPE_FLOAT, "alpha", optional: true);
    CallParameter mode = parameter(TYPE_ENUM, "mode", optional: true);
    self.register_named_builtin("clear", { color, mode }, TYPE_INVALID, &native_clear);
    self.register_named_builtin("screenshot", {
        parameter(TYPE_STRING, "filename"),
    }, TYPE_INVALID, &native_screenshot);
    self.register_named_builtin("pixel", { pos, color, alpha, mode }, TYPE_INVALID, &native_pixel);
    self.register_named_builtin("rectangle", {
        pos, parameter(TYPE_DRAW_PAIR, "size"), color, alpha, mode,
    }, TYPE_INVALID, &native_rect);
    self.register_named_builtin("line", {
        parameter(TYPE_DRAW_PAIR, "from"), parameter(TYPE_DRAW_PAIR, "to"), color, alpha, mode,
    }, TYPE_INVALID, &native_line);
    self.register_named_builtin("circle", {
        pos, parameter(TYPE_INT, "radius"), color, alpha, mode,
    }, TYPE_INVALID, &native_circle);
    self.register_named_builtin("text", {
        parameter(TYPE_STRING, "label"), parameter(TYPE_FLOAT, "x"),
        parameter(TYPE_FLOAT, "y"), color,
        parameter(TYPE_ENUM, "align", optional: true), alpha, mode,
    }, TYPE_INVALID, &native_text);
    self.register_named_builtin("sprite::load", {
        parameter(TYPE_STRING, "path"), parameter(TYPE_INT, "frame_width", optional: true),
        parameter(TYPE_INT, "frame_height", optional: true),
    }, TYPE_INT, &native_sprite_load);
    self.register_named_builtin("sprite::draw", {
        parameter(TYPE_INT, "atlas"), pos, parameter(TYPE_INT, "frame", optional: true),
        parameter(TYPE_INT, "color", optional: true),
        parameter(TYPE_BOOL, "flip_x", optional: true), alpha,
        parameter(TYPE_FLOAT, "width", optional: true), parameter(TYPE_FLOAT, "height", optional: true), mode,
    }, TYPE_INVALID, &native_sprite);
}


//---------------------------------------------------------
fn void? Vm.native_fault(Vm* vm, String message) {
    return vm.runtime_error(*vm.cursor_span, message)~;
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
fn bool finite_coordinate(float value) => value >= -float::max && value <= float::max;


//---------------------------------------------------------
fn float? Vm.drawing_alpha(&self, VmValue value) {
    if (value.kind == INVALID) return 1.0f;
    float alpha = value.stored_float();
    if (!(alpha >= 0.0f && alpha <= 1.0f)) {
        self.native_fault("drawing alpha must be a finite number between 0 and 1.")!;
    }
    return alpha;
}


//---------------------------------------------------------
const String DRAWING_POINT_ERROR = "drawing coordinates must be a pair of finite numbers.";

fn Vec2? Vm.drawing_point(Vm* vm, VmValue value) {
    // Fixed-size vectors already store numeric lanes; no temporary list is needed.
    if (value.kind == VECTOR) {
        if (value.vector.lanes != 2) vm.native_fault(DRAWING_POINT_ERROR)!;
        VectorFloats lanes = value.vector.integral ? (VectorFloats)value.ivec : value.fvec;
        float x = lanes[0];
        float y = lanes[1];
        if (!finite_coordinate(x) || !finite_coordinate(y)) {
            vm.native_fault(DRAWING_POINT_ERROR)!;
        }
        return { x, y };
    }
    if (value.kind != LIST) vm.native_fault(DRAWING_POINT_ERROR)!;
    VmList* list = vm.require_list(*vm.cursor_span, value)!;
    if (list.items.len() != 2) vm.native_fault(DRAWING_POINT_ERROR)!;
    float[2] coordinates;
    foreach (i, item : list.items) {
        if (!item.kind.scalar_number()) vm.native_fault(DRAWING_POINT_ERROR)!;
        coordinates[i] = item.stored_float();
        if (!finite_coordinate(coordinates[i])) vm.native_fault(DRAWING_POINT_ERROR)!;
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
    LayerBlend mode = vm.drawing_mode(args[1])!;
    vm.game.graphics.queue.draw({ .kind = CLEAR, .mode = mode, .data.clear = { color, 1.0f } });
    return {};
}


//---------------------------------------------------------
struct DrawPaint {
    Color color;
    float alpha;
    LayerBlend mode;
}

fn DrawPaint? Vm.drawing_paint(&self, VmValue[] args, int index) {
    return { self.drawing_color(args[index])!, self.drawing_alpha(args[index + 1])!, self.drawing_mode(args[index + 2])! };
}

fn bool DrawPaint.visible(DrawPaint paint) => paint.alpha > 0 && paint.color != (Color)Palette.BLANK;

fn VmValue? native_pixel(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 point = vm.drawing_point(args[0])!;
    DrawPaint paint = vm.drawing_paint(args, 1)!;
    if (paint.visible()) vm.game.graphics.draw_pixel(point.x, point.y, paint.color, paint.alpha, paint.mode);
    return {};
}


//---------------------------------------------------------
fn VmValue? native_rect(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 pos = vm.drawing_point(args[0])!;
    Vec2 size = vm.drawing_point(args[1])!;
    DrawPaint paint = vm.drawing_paint(args, 2)!;
    if (size.x < 0 || size.y < 0) {
        vm.native_fault("rectangle extents cannot be negative.")!;
    }
    if (size.x > 0 && size.y > 0 && paint.visible()) {
        vm.game.graphics.draw_rect(pos.x, pos.y, size.x, size.y, paint.color, paint.alpha, paint.mode);
    }
    return {};
}


//---------------------------------------------------------
fn VmValue? native_line(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 from = vm.drawing_point(args[0])!;
    Vec2 to = vm.drawing_point(args[1])!;
    DrawPaint paint = vm.drawing_paint(args, 2)!;
    if (paint.visible()) vm.game.graphics.draw_line(from.x, from.y, to.x, to.y, paint.color, paint.alpha, paint.mode);
    return {};
}


//---------------------------------------------------------
fn VmValue? native_circle(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    Vec2 center = vm.drawing_point(args[0])!;
    int radius = args[1].ival;
    DrawPaint paint = vm.drawing_paint(args, 2)!;
    if (radius < 0) {
        vm.native_fault("circle radius cannot be negative.")!;
    }
    if (paint.visible()) {
        vm.game.graphics.queue.draw({ .kind = CIRCLE, .mode = paint.mode, .data.circle = { center, radius, paint.color, paint.alpha } });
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
    LayerBlend mode = vm.drawing_mode(args[6])!;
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
    vm.game.graphics.draw_text(address, (int)label.len, x, y, color, alpha, align, mode);
    return {};
}

fn LayerBlend? Vm.drawing_mode(&self, VmValue value) {
    if (value.kind == INVALID) return NORMAL;
    String spelling = value.eval.spelling;
    foreach (mode : LayerBlend::values) {
        if (spelling[1..] == LayerBlend::names[mode]) return mode;
    }
    return self.runtime_error(*self.cursor_span, "unknown drawing blend mode.")~;
}
