module punk;
import sdl3;

fn void rendered_layer_modes() @test {
    SdlSurface* surface = sdl3::createSurface(LayerBlend::len, 2, RGBA32);
    assert(surface != null);
    defer sdl3::destroySurface(surface);
    SdlRenderer* renderer = sdl3::createSoftwareRenderer(surface);
    assert(renderer != null);
    defer sdl3::destroyRenderer(renderer);
    Diagnostics diagnostics = { .quiet = true };
    defer diagnostics.destroy();
    Platform platform = { .renderer = renderer, .diagnostics = &diagnostics };
    defer platform.blend_targets.destroy();

    DrawCmd[32] commands;
    Graphics graphics = { .queue.commands = &commands };
    graphics.begin_frame();
    assert(graphics.begin_pass(0, CLEAR, (Color)Palette.BLACK));
    graphics.queue.draw({ .kind = CLEAR, .data.clear = { (Color)Palette.OCEAN, 1.0f } });
    foreach (mode : LayerBlend::values) {
        graphics.draw_pixel((float)(int)mode, 0, (Color)Palette.RED, mode: mode);
    }
    graphics.draw_pixel(0, 1, (Color)Palette.RED, alpha: 0.5f, mode: MULTIPLY);
    graphics.end_pass();
    platform.draw(&graphics, null);
    assert(!diagnostics.has_errors);
    assert(sdl3::renderPresent(renderer));

    // Reference results for a RED source over an OCEAN backdrop, in enum order.
    char[3][LayerBlend::len] expected = {
        { 232, 84, 84 }, { 46, 84, 84 }, { 42, 44, 64 }, { 25, 0, 73 },
        { 232, 134, 195 }, { 236, 174, 215 }, { 255, 200, 255 }, { 255, 218, 255 },
        { 84, 93, 175 }, { 97, 112, 179 }, { 217, 88, 128 }, { 186, 50, 111 },
        { 194, 130, 151 }, { 0, 50, 111 }, { 51, 255, 255 }, { 219, 70, 70 },
        { 46, 134, 194 }, { 218, 70, 70 }, { 60, 148, 209 },
    };
    char r, g, b, a;
    foreach (x, rgb : expected) {
        assert(sdl3::readSurfacePixel(surface, (int)x, 0, &r, &g, &b, &a));
        assert(r == rgb[0] && g == rgb[1] && b == rgb[2] && a == 255, "incorrect blend at %d", x);
    }
    assert(sdl3::readSurfacePixel(surface, 0, 1, &r, &g, &b, &a));
    assert(r == 44 && g == 89 && b == 129 && a == 255);
    assert(sdl3::readSurfacePixel(surface, 1, 1, &r, &g, &b, &a));
    assert(r == 46 && g == 134 && b == 195 && a == 255);
}
