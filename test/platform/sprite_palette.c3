module punk;
import sdl3;
import std::io;
import std::io::path;

fn void sprite_load_clamps_rgb_and_preserves_alpha() @test => @pool() {
    Path temporary = path::temp_directory(tmem)!!;
    String directory = string::tformat("%s/punk-sprite-palette-%d", temporary, sdl3::getPerformanceCounter());
    assert(path::mkdir(directory)!!);
    defer path::delete((Path)directory)!!;
    String atlas_path = string::tformat("%s/atlas.png", directory);
    String game_path = string::tformat("%s/sprite.punk", directory);
    defer (void)file::delete(atlas_path);
    defer (void)file::delete(game_path);

    // Start in a different byte order from the RGBA32 used during matching.
    SdlSurface* atlas = sdl3::createSurface(3, 2, ARGB8888);
    assert(atlas != null);
    defer sdl3::destroySurface(atlas);
    assert(sdl3::writeSurfacePixel(atlas, 0, 0, 104, 199, 59, 73)); // Exact LIME.
    assert(sdl3::writeSurfacePixel(atlas, 1, 0, 150, 0, 210, 155)); // Lab selects COBALT, RGB selects VIOLET.
    assert(sdl3::writeSurfacePixel(atlas, 2, 0, 255, 0, 255, 255)); // BLANK RGB, opaque.
    assert(sdl3::writeSurfacePixel(atlas, 0, 1, 150, 0, 210, 0));   // Cached match, transparent.
    assert(sdl3::writeSurfacePixel(atlas, 1, 1, 0, 0, 0, 255));     // Exact BLACK, cache key zero edge.
    assert(sdl3::writeSurfacePixel(atlas, 2, 1, 255, 0, 0, 255));   // Lab selects RED.
    assert(sdl3::savePNG(atlas, atlas_path.zstr_tcopy()));

    String source = `int atlas = sprite::load("atlas.png")
@draw {
    sprite::draw(atlas, [0, 0], color = RED, width = 6, height = 4)
    sprite::draw(atlas, [6, 0])
    rectangle([6, 2], [3, 2], OCEAN)
    sprite::draw(atlas, [6, 2], mode = :MULTIPLY)
}
`;
    File script = file::open(game_path, "wb")!!;
    assert(script.write((char[])source)!! == source.len);
    script.close()!!;

    SdlSurface* output = sdl3::createSurface(9, 4, RGBA32);
    assert(output != null);
    defer sdl3::destroySurface(output);
    SdlRenderer* renderer = sdl3::createSoftwareRenderer(output);
    assert(renderer != null);
    defer sdl3::destroyRenderer(renderer);

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    Platform* platform = &session.platform;
    defer platform.blend_targets.destroy();
    platform.init_headless(&session.diagnostics);
    platform.renderer = renderer;
    platform.load_sprite_texture = &load_desktop_sprite;
    platform.release_sprite_texture = &release_desktop_sprite;
    session.diagnostics.file_path = game_path;
    platform.load_cart(&session.cart, game_path, 17)!!;
    session.initialized = true;
    session.game.launch(&session.cart, platform)!!;
    session.game.begin_simulation()!!;
    int handle = platform.vm.inspect_global("atlas")!!.ival;

    // Copy the texture without blending so the stored alpha can be read back.
    SdlTexture* texture = platform.resources.db[handle].data.texture.ptr;
    assert(sdl3::setTextureBlendMode(texture, NONE));
    SdlFRect dst = { 0, 0, 3, 2 };
    assert(sdl3::renderTexture(renderer, texture, null, &dst));
    assert(sdl3::renderPresent(renderer));
    Palette[*] expected = { LIME, COBALT, PINK, COBALT, BLACK, RED };
    char[*] alpha = { 73, 155, 255, 0, 255, 255 };
    foreach (index, color : expected) {
        char r, g, b, a;
        assert(sdl3::readSurfacePixel(output, (int)index % 3, (int)index / 3, &r, &g, &b, &a));
        assert(r == color.r && g == color.g && b == color.b && a == alpha[index]);
    }

    // The scaled copy uses nearest sampling and keeps its tint local to the draw.
    assert(sdl3::setTextureBlendMode(texture, BLEND));
    session.game.build_draw_frame()!!;
    platform.draw(&session.game.graphics, &session.game.scratch);
    assert(sdl3::renderPresent(renderer));
    char r, g, b, a;
    for (int x = 4; x <= 5; x++) {
        assert(sdl3::readSurfacePixel(output, x, 1, &r, &g, &b, &a));
        assert(r == 186 && g == 28 && b == 57 && a == 255);
    }
    assert(sdl3::readSurfacePixel(output, 5, 3, &r, &g, &b, &a));
    assert(r == 211 && g == 27 && b == 27 && a == 255);
    assert(sdl3::readSurfacePixel(output, 8, 0, &r, &g, &b, &a));
    Palette pink = PINK;
    assert(r == pink.r && g == pink.g && b == pink.b && a == 255);
    assert(sdl3::readSurfacePixel(output, 7, 2, &r, &g, &b, &a));
    assert(r == 22 && g == 71 && b == 157 && a == 255);
    assert(sdl3::readSurfacePixel(output, 8, 2, &r, &g, &b, &a));
    assert(r == 37 && g == 46 && b == 133 && a == 255);
    assert(sdl3::readSurfacePixel(output, 6, 3, &r, &g, &b, &a));
    assert(r == 46 && g == 134 && b == 195 && a == 255);
}
