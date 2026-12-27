module punk;
import sdl3;
import std::io;
import std::io::path;

fn void write_hotkey_cart(String filename, String source) {
    File output = file::open(filename, "wb")!!;
    defer output.close()!!;
    assert(output.write((char[])source)!! == source.len);
}

fn void cart_reset_and_reload_hotkeys() @test => @pool() {
    Path temporary = path::temp_directory(tmem)!!;
    String directory = string::tformat("%s/punk-hotkeys-%d", temporary, sdl3::getPerformanceCounter());
    assert(path::mkdir(directory)!!);
    defer path::delete((Path)directory)!!;
    String filename = string::tformat("%s/cart.punk", directory);
    defer (void)file::delete(filename);

    write_hotkey_cart(filename, `game "Original"
int count = 0
int roll
@start { roll = rand(0..1000000) }
@update { count += 1 }
`);
    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    session.launch_headless(filename, 17)!!;
    int initial_roll = session.platform.vm.inspect_global("roll")!!.ival;
    session.game.run_headless(3)!!;

    write_hotkey_cart(filename, `game "Replacement"
int count = 1_00
@start { count += 5 }
@every 0.1 { count += 2 }
@update { count += 3 }
`);
    SdlEvent key = { .key = { .type = KEY_DOWN, .scancode = F9 } };
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert(session.platform.vm.inspect_global("count")!!.ival == 3);
    session.apply_action()!!;
    assert(session.platform.vm.control == RESTART);
    session.game.begin_simulation()!!;
    assert(session.cart.image.game_title == "Original");
    assert(session.platform.vm.inspect_global("count")!!.ival == 0);
    assert(session.platform.vm.inspect_global("roll")!!.ival == initial_roll);
    session.game.run_headless(2)!!;

    // Holding or releasing F8 does not reload the changed source.
    key.key.scancode = F8;
    key.key.repeat = true;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    key.key.repeat = false;
    key.key.type = KEY_UP;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert(session.action == NONE);

    key.key.type = KEY_DOWN;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert(session.cart.image.game_title == "Original");
    session.apply_action()!!;
    session.game.begin_simulation()!!;
    assert(session.cart.image.game_title == "Replacement");
    assert(session.game.timer_phases.len == 1);
    assert(session.platform.vm.inspect_global("count")!!.ival == 105);
    session.game.run_headless(1)!!;

    ProgramImage* active_image = session.cart.image;
    write_hotkey_cart(filename, "int count =\n");
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    session.apply_action()!!;
    assert(session.cart.image == active_image);
    assert(!session.diagnostics.has_errors);
    session.game.run_headless(1)!!;
    assert(session.platform.vm.inspect_global("count")!!.ival == 111);

    write_hotkey_cart(filename, "int count = false\n");
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    session.apply_action()!!;
    assert(session.cart.image == active_image);
    assert(!session.diagnostics.has_errors);

    // A failed reload leaves F8 ready to retry when the file is fixed.
    write_hotkey_cart(filename, "int count = 7\n");
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    session.apply_action()!!;
    session.game.begin_simulation()!!;
    assert(session.platform.vm.inspect_global("count")!!.ival == 7);
}

fn void unseeded_game_reseeds_on_reset_and_reload() @test => @pool() {
    Path temporary = path::temp_directory(tmem)!!;
    String directory = string::tformat("%s/punk-reseed-%d", temporary, sdl3::getPerformanceCounter());
    assert(path::mkdir(directory)!!);
    defer path::delete((Path)directory)!!;
    String filename = string::tformat("%s/cart.punk", directory);
    defer (void)file::delete(filename);
    write_hotkey_cart(filename, `int roll = rand(-2147483647 - 1..=2147483647)
@on pressed(:FIRE) { restart }
`);

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    // Give the test a known first seed while exercising the unpinned game policy.
    session.launch_headless(filename, 17, fixed_seed: false)!!;
    Vm* vm = &session.platform.vm;

    SdlScancode[*] keys = { F9, F8 };
    foreach (scancode : keys) {
        int previous_seed = vm.initial_seed;
        int previous_roll = vm.inspect_global("roll")!!.ival;
        SdlEvent key = { .key = { .type = KEY_DOWN, .scancode = scancode } };
        bool changed = false;
        for (int attempt = 0; attempt < 3 && !changed; attempt++) {
            assert(sdl_app_evt(&session, &key) == CONTINUE);
            session.apply_action()!!;
            session.game.begin_simulation()!!;
            changed = vm.initial_seed != previous_seed && vm.inspect_global("roll")!!.ival != previous_roll;
        }
        assert(changed);
    }

    int before_restart = vm.initial_seed;
    assert(!session.game.fixed_seed);
    for (int attempt = 0; attempt < 3 && vm.initial_seed == before_restart; attempt++) {
        TimedInput[*] inputs = {
            { .tick = 1, .action = FIRE, .down = false },
            { .tick = 1, .action = FIRE, .down = true },
        };
        session.game.run_headless(2, &inputs)!!;
    }
    assert(vm.initial_seed != before_restart);
}

fn void reload_rereads_imports_and_retains_active_sources_on_failure() @test => @pool() {
    Path temporary = path::temp_directory(tmem)!!;
    String directory = string::tformat("%s/punk-import-reload-%d", temporary, sdl3::getPerformanceCounter());
    assert(path::mkdir(directory)!!);
    defer path::delete((Path)directory)!!;
    String root = string::tformat("%s/cart.punk", directory);
    String dependency = string::tformat("%s/values.punk", directory);
    defer (void)file::delete(root);
    defer (void)file::delete(dependency);

    write_hotkey_cart(root, "import \"values.punk\"\nstring result = label()\n");
    String first = "fn label() -> string { return \"first\" }\n";
    String second = "fn label() -> string { return \"second\" }\n";
    write_hotkey_cart(dependency, first);

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    session.launch_headless(root, 17)!!;
    assert(session.platform.vm.inspect_global("result")!!.sval.text == "first");

    SdlEvent key = { .key = { .type = KEY_DOWN, .scancode = F8 } };
    ProgramImage* original = session.cart.image;
    write_hotkey_cart(dependency, "fn label() -> string { return missing_name }\n");
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    session.apply_action()!!;
    assert(session.cart.image == original);
    assert(session.diagnostics.source_text(1) == first);
    assert(session.platform.vm.inspect_global("result")!!.sval.text == "first");

    write_hotkey_cart(dependency, second);
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    session.apply_action()!!;
    session.game.begin_simulation()!!;
    assert(session.diagnostics.source_path(1) == dependency);
    assert(session.diagnostics.source_text(1) == second);
    assert(session.platform.vm.inspect_global("result")!!.sval.text == "second");
}
