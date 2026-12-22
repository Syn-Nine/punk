module punk;
import sdl3;
import std::math;

struct LabColor {
    double lightness;
    double a;
    double b;
}

struct SpriteColorMatch {
    uint key;
    Palette color;
}

fn double lab_axis(double value) {
    const double DELTA = 6.0 / 29.0;
    if (value > DELTA * DELTA * DELTA) return math::pow(value, 1.0 / 3.0);
    return value / (3.0 * DELTA * DELTA) + 4.0 / 29.0;
}

fn LabColor sprite_rgb_to_lab(double r, double g, double b) {
    // Linear sRGB to CIE XYZ, normalized to the D65 reference white.
    double x = lab_axis((0.4124564 * r + 0.3575761 * g + 0.1804375 * b) / 0.95047);
    double y = lab_axis(0.2126729 * r + 0.7151522 * g + 0.0721750 * b);
    double z = lab_axis((0.0193339 * r + 0.1191920 * g + 0.9503041 * b) / 1.08883);
    return { 116.0 * y - 16.0, 500.0 * (x - y), 200.0 * (y - z) };
}

fn Palette match_sprite_color(char* pixel, double[] linear, LabColor[] colors) {
    foreach (color : Palette::values) {
        if (color == BLANK) continue;
        if (pixel[0] == color.r && pixel[1] == color.g && pixel[2] == color.b) return color;
    }

    LabColor source = sprite_rgb_to_lab(linear[pixel[0]], linear[pixel[1]], linear[pixel[2]]);
    Palette nearest = BLACK;
    double best_distance = double::max;
    foreach (index, color : Palette::values) {
        if (color == BLANK) continue;
        LabColor candidate = colors[index];
        double lightness = source.lightness - candidate.lightness;
        double a = source.a - candidate.a;
        double b = source.b - candidate.b;
        double distance = lightness * lightness + a * a + b * b;
        // Strict comparison keeps the lowest index when distances tie.
        if (distance < best_distance) {
            best_distance = distance;
            nearest = color;
        }
    }
    return nearest;
}

fn bool clamp_sprite_palette(SdlSurface* surface) {
    if (!sdl3::lockSurface(surface)) return false;
    defer sdl3::unlockSurface(surface);

    double[256] linear;
    foreach (index, &value : &linear) {
        double channel = (double)index / 255.0;
        *value = channel <= 0.04045 ? channel / 12.92 : math::pow((channel + 0.055) / 1.055, 2.4);
    }
    LabColor[Palette::len] colors;
    foreach (index, color : Palette::values) {
        if (color != BLANK) colors[index] = sprite_rgb_to_lab(linear[color.r], linear[color.g], linear[color.b]);
    }

    // Bounded per-atlas cache. RGB determines the match at every opacity.
    SpriteColorMatch[4096] cache;
    char* pixels = surface.pixels;
    for (int y = 0; y < surface.h; y++) {
        char* pixel = pixels + y * surface.pitch;
        for (int x = 0; x < surface.w; x++, pixel += 4) {
            uint rgb = ((uint)pixel[0] << 16) | ((uint)pixel[1] << 8) | pixel[2];
            uint key = rgb + 1; // Zero identifies an empty cache entry.
            SpriteColorMatch* match = &cache[((key * 2654435761u) >> 20)];
            if (match.key != key) {
                *match = { .key = key, .color = match_sprite_color(pixel, &linear, &colors) };
            }
            pixel[0] = match.color.r;
            pixel[1] = match.color.g;
            pixel[2] = match.color.b;
        }
    }
    return true;
}
