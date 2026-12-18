module punk;
import std::io;

fn String sprite_path(String script, String asset) {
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

fn void? Vm.read_sprite_atlas(Vm* self, String path, RscTexture* texture) {
    File? file = file::open(path, "rb");
    if (catch err = file) return self.draw_error("could not open sprite atlas.");
    defer file.close();
    long? size = file.size();
    if (catch err = size) return self.draw_error("could not read sprite atlas.");
    if (size < 45 || size > MAX_FILE_BYTES) return self.draw_error("sprite atlas PNG has an invalid size.");
    char[]? data = alloc::alloc_array_try(mem, char, (sz)size);
    if (catch err = data) return self.draw_error("could not allocate sprite atlas data.");
    defer free(data.ptr);
    sz? bytes = file.read(data);
    if (catch err = bytes) return self.draw_error("could not read sprite atlas.");
    if (bytes != size || !sprite_png_dimensions(data, texture)) return self.draw_error("sprite atlas must be a complete PNG with valid dimensions.");
}

fn VmValue native_sprite_load(Vm* vm, VmValue[]* args) {
    if (vm.game == null || vm.game.drawing) {
        @catch(vm.draw_error("sprite loading requires a game and may not run during draw."));
        return { .kind = INVALID };
    }
    Platform* platform = vm.game.platform;
    String asset = (*args)[0].data.sval.text;
    String path = sprite_path(vm.diagnostics.file_path, asset);
    RscTexture texture = { .frame_width = (*args)[1].data.ival, .frame_height = (*args)[2].data.ival };
    if (texture.frame_width <= 0 || texture.frame_height <= 0) {
        @catch(vm.draw_error("sprite frame dimensions must be positive."));
        return { .kind = INVALID };
    }
    if (platform.resources.count >= MAX_RESOURCE_COUNT) {
        @catch(vm.draw_error("sprite atlas limit reached."));
        return { .kind = INVALID };
    }
    if (catch err = vm.read_sprite_atlas(path, &texture)) return { .kind = INVALID };
    if (texture.width % texture.frame_width || texture.height % texture.frame_height) {
        @catch(vm.draw_error("sprite frame dimensions must divide the atlas dimensions."));
        return { .kind = INVALID };
    }
    if (platform.load_sprite_texture != null) {
        if (catch err = platform.load_sprite_texture(platform, path, &texture, *vm.cursor_span)) return { .kind = INVALID };
    }
    if (platform.resources.db.ptr == null) platform.resources.db = mem::new_array(Resource, MAX_RESOURCE_COUNT);
    int id = platform.resources.push({ .kind = TEXTURE, .data.texture = texture })!!;
    return { .kind = INT, .data.ival = id };
}

fn VmValue native_sprite(Vm* vm, VmValue[]* args) {
    if (!vm.in_draw()) return {};
    int handle = (*args)[0].data.ival;
    Resources* resources = &vm.game.platform.resources;
    if (handle < 0 || handle >= resources.count) {
        @catch(vm.draw_error("sprite atlas handle is not loaded."));
        return {};
    }
    RscTexture texture = resources.db[handle].data.texture;
    int frame = (*args)[1].data.ival;
    int columns = texture.width / texture.frame_width;
    int rows = texture.height / texture.frame_height;
    if (frame < 0 || frame >= columns * rows) {
        @catch(vm.draw_error("sprite frame index is out of range."));
        return {};
    }
    Vec2? pos = vm.drawing_point((*args)[2]);
    if (catch err = pos) return {};
    bool flip = (*args)[3].kind == BOOL && (*args)[3].data.bval;
    float? alpha = vm.drawing_alpha((*args)[4]);
    if (catch err = alpha) return {};
    if (alpha == 0) return {};
    vm.game.graphics.draw_sprite(handle,
        { (float)(frame % columns * texture.frame_width), (float)(frame / columns * texture.frame_height),
          (float)texture.frame_width, (float)texture.frame_height },
        { pos.x, pos.y, (float)texture.frame_width, (float)texture.frame_height }, flip, alpha);
    return {};
}
