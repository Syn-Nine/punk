module punk;
import sdl3;
import std::time::clock;

fn void? Session.apply_action(Session* self) {
    SessionAction action = self.action;
    self.action = NONE;
    switch (action) {
        case NONE: return;
        case RELOAD_CART: self.reload_cart()!;
        case RESET_GAME:
            self.game.input.process();
            self.game.input.clear_edges();
            if (self.game.fixed_seed) self.platform.vm.set_game_seed(self.platform.vm.initial_seed);
            self.platform.vm.monotonic_start = clock::now();
            self.platform.vm.control = RESTART;
            self.game.first_frame = true;
    }
}

fn void? Session.reload_cart(Session* self) => @pool() {
    Diagnostics diagnostics = { .file_path = self.diagnostics.file_path, .quiet = self.diagnostics.quiet };
    defer diagnostics.destroy();
    Cart cart = {};
    defer cart.destroy();
    Vm vm = {};
    defer vm.destroy();

    if (catch err = cart.load(&diagnostics, diagnostics.file_path)) {
        diagnostics.report();
        return;
    }
    bool fixed_seed = self.game.fixed_seed;
    int seed = fixed_seed ? self.platform.vm.initial_seed : new_game_seed();
    if (catch err = vm.init(&diagnostics, cart.image, seed)) {
        diagnostics.report();
        return;
    }

    // Compile and allocate before retiring the running game.
    diagnostics.report();
    self.diagnostics.report();
    self.diagnostics.clear();
    self.game.input.process();
    self.game.input.clear_edges();
    InputState input = self.game.input;
    self.game.shutdown();
    if (self.platform.stop_audio != null) self.platform.stop_audio(&self.platform);
    self.platform.clear_audio_clips();
    self.platform.vm.destroy();
    self.cart.destroy();
    self.diagnostics.clear_imports();
    self.diagnostics.imports = diagnostics.imports;
    diagnostics.imports = {};

    self.cart = cart;
    cart = {};
    self.cart.diagnostics = &self.diagnostics;
    self.cart.image.diagnostics = &self.diagnostics;
    self.diagnostics.file_bytes = &self.cart.file_bytes;
    self.platform.vm = vm;
    vm = {};
    self.platform.vm.diagnostics = &self.diagnostics;
    self.game.launch(&self.cart, &self.platform, fixed_seed)!;
    self.game.input = input;
    self.update_title();
}

fn void Session.update_title(Session* self) {
    if (self.platform.window == null) return;
    String title = self.cart.image.game_title;
    if (!title.len) title = "Punk Engine Demo";
    sdl3::setWindowTitle(self.platform.window, title.zstr_tcopy());
}
