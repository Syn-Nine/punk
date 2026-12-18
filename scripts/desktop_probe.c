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

static void verify_frame(SDL_Surface *surface, const char *mode) {
    const Uint32 red = 0xe85454;
    if (!strcmp(mode, "hazards")) {
        for (int x = 16; x <= 64; x += 24) {
            expect_pixel(surface, x, 32, red);
            expect_pixel(surface, x + 5, 37, red);
            expect_pixel(surface, x + 6, 37, 0);
        }
    } else if (!strcmp(mode, "circle")) {
        for (int dy = -19; dy <= 19; dy++) {
            for (int dx = -19; dx <= 19; dx++) {
                if (!dx && !dy) continue; /* The demo paints a white center marker. */
                bool inside = dx * dx + dy * dy <= 18 * 18;
                if ((pixel(surface, 84 + dx, 90 + dy) == red) != inside) {
                    fail("gallery circle coverage differs from its logical pixel mask");
                }
            }
        }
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
