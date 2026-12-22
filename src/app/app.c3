//---------------------------------------------------------
// entry point for desktop platform
//---------------------------------------------------------
module punk;
import sdl3;
import std::io;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

enum SessionAction {
    NONE,
    RELOAD_CART,
    RESET_GAME,
}

// session owns the game, game cart, and platform
struct Session {
    Game game;
    Cart cart;
    Platform platform;
    Diagnostics diagnostics;
    bool initialized;
    SessionAction action;
    SdlGamepad* gamepad;
    SdlJoystickID gamepad_id;
    Vec2 gamepad_axis;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

// SDL application entry
//---------------------------------------------------------
fn int main(String[] argv) {
    if (argv.len > 1 && argv[1] == "run") {
        foreach (arg : argv[2..]) {
            if (arg == "--headless") return run_headless_cli(argv[2..]);
        }
        if (argv.len != 3) {
            io::fprintfn(io::stderr(), "usage: punk run FILE, or punk run FILE --headless --ticks N.");
            return 2;
        }
    }

    if (2 == argv.len) {
        if (argv[1] == "test-lang") {
            return testing::lang::run_lang_tests();
        }
        else if (argv[1] == "test-symbols") {
            return testing::compiler::run_symbol_tests();
        }
    }

    if (argv.len > 1) {
        String path = argv[1] == "run" ? argv[2] : argv[1];
        String error = game_path_error(path);
        if (error.len) {
            io::fprintfn(io::stderr(), "%s", error);
            return 1;
        }
    }
    ZString[] native_args = mem::new_array(ZString, argv.len + 1);
    defer free(native_args.ptr);
    foreach (index, arg : argv) native_args[index] = arg.zstr_copy(mem);
    defer foreach (arg : native_args[:argv.len]) free((void*)arg);
    return sdl3::enterAppMainCallbacks(argv.len, native_args.ptr, &sdl_app_init, &sdl_app_iter, &sdl_app_evt, &sdl_app_quit);
}


// initialize SDL, open the window, prepare the renderer
//---------------------------------------------------------
fn SdlAppResult sdl_app_init(void** appstate, int argc, ZString* argv) {
    
    Session* session = mem::new(Session);
    *appstate = session;
    *session = {};

    session.diagnostics.info("Launching Punk");
    
    // initialize the SDL session and launch the game
    if (catch err = session.init(argc, argv)) return FAILURE;
    session.initialized = true;
    
    return CONTINUE;
}


// SDL iteration callaback
//---------------------------------------------------------
fn SdlAppResult sdl_app_iter(void* appstate) {
    Session* session = appstate;

    if (catch err = session.apply_action()) return FAILURE;
    if (catch err = session.game.frame()) return FAILURE;
    session.platform.flush_screenshots();
    if (session.platform.vm.control == QUIT) return SUCCESS;
    
    session.platform.present();

    if (session.diagnostics.has_errors) return FAILURE;
    
    return CONTINUE;
}


// SDL event callback
//---------------------------------------------------------
fn SdlAppResult sdl_app_evt(void* appstate, SdlEvent* event) {
    Session* session = appstate;
    InputState* input = &session.game.input;

    switch (event.type) {
        case QUIT: return SUCCESS;
        case WINDOW_FOCUS_LOST:
            session.gamepad_axis = {};
            input.push({ .kind = FOCUS_LOST });

        case MOUSE_MOTION:
            session.queue_pointer(event.motion.x, event.motion.y);
        case WINDOW_MOUSE_LEAVE:
            input.push({ .kind = POINTER, .position = { -1, -1 } });
        case MOUSE_BUTTON_DOWN:
        case MOUSE_BUTTON_UP:
            session.queue_pointer(event.button.x, event.button.y);
            InputAction button = event.button.button == 1 ? MOUSE_LEFT : event.button.button == 3 ? MOUSE_RIGHT : INVALID;
            if (button != INVALID) input.push({ .kind = ACTION, .action = button, .source = MOUSE,
                .down = event.type == MOUSE_BUTTON_DOWN });
        case GAMEPAD_ADDED:
            if (session.gamepad == null) {
                session.gamepad = sdl3::openGamepad(event.gdevice.which);
                if (session.gamepad != null) {
                    session.gamepad_id = event.gdevice.which;
                    input.push({ .kind = PAD_CONNECTION, .down = true });
                }
            }
        case GAMEPAD_REMOVED:
            if (session.gamepad != null && session.gamepad_id == event.gdevice.which) {
                sdl3::closeGamepad(session.gamepad);
                session.gamepad = null;
                session.gamepad_axis = {};
                input.push({ .kind = PAD_CONNECTION });
            }
        case GAMEPAD_AXIS_MOTION:
            if (session.gamepad == null || session.gamepad_id != event.gaxis.which) break;
            short raw = event.gaxis.value;
            float value = raw < 0 ? raw / 32768.0f : raw / 32767.0f;
            switch ((SdlGamepadAxis)event.gaxis.axis) {
                case LEFTX: session.gamepad_axis.x = value;
                case LEFTY: session.gamepad_axis.y = value;
                default: break;
            }
            input.push({ .kind = PAD_AXIS, .position = session.gamepad_axis });
        case GAMEPAD_BUTTON_DOWN:
        case GAMEPAD_BUTTON_UP:
            if (session.gamepad == null || session.gamepad_id != event.gbutton.which) break;
            InputAction action = INVALID;
            switch ((SdlGamepadButton)event.gbutton.button) {
                case DPAD_UP: action = UP;
                case DPAD_DOWN: action = DOWN;
                case DPAD_LEFT: action = LEFT;
                case DPAD_RIGHT: action = RIGHT;
                case SOUTH: action = FIRE;
                case START: action = START;
                default: break;
            }
            if (action != INVALID) input.push({ .kind = ACTION, .action = action, .source = GAMEPAD,
                .down = event.type == GAMEPAD_BUTTON_DOWN });

        case KEY_DOWN:
            $if !$feat(EMSCRIPTEN):
                if (event.key.scancode == ESCAPE) return SUCCESS;
                if (event.key.scancode == F8 || event.key.scancode == F9) {
                    if (!event.key.repeat) {
                        session.action = event.key.scancode == F8 ? RELOAD_CART : RESET_GAME;
                    }
                    break;
                }
            $endif
            if (event.key.scancode == F12) {
                if (!event.key.repeat) session.platform.save_numbered_screenshot();
                break;
            }
            nextcase;
            // fall-through
        case KEY_UP:
            if (event.key.repeat) break;
            
            InputAction action = INVALID;
            switch (event.key.scancode) {
                case UP:     action = UP;
                case DOWN:     action = DOWN;
                case LEFT:     action = LEFT;
                case RIGHT: action = RIGHT;
                case SPACE: action = FIRE;
                case RETURN: action = START;
            }
            if (action == INVALID) break;

            InputEvent evt = {
                .kind = ACTION,
                .action = action,
                .down = event.type == KEY_DOWN,
            };

            input.push(evt);

    }

    return CONTINUE;
}


fn void Session.queue_pointer(Session* self, float x, float y) {
    Vec2 logical = { -1, -1 };
    if (!sdl3::renderCoordinatesFromWindow(self.platform.renderer, x, y, &logical.x, &logical.y)) {
        logical = { -1, -1 };
    }
    self.game.input.push({ .kind = POINTER, .position = logical });
}


// SDL quit callback
//---------------------------------------------------------
fn void sdl_app_quit(void* appstate, SdlAppResult result) {
    if (appstate != null) {
        Session* session = appstate;
        session.shutdown();
        free(session);
    }
}


// initialize the SDL game session and launch the game
//---------------------------------------------------------
fn void? Session.init(Session* self, int argc, ZString* argv) {
    self.diagnostics.info("Initializing Session");
    
    self.platform.init(&self.diagnostics)!;

    String path = "./examples/game.punk";
    if (argc > 1) {
        String first = argv[1].str_view();
        int index = first == "run" ? 2 : 1;
        if (argc > index) path = argv[index].str_view();
    }
    // SDL can return from main before the first frame on the web.
    self.diagnostics.file_path = path.copy(mem);
    self.platform.load_cart(&self.cart, path)!;
    self.update_title();

    self.game.launch(&self.cart, &self.platform)!;
}


// shut down the SDL game session
//---------------------------------------------------------
fn void Session.shutdown(Session* self) {
    self.diagnostics.info("Shutting Down Punk");

    if (self.gamepad != null) sdl3::closeGamepad(self.gamepad);
    if (self.platform.diagnostics != null) self.platform.shutdown();
    if (self.initialized) self.game.shutdown();

    self.diagnostics.report();
    free(self.diagnostics.file_path.ptr);
    self.diagnostics.destroy();
    self.cart.destroy();
}

