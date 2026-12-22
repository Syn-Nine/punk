// data structures and utilities for the game cart
module punk;
import std::io;


struct Cart {
    ByteBuffer file_bytes;
    Diagnostics* diagnostics;
    ProgramImage* image;
}


fn void? Cart.load(Cart* self, Diagnostics* diagnostics, String path) {
    diagnostics.info("Loading Game Cart");
    *self = { .diagnostics = diagnostics };
    String error = game_path_error(path);
    if (error.len) {
        diagnostics.error(PLATFORM, {}, error);
        return IO_ERROR~;
    }
    diagnostics.read_game_source(path, &self.file_bytes)!;
    diagnostics.file_bytes = &self.file_bytes;
    self.compile()!;
}


fn void? Cart.compile(Cart* self) {
    // allocate and init the program image
    ProgramImage*? image = alloc::alloc_try(mem, ProgramImage);
    if (catch err = image) {
        self.diagnostics.error(PLATFORM, {}, "could not allocate the program image.");
        return err~;
    }
    *image = {};
    self.image = image;
    self.image.init(self.diagnostics);

    // compile the image using the cart file buffer
    Compiler compiler; defer compiler.destroy();
    compiler.init(self.diagnostics, self.image);
    compiler.compile(self.file_bytes)!;
}


fn void Cart.destroy(Cart* self) {
    if (self.image != null) {
        self.image.destroy();
        free(self.image);
        self.image = null;
    }
    byte_buffer_release(&self.file_bytes);
}