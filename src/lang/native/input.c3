module punk;

//---------------------------------------------------------
fn void Compiler.register_input_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    CallParameter[*] action = { { .type = types.type_enum, .name = "action" } };
    self.register_named_builtin("pressed", &action, types.type_bool, &native_pressed);
    self.register_named_builtin("held", &action, types.type_bool, &native_held);
    self.register_named_builtin("released", &action, types.type_bool, &native_released);
    TypeId pair = self.checker.table.list_of(types.type_int);
    self.register_named_builtin("direction", {}, pair, &native_direction);
    self.register_named_builtin("mouse_position", {}, pair, &native_mouse_position);
    self.register_named_builtin("mouse_inside", {}, types.type_bool, &native_mouse_inside);
    self.register_named_builtin("gamepad_axis", {
        { .type = types.type_enum, .name = "axis" },
    }, types.type_float, &native_gamepad_axis);
    self.register_named_builtin("gamepad_connected", {}, types.type_bool, &native_gamepad_connected);
}


//---------------------------------------------------------
fn VmValue input_flag(Vm* vm, VmValue arg, InputEdge edge) {
    String spelling = arg.data.eval.spelling;
    InputAction action = input_action((String)spelling[1..]);
    if (action == INVALID) {
        vm.diagnostics.error(VM, *vm.cursor_span, "unknown input action.");
        return { .kind = INVALID };
    }
    if (vm.game == null) return { .kind = BOOL };
    InputState* state = &vm.game.input;
    switch (edge) {
        case PRESS: return { .kind = BOOL, .data.bval = state.was_pressed(action) };
        case RELEASE: return { .kind = BOOL, .data.bval = state.was_released(action) };
        case HOLD: return { .kind = BOOL, .data.bval = state.is_held(action) };
    }
}


//---------------------------------------------------------
fn VmValue native_pressed(Vm* vm, VmValue[]* args) => input_flag(vm, (*args)[0], PRESS);
fn VmValue native_held(Vm* vm, VmValue[]* args) => input_flag(vm, (*args)[0], HOLD);
fn VmValue native_released(Vm* vm, VmValue[]* args) => input_flag(vm, (*args)[0], RELEASE);


//---------------------------------------------------------
fn VmValue input_pair(Vm* vm, int x, int y) {
    return new_list_value(vm.image.list_result_type(INT), {
        { .kind = INT, .data.ival = x }, { .kind = INT, .data.ival = y },
    });
}


//---------------------------------------------------------
fn VmValue native_direction(Vm* vm, VmValue[]* args) {
    if (vm.game == null) return input_pair(vm, 0, 0);
    InputState* state = &vm.game.input;
    int x = (int)state.is_held(RIGHT) - (int)state.is_held(LEFT);
    int y = x != 0 ? 0 : (int)state.is_held(DOWN) - (int)state.is_held(UP);
    return input_pair(vm, x, y);
}


//---------------------------------------------------------
fn VmValue native_mouse_position(Vm* vm, VmValue[]* args) {
    if (vm.game == null || !vm.game.input.pointer_inside) return input_pair(vm, -1, -1);
    Vec2 point = vm.game.input.pointer;
    return input_pair(vm, (int)point.x, (int)point.y);
}


//---------------------------------------------------------
fn VmValue native_mouse_inside(Vm* vm, VmValue[]* args) =>
    { .kind = BOOL, .data.bval = vm.game != null && vm.game.input.pointer_inside };


//---------------------------------------------------------
fn VmValue native_gamepad_axis(Vm* vm, VmValue[]* args) {
    String axis = (*args)[0].data.eval.spelling;
    if (axis != ":X" && axis != ":Y") {
        vm.diagnostics.error(VM, *vm.cursor_span, "gamepad axis must be :X or :Y.");
        return { .kind = INVALID };
    }
    Vec2 position = vm.game == null ? (Vec2){} : vm.game.input.axes;
    return { .kind = FLOAT, .data.fval = axis == ":X" ? position.x : position.y };
}


//---------------------------------------------------------
fn VmValue native_gamepad_connected(Vm* vm, VmValue[]* args) =>
    { .kind = BOOL, .data.bval = vm.game != null && vm.game.input.pad_connected };
