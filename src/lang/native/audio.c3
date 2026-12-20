module punk;
import std::io;

const int MAX_AUDIO_CLIPS = 128;
const int MAX_AUDIO_SAMPLES = 8 * 1024 * 1024; // Total decoded 16-bit samples.

extern fn short* decode_ogg(char* data, int size, int max_samples,
                            int* channels, int* rate, int* sample_count) @cname("punk_decode_ogg");
extern fn void free_ogg(short* samples) @cname("punk_free_ogg");

struct AudioClip {
    String path;
    short[] samples;
    int channels;
    int rate;
}

fn void Compiler.register_audio_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_named_builtin("audio::load", {
        parameter(types.type_string, "path"),
    }, types.type_int, &native_audio_load);
    self.register_named_builtin("audio::play", {
        parameter(types.type_int, "clip"),
    }, TYPE_INVALID, &native_audio_play);
}

fn void? Vm.require_audio(Vm* vm) {
    if (vm.game == null || vm.game.drawing) {
        vm.native_fault("audio commands require a game and may not run during draw.")!;
    }
}

fn VmValue? native_audio_load(Vm* vm, VmValue[] args) {
    vm.require_audio()!;
    Platform* platform = vm.game.platform;
    String path = asset_path(vm.diagnostics.file_path, args[0].sval.text);
    foreach (index, clip : platform.audio_clips) {
        if (clip.path == path) return int_value((int)index);
    }
    if (platform.audio_clips.len() >= MAX_AUDIO_CLIPS || platform.audio_samples == MAX_AUDIO_SAMPLES) {
        vm.native_fault("audio clip limit reached.")!;
    }
    File? file = file::open(path, "rb");
    if (catch err = file) {
        vm.diagnostics.error(VM, *vm.cursor_span, "could not open audio clip.");
        return VM_ERROR~;
    }
    defer file.close();
    long? size = file.size();
    if (catch err = size) {
        vm.diagnostics.error(VM, *vm.cursor_span, "could not read audio clip.");
        return VM_ERROR~;
    }
    if (size <= 0 || size > MAX_FILE_BYTES) vm.native_fault("audio clip has an invalid file size.")!;
    char[]? data = alloc::alloc_array_try(mem, char, (sz)size);
    if (catch err = data) {
        vm.diagnostics.error(VM, *vm.cursor_span, "could not allocate audio file data.");
        return VM_ERROR~;
    }
    defer free(data.ptr);
    sz? bytes = file.read(data);
    if (catch err = bytes) {
        vm.diagnostics.error(VM, *vm.cursor_span, "could not read audio clip.");
        return VM_ERROR~;
    }
    if (bytes != size) vm.native_fault("could not read audio clip.")!;

    AudioClip clip;
    int count;
    short* samples = decode_ogg(data.ptr, (int)size, MAX_AUDIO_SAMPLES - platform.audio_samples,
                                &clip.channels, &clip.rate, &count);
    if (samples == null) vm.native_fault("could not decode Ogg Vorbis clip within the audio limits.")!;
    clip.samples = samples[:count];
    clip.path = path.copy(mem);
    int handle = (int)platform.audio_clips.len();
    platform.audio_clips.push(clip);
    platform.audio_samples += count;
    return int_value(handle);
}

fn VmValue? native_audio_play(Vm* vm, VmValue[] args) {
    vm.require_audio()!;
    Platform* platform = vm.game.platform;
    int handle = args[0].ival;
    if (handle < 0 || handle >= platform.audio_clips.len()) {
        vm.native_fault("audio clip handle is not loaded.")!;
    }
    if (platform.play_audio_clip != null) {
        platform.play_audio_clip(platform, &platform.audio_clips[handle], *vm.cursor_span)!;
    }
    return {};
}

fn void Platform.clear_audio_clips(Platform* self) {
    foreach (clip : self.audio_clips) {
        free_ogg(clip.samples.ptr);
        free(clip.path.ptr);
    }
    self.audio_clips.free();
    self.audio_samples = 0;
}
