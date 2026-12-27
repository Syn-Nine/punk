//---------------------------------------------------------
// diagnostics reports for platform
//---------------------------------------------------------
module punk;

//---------------------------------------------------------
fn void Diagnostics.report_platform_sdl_error(Diagnostics* self, String action, char* message) {
    self.error(PLATFORM, {}, self.format_message("failed to %s: %s.", action, message));
}


//---------------------------------------------------------
fn void Diagnostics.report_platform_failed_to_init_sdl(Diagnostics* self, char* message) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PLATFORM,
        .span = {},
        .message = self.format_message("failed to initialize SDL: %s.", message)
    };
    self.push(d);
}


//---------------------------------------------------------
fn void Diagnostics.report_platform_failed_to_read_file(Diagnostics* self, String path, SourceSpan span = {}) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PLATFORM,
        .span = span,
        .message = self.format_message("failed to read file: %s.", path)
    };
    self.push(d);
}

       
//---------------------------------------------------------
fn void Diagnostics.report_platform_script_size_limit_exceeded(Diagnostics* self, long size, long max_size, SourceSpan span = {}) {
    Diagnostic d = {
        .severity = ERROR,
        .component = PLATFORM,
        .span = span,
        .message = self.format_message("script size limit exceeded, size=%d, max=%d.", size, max_size)
    };
    self.push(d);
}
