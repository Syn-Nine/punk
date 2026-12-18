//---------------------------------------------------------
// desktop platform utilities
//---------------------------------------------------------
module punk;
import std::io;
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
    SdlTexture* mirrored;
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

struct Platform {
    SdlWindow* window;
    SdlRenderer* renderer;
    SdlTexture* framebuffer;
    Diagnostics* diagnostics;
    Vm vm;
    Resources resources;
    Fonts fonts;
    long prev_ticks;
    bool headless;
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



// convert graphics queue into native drawing commands
//---------------------------------------------------------
fn void Platform.draw(Platform* self, Graphics* graphics, Scratch* scratch) {
    if (graphics.queue.failed || graphics.queue.length == 0) return;
    if (graphics.queue.commands[0].kind != BEGIN_PASS) return;
    
    SdlRenderer* renderer = self.renderer;
    DrawQueue* q = &graphics.queue;
    for (int i = 0; i < graphics.queue.length; i++) {
        DrawCmd* cmd = &q.commands[i];
        switch (cmd.kind) {
            case BEGIN_PASS:
                if (cmd.data.pass.target == (TargetId)0) {
                    sdl3::setRenderTarget(renderer, self.framebuffer);
                    sdl3::setRenderDrawBlendMode(renderer, BLEND);

                    if (cmd.data.pass.load == CLEAR) {
                        self.set_draw_color(cmd.data.pass.color, cmd.data.pass.opacity);
                        sdl3::setRenderDrawColor(self.renderer, 0, 0, 0, 255);
                        sdl3::renderClear(renderer);
                    }
                }
            case LINE:
                LineCmd* data = &cmd.data.line;
                self.set_draw_color(data.color, data.opacity);
                sdl3::renderLine(renderer, data.from.x, data.from.y, data.to.x, data.to.y);

            case PIXEL:
                PixelCmd* data = &cmd.data.pixel;
                self.set_draw_color(data.color, data.opacity);
                sdl3::renderPoint(renderer, data.pos.x, data.pos.y);

            case RECT:
                RectCmd* data = &cmd.data.rect;
                self.set_draw_color(data.color, data.opacity);
                SdlFRect rect = { data.bounds.x, data.bounds.y, data.bounds.w, data.bounds.h };
                sdl3::renderFillRect(renderer, &rect);

            case CLEAR:
                ClearCmd clear = cmd.data.clear;
                self.set_draw_color(clear.color, clear.opacity);
                sdl3::renderClear(renderer);
            case CIRCLE:
                self.draw_circle(cmd.data.circle);
            case SPRITE:
                SpriteCmd data = cmd.data.sprite;
                RscTexture* texture = &self.resources.db[data.texture].data.texture;
                SdlFRect src = { data.src.x, data.src.y, data.src.w, data.src.h };
                SdlFRect dst = { data.dst.x, data.dst.y, data.dst.w, data.dst.h };
                // A mirrored atlas also reverses frame order horizontally.
                if (data.flip_x) src.x = (float)texture.width - src.x - src.w;
                sdl3::renderTexture(renderer, data.flip_x ? texture.mirrored : texture.ptr, &src, &dst);

            case TEXT:
                TextCmd* data = &cmd.data.text;
                Palette pal = (Palette)(data.color % 64);
                char alpha = pal.a;
                if (data.opacity < 255) alpha = data.opacity;
                self.fonts.draw_text_rgba(scratch, data.addr, data.length, data.pos.x, data.pos.y, pal.r, pal.g, pal.b, alpha, data.align);

            default: break;
        }
    }
}


//---------------------------------------------------------
fn void Platform.draw_circle(Platform* self, CircleCmd circle) {
    double radius = (double)circle.radius;
    double top = math::max(0.0, math::ceil((double)circle.center.y - radius));
    double bottom = math::min((double)SCREEN_HEIGHT - 1.0, math::floor((double)circle.center.y + radius));
    if (top > bottom) return;
    self.set_draw_color(circle.color, 255);
    for (int y = (int)top; y <= (int)bottom; y++) {
        double dy = (double)y - circle.center.y;
        double offset = math::sqrt(math::max(0.0, radius * radius - dy * dy));
        double left = math::max(0.0, math::ceil((double)circle.center.x - offset));
        double right = math::min((double)SCREEN_WIDTH - 1.0, math::floor((double)circle.center.x + offset));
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


// init the desktop platform layer
//---------------------------------------------------------
fn void? Platform.init(Platform* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
    self.diagnostics.info("Initializing Desktop Platform");
    self.load_sprite_texture = &load_desktop_sprite;
    self.release_sprite_texture = &release_desktop_sprite;
    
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

    sdl3::setWindowPosition(self.window, (int)sdl3::windowpos_centered(), (int)sdl3::windowpos_centered());
    sdl3::setRenderLogicalPresentation(self.renderer, SCREEN_WIDTH, SCREEN_HEIGHT, LETTERBOX);
    sdl3::setRenderVSync(self.renderer, (SdlRendererVSync)1);

    self.framebuffer = sdl3::createTexture(self.renderer, RGBA8888, TARGET, SCREEN_WIDTH, SCREEN_HEIGHT);
    if (self.framebuffer == null || !sdl3::setTextureScaleMode(self.framebuffer, NEAREST) ||
        !sdl3::setTextureBlendMode(self.framebuffer, BLEND)) {
        self.diagnostics.report_platform_sdl_error("initialize the framebuffer", sdl3::getError());
        return SDL_ERROR~;
    }

    self.fonts.init(self.renderer, tamzen16_fnt[..], self.diagnostics)!;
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
fn void? Platform.load_cart(Platform* self, Cart* cart, String path) {
    self.diagnostics.info("Loading Game Cart");
    *cart = { .diagnostics = self.diagnostics };

    // read game code bytes from disk
    String error = game_path_error(path);
    if (error.len) {
        self.diagnostics.error(PLATFORM, {}, error);
        return IO_ERROR~;
    }
    self.read_file(path, &cart.file_bytes)!;
    self.diagnostics.file_bytes = &cart.file_bytes;

    // compile and load image into the vm
    cart.compile()!;
    self.vm.init(self.diagnostics, cart.image)!;
}


//---------------------------------------------------------
fn String game_path_error(String path) {
    if (!path.ends_with(".punk")) return "game path must have a .punk extension.";
    if (!file::is_file(path)) return "game path must refer to an existing regular .punk file.";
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
    texture.ptr = self.create_sprite_texture(surface, span)!;
    defer (catch err) release_desktop_sprite(texture);
    if (!sdl3::flipSurface(surface, { .horizontal = true })) {
        self.diagnostics.error(VM, span, "could not mirror the sprite atlas.");
        return VM_ERROR~;
    }
    texture.mirrored = self.create_sprite_texture(surface, span)!;
}


//---------------------------------------------------------
fn SdlTexture*? Platform.create_sprite_texture(Platform* self, SdlSurface* surface, SourceSpan span) {
    SdlTexture* handle = sdl3::createTextureFromSurface(self.renderer, surface);
    if (handle == null) {
        self.diagnostics.error(VM, span, "could not create the sprite texture.");
        return VM_ERROR~;
    }
    if (!sdl3::setTextureScaleMode(handle, NEAREST) || !sdl3::setTextureBlendMode(handle, BLEND)) {
        sdl3::destroyTexture(handle);
        self.diagnostics.error(VM, span, "could not configure the sprite texture.");
        return VM_ERROR~;
    }
    return handle;
}


//---------------------------------------------------------
fn void release_desktop_sprite(RscTexture* texture) {
    if (texture.ptr != null) sdl3::destroyTexture(texture.ptr);
    if (texture.mirrored != null) sdl3::destroyTexture(texture.mirrored);
    texture.ptr = null;
    texture.mirrored = null;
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


// draw framebuffer
//---------------------------------------------------------
fn void Platform.present(Platform* self) {
    SdlRenderer* renderer = self.renderer;
    sdl3::setRenderTarget(renderer, null);
    sdl3::setRenderDrawBlendMode(renderer, NONE);
    sdl3::setRenderDrawColor(renderer, 0, 0, 0, 255);
    sdl3::renderClear(renderer);
    SdlFRect rect = { 0, 0, SCREEN_WIDTH, SCREEN_HEIGHT };
    sdl3::renderTexture(renderer, self.framebuffer, null, &rect);
    sdl3::renderPresent(renderer);
}


// read file bytes
//---------------------------------------------------------
fn void? Platform.read_file(Platform* self, String path, ByteBuffer* output) {
    self.diagnostics.info(string::tformat("Reading File: \"%s\"", path));
    *output = {};

    // check if file exists
    File? fp = file::open(path, "rb");
    if (catch err = fp) {
        self.diagnostics.report_platform_failed_to_read_file(path);
        return IO_ERROR~;
    }
    defer fp.close();

    long? size = fp.size();
    if (catch err = size) {
        self.diagnostics.report_platform_failed_to_read_file(path);
        return IO_ERROR~;
    }

    if (size > MAX_SCRIPT_BYTES) {
        self.diagnostics.report_platform_script_size_limit_exceeded(size, MAX_SCRIPT_BYTES);
        return IO_ERROR~;
    }

    if (size == 0) return;
    char[]? storage = alloc::alloc_array_try(mem, char, (sz)size);
    if (catch err = storage) {
        self.diagnostics.error(PLATFORM, {}, string::format(mem, "could not allocate a read buffer for `%s`.", path));
        return IO_ERROR~;
    }
    char[]? buf = io::read_buffer_to_end(fp, storage);
    if (catch err = buf) {
        free(storage.ptr);
        self.diagnostics.report_platform_failed_to_read_file(path);
        return IO_ERROR~;
    }

    output.bytes = buf;
}


// set SDL drawing color to mapped punk palette color
//---------------------------------------------------------
fn void Platform.set_draw_color(Platform* self, Color color, char opacity) {
    Palette pal = (Palette)color;
    if (opacity < 255) {
        sdl3::setRenderDrawColor(self.renderer, pal.r, pal.g, pal.b, opacity);
    } else {
        sdl3::setRenderDrawColor(self.renderer, pal.r, pal.g, pal.b, pal.a);
    }
}


// shutdown the desktop platform layer
//---------------------------------------------------------
fn void Platform.shutdown(Platform* self) {
    self.diagnostics.info("Shutting Down Desktop Platform");

    self.fonts.shutdown();

    self.clear_sprite_resources();
    free(self.resources.db.ptr);
    if (self.renderer != null) sdl3::destroyRenderer(self.renderer);
    if (self.window != null) sdl3::destroyWindow(self.window);
    
    self.vm.destroy();
    *self = {};
}

