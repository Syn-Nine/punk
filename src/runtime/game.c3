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
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


// launch the compiled game
//---------------------------------------------------------
fn void? Game.launch(Game* self, Cart* cart, Platform* platform) {
    platform.diagnostics.info("Launching Game");
    *self = {
        .cart = cart,
        .platform = platform,
        .diagnostics = platform.diagnostics,
        .first_frame = true,
    };
    self.timer_phases = mem::new_array(long, (sz)platform.vm.image.timers.len());
    if (platform.headless) return;
    self.scratch.bytes = mem::new_array(char, MAX_SCRATCH_BYTES);
    self.graphics.queue.commands = mem::new_array(DrawCmd, MAX_DRAW_QUEUE_SIZE);
    self.platform.resources.db = mem::new_array(Resource, MAX_RESOURCE_COUNT);
}


// platform requests a game step
//---------------------------------------------------------
fn void? Game.frame(Game* self) {
    if (self.first_frame) {
        self.platform.first_frame();
        self.first_frame = false;
        self.platform.load_png("./examples/sprites.png")!;
        self.begin_simulation()!;
    } else if (self.platform.vm.restart_requested) {
        self.begin_simulation()!;
    }
    if (self.platform.vm.restart_requested) return;
    long delta_ns = self.platform.delta_ticks_ns();
    
    // determine how many simulation steps to perform
    int steps = self.clock.advance(delta_ns);
    
    for (int step = 0; step < steps; step++) {
        self.step_simulation()!;
        if (self.platform.vm.restart_requested) return;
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
    if (vm.restart_requested) {
        // This tick was skipped, but its events still update physical held state.
        self.input.clear_edges();
        return;
    }
    if (vm.simulation_ticks == int::max) {
        self.diagnostics.error(VM, {}, "simulation tick count is out of range.");
        return VM_ERROR~;
    }
    self.dispatch_bindings()!;
    if (vm.restart_requested) return;
    vm.dispatch_game_handler(UPDATE)!;
    if (self.diagnostics.has_errors) return VM_ERROR~;
    if (vm.restart_requested) return;
    self.dispatch_timers()!;
    if (!vm.restart_requested) vm.simulation_ticks++;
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
        if (vm.restart_requested) return;
    }
}


// run game draw block
//---------------------------------------------------------
fn void? Game.dispatch_draw(Game* self) => @pool() {
    self.platform.vm.dispatch_game_handler(DRAW)!;
    if (self.diagnostics.has_errors) return VM_ERROR~;
    Graphics* graphics = &self.graphics;
    graphics.begin_frame();
    
    if (graphics.begin_pass((TargetId)0, CLEAR, (Color)Palette.BLACK)) {
        graphics.draw_line(319.0, 0.0, 0.0, 179.0, (Color)Palette.RED, 128);

        graphics.draw_pixel(100.0, 100.0, (Color)Palette.GREEN, 128);

        graphics.draw_rect(20.0, 50.0, 30.0, 50.0, (Color)Palette.WHITE, 128);
        graphics.draw_rect(30.0, 70.0, 30.0, 40.0, (Color)Palette.BRICK, 192);
        
        String text = "test2";
        int addr = self.scratch.clone_text(text);
        int length = text.len;
        graphics.draw_text(addr, length, 0.0, 0.0, (Color)Palette.MINT, 192);

        for (int y = 0; y < 8; y++) {
            for (int x = 0; x < 8; x++) {
                Color c = (char)(y * 8 + x);
                float x0 = (float)(100 + x * 16);
                float y0 = (float)(10 + y * 16);
                graphics.draw_rect(x0, y0, (float)16, (float)16, c);
                text = string::tformat("%d", c);
                addr = self.scratch.clone_text(text);
                length = text.len;
                if (x < 4 || c == 63) {
                    graphics.draw_text(addr, length, x0, y0, (Color)Palette.WHITE);
                } else {
                    graphics.draw_text(addr, length, x0, y0, (Color)Palette.BLACK);
                }
            }
        }

        graphics.draw_sprite((TextureId)0, 0.0, 148.0);
    }
    graphics.end_pass();
    self.platform.draw(graphics, &self.scratch);

}


// Advance each timer once per fixed step, coalescing periods shorter than dt.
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
        if (vm.restart_requested) return;
    }
}
