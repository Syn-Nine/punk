module punk;
import std::io;

const long DEFAULT_HEADLESS_INSTRUCTIONS = 50_000_000;

struct TimedInput {
    int tick;
    InputAction action;
    bool down;
    InputEventKind kind;
    InputSource source;
    Vec2 position;
}


//---------------------------------------------------------
fn void? Session.launch_headless(Session* self, String path, int seed, long limit = DEFAULT_HEADLESS_INSTRUCTIONS, bool fixed_seed = true) {
    self.platform.init_headless(&self.diagnostics);
    self.diagnostics.file_path = path;
    self.platform.load_cart(&self.cart, path, seed)!;
    self.initialized = true;
    Vm* vm = &self.platform.vm;
    vm.limit_instructions = true;
    vm.instructions_remaining = limit;
    self.game.launch(&self.cart, &self.platform, fixed_seed)!;
    self.game.begin_simulation()!;
}


//---------------------------------------------------------
fn void Session.close_headless(Session* self) {
    if (self.initialized) {
        self.game.shutdown();
        self.platform.clear_sprite_resources();
        self.platform.clear_audio_clips();
        free(self.platform.resources.db.ptr);
        self.platform.vm.destroy();
    }
    self.cart.destroy();
    self.diagnostics.destroy();
}


//---------------------------------------------------------
fn void? validate_headless_inputs(Diagnostics* diagnostics, int ticks, TimedInput[] events) {
    int previous_tick = 0;
    int events_at_tick = 0;
    if (ticks < 0) {
        diagnostics.error(PLATFORM, {}, "headless tick count cannot be negative.");
        return VM_ERROR~;
    }
    foreach (event : events) {
        if (event.tick < 1 || event.tick < previous_tick || event.tick > ticks || (event.kind == ACTION && event.action == INVALID)) {
            diagnostics.error(PLATFORM, {}, "headless inputs must use valid actions and ordered ticks within the run.");
            return VM_ERROR~;
        }
        events_at_tick = event.tick == previous_tick ? events_at_tick + 1 : 1;
        if (events_at_tick > MAX_INPUT_QUEUE_COUNT) {
            diagnostics.error(PLATFORM, {}, "too many headless inputs for one tick.");
            return VM_ERROR~;
        }
        previous_tick = event.tick;
    }
}


//---------------------------------------------------------
fn void? Game.run_headless(Game* self, int ticks, TimedInput[] events = {}) {
    validate_headless_inputs(self.diagnostics, ticks, events)!;
    usz next_event = 0;
    for (long tick = 1; tick <= ticks; tick++) {
        if (self.platform.vm.control == STOP || self.platform.vm.control == QUIT) break;
        if (self.platform.vm.control == RESTART) self.begin_simulation()!;
        if (self.platform.vm.control == STOP || self.platform.vm.control == QUIT) break;
        while (next_event < events.len && events[next_event].tick == tick) {
            TimedInput event = events[next_event++];
            self.input.push({ .kind = event.kind, .action = event.action, .down = event.down,
                .source = event.source, .position = event.position });
        }
        self.step_simulation()!;
    }
}


//---------------------------------------------------------
fn VmValue*? Vm.inspect_global(Vm* self, String name) {
    int? index = self.image.global_names.get(name);
    if (catch err = index) {
        self.diagnostics.error(PLATFORM, {}, string::tformat("unknown inspectable global `%s`.", name));
        return VM_ERROR~;
    }
    VmValue* value = self.global_at(index)!;
    if (value.kind == REFERENCE) return self.resolve_reference({}, value.data.reference);
    return value;
}
