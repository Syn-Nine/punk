module punk;
import sdl3;
import std::io;
import std::io::path;

fn void report_screenshot_failure(String filename) {
    io::fprintfn(io::stderr(), "[ERROR] Failed to save screenshot: %s", filename);
}

fn bool screenshot_filename(String filename) {
    if (filename.len <= 4 || !filename.ends_with(".png")) return false;
    foreach (byte : filename) {
        if (byte < 32 || byte == '/' || byte == '\\' || byte == ':') return false;
    }
    return true;
}

fn void Platform.request_screenshot(Platform* self, String filename) {
    if (self.renderer == null || self.framebuffer == null || !screenshot_filename(filename)) {
        report_screenshot_failure(filename);
        return;
    }
    // The queue and filename must outlive the VM handler's temporary allocations.
    if (!self.screenshots.is_initialized()) self.screenshots.init(mem);
    self.screenshots.push(filename.copy(mem));
}

fn void Platform.clear_screenshot_requests(Platform* self) {
    foreach (filename : self.screenshots) free(filename.ptr);
    self.screenshots.clear();
}

fn SdlSurface* Platform.capture_screenshot(Platform* self) {
    if (self.renderer == null || self.framebuffer == null) return null;
    SdlTexture* previous = sdl3::getRenderTarget(self.renderer);
    defer sdl3::setRenderTarget(self.renderer, previous);
    if (!self.compose_window()) return null;
    // Read the whole window, including the bars outside SDL's logical viewport.
    int width, height;
    SdlRendererLogicalPresentation mode;
    if (!sdl3::getRenderLogicalPresentation(self.renderer, &width, &height, &mode)) return null;
    if (!sdl3::setRenderLogicalPresentation(self.renderer, 0, 0, DISABLED)) return null;
    defer sdl3::setRenderLogicalPresentation(self.renderer, width, height, mode);
    return sdl3::renderReadPixels(self.renderer, null);
}

fn bool save_screenshot(SdlSurface* surface, String filename) => @pool() {
    Path output = (Path)filename;
    // Only overwrite ordinary local files. In particular, avoid blocking on
    // FIFOs or following a link out of the working directory.
    if (surface == null || path::is_link(output) ||
        (path::exists(output) && !path::is_file(output)) ||
        !sdl3::savePNG(surface, filename.zstr_tcopy())) {
        report_screenshot_failure(filename);
        return false;
    }
    io::printfn("[INFO] Saved screenshot: %s", filename);
    return true;
}

fn void Platform.flush_screenshots(Platform* self) {
    if (self.screenshots.is_empty()) return;
    defer self.clear_screenshot_requests();
    SdlSurface* surface = self.capture_screenshot();
    defer if (surface != null) sdl3::destroySurface(surface);
    foreach (filename : self.screenshots) save_screenshot(surface, filename);
}

fn void Platform.save_numbered_screenshot(Platform* self) => @pool() {
    SdlSurface* surface = self.capture_screenshot();
    defer if (surface != null) sdl3::destroySurface(surface);
    char[64] name;
    while (true) {
        ulong index = self.screenshot_index++;
        String filename = index == 0 ? "screenshot.png" : string::bformat(&name, "screenshot-%d.png", index);
        Path output = (Path)filename;
        bool occupied = path::exists(output) || path::is_link(output);
        // A failed write to an unused name is not a filename collision.
        if (save_screenshot(surface, filename) || !occupied || surface == null) break;
    }
}
