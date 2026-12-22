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

struct SplitFieldPlan {
    SourceSpan length_span;
    String separator;
    int index;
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
    List{AffinePlan} affine_plans;
    List{BranchReduction} branch_reductions;
    List{RecordUpdatePlan} record_updates;
    List{SplitFieldPlan} split_fields;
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
fn void ProgramImage.destroy(&self) {
    self.code.free();
    self.vector_operands.free();
    self.borrowed_operands.free();
    self.object_fields.free();
    self.index_receivers.free();
    self.integer_updates.free();
    foreach (&value : self.statics) {
        if (value.kind.matrix_like()) value.clear_value();
    }
    self.statics.free();
    self.value_types.free();
    foreach (text : self.folded_const_strings) {
        mem::free(text.ptr);
    }
    self.folded_const_strings.free();
    self.functions.free();
    self.affine_plans.free();
    self.branch_reductions.free();
    self.record_updates.free();
    self.split_fields.free();
    self.native_funcs.free();
    self.func_lookup.free();
    self.global_names.free();
    self.timers.free();
    self.bindings.free();
}


//---------------------------------------------------------
fn void ProgramImage.init(&self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;

    // Compiled carts outlive the temporary allocator used during a reload.
    self.code.init(mem, 0);
    self.vector_operands.init(mem, 0);
    self.borrowed_operands.init(mem, 0);
    self.object_fields.init(mem, 0);
    self.index_receivers.init(mem, 0);
    self.integer_updates.init(mem, 0);
    self.statics.init(mem, 0);
    self.value_types.init(mem, 0);
    self.folded_const_strings.init(mem, 0);
    self.functions.init(mem, 0);
    self.affine_plans.init(mem, 0);
    self.branch_reductions.init(mem, 0);
    self.record_updates.init(mem, 0);
    self.split_fields.init(mem, 0);
    self.native_funcs.init(mem, 0);
    self.func_lookup.init(mem);
    self.global_names.init(mem);
    self.timers.init(mem, 0);
    self.bindings.init(mem, 0);
}


//---------------------------------------------------------
fn void ProgramImage.register_native(&self, String name, SignatureId sig_id, NativeFnPtr func, EaseCurve curve = null) {
    FuncId idx = (int)self.native_funcs.len();
    self.native_funcs.push({ func, curve });
    self.symbols.declare(name, FUNCTION_NATIVE, {}, STORAGE_INVALID, idx, sig_id);
}


//---------------------------------------------------------
fn void ProgramImage.reserve_globals(&self, int count) {
    self.global_count = count;
}