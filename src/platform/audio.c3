module punk;
import sdl3;

const int MAX_AUDIO_VOICES = 32;

fn void? play_desktop_audio(Platform* self, AudioClip* clip, SourceSpan span) {
    if (!self.audio_device) {
        if (!sdl3::initSubSystem({ .audio = true })) return self.audio_error(span, "initialize audio");
        self.audio_device = sdl3::openAudioDevice(sdl3::AUDIO_DEVICE_DEFAULT_PLAYBACK, null);
        if (!self.audio_device) {
            defer sdl3::quitSubSystem({ .audio = true });
            return self.audio_error(span, "open the audio device");
        }
    }

    SdlAudioStream** available = null;
    foreach (&voice : &self.audio_voices) {
        if (*voice != null && sdl3::getAudioStreamQueued(*voice) == 0 &&
            sdl3::getAudioStreamAvailable(*voice) == 0) {
            sdl3::destroyAudioStream(*voice);
            *voice = null;
        }
        if (*voice == null && available == null) available = voice;
    }
    if (available == null) return;

    SdlAudioSpec format = { .format = S16, .channels = clip.channels, .freq = clip.rate };
    SdlAudioStream* stream = sdl3::createAudioStream(&format, null);
    if (stream == null) return self.audio_error(span, "create an audio stream");
    if (!sdl3::bindAudioStream(self.audio_device, stream) ||
        !sdl3::putAudioStreamData(stream, clip.samples.ptr, (int)clip.samples.len * 2) ||
        !sdl3::flushAudioStream(stream)) {
        defer sdl3::destroyAudioStream(stream);
        return self.audio_error(span, "play the audio clip");
    }
    *available = stream;
}

fn void? Platform.audio_error(Platform* self, SourceSpan span, String operation) {
    self.diagnostics.error(VM, span, string::tformat("could not %s (SDL: %s).", operation, ((ZString)sdl3::getError()).str_view()));
    return VM_ERROR~;
}

fn void stop_desktop_audio(Platform* self) {
    foreach (&voice : &self.audio_voices) {
        if (*voice == null) continue;
        sdl3::destroyAudioStream(*voice);
        *voice = null;
    }
}

fn void Platform.shutdown_desktop_audio(Platform* self) {
    stop_desktop_audio(self);
    if (self.audio_device) {
        sdl3::closeAudioDevice(self.audio_device);
        sdl3::quitSubSystem({ .audio = true });
    }
}
