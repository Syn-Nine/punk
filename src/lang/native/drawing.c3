module punk;
import std::math;

//---------------------------------------------------------
fn void Compiler.register_drawing_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    CallParameter pos = { .type = types.type_list_input, .name = "pos" };
    CallParameter color = { .type = types.type_int, .name = "color" };
    CallParameter alpha = { .type = types.type_float, .name = "alpha", .optional = true };
    self.register_named_builtin("clear", { color }, TYPE_INVALID, &native_clear);
    self.register_named_builtin("pixel", { pos, color, alpha }, TYPE_INVALID, &native_pixel);
    self.register_named_builtin("rect", {
        pos, { .type = types.type_list_input, .name = "size" }, color, alpha,
    }, TYPE_INVALID, &native_rect);
    self.register_named_builtin("line", {
        { .type = types.type_list_input, .name = "from" }, { .type = types.type_list_input, .name = "to" }, color, alpha,
    }, TYPE_INVALID, &native_line);
    self.register_named_builtin("circle", {
        pos, { .type = types.type_int, .name = "radius" }, color, alpha,
    }, TYPE_INVALID, &native_circle);
    self.register_named_builtin("text", {
        { .type = types.type_string, .name = "label" }, { .type = types.type_float, .name = "x" },
        { .type = types.type_float, .name = "y" }, color,
        { .type = types.type_enum, .name = "align", .optional = true }, alpha,
    }, TYPE_INVALID, &native_text);
    self.register_named_builtin("sprite_load", {
        { .type = types.type_string, .name = "path" }, { .type = types.type_int, .name = "frame_width" },
        { .type = types.type_int, .name = "frame_height" },
    }, types.type_int, &native_sprite_load);
    self.register_named_builtin("sprite", {
        { .type = types.type_int, .name = "atlas" }, { .type = types.type_int, .name = "frame" }, pos,
        { .type = types.type_bool, .name = "flip_x", .optional = true }, alpha,
    }, TYPE_INVALID, &native_sprite);
}


//---------------------------------------------------------
fn void? Vm.draw_error(Vm* vm, String message) {
    vm.diagnostics.error(VM, *vm.cursor_span, message);
    return VM_ERROR~;
}


//---------------------------------------------------------
fn bool Vm.in_draw(Vm* vm) {
    if (vm.game != null && vm.game.drawing) return true;
    vm.diagnostics.error(VM, *vm.cursor_span, "drawing commands may only run during draw.");
    return false;
}


//---------------------------------------------------------
fn Color? Vm.drawing_color(Vm* vm, VmValue value) {
    if (value.data.ival < 0 || value.data.ival >= Palette::len) {
        vm.draw_error("palette color is out of range.")!;
    }
    return (Color)value.data.ival;
}


//---------------------------------------------------------
fn bool finite_coordinate(float value) => !math::is_nan(value) && !math::is_inf(value);


//---------------------------------------------------------
fn float? Vm.drawing_alpha(Vm* self, VmValue value) {
    if (value.kind == INVALID) return 1.0f;
    float alpha = value.kind == INT ? (float)value.data.ival : value.data.fval;
    if (!(alpha >= 0.0f && alpha <= 1.0f)) {
        self.draw_error("drawing alpha must be a finite number between 0 and 1.")!;
    }
    return alpha;
}


//---------------------------------------------------------
fn Vec2? Vm.drawing_point(Vm* vm, VmValue value) {
    VmList* list = vm.require_list(*vm.cursor_span, value)!;
    if (list.items.len() != 2) vm.draw_error("drawing coordinates must be a pair of finite numbers.")!;
    float[2] coordinates;
    foreach (i, item : list.items) {
        if (item.kind != INT && item.kind != FLOAT) vm.draw_error("drawing coordinates must be a pair of finite numbers.")!;
        coordinates[i] = item.kind == INT ? (float)item.data.ival : item.data.fval;
        if (!finite_coordinate(coordinates[i])) vm.draw_error("drawing coordinates must be a pair of finite numbers.")!;
    }
    return { coordinates[0], coordinates[1] };
}


//---------------------------------------------------------
fn VmValue native_clear(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    Color? color = vm.drawing_color((*args)[0]);
    if (catch err = color) return {};
    vm.game.graphics.queue.draw({ .kind = CLEAR, .data.clear = { color, 1.0f } });
    return {};
}


//---------------------------------------------------------
fn VmValue native_pixel(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    Vec2? point = vm.drawing_point((*args)[0]);
    if (catch err = point) return {};
    Color? color = vm.drawing_color((*args)[1]);
    if (catch err = color) return {};
    float? alpha = vm.drawing_alpha((*args)[2]);
    if (catch err = alpha) return {};
    if (alpha > 0 && color != (Color)Palette.BLANK) vm.game.graphics.draw_pixel(point.x, point.y, color, alpha);
    return {};
}


//---------------------------------------------------------
fn VmValue native_rect(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    Vec2? pos = vm.drawing_point((*args)[0]);
    if (catch err = pos) return {};
    Vec2? size = vm.drawing_point((*args)[1]);
    if (catch err = size) return {};
    Color? color = vm.drawing_color((*args)[2]);
    if (catch err = color) return {};
    float? alpha = vm.drawing_alpha((*args)[3]);
    if (catch err = alpha) return {};
    if (size.x < 0 || size.y < 0) {
        @catch(vm.draw_error("rectangle extents cannot be negative."));
        return {};
    }
    if (size.x > 0 && size.y > 0 && alpha > 0 && color != (Color)Palette.BLANK) {
        vm.game.graphics.draw_rect(pos.x, pos.y, size.x, size.y, color, alpha);
    }
    return {};
}


//---------------------------------------------------------
fn VmValue native_line(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    Vec2? from = vm.drawing_point((*args)[0]);
    if (catch err = from) return {};
    Vec2? to = vm.drawing_point((*args)[1]);
    if (catch err = to) return {};
    Color? color = vm.drawing_color((*args)[2]);
    if (catch err = color) return {};
    float? alpha = vm.drawing_alpha((*args)[3]);
    if (catch err = alpha) return {};
    if (alpha > 0 && color != (Color)Palette.BLANK) vm.game.graphics.draw_line(from.x, from.y, to.x, to.y, color, alpha);
    return {};
}


//---------------------------------------------------------
fn VmValue native_circle(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    Vec2? center = vm.drawing_point((*args)[0]);
    if (catch err = center) return {};
    int radius = (*args)[1].data.ival;
    Color? color = vm.drawing_color((*args)[2]);
    if (catch err = color) return {};
    float? alpha = vm.drawing_alpha((*args)[3]);
    if (catch err = alpha) return {};
    if (radius < 0) {
        @catch(vm.draw_error("circle radius cannot be negative."));
        return {};
    }
    if (alpha > 0 && color != (Color)Palette.BLANK) {
        vm.game.graphics.queue.draw({ .kind = CIRCLE, .data.circle = { center, radius, color, alpha } });
    }
    return {};
}


//---------------------------------------------------------
fn VmValue native_text(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    String label = (*args)[0].data.sval.text;
    float x = (*args)[1].data.fval;
    float y = (*args)[2].data.fval;
    Color? color = vm.drawing_color((*args)[3]);
    if (catch err = color) return {};
    float? alpha = vm.drawing_alpha((*args)[5]);
    if (catch err = alpha) return {};
    if (!finite_coordinate(x) || !finite_coordinate(y)) {
        @catch(vm.draw_error("text position must be finite."));
        return {};
    }
    VmValue value = (*args)[4];
    TextAlign align = LEFT;
    if (value.kind == ENUM) {
        switch (value.data.eval.spelling) {
            case ":LEFT": break;
            case ":CENTER": align = CENTER;
            case ":RIGHT": align = RIGHT;
            default:
                @catch(vm.draw_error("text alignment must be :LEFT, :CENTER, or :RIGHT."));
                return {};
        }
    }
    if (!label.len || alpha == 0 || color == (Color)Palette.BLANK) return {};
    Scratch* scratch = &vm.game.scratch;
    int? address = scratch.clone_text(label);
    if (catch err = address) {
        @catch(vm.draw_error("draw text buffer is full."));
        return {};
    }
    vm.game.graphics.draw_text(address, (int)label.len, x, y, color, alpha, align);
    return {};
}
