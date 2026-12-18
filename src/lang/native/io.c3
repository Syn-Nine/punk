module punk;
import std::io;

fn void Compiler.register_io_natives(Compiler* self) {
    self.register_builtin("print", {}, TYPE_INVALID, &native_print, true);
}

fn VmValue native_print(Vm* vm, VmValue[]* args) {
    DString out = dstring::new(mem); defer out.free();
    foreach (a : *args) {
        out.appendf("%s", a);
    }
    if (vm.diagnostics.quiet) {
        io::fprintfn(io::stderr(), "%s", out);
    } else {
        io::printn(out);
    }
    return {};
}
