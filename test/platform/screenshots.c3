module punk;
import sdl3;
import std::io;
import std::io::path;

const int SCREENSHOT_SCALE = 2;
const int SCREENSHOT_MARGIN = 40;
const int SCREENSHOT_WIDTH = SCREEN_WIDTH * SCREENSHOT_SCALE + SCREENSHOT_MARGIN * 2;
const int SCREENSHOT_HEIGHT = SCREEN_HEIGHT * SCREENSHOT_SCALE;

fn void assert_screenshot_pixel(String filename, int x, int y, Palette color) {
    SdlSurface* image = sdl3::loadPNG(filename.zstr_tcopy());
    assert(image != null);
    defer sdl3::destroySurface(image);
    assert(image.w == SCREENSHOT_WIDTH && image.h == SCREENSHOT_HEIGHT);
    char r, g, b, a;
    assert(sdl3::readSurfacePixel(image, x, y, &r, &g, &b, &a));
    assert(r == color.r && g == color.g && b == color.b && a == 255);
}

fn void screenshot_delivery() @test => @pool() {
    Path previous = path::tcwd()!!;
    String fixture = string::tformat("%s/test/platform/screenshot.punk", previous);
    Path temporary = path::temp_directory(tmem)!!;
    String directory = string::tformat("%s/punk-screenshots-%d", temporary, sdl3::getPerformanceCounter());
    assert(path::mkdir(directory)!!);
    defer path::delete((Path)directory)!!;
    path::chdir(directory)!!;
    defer path::chdir(previous)!!;
    assert(path::mkdir("blocked.png")!!);
    defer path::delete((Path)"blocked.png")!!;
    defer foreach (filename : (String[*]) {
        "start-capture.png", "draw-capture.png", "screenshot.png", "screenshot-2.png", "screenshot-3.png",
    }) (void)file::delete(filename);

    SdlSurface* screen = sdl3::createSurface(SCREENSHOT_WIDTH, SCREENSHOT_HEIGHT, RGBA8888);
    assert(screen != null);
    defer sdl3::destroySurface(screen);
    SdlRenderer* renderer = sdl3::createSoftwareRenderer(screen);
    assert(renderer != null);
    defer sdl3::destroyRenderer(renderer);
    assert(sdl3::setRenderLogicalPresentation(renderer, SCREEN_WIDTH, SCREEN_HEIGHT, LETTERBOX));
    SdlTexture* framebuffer = sdl3::createTexture(renderer, RGBA8888, TARGET, SCREEN_WIDTH, SCREEN_HEIGHT);
    assert(framebuffer != null);
    defer sdl3::destroyTexture(framebuffer);
    assert(sdl3::setTextureScaleMode(framebuffer, NEAREST));

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    Platform* platform = &session.platform;
    defer platform.screenshots.free();
    platform.diagnostics = &session.diagnostics;
    platform.renderer = renderer;
    platform.framebuffer = framebuffer;
    session.diagnostics.file_path = fixture;
    platform.load_cart(&session.cart, fixture)!!;
    session.initialized = true;
    session.game.launch(&session.cart, platform)!!;
    @pool() {
        session.game.begin_simulation()!!;
    };
    assert(!file::exists("start-capture.png"));
    session.game.dispatch_draw()!!;
    platform.flush_screenshots();
    int pixel_x = SCREENSHOT_MARGIN + (int)Palette.WHITE * SCREENSHOT_SCALE;
    int pixel_y = (int)Palette.RED * SCREENSHOT_SCALE;
    assert_screenshot_pixel("start-capture.png", pixel_x, pixel_y, Palette.WHITE);
    assert_screenshot_pixel("start-capture.png", pixel_x + 1, pixel_y + 1, Palette.WHITE);
    assert_screenshot_pixel("draw-capture.png", pixel_x + 2, pixel_y, Palette.RED);
    assert_screenshot_pixel("draw-capture.png", 0, 0, Palette.BLACK);
    assert_screenshot_pixel("draw-capture.png", SCREENSHOT_WIDTH - 1, 0, Palette.BLACK);
    VmValue* drew = platform.vm.inspect_global("drew")!!;
    assert(drew.bval && !session.diagnostics.has_errors);
    assert(platform.vm.control == QUIT);
    assert(!file::exists("unused.png"));

    // A pre-existing regular file is replaced on the first press.
    File old = file::open("screenshot.png", "wb")!!;
    old.close()!!;
    SdlEvent key = { .key = { .type = KEY_DOWN, .scancode = F12 } };
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert_screenshot_pixel("screenshot.png", pixel_x, pixel_y, Palette.WHITE);
    assert(sdl3::getRenderTarget(renderer) == framebuffer);

    // Holding the key or releasing it must not consume a filename.
    key.key.repeat = true;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    key.key.repeat = false;
    key.key.type = KEY_UP;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert(!file::exists("screenshot-1.png"));

    // An occupied name that cannot be overwritten is skipped.
    assert(path::mkdir("screenshot-1.png")!!);
    defer path::delete((Path)"screenshot-1.png")!!;
    key.key.type = KEY_DOWN;
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert_screenshot_pixel("screenshot-2.png", pixel_x, pixel_y, Palette.WHITE);
    assert(sdl_app_evt(&session, &key) == CONTINUE);
    assert_screenshot_pixel("screenshot-3.png", pixel_x, pixel_y, Palette.WHITE);
}
