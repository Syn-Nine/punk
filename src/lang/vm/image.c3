//---------------------------------------------------------
// structure and utilities for the bytecode image
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


struct ProgramImage {
    List{VmInst} code;
    List{VmValue} statics;
    List{VmType} value_types;
    List{String} folded_const_strings;
    List{VmFunction} functions;
    List{NativeFn} native_funcs;
    HashMap{String,int} func_lookup;
    HashMap{String,int} native_lookup;
    Diagnostics* diagnostics;
    SymbolTable* symbols;
    String game_title;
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
fn bool dump_shared_instruction(VmInst i) {
    switch (i.op) {
        case VALIDATE_PARAMETERS: io::printfn("  VALIDATE_PARAMETERS %d", i.src1);
        case LOAD_TYPE: io::printfn("  LOAD_TYPE %d", i.src1);
        case CAST_INT_TO_FLOAT:
        case CAST_TO_STRING:
        case CAST_TO_INT:
        case LIST_LENGTH:
        case LIST_IS_EMPTY:
        case NEG:
        case NOT:
            io::printfn("  %%%d = %s %%%d", i.dst, i.op, i.src1);
        case RANGE_LIST:
        case SLICE_VALUE:
            io::printfn("  %%%d = %s mode %d, operands %d, count %d", i.dst, i.op, i.src1, i.src2, i.src3);
        case RANGE_TEST:
        case RANGE_ADVANCE:
            io::printfn("  %%%d = %s %%%d, %%%d, step %d", i.dst, i.op, i.src1, i.src2, i.src3);
        case MAKE_REFERENCE:
            io::printfn("  %%%d = MAKE_REFERENCE slot %d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
        case OBJECT_NEW:
            io::printfn("  %s operands %d, count %d", i.op, i.src2, i.src3);
        case ENTER_FOR_STORAGE: io::printfn("  ENTER_FOR_STORAGE slot %d, source %%%d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
        case FOR_STORAGE_VALUE: io::printfn("  %%%d = FOR_STORAGE_VALUE", i.dst);
        case LEAVE_FOR_STORAGE:
        case BEGIN_ASSIGNMENT:
        case END_ASSIGNMENT:
        case END_STATIC:
        case RET_VOID:
            io::printfn("  %s", i.op);
        case LIST_NEW:
        case MATRIX_NEW:
        case VECTOR_NEW: io::printfn("  %%%d = %s type %d, operands %d, count %d", i.dst, i.op, i.src1, i.src2, i.src3);
        case OBJECT_INSERT: io::printfn("  OBJECT_INSERT slot %d, path %d, count %d", i.dst, i.src2, i.src3);
        case OBJECT_LENGTH:
        case RET:
            io::printfn("  %s %%%d", i.op, i.src1);
        case OBJECT_KEY: io::printfn("  OBJECT_KEY %%%d, %%%d", i.src1, i.src2);
        case INDEX_VALUE:
        case LIST_CONTAINS:
        case CONCAT_STRING:
        case ADD:
        case SUB:
        case MUL:
        case DIV:
        case POW:
        case MOD:
        case CMP_EQ:
        case CMP_NE:
        case CMP_LT:
        case CMP_LE:
        case CMP_GT:
        case CMP_GE:
            io::printfn("  %%%d = %s %%%d, %%%d", i.dst, i.op, i.src1, i.src2);
        case LIST_MUTATE:
            io::printfn("  LIST_MUTATE slot %d, value %d, index %d, operation %d", i.dst, i.src1, i.src2, i.src3);
        case INDEX_STORE:
            io::printfn("  %s slot %d, %%%d, path %d, count %d", i.op, i.dst, i.src1, i.src2, i.src3);
        case RELEASE_TEMPS: io::printfn("  RELEASE_TEMPS first %d, count %d", i.src1, i.src2);
        case COERCE_VALUE: io::printfn("  %%%d = COERCE_VALUE %%%d, type %d", i.dst, i.src1, i.src2);
        case LOAD_GLOBAL:
        case LOCAL_IS_UNSET:
        case LOAD_LOCAL:
            io::printfn("  %%%d = %s %d", i.dst, i.op, i.src1);
        case STORE_GLOBAL:
        case STORE_LOCAL:
            io::printfn("  %s %d, %%%d", i.op, i.dst, i.src1);
        case BEGIN_STATIC: io::printfn("  BEGIN_STATIC global %d", i.src1);
        case LOAD_FALSE:
        case LOAD_TRUE:
            io::printfn("  %%%d = %s", i.dst, i.op);
        default: return false;
    }
    return true;
}

fn void? ProgramImage.dump(ProgramImage* image) {

    io::printn("\nImage Dump:");

    for (int ii = 0; ii < image.code.len(); ii++) {
        VmInst* i = &image.code[ii];
        io::printf("%d:", ii);
        switch (i.op) {
            case LOAD_INT:   io::printfn("  %%%d = LOAD_INT %d", i.dst, image.statics[i.src1].data.ival);
            case LOAD_FLOAT: io::printfn("  %%%d = LOAD_FLOAT %f", i.dst, image.statics[i.src1].data.fval);
            case LOAD_ENUM: io::printfn("  %%%d = LOAD_ENUM %s", i.dst, image.statics[i.src1].data.eval.spelling);
            case LOAD_STRING: io::printfn("  %%%d = LOAD_STRING \"%s\"", i.dst, image.statics[i.src1].data.sval.text);
            //
            //
            //
            //
            //
            //
            case JUMP: io::printfn("  JUMP %d", i.src1);
            case BRANCH_BOOL: io::printfn("  BRANCH_BOOL %%%d, %d, %d", i.src1, i.src2, i.src3);
            //
            case STOP: io::printfn("  STOP");
            //
            case CALL_NATIVE: io::printfn("  CALL_NATIVE %d, %%%d, %d", i.src1, i.src2, i.src3);
            case MOV: io::printfn("  MOV %%%d, %%%d", i.dst, i.src1);
            //
            case CALL_USER: io::printfn("  CALL_USER %d, %%%d, %d", i.src1, i.src2, i.src3);
            //
            default:
                if (!dump_shared_instruction(*i)) {
                    image.diagnostics.report_vm_dump_unknown_instruction(i.op);
                    io::printn(i.op);
                    return BC_ERROR~;
                }
        }
    }

    io::printn("");

}



//---------------------------------------------------------
fn void ProgramImage.destroy(ProgramImage* self) {
    self.code.free();
    self.statics.free();
    self.value_types.free();
    foreach (text : self.folded_const_strings) {
        mem::free(text.ptr);
    }
    self.folded_const_strings.free();
    self.functions.free();
    self.native_funcs.free();
    self.native_lookup.free();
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
fn void ProgramImage.register_native(ProgramImage* self, String name, SignatureId sig_id, NativeFnPtr func) {
    FuncId idx = (int)self.native_funcs.len();
    self.native_funcs.push({ name, sig_id, func });
    self.native_lookup.set(name, idx);
    self.symbols.declare(
        name,
        FUNCTION_NATIVE,
        {},
        STORAGE_INVALID,
        idx,
        sig_id
    );
}


//---------------------------------------------------------
fn void ProgramImage.reserve_globals(ProgramImage* self, int count) {
    self.global_count = count;
}