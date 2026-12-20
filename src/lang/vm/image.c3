//---------------------------------------------------------
// structure and utilities for the bytecode image
//---------------------------------------------------------
module punk;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


struct IndexedIntegerUpdate {
    SourceSpan index_span;
    VmOp operation;
}

struct ObjectFieldInitializer {
    String key;
    int source;
    TypeId type;
}

struct ProgramImage {
    List{VmInst} code;
    List{int} vector_operands;
    List{int} borrowed_operands;
    List{ObjectFieldInitializer} object_fields;
    List{SourceSpan} index_receivers;
    List{IndexedIntegerUpdate} integer_updates;
    List{VmValue} statics;
    List{VmType} value_types;
    List{String} folded_const_strings;
    List{VmFunction} functions;
    List{NativeFn} native_funcs;
    HashMap{String,int} func_lookup;
    Diagnostics* diagnostics;
    SymbolTable* symbols;
    String game_title;
    TypeId integer_list_type;
    TypeId string_list_type;
    TypeId dynamic_list_type;
    TypeId grid_type;
    TypeId integer_type;
    int global_count;
    HashMap{String,int} global_names;
    List{TimerHandler} timers;
    List{InputHandler} bindings;
    int[HandlerKind::len] game_handlers;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------


//---------------------------------------------------------
fn void ProgramImage.destroy(ProgramImage* self) {
    self.code.free();
    self.vector_operands.free();
    self.borrowed_operands.free();
    self.object_fields.free();
    self.index_receivers.free();
    self.integer_updates.free();
    self.statics.free();
    self.value_types.free();
    foreach (text : self.folded_const_strings) {
        mem::free(text.ptr);
    }
    self.folded_const_strings.free();
    self.functions.free();
    self.native_funcs.free();
    self.func_lookup.free();
    self.global_names.free();
    self.timers.free();
    self.bindings.free();
}


//---------------------------------------------------------
fn void ProgramImage.init(ProgramImage* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
}


//---------------------------------------------------------
fn void ProgramImage.register_native(ProgramImage* self, String name, SignatureId sig_id, NativeFnPtr func, EaseCurve curve = null) {
    FuncId idx = (int)self.native_funcs.len();
    self.native_funcs.push({ func, curve });
    self.symbols.declare(name, FUNCTION_NATIVE, {}, STORAGE_INVALID, idx, sig_id);
}


//---------------------------------------------------------
fn void ProgramImage.reserve_globals(ProgramImage* self, int count) {
    self.global_count = count;
}