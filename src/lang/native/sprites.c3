module punk;
import std::io;

fn String asset_path(String script, String asset) {
    if (!asset.len || asset[0] == '/' || asset[0] == '\\' || (asset.len > 1 && asset[1] == ':')) return asset;
    sz slash = script.rindex_of_char('/') ?? -1;
    sz backslash = script.rindex_of_char('\\') ?? -1;
    if (backslash > slash) slash = backslash;
    return slash < 0 ? asset : string::tformat("%s%s", script[:slash + 1], asset);
}

fn uint png_word(char[] data, sz offset) =>
    ((uint)data[offset] << 24) | ((uint)data[offset + 1] << 16) | ((uint)data[offset + 2] << 8) | data[offset + 3];

fn bool sprite_png_dimensions(char[] data, RscTexture* texture) {
    char[*] signature = { 137, 80, 78, 71, 13, 10, 26, 10 };
    if (data.len < 45 || data[:8] != &signature || png_word(data, 8) != 13 || (String)data[12:4] != "IHDR") return false;
    uint width = png_word(data, 16);
    uint height = png_word(data, 20);
    if (!width || !height || width > 4096 || height > 4096) return false;
    bool image_data = false;
    for (sz offset = 33; offset <= data.len - 12;) {
        uint length = png_word(data, offset);
        if ((usz)length > (usz)(data.len - offset - 12)) return false;
        String kind = (String)data[offset + 4:4];
        if (kind == "IDAT" && length) image_data = true;
        if (kind == "IEND" && !length && image_data && offset == data.len - 12) {
            texture.width = (int)width;
            texture.height = (int)height;
            return true;
        }
        offset += (sz)length + 12;
    }
    return false;
}

fn void? Vm.read_sprite_atlas(&self, String path, RscTexture* texture) {
    File? file = file::open(path, "rb");
    if (catch err = file) return self.native_fault("could not open sprite atlas.");
    defer file.close();
    long? size = file.size();
    if (catch err = size) return self.native_fault("could not read sprite atlas.");
    if (size < 45 || size > MAX_FILE_BYTES) return self.native_fault("sprite atlas PNG has an invalid size.");
    char[]? data = alloc::alloc_array_try(mem, char, (sz)size);
    if (catch err = data) return self.native_fault("could not allocate sprite atlas data.");
    defer free(data.ptr);
    sz? bytes = file.read(data);
    if (catch err = bytes) return self.native_fault("could not read sprite atlas.");
    if (bytes != size || !sprite_png_dimensions(data, texture)) return self.native_fault("sprite atlas must be a complete PNG with valid dimensions.");
}

fn VmValue? native_sprite_load(Vm* vm, VmValue[] args) {
    if (vm.game == null || vm.game.drawing) {
        vm.native_fault("sprite loading requires a game and may not run during draw.")!;
    }
    Platform* platform = vm.game.platform;
    String asset = args[0].sval.text;
    String path = asset_path(vm.diagnostics.source_path(vm.cursor_span.file_id), asset);
    bool has_frame_size = args[1].kind != INVALID;
    if (has_frame_size != (args[2].kind != INVALID)) {
        vm.native_fault("sprite frame_width and frame_height must be provided together.")!;
    }
    RscTexture texture;
    if (has_frame_size && (args[1].ival <= 0 || args[2].ival <= 0)) {
        vm.native_fault("sprite frame dimensions must be positive.")!;
    }
    if (platform.resources.count >= MAX_RESOURCE_COUNT) {
        vm.native_fault("sprite atlas limit reached.")!;
    }
    vm.read_sprite_atlas(path, &texture)!;
    texture.frame_width = has_frame_size ? args[1].ival : texture.width;
    texture.frame_height = has_frame_size ? args[2].ival : texture.height;
    if (texture.width % texture.frame_width || texture.height % texture.frame_height) {
        vm.native_fault("sprite frame dimensions must divide the atlas dimensions.")!;
    }
    if (platform.load_sprite_texture != null) {
        platform.load_sprite_texture(platform, path, &texture, *vm.cursor_span)!;
    }
    if (platform.resources.db.ptr == null) platform.resources.db = mem::new_array(Resource, MAX_RESOURCE_COUNT);
    int id = platform.resources.push({ .kind = TEXTURE, .data.texture = texture })!!;
    return int_value(id);
}

fn VmValue? native_sprite(Vm* vm, VmValue[] args) {
    vm.require_draw()!;
    int handle = args[0].ival;
    Resources* resources = &vm.game.platform.resources;
    if (handle < 0 || handle >= resources.count) {
        vm.native_fault("sprite atlas handle is not loaded.")!;
    }
    RscTexture texture = resources.db[handle].data.texture;
    Rect src = { 0, 0, (float)texture.width, (float)texture.height };
    if (args[2].kind != INVALID) {
        int frame = args[2].ival;
        int columns = texture.width / texture.frame_width;
        int rows = texture.height / texture.frame_height;
        if (frame < 0 || frame >= columns * rows) {
            vm.native_fault("sprite frame index is out of range.")!;
        }
        src = { (float)(frame % columns * texture.frame_width), (float)(frame / columns * texture.frame_height),
            (float)texture.frame_width, (float)texture.frame_height };
    }

    Vec2 pos = vm.drawing_point(args[1])!;
    Color color = args[3].kind == INVALID ? (Color)Palette.WHITE : vm.drawing_color(args[3])!;
    bool flip = args[4].kind == BOOL && args[4].bval;
    float alpha = vm.drawing_alpha(args[5])!;
    bool has_size = args[6].kind != INVALID;
    if (has_size != (args[7].kind != INVALID)) {
        vm.native_fault("sprite width and height must be provided together.")!;
    }
    float width = has_size ? args[6].stored_float() : src.w;
    float height = has_size ? args[7].stored_float() : src.h;
    if (!finite_coordinate(width) || !finite_coordinate(height) || width < 0 || height < 0) {
        vm.native_fault("sprite dimensions must be finite and nonnegative.")!;
    }
    LayerBlend mode = vm.drawing_mode(args[8])!;
    if (width == 0 || height == 0 || alpha == 0 || color == (Color)Palette.BLANK) return {};
    vm.game.graphics.draw_sprite(handle, src, { pos.x, pos.y, width, height }, flip, color, alpha, mode);
    return {};
}
