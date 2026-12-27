module punk;
import std::math;

enum LayerBlend : char {
    NORMAL, DARKEN, MULTIPLY, COLOR_BURN, LIGHTEN, SCREEN, COLOR_DODGE, ADDITION,
    OVERLAY, SOFT_LIGHT, HARD_LIGHT, DIFFERENCE, EXCLUSION, SUBTRACT, DIVIDE,
    HUE, SATURATION, COLOR, LUMINOSITY,
}

alias BlendRgb = float[<3>];

// Separable modes use one backdrop and source channel in [0, 1].
fn float blend_channel(LayerBlend mode, float backdrop, float source) {
    switch (mode) {
        case DARKEN: return min(backdrop, source);
        case MULTIPLY: return backdrop * source;
        case COLOR_BURN:
            if (backdrop == 1.0f) return 1.0f;
            return source == 0.0f ? 0.0f : 1.0f - min(1.0f, (1.0f - backdrop) / source);
        case LIGHTEN: return max(backdrop, source);
        case SCREEN: return backdrop + source - backdrop * source;
        case COLOR_DODGE:
            if (backdrop == 0.0f) return 0.0f;
            return source == 1.0f ? 1.0f : min(1.0f, backdrop / (1.0f - source));
        case ADDITION: return min(1.0f, backdrop + source);
        case OVERLAY: return blend_channel(HARD_LIGHT, source, backdrop);
        case SOFT_LIGHT:
            if (source <= 0.5f) return backdrop - (1.0f - 2.0f * source) * backdrop * (1.0f - backdrop);
            float lift = backdrop <= 0.25f ? ((16.0f * backdrop - 12.0f) * backdrop + 4.0f) * backdrop : math::sqrt(backdrop);
            return backdrop + (2.0f * source - 1.0f) * (lift - backdrop);
        case HARD_LIGHT:
            if (source <= 0.5f) return 2.0f * backdrop * source;
            return 1.0f - 2.0f * (1.0f - backdrop) * (1.0f - source);
        case DIFFERENCE: return math::abs(backdrop - source);
        case EXCLUSION: return backdrop + source - 2.0f * backdrop * source;
        case SUBTRACT: return max(0.0f, backdrop - source);
        case DIVIDE: return source == 0.0f ? 1.0f : min(1.0f, backdrop / source);
        default: return source;
    }
}

fn float blend_min(BlendRgb rgb) => min(rgb[0], min(rgb[1], rgb[2]));
fn float blend_max(BlendRgb rgb) => max(rgb[0], max(rgb[1], rgb[2]));
fn float blend_lum(BlendRgb rgb) => 0.30f * rgb[0] + 0.59f * rgb[1] + 0.11f * rgb[2];
fn float blend_sat(BlendRgb rgb) => blend_max(rgb) - blend_min(rgb);

fn BlendRgb blend_set_sat(BlendRgb rgb, float sat) {
    float low = blend_min(rgb);
    float range = blend_max(rgb) - low;
    if (range == 0.0f) return {};
    return (rgb - low) * (sat / range);
}

fn BlendRgb blend_set_lum(BlendRgb rgb, float lum) {
    rgb += lum - blend_lum(rgb);
    float low = blend_min(rgb);
    float high = blend_max(rgb);
    if (low < 0.0f) rgb = lum + (rgb - lum) * (lum / (lum - low));
    if (high > 1.0f) rgb = lum + (rgb - lum) * ((1.0f - lum) / (high - lum));
    return rgb;
}

fn BlendRgb blend_rgb(LayerBlend mode, BlendRgb backdrop, BlendRgb source) {
    // Nonseparable modes use the luminosity and saturation rules in
    // https://www.w3.org/TR/compositing-1/#blendingnonseparable.
    switch (mode) {
        case HUE: return blend_set_lum(blend_set_sat(source, blend_sat(backdrop)), blend_lum(backdrop));
        case SATURATION: return blend_set_lum(blend_set_sat(backdrop, blend_sat(source)), blend_lum(backdrop));
        case COLOR: return blend_set_lum(source, blend_lum(backdrop));
        case LUMINOSITY: return blend_set_lum(backdrop, blend_lum(source));
        default:
            return {
                blend_channel(mode, backdrop[0], source[0]),
                blend_channel(mode, backdrop[1], source[1]),
                blend_channel(mode, backdrop[2], source[2]),
            };
    }
}
