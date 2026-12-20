// Compiled into the disposable performance build when drawing cases are selected.
module punk;

import sdl3;
import std::io;

struct PerfDrawSample {
    float submission;
    ulong flush_ns;
    ulong presentation_ns;
}

fn int perf_draw_cli(String[] args) {
    if (args.len < 2 || args.len > 3) return 2;
    if (catch err = perf_run_draw(args)) {
        io::fprintfn(io::stderr(), "drawing benchmark failed: %s (%s)", err, sdl3::getError());
        return 1;
    }
    return 0;
}

fn void? perf_run_draw(String[] args) => @pool() {
    int frames = args[1].to_int()!;
    if (frames <= 0) return VM_ERROR~;
    SdlSurface* screen = sdl3::createSurface(SCREEN_WIDTH, SCREEN_HEIGHT, RGBA8888);
    if (screen == null) return SDL_ERROR~;
    defer sdl3::destroySurface(screen);

    SdlRenderer* renderer = sdl3::createSoftwareRenderer(screen);
    if (renderer == null) return SDL_ERROR~;
    defer sdl3::destroyRenderer(renderer);
    SdlTexture* framebuffer = sdl3::createTexture(renderer, RGBA8888, TARGET, SCREEN_WIDTH, SCREEN_HEIGHT);
    if (framebuffer == null) return SDL_ERROR~;
    defer sdl3::destroyTexture(framebuffer);
    if (!sdl3::setTextureScaleMode(framebuffer, NEAREST) ||
        !sdl3::setTextureBlendMode(framebuffer, BLEND)) return SDL_ERROR~;

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    defer if (session.diagnostics.has_errors) io::fprintfn(io::stderr(), "%s", &session.diagnostics);
    Platform* platform = &session.platform;
    *platform = {
        .diagnostics = &session.diagnostics,
        .renderer = renderer,
        .framebuffer = framebuffer,
        .load_sprite_texture = &load_desktop_sprite,
        .release_sprite_texture = &release_desktop_sprite,
    };
    defer platform.fonts.shutdown();
    platform.fonts.init(renderer, tamzen16_fnt[..], &session.diagnostics)!;
    session.diagnostics.file_path = args[0];
    platform.load_cart(&session.cart, args[0], seed: 0)!;
    session.initialized = true;

    Vm* vm = &platform.vm;
    vm.limit_instructions = true;
    vm.instructions_remaining = DEFAULT_HEADLESS_INSTRUCTIONS;
    Game* game = &session.game;
    game.launch(&session.cart, platform)!;
    game.begin_simulation()!;
    VmValue* count = vm.inspect_global("perf_calls")!;
    if (count.kind != INT || count.data.ival <= 0) return VM_ERROR~;
    int calls = count.data.ival;
    PerfDrawSample[] samples = mem::new_array(PerfDrawSample, frames);
    defer free(samples.ptr);
    foreach (&entry : samples) {
        game.run_headless(1)!;
        game.build_draw_frame()!;
        VmValue* submission = vm.inspect_global("perf_draw_seconds")!;
        if (submission.kind != FLOAT || game.graphics.queue.length != calls + 2) return VM_ERROR~;
        entry.submission = submission.data.fval;

        ulong started = sdl3::getTicksNS();
        platform.draw(&game.graphics, &game.scratch);
        if (!sdl3::flushRenderer(renderer)) return SDL_ERROR~;
        ulong flushed = sdl3::getTicksNS();
        platform.present();
        entry.presentation_ns = sdl3::getTicksNS() - flushed;
        entry.flush_ns = flushed - started;
    }

    if (args.len == 3) {
        SdlSurface* rgb = sdl3::convertSurface(screen, RGB24);
        if (rgb == null) return SDL_ERROR~;
        defer sdl3::destroySurface(rgb);
        if (!sdl3::saveBMP(rgb, args[2].zstr_tcopy())) return SDL_ERROR~;
    }

    DString out = dstring::new(tmem);
    out.appendf("{\"calls_per_execution\":%d,\"frames\":[", calls);
    foreach (index, entry : samples) {
        if (index) out.append_char(',');
        out.appendf("[%.9g,%.9g,%.9g]", (double)entry.submission,
            (double)entry.flush_ns * 1e-9, (double)entry.presentation_ns * 1e-9);
    }
    out.append("]}");
    io::printn(out);
}
