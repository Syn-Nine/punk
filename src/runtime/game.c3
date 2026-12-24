//---------------------------------------------------------
// cross platform game runtime environment
//---------------------------------------------------------
module punk;
import std::io;

//---------------------------------------------------------
// CONSTANTS
//---------------------------------------------------------

const MAX_SCRATCH_BYTES = 64 * 1024;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct Game {
    Cart* cart;
    Platform* platform;
    Diagnostics* diagnostics;
    InputState input;
    GameClock clock;
    long[] timer_phases;
    Graphics graphics;
    Scratch scratch;
    bool first_frame;
    bool fixed_seed;
    bool drawing;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


// launch the compiled game
//---------------------------------------------------------
fn void? Game.launch(Game* self, Cart* cart, Platform* platform, bool fixed_seed = false) {
    platform.diagnostics.info("Launching Game");
    *self = {
        .cart = cart,
        .platform = platform,
        .diagnostics = platform.diagnostics,
        .first_frame = true,
        .fixed_seed = fixed_seed,
    };
    self.timer_phases = mem::new_array(long, (sz)platform.vm.image.timers.len());
    platform.vm.game = self;
}


// platform requests a game step
//---------------------------------------------------------
fn void? Game.frame(Game* self) {
    if (self.first_frame) {
        self.platform.first_frame();
        self.first_frame = false;
        self.begin_simulation()!;
    } else if (self.platform.vm.control == RESTART) {
        self.begin_simulation()!;
    }
    if (self.platform.vm.control != RUNNING) return;
    long delta_ns = self.platform.delta_ticks_ns();
    
    // determine how many simulation steps to perform
    int steps = self.clock.advance(delta_ns);
    
    for (int step = 0; step < steps; step++) {
        self.step_simulation()!;
        if (self.platform.vm.control != RUNNING) return;
    }

    self.dispatch_draw()!;
}


// release the game resources
//---------------------------------------------------------
fn void Game.shutdown(Game* self) {
    self.diagnostics.info("Shutting Down Game");
    free(self.timer_phases.ptr);
    free(self.scratch.bytes.ptr);
    free(self.graphics.queue.commands.ptr);
}



// Initialize game-owned state and reset the simulation timeline.
//---------------------------------------------------------
fn void? Game.begin_simulation(Game* self) {
    Vm* vm = &self.platform.vm;
    if (vm.control == RESTART && !self.fixed_seed) vm.set_game_seed(new_game_seed());
    self.platform.clear_sprite_resources();
    if (self.platform.stop_audio != null) self.platform.stop_audio(self.platform);
    vm.simulation_ticks = 0;
    foreach (&phase : self.timer_phases) *phase = 0;
    self.clock.accumulator_ns = 0;
    vm.initialize_game()!;
    if (self.diagnostics.has_errors) return VM_ERROR~;
}


//---------------------------------------------------------
fn void? Game.step_simulation(Game* self) {
    Vm* vm = &self.platform.vm;
    self.input.process();
    if (vm.control != RUNNING) {
        // This tick was skipped, but its events still update physical held state.
        self.input.clear_edges();
        return;
    }
    if (vm.simulation_ticks == int::max) {
        self.diagnostics.error(VM, {}, "simulation tick count is out of range.");
        return VM_ERROR~;
    }
    self.dispatch_bindings()!;
    if (vm.control != RUNNING) return;
    vm.dispatch_game_handler(UPDATE)!;
    if (self.diagnostics.has_errors) return VM_ERROR~;
    if (vm.control != RUNNING) return;
    self.dispatch_timers()!;
    if (vm.control == RUNNING) vm.simulation_ticks++;
}


//---------------------------------------------------------
fn void? Game.dispatch_bindings(Game* self) {
    Vm* vm = &self.platform.vm;
    foreach (binding : vm.image.bindings) {
        bool active;
        switch (binding.edge) {
            case PRESS: active = self.input.was_pressed(binding.action);
            case RELEASE: active = self.input.was_released(binding.action);
            case HOLD: active = self.input.is_held(binding.action);
        }
        if (!active) continue;
        vm.run_root(binding.function)!;
        if (self.diagnostics.has_errors) return VM_ERROR~;
        if (vm.control != RUNNING) return;
    }
}


// run game draw block
//---------------------------------------------------------
fn void? Game.build_draw_frame(Game* self) {
    if (self.platform.vm.control != RUNNING) return;
    if (self.graphics.queue.commands.ptr == null) {
        self.graphics.queue.commands = mem::new_array(DrawCmd, MAX_DRAW_QUEUE_SIZE);
        self.scratch.bytes = mem::new_array(char, MAX_SCRATCH_BYTES);
    }
    self.scratch.cursor = 0;
    self.graphics.begin_frame();
    self.graphics.begin_pass(0, CLEAR, (Color)Palette.BLACK);
    self.drawing = true;
    defer self.drawing = false;
    self.platform.vm.dispatch_game_handler(DRAW)!;
    if (self.diagnostics.has_errors) return VM_ERROR~;
    self.graphics.end_pass();
    if (self.graphics.queue.failed) {
        self.diagnostics.error(VM, {}, "draw command queue is full.");
        return VM_ERROR~;
    }
}

fn void? Game.dispatch_draw(Game* self) => @pool() {
    self.build_draw_frame()!;
    self.platform.submit_frame(&self.graphics, &self.scratch, self.platform.vm.control == QUIT);
}


//// Advance each timer once per fixed step, coalescing periods shorter than dt.
//---------------------------------------------------------
fn void? Game.dispatch_timers(Game* self) {
    Vm* vm = &self.platform.vm;
    foreach (index, timer : vm.image.timers) {
        long* phase = &self.timer_phases[index];
        long until_due = timer.period_ns - *phase;
        if (until_due > CLOCK_STEP_NS) {
            *phase += CLOCK_STEP_NS;
            continue;
        }
        *phase = (CLOCK_STEP_NS - until_due) % timer.period_ns;
        vm.run_root(timer.function)!;
        if (self.diagnostics.has_errors) return VM_ERROR~;
        if (vm.control != RUNNING) return;
    }
}
