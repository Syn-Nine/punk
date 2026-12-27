module punk;
import sdl3;
import std::math;

struct BlendTargets {
    SdlTexture* layer;
    SdlTexture* upload;
    int width;
    int height;
}

fn void BlendTargets.destroy(&self) {
    if (self.layer != null) sdl3::destroyTexture(self.layer);
    if (self.upload != null) sdl3::destroyTexture(self.upload);
    *self = {};
}

fn bool BlendTargets.resize(&self, SdlRenderer* renderer, int width, int height) {
    if (self.width == width && self.height == height) return true;
    self.destroy();
    self.layer = sdl3::createTexture(renderer, RGBA32, TARGET, width, height);
    self.upload = sdl3::createTexture(renderer, RGBA32, STREAMING, width, height);
    if (self.layer == null || self.upload == null || !sdl3::setTextureBlendMode(self.upload, NONE) ||
        !sdl3::setTextureScaleMode(self.upload, NEAREST)) {
        self.destroy();
        return false;
    }
    self.width = width;
    self.height = height;
    return true;
}

fn SdlSurface* read_blend_pixels(SdlRenderer* renderer) {
    SdlSurface* surface = sdl3::renderReadPixels(renderer, null);
    if (surface == null || surface.format == RGBA32) return surface;
    defer sdl3::destroySurface(surface);
    return sdl3::convertSurface(surface, RGBA32);
}

fn char blend_byte(float value) => (char)math::round(math::clamp(value, 0.0f, 1.0f) * 255.0f);

fn void composite_layer(SdlSurface* backdrop, SdlSurface* layer, LayerBlend mode, bool premultiplied) {
    for (int y = 0; y < backdrop.h; y++) {
        char* dst = (char*)backdrop.pixels + y * backdrop.pitch;
        char* src = (char*)layer.pixels + y * layer.pitch;
        for (int x = 0; x < backdrop.w; x++, dst += 4, src += 4) {
            if (!src[3]) continue;
            float sa = (float)src[3] / 255.0f;
            float da = (float)dst[3] / 255.0f;
            BlendRgb foreground = { (float)src[0], (float)src[1], (float)src[2] };
            BlendRgb background = { (float)dst[0], (float)dst[1], (float)dst[2] };
            if (premultiplied) foreground /= sa;
            foreground /= 255.0f;
            background /= 255.0f;
            for (int c = 0; c < 3; c++) foreground[c] = min(foreground[c], 1.0f);

            // Source-over compositing with the blended color in the overlap.
            float alpha = sa + da * (1.0f - sa);
            BlendRgb overlap = blend_rgb(mode, background, foreground);
            BlendRgb result = (foreground * (sa * (1.0f - da)) + overlap * (sa * da) +
                background * (da * (1.0f - sa))) / alpha;
            for (int c = 0; c < 3; c++) dst[c] = blend_byte(result[c]);
            dst[3] = blend_byte(alpha);
        }
    }
}

fn bool Platform.draw_blended(&self, DrawCmd* cmd, Scratch* scratch) {
    SdlRenderer* renderer = self.renderer;
    SdlTexture* target = sdl3::getRenderTarget(renderer);
    SdlSurface* backdrop = read_blend_pixels(renderer);
    if (backdrop == null) return false;
    defer sdl3::destroySurface(backdrop);
    BlendTargets* targets = &self.blend_targets;
    if (!targets.resize(renderer, backdrop.w, backdrop.h)) return false;
    if (!sdl3::setRenderTarget(renderer, targets.layer)) return false;
    defer {
        sdl3::setRenderTarget(renderer, target);
        sdl3::setRenderDrawBlendMode(renderer, BLEND);
    }
    if (!sdl3::setRenderDrawColor(renderer, 0, 0, 0, 0) || !sdl3::renderClear(renderer) ||
        !sdl3::setRenderDrawBlendMode(renderer, NONE)) return false;
    self.draw_command(cmd, scratch);
    SdlSurface* layer = read_blend_pixels(renderer);
    if (layer == null) return false;
    defer sdl3::destroySurface(layer);
    if (layer.w != backdrop.w || layer.h != backdrop.h) return false;
    // Glyph textures use source-over, so the captured text layer is premultiplied.
    composite_layer(backdrop, layer, cmd.mode, cmd.kind == TEXT);
    return sdl3::setRenderTarget(renderer, target) &&
        sdl3::updateTexture(targets.upload, null, backdrop.pixels, backdrop.pitch) &&
        sdl3::renderTexture(renderer, targets.upload, null, null);
}
