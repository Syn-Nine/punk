//---------------------------------------------------------
// desktop platform utilities
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;
import sdl3;
import std::math;


//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

enum RscKind : char {
    TEXTURE,
}


//---------------------------------------------------------
// CONSTANTS
//---------------------------------------------------------

const int MAX_SCRIPT_BYTES = 256 * 1024; // 256KiB package code size limit
const int MAX_FILE_BYTES = 1024 * 1024; // 1MiB size limit for any file
const int MAX_PACKAGE_ZIP_BYTES = 64 * 1024 * 1024; // 64MiB size limit for entire package zip
const int MAX_RESOURCE_COUNT = 1024;

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct RscTexture {
    SdlTexture* ptr;
    int width;
    int height;
    int frame_width;
    int frame_height;
}

union RscData {
    RscTexture texture;
}

struct Resource {
    RscKind kind;
    RscData data;
}

struct Resources {
    Resource[] db;
    int count;
}

alias SpriteTextureLoader = fn void?(Platform*, String, RscTexture*, SourceSpan);
alias SpriteTextureReleaser = fn void(RscTexture*);

alias AudioClipPlayer = fn void?(Platform*, AudioClip*, SourceSpan);
alias AudioStopper = fn void(Platform*);

struct Platform {
    SdlWindow* window;
    SdlRenderer* renderer;
    SdlTexture* framebuffer;
    BlendTargets blend_targets;
    Diagnostics* diagnostics;
    Vm vm;
    Resources resources;
    List{AudioClip} audio_clips;
    int audio_samples;
    SdlAudioDeviceID audio_device;
    SdlAudioStream*[MAX_AUDIO_VOICES] audio_voices;
    AudioClipPlayer play_audio_clip;
    AudioStopper stop_audio;
    Fonts fonts;
    long prev_ticks;
    bool headless;
    List{String} screenshots;
    ulong screenshot_index;
    SpriteTextureLoader load_sprite_texture;
    SpriteTextureReleaser release_sprite_texture;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

// push resource into database
//---------------------------------------------------------
fn int? Resources.push(Resources* self, Resource rsc) {
    // the loader reports this fault with the resource path.
    if (self.count >= MAX_RESOURCE_COUNT) return RSC_ERROR~;
    self.db[self.count] = rsc;
    self.count++;
    return self.count - 1;
}


// number of nanoseconds passed since last call
//---------------------------------------------------------
fn long Platform.delta_ticks_ns(Platform* self) {
    long prev = self.prev_ticks;
    long now = (long)sdl3::getTicksNS();
    self.prev_ticks = now;
    return now - prev;
}



fn void Platform.submit_frame(Platform* self, Graphics* graphics, Scratch* scratch, bool quitting) {
    if (quitting && self.screenshots.is_empty()) return;
    self.draw(graphics, scratch);
}


// convert graphics queue into native drawing commands
//---------------------------------------------------------
fn void Platform.draw(Platform* self, Graphics* graphics, Scratch* scratch) {
    if (graphics.queue.failed || graphics.queue.length == 0) return;
    if (graphics.queue.commands[0].kind != BEGIN_PASS) return;
    
    SdlRenderer* renderer = self.renderer;
    DrawQueue* q = &graphics.queue;
    for (int i = 0; i < graphics.queue.length; i++) {
        DrawCmd* cmd = &q.commands[i];
        if (cmd.kind == BEGIN_PASS && cmd.data.pass.target == (TargetId)0) {
            sdl3::setRenderTarget(renderer, self.framebuffer);
            sdl3::setRenderDrawBlendMode(renderer, BLEND);
            if (cmd.data.pass.load == CLEAR) {
                sdl3::setRenderDrawColor(renderer, 0, 0, 0, 255);
                sdl3::renderClear(renderer);
            }
        } else if (cmd.mode == NORMAL) {
            self.draw_command(cmd, scratch);
        } else if (!self.draw_blended(cmd, scratch)) {
            self.diagnostics.report_platform_sdl_error("composite a drawing command", sdl3::getError());
            return;
        }
    }
}

fn void Platform.draw_command(Platform* self, DrawCmd* cmd, Scratch* scratch) {
    SdlRenderer* renderer = self.renderer;
    switch (cmd.kind) {
        case LINE:
            LineCmd* data = &cmd.data.line;
            self.set_draw_color(data.color, data.alpha);
            sdl3::renderLine(renderer, data.from.x, data.from.y, data.to.x, data.to.y);

        case PIXEL:
            PixelCmd* data = &cmd.data.pixel;
            self.set_draw_color(data.color, data.alpha);
            sdl3::renderPoint(renderer, data.pos.x, data.pos.y);

        case RECT:
            RectCmd* data = &cmd.data.rect;
            self.set_draw_color(data.color, data.alpha);
            SdlFRect rect = { data.bounds.x, data.bounds.y, data.bounds.w, data.bounds.h };
            sdl3::renderFillRect(renderer, &rect);

        case CLEAR:
            ClearCmd clear = cmd.data.clear;
            self.set_draw_color(clear.color, clear.alpha);
            sdl3::renderClear(renderer);
        case CIRCLE:
            self.draw_circle(cmd.data.circle);
        case SPRITE:
            SpriteCmd data = cmd.data.sprite;
            RscTexture* texture = &self.resources.db[data.texture].data.texture;
            SdlFRect src = { data.src.x, data.src.y, data.src.w, data.src.h };
            SdlFRect dst = { data.dst.x, data.dst.y, data.dst.w, data.dst.h };
            self.set_draw_color(data.color, data.alpha);
            Palette tint = (Palette)data.color;
            sdl3::setTextureColorMod(texture.ptr, tint.r, tint.g, tint.b);
            sdl3::setTextureAlphaMod(texture.ptr, (char)math::round(data.alpha * tint.a));
            if (cmd.mode != NORMAL) sdl3::setTextureBlendMode(texture.ptr, NONE);
            defer if (cmd.mode != NORMAL) sdl3::setTextureBlendMode(texture.ptr, BLEND);
            if (data.flip_x) {
                sdl3::renderTextureRotated(renderer, texture.ptr, &src, &dst, 0.0, null, { .horizontal = true });
            } else {
                sdl3::renderTexture(renderer, texture.ptr, &src, &dst);
            }

        case TEXT:
            TextCmd* data = &cmd.data.text;
            Palette pal = (Palette)(data.color % 64);
            char alpha = (char)math::round(data.alpha * pal.a);
            self.fonts.draw_text_rgba(scratch, data.addr, data.length, data.pos.x, data.pos.y, pal.r, pal.g, pal.b, alpha, data.align);

        default: break;
    }
}


//---------------------------------------------------------
fn void Platform.draw_circle(Platform* self, CircleCmd circle) {
    self.set_draw_color(circle.color, circle.alpha);
    if (!circle.radius) {
        if (circle.center.x < 0 || circle.center.x >= SCREEN_WIDTH ||
            circle.center.y < 0 || circle.center.y >= SCREEN_HEIGHT) return;
        sdl3::renderPoint(self.renderer, circle.center.x, circle.center.y);
        return;
    }

    // Test pixel centers and trim tangent tips so each cardinal edge is flat.
    double radius = (double)circle.radius;
    double radius_squared = radius * radius;
    double edge = radius > 1.0 ? math::sqrt(radius_squared - 1.0) : radius;
    double cx = (double)circle.center.x - 0.5;
    double cy = (double)circle.center.y - 0.5;
    double top = math::max(0.0, math::ceil(cy - edge));
    double bottom = math::min((double)SCREEN_HEIGHT - 1.0, math::floor(cy + edge));
    if (top > bottom) return;
    for (int y = (int)top; y <= (int)bottom; y++) {
        double dy = (double)y - cy;
        double width = math::min(edge, math::sqrt(math::max(0.0, radius_squared - dy * dy)));
        double left = math::max(0.0, math::ceil(cx - width));
        double right = math::min((double)SCREEN_WIDTH - 1.0, math::floor(cx + width));
        if (left <= right) {
            SdlFRect span = { (float)left, (float)y, (float)(right - left + 1), 1.0f };
            sdl3::renderFillRect(self.renderer, &span);
        }
    }
}


// platform state that must be initialized on the first game frame
//---------------------------------------------------------
fn void Platform.first_frame(Platform* self) {
    self.prev_ticks = (long)sdl3::getTicksNS();
}


// initialize the SDL platform
//---------------------------------------------------------
fn void? Platform.init(Platform* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
    self.diagnostics.info("Initializing SDL Platform");
    self.load_sprite_texture = &load_desktop_sprite;
    self.release_sprite_texture = &release_desktop_sprite;
    self.play_audio_clip = &play_sdl_audio;
    self.stop_audio = &stop_sdl_audio;
    
    if (!sdl3::init({ .video = true, .gamepad = true })) {
        self.diagnostics.report_platform_failed_to_init_sdl(sdl3::getError());
        return SDL_ERROR~;
    }

    if (!sdl3::createWindowAndRenderer(
        "Punk Engine Demo",
        SCREEN_WIDTH * 4,
        SCREEN_HEIGHT * 4,
        { .resizable = true },
        &self.window,
        &self.renderer
    )) {
        self.diagnostics.report_platform_sdl_error("create the window and renderer", sdl3::getError());
        return SDL_ERROR~;
    }

    $if !$feat(EMSCRIPTEN):
        sdl3::setWindowPosition(self.window, (int)sdl3::windowpos_centered(), (int)sdl3::windowpos_centered());
    $endif
    sdl3::setRenderLogicalPresentation(self.renderer, SCREEN_WIDTH, SCREEN_HEIGHT, LETTERBOX);
    sdl3::setRenderVSync(self.renderer, (SdlRendererVSync)1);

    self.framebuffer = sdl3::createTexture(self.renderer, RGBA8888, TARGET, SCREEN_WIDTH, SCREEN_HEIGHT);
    if (self.framebuffer == null || !sdl3::setTextureScaleMode(self.framebuffer, NEAREST) ||
        !sdl3::setTextureBlendMode(self.framebuffer, BLEND)) {
        self.diagnostics.report_platform_sdl_error("initialize the framebuffer", sdl3::getError());
        return SDL_ERROR~;
    }

    // A capture requested before the first draw has a defined black framebuffer.
    if (!sdl3::setRenderTarget(self.renderer, self.framebuffer) ||
        !sdl3::setRenderDrawColor(self.renderer, 0, 0, 0, 255) ||
        !sdl3::renderClear(self.renderer) ||
        !sdl3::setRenderTarget(self.renderer, null)) {
        self.diagnostics.report_platform_sdl_error("clear the framebuffer", sdl3::getError());
        return SDL_ERROR~;
    }

    self.fonts.init(self.renderer, tamzen16_fnt[..], self.diagnostics)!;

    $if $feat(EMSCRIPTEN):
        // Open the browser audio device while the Play click is still active.
        self.init_sdl_audio({})!;
    $endif
}


// init the desktop platform layer as headless
//---------------------------------------------------------
fn void Platform.init_headless(Platform* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
    self.diagnostics.info("Initializing Headless Desktop Platform");
    self.headless = true;
}


// load game cart
//---------------------------------------------------------
fn void? Platform.load_cart(Platform* self, Cart* cart, String path, int seed = new_game_seed()) {
    cart.load(self.diagnostics, path)!;
    self.vm.init(self.diagnostics, cart.image, seed)!;
}


//---------------------------------------------------------
fn String game_path_error(String path) {
    if (!path.ends_with(".punk") || !file::is_file(path)) {
        return "game path must refer to a .punk file.";
    }
    return "";
}


//---------------------------------------------------------
fn void? load_desktop_sprite(Platform* self, String path, RscTexture* texture, SourceSpan span) {
    SdlSurface* surface = sdl3::loadPNG(path.zstr_tcopy());
    if (surface == null) {
        self.diagnostics.error(VM, span, "could not decode sprite atlas PNG.");
        return VM_ERROR~;
    }
    defer sdl3::destroySurface(surface);
    // RGBA32 gives byte-order-independent R, G, B, A positions.
    SdlSurface* rgba = sdl3::convertSurface(surface, RGBA32);
    if (rgba == null) {
        self.diagnostics.error(VM, span, "could not convert the sprite atlas to RGBA.");
        return VM_ERROR~;
    }
    defer sdl3::destroySurface(rgba);
    if (!clamp_sprite_palette(rgba)) {
        self.diagnostics.error(VM, span, "could not access sprite pixels for palette matching.");
        return VM_ERROR~;
    }
    SdlTexture* handle = sdl3::createTextureFromSurface(self.renderer, rgba);
    if (handle == null) {
        self.diagnostics.error(VM, span, "could not create the sprite texture.");
        return VM_ERROR~;
    }
    if (!sdl3::setTextureScaleMode(handle, NEAREST) || !sdl3::setTextureBlendMode(handle, BLEND)) {
        sdl3::destroyTexture(handle);
        self.diagnostics.error(VM, span, "could not configure the sprite texture.");
        return VM_ERROR~;
    }
    texture.ptr = handle;
}


//---------------------------------------------------------
fn void release_desktop_sprite(RscTexture* texture) {
    if (texture.ptr != null) sdl3::destroyTexture(texture.ptr);
    texture.ptr = null;
}


//---------------------------------------------------------
fn void Platform.clear_sprite_resources(Platform* self) {
    if (self.release_sprite_texture != null) {
        foreach (&resource : self.resources.db[:self.resources.count]) {
            self.release_sprite_texture(&resource.data.texture);
        }
    }
    self.resources.count = 0;
}


// Compose the scaled frame on the window target for presentation or capture.
//---------------------------------------------------------
fn bool Platform.compose_window(Platform* self) {
    SdlRenderer* renderer = self.renderer;
    SdlFRect rect = { 0, 0, SCREEN_WIDTH, SCREEN_HEIGHT };
    return sdl3::setRenderTarget(renderer, null) &&
        sdl3::setRenderDrawBlendMode(renderer, NONE) &&
        sdl3::setRenderDrawColor(renderer, 0, 0, 0, 255) &&
        sdl3::renderClear(renderer) &&
        sdl3::renderTexture(renderer, self.framebuffer, null, &rect);
}

fn void Platform.present(Platform* self) {
    if (self.compose_window()) sdl3::renderPresent(self.renderer);
}


// read file bytes
//---------------------------------------------------------
fn void? Diagnostics.read_game_source(Diagnostics* self, String path, ByteBuffer* output, SourceSpan span = {}) {
    self.info(string::tformat("Reading File: \"%s\"", path));
    *output = {};

    // check if file exists
    File? fp = file::open(path, "rb");
    if (catch err = fp) {
        self.report_platform_failed_to_read_file(path, span);
        return IO_ERROR~;
    }
    defer fp.close();

    long? size = fp.size();
    if (catch err = size) {
        self.report_platform_failed_to_read_file(path, span);
        return IO_ERROR~;
    }

    if (size > MAX_SCRIPT_BYTES) {
        self.report_platform_script_size_limit_exceeded(size, MAX_SCRIPT_BYTES, span);
        return IO_ERROR~;
    }

    if (size == 0) return;
    char[]? storage = alloc::alloc_array_try(mem, char, (sz)size);
    if (catch err = storage) {
        self.error(PLATFORM, span, self.format_message("could not allocate a read buffer for `%s`.", path));
        return IO_ERROR~;
    }
    char[]? buf = io::read_buffer_to_end(fp, storage);
    if (catch err = buf) {
        free(storage.ptr);
        self.report_platform_failed_to_read_file(path, span);
        return IO_ERROR~;
    }

    output.bytes = buf;
}


// set SDL drawing color to mapped punk palette color
//---------------------------------------------------------
fn void Platform.set_draw_color(Platform* self, Color color, float alpha) {
    Palette pal = (Palette)color;
    sdl3::setRenderDrawColor(self.renderer, pal.r, pal.g, pal.b, (char)math::round(alpha * pal.a));
}


// shutdown the desktop platform layer
//---------------------------------------------------------
fn void Platform.shutdown(Platform* self) {
    self.diagnostics.info("Shutting Down SDL Platform");

    self.shutdown_sdl_audio();
    self.blend_targets.destroy();
    self.clear_audio_clips();
    self.fonts.shutdown();
    self.clear_screenshot_requests();
    self.screenshots.free();

    self.clear_sprite_resources();
    free(self.resources.db.ptr);
    if (self.renderer != null) sdl3::destroyRenderer(self.renderer);
    if (self.window != null) sdl3::destroyWindow(self.window);
    
    self.vm.destroy();
    *self = {};
}

