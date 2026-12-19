/* Linux SDL software-renderer smoke probe. Loaded only by verify_desktop.py. */
#include <SDL3/SDL.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static void fail(const char *message) {
    fprintf(stderr, "%s\n", message);
    exit(1);
}

static Uint32 pixel(SDL_Surface *surface, int x, int y) {
    Uint8 r, g, b, a;
    int output_x = ((2 * x + 1) * surface->w) / 640;
    int output_y = ((2 * y + 1) * surface->h) / 360;
    if (!SDL_ReadSurfacePixel(surface, output_x, output_y, &r, &g, &b, &a)) {
        fail(SDL_GetError());
    }
    return ((Uint32)r << 16) | ((Uint32)g << 8) | b;
}

static void expect_pixel(SDL_Surface *surface, int x, int y, Uint32 expected) {
    Uint32 actual = pixel(surface, x, y);
    if (actual != expected) {
        fprintf(stderr, "logical pixel (%d,%d): expected %06x, got %06x\n", x, y, expected, actual);
        exit(1);
    }
}

static void expect_blend(SDL_Surface *surface, int x, int y, Uint32 foreground, Uint32 background, int alpha) {
    Uint32 actual = pixel(surface, x, y);
    for (int shift = 0; shift <= 16; shift += 8) {
        int src = (foreground >> shift) & 255;
        int dst = (background >> shift) & 255;
        int blended = (src * alpha + dst * (255 - alpha) + 127) / 255;
        if (abs((int)((actual >> shift) & 255) - blended) > 1) {
            fprintf(stderr, "logical pixel (%d,%d): incorrect blended color %06x\n", x, y, actual);
            exit(1);
        }
    }
}

static void verify_atlas_rows(SDL_Surface *surface) {
    SDL_Surface *atlas = SDL_LoadPNG("examples/drawing/walk.png");
    if (!atlas) fail(SDL_GetError());
    if (atlas->w != 32 || atlas->h != 24) fail("walk atlas must contain two rows of four frames");
    for (int y = 0; y < atlas->h; y++) {
        for (int x = 0; x < atlas->w; x++) {
            Uint8 r, g, b, a;
            if (!SDL_ReadSurfacePixel(atlas, x, y, &r, &g, &b, &a)) fail(SDL_GetError());
            int dest_x = 100 + 12 * (x / 8) + x % 8;
            int dest_y = 90 + 18 * (y / 12) + y % 12;
            expect_blend(surface, dest_x, dest_y, ((Uint32)r << 16) | ((Uint32)g << 8) | b, 0x113054, a);
        }
    }
    SDL_DestroySurface(atlas);
}

static void verify_alpha_and_circle(SDL_Surface *surface) {
    const Uint32 white = 0xffffff, red = 0xe85454;
    expect_blend(surface, 5, 5, white, 0, 128);
    expect_pixel(surface, 6, 5, 0);
    expect_blend(surface, 8, 8, white, 0, 64);
    expect_pixel(surface, 5, 12, white);
    expect_pixel(surface, 15, 12, 0);
    expect_blend(surface, 30, 30, white, 0, 128);
    expect_blend(surface, 29, 24, white, 0, 128);
    expect_pixel(surface, 29, 23, 0);
    expect_pixel(surface, 0, 59, red);
    expect_pixel(surface, 5, 60, red);
    expect_pixel(surface, 6, 60, 0);
    expect_pixel(surface, 319, 179, white);
    expect_pixel(surface, 318, 179, 0);
    expect_pixel(surface, 60, 25, red);
    expect_pixel(surface, 59, 25, red);
    expect_pixel(surface, 60, 24, 0);
    expect_pixel(surface, 59, 44, white);
    expect_pixel(surface, 60, 45, white);
    expect_pixel(surface, 61, 45, 0);

    bool glyph = false;
    for (int y = 100; y < 116; y++) {
        for (int x = 0; x < 8; x++) {
            Uint32 reference = pixel(surface, 30 + x, y);
            if (reference) glyph = true;
            expect_blend(surface, 10 + x, y, reference, 0, 128);
        }
    }
    if (!glyph) fail("text alpha probe requires a visible glyph");

    bool sprite = false;
    for (int y = 90; y < 102; y++) {
        for (int x = 0; x < 8; x++) {
            Uint32 reference = pixel(surface, 120 + x, y);
            if (reference) sprite = true;
            expect_blend(surface, 100 + x, y, reference, 0, 128);
            expect_pixel(surface, 140 + x, y, 0);
        }
    }
    if (!sprite) fail("sprite alpha probe requires a visible frame");
}

static void verify_math_demo(SDL_Surface *surface, const char *mode) {
    const Uint32 white = 0xffffff, mint = 0x8ed8ad;
    bool instructions = false;
    for (int y = 24; y < 57; y++) {
        for (int x = 16; x < 304; x++) {
            if (pixel(surface, x, y) == mint) instructions = true;
        }
    }
    if (!instructions) fail("math demo did not render its control instructions");

    if (!strcmp(mode, "math-orbit")) {
        expect_pixel(surface, 213, 97, white);
    } else if (!strcmp(mode, "math-easing-graph")) {
        expect_pixel(surface, 51, 121, white);
        expect_pixel(surface, 172, 96, mint);
    } else if (!strcmp(mode, "math-easing")) {
        for (int y = 66; y <= 147; y += 27) {
            int track_pixels = 0;
            for (int x = 110; x < 240; x++) {
                if (pixel(surface, x, y) == 0x214776) track_pixels++;
            }
            if (track_pixels < 100) fail("easing track did not render");
        }
    } else if (!strcmp(mode, "math-chase")) {
        expect_pixel(surface, 95, 99, white);
        expect_pixel(surface, 90, 99, 0xe85454);
    } else if (!strcmp(mode, "math-vector-drive")) {
        expect_pixel(surface, 159, 99, white);
        expect_pixel(surface, 20, 60, 0x113054);
    } else if (!strcmp(mode, "math-vector-contact")) {
        expect_pixel(surface, 154, 74, 0x9cc7f7);
        expect_pixel(surface, 154, 102, white);
    } else if (!strcmp(mode, "math-vector-cross")) {
        expect_pixel(surface, 191, 99, 0xf5cf5a);
        expect_pixel(surface, 167, 129, mint);
    } else if (!strcmp(mode, "math-matrix-cube") || !strcmp(mode, "math-matrix-order")) {
        int mint_pixels = 0;
        int accent_pixels = 0;
        Uint32 accent = !strcmp(mode, "math-matrix-cube") ? 0x214776 : 0xf5cf5a;
        for (int y = 54; y < 137; y++) {
            for (int x = 25; x < 295; x++) {
                Uint32 color = pixel(surface, x, y);
                mint_pixels += color == mint;
                accent_pixels += color == accent;
            }
        }
        if (mint_pixels < 25 || accent_pixels < 25) fail("matrix demo did not render its geometry");
    } else if (!strcmp(mode, "math-decay")) {
        expect_pixel(surface, 46, 104, mint);
        expect_pixel(surface, 160, 104, white);
    }
}

static void verify_frame(SDL_Surface *surface, const char *mode) {
    const Uint32 red = 0xe85454;
    if (!strncmp(mode, "math-", 5)) {
        verify_math_demo(surface, mode);
    } else if (!strcmp(mode, "vector-reference")) {
        expect_pixel(surface, 22, 31, red);
        expect_pixel(surface, 20, 31, 0);
        expect_pixel(surface, 64, 32, 0xffffff);
    } else if (!strcmp(mode, "lifetime-guard")) {
        expect_pixel(surface, 20, 31, 0x8ed8ad);
        expect_pixel(surface, 23, 31, 0x8ed8ad);
        expect_pixel(surface, 24, 31, 0);
    } else if (!strcmp(mode, "hazards")) {
        for (int x = 16; x <= 64; x += 24) {
            expect_pixel(surface, x, 32, red);
            expect_pixel(surface, x + 5, 37, red);
            expect_pixel(surface, x + 6, 37, 0);
        }
    } else if (!strcmp(mode, "circle")) {
        for (int dy = -19; dy <= 19; dy++) {
            for (int dx = -19; dx <= 19; dx++) {
                if (!dx && !dy) continue; /* The demo paints a white center marker. */
                int sample_x = 2 * dx + 1, sample_y = 2 * dy + 1;
                bool inside = sample_x * sample_x + sample_y * sample_y <= 36 * 36;
                if ((pixel(surface, 84 + dx, 90 + dy) == red) != inside) {
                    fail("gallery circle coverage differs from its logical pixel mask");
                }
            }
        }
    } else if (!strcmp(mode, "layers")) {
        const Uint32 blue = 0x1394fc;
        expect_pixel(surface, 23, 26, 0xffffff);
        expect_pixel(surface, 27, 36, red);
        expect_blend(surface, 27, 26, blue, red, 128);
        expect_blend(surface, 42, 26, blue, 0xffffff, 128);
        expect_blend(surface, 52, 26, blue, 0, 128);
    } else if (!strcmp(mode, "alpha-and-circle")) {
        verify_alpha_and_circle(surface);
    } else if (!strcmp(mode, "atlas-rows")) {
        verify_atlas_rows(surface);
    } else if (!strcmp(mode, "mirror")) {
        const Uint32 navy = 0x113054;
        bool asymmetric = false;
        for (int y = 0; y < 12; y++) {
            for (int x = 0; x < 8; x++) {
                Uint32 source = pixel(surface, 100 + x, 90 + y);
                expect_pixel(surface, 130 + 7 - x, 90 + y, source);
                if (source != pixel(surface, 100 + 7 - x, 90 + y)) asymmetric = true;
            }
        }
        expect_pixel(surface, 100, 90, navy);
        expect_pixel(surface, 137, 90, navy);
        if (!asymmetric) fail("sprite probe requires asymmetric artwork");
    }
}

bool SDL_RenderPresent(SDL_Renderer *renderer) {
    static int frames;
    if (++frames == 3) {
        const char *title = SDL_GetWindowTitle(SDL_GetRenderWindow(renderer));
        const char *expected = getenv("PUNK_SMOKE_TITLE");
        if (!title || strcmp(title, expected)) {
            fprintf(stderr, "window title differs from %s\n", expected);
            exit(1);
        }
        SDL_Surface *surface = SDL_RenderReadPixels(renderer, NULL);
        if (!surface) fail(SDL_GetError());
        verify_frame(surface, getenv("PUNK_SMOKE_MODE"));
        SDL_DestroySurface(surface);
        SDL_Event quit = { .type = SDL_EVENT_QUIT };
        if (!SDL_PushEvent(&quit)) fail(SDL_GetError());
        fprintf(stderr, "Desktop probe passed: %s\n", expected);
    }
    bool (*present)(SDL_Renderer *) = dlsym(RTLD_NEXT, "SDL_RenderPresent");
    if (!present) fail("could not resolve SDL_RenderPresent");
    return present(renderer);
}
