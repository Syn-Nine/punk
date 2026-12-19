//---------------------------------------------------------
// bindings to native function calls
//---------------------------------------------------------
module punk;
import std::collections;

alias FuncId = int;
const FuncId FUNC_INVALID = -1;
alias NativeFnPtr = fn VmValue?(Vm*, VmValue[] args);

//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

struct NativeBinding {
    String name;
    NativeFnPtr fn_ptr;
}

struct NativeFn {
    NativeFnPtr func;
    EaseCurve curve;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn void Compiler.register_punk_natives(Compiler* self) {
    self.register_math_natives();
    self.register_vector_natives();
    self.register_matrix_natives();
    self.register_collection_natives();
    self.register_string_natives();
    self.register_random_natives();
    self.register_chrono_natives();
    self.register_input_natives();
    self.register_drawing_natives();
    self.register_type_predicates();
    self.register_assertion_natives();
    self.register_io_natives();
    self.register_builtin("restart", {}, TYPE_INVALID, &native_restart);
}

fn void Compiler.register_builtin(Compiler* self, String name, TypeId[] params, TypeId result, NativeFnPtr func, bool variadic = false) {
    List{CallParameter} arguments;
    defer arguments.free();
    foreach (type : params) arguments.push({ .type = type });
    SignatureId signature = self.checker.signatures.insert(arguments.array_view(), result, variadic);
    self.image.register_native(name, signature, func);
}

fn void Compiler.register_named_builtin(Compiler* self, String name, CallParameter[] params, TypeId result, NativeFnPtr func,
    CallResultType infer_result = null, EaseCurve curve = null) {
    SignatureId signature = self.checker.signatures.insert(params, result, false, binds_arguments: true);
    self.checker.signatures.sigs[signature].infer_result = infer_result;
    self.image.register_native(name, signature, func, curve);
}

fn void Compiler.register_named_group(Compiler* self, NativeBinding[] bindings, CallParameter[] params, TypeId result) {
    foreach (binding : bindings) self.register_named_builtin(binding.name, params, result, binding.fn_ptr);
}

fn VmValue? native_restart(Vm* vm, VmValue[] args) {
    vm.restart_requested = true;
    return {};
}

fn VmValue Vm.native_error(Vm* vm, String message) {
    vm.diagnostics.error(VM, *vm.cursor_span, message);
    return { .kind = INVALID };
}
