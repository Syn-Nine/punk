//-----------------------------------------------------------------------------
// structure and utilities for the bytecode image
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------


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
    int global_count;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void? ProgramImage.dump(ProgramImage* image) {

    io::printn("\nImage Dump:");

    for (int ii = 0; ii < image.code.len(); ii++) {
        VmInst* i = &image.code[ii];
        io::printf("%d:", ii);
        switch (i.op) {
            case RANGE_LIST: io::printfn("  %%%d = RANGE_LIST %%%d, %%%d, type %d", i.dst, i.src1, i.src2, i.src3);
            case LIST_LENGTH: io::printfn("  %%%d = LIST_LENGTH %%%d", i.dst, i.src1);
            case CHECK_FOR_WRITE: io::printfn("  CHECK_FOR_WRITE operands %d, count %d", i.src2, i.src3);
            case ENTER_GLOBAL_FOR: io::printfn("  ENTER_GLOBAL_FOR global %d, path %d, count %d", i.dst, i.src2, i.src3);
            case LEAVE_GLOBAL_FOR: io::printn("  LEAVE_GLOBAL_FOR");
            case CHECK_GLOBAL_FOR_WRITE: io::printfn("  CHECK_GLOBAL_FOR_WRITE global %d, push %d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
            case LOAD_INT:   io::printfn("  %%%d = LOAD_INT %d", i.dst, image.statics[i.src1].data.ival);
            case LOAD_FLOAT: io::printfn("  %%%d = LOAD_FLOAT %f", i.dst, image.statics[i.src1].data.fval);
            case LOAD_ENUM: io::printfn("  %%%d = LOAD_ENUM %s", i.dst, image.statics[i.src1].data.eval.spelling);
            case LOAD_STRING: io::printfn("  %%%d = LOAD_STRING \"%s\"", i.dst, image.statics[i.src1].data.sval.text);
            case LOAD_TYPE: io::printfn("  LOAD_TYPE %d", i.src1);
            //
            case CAST_INT_TO_FLOAT: io::printfn("  %%%d = CAST_INT_TO_FLOAT %%%d", i.dst, i.src1);
            case CAST_TO_STRING: io::printfn("  %%%d = CAST_TO_STRING %%%d", i.dst, i.src1);
            case CAST_TO_INT: io::printfn("  %%%d = CAST_TO_INT %%%d", i.dst, i.src1);
            case LIST_NEW: io::printfn("  %%%d = LIST_NEW type %d, operands %d, count %d", i.dst, i.src1, i.src2, i.src3);
            case OBJECT_NEW: io::printfn("  OBJECT_NEW operands %d, count %d", i.src2, i.src3);
            case OBJECT_INSERT: io::printfn("  OBJECT_INSERT slot %d, path %d, count %d", i.dst, i.src2, i.src3);
            case OBJECT_LENGTH: io::printfn("  OBJECT_LENGTH %%%d", i.src1);
            case OBJECT_KEY: io::printfn("  OBJECT_KEY %%%d, %%%d", i.src1, i.src2);
            case INDEX_VALUE: io::printfn("  %%%d = INDEX_VALUE %%%d, %%%d", i.dst, i.src1, i.src2);
            case INDEX_STORE: io::printfn("  INDEX_STORE slot %d, %%%d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
            case BEGIN_ASSIGNMENT: io::printn("  BEGIN_ASSIGNMENT");
            case END_ASSIGNMENT: io::printn("  END_ASSIGNMENT");
            case LIST_PUSH: io::printfn("  LIST_PUSH slot %d, %%%d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
            case LIST_CONTAINS: io::printfn("  %%%d = LIST_CONTAINS %%%d, %%%d", i.dst, i.src1, i.src2);
            case LIST_IS_EMPTY: io::printfn("  %%%d = LIST_IS_EMPTY %%%d", i.dst, i.src1);
            case RELEASE_TEMPS: io::printfn("  RELEASE_TEMPS first %d, count %d", i.src1, i.src2);
            case COERCE_VALUE: io::printfn("  %%%d = COERCE_VALUE %%%d, type %d", i.dst, i.src1, i.src2);
            //
            case LOAD_GLOBAL: io::printfn("  %%%d = LOAD_GLOBAL %d", i.dst, i.src1);
            case STORE_GLOBAL: io::printfn("  STORE_GLOBAL %d, %%%d", i.dst, i.src1);
            case BEGIN_STATIC: io::printfn("  BEGIN_STATIC global %d", i.src1);
            case END_STATIC: io::printn("  END_STATIC");
            //
            case LOAD_LOCAL: io::printfn("  %%%d = LOAD_LOCAL %d", i.dst, i.src1);
            case STORE_LOCAL: io::printfn("  STORE_LOCAL %d, %%%d", i.dst, i.src1);
            //
            case LOAD_FALSE: io::printfn("  %%%d = LOAD_FALSE", i.dst);
            case LOAD_TRUE: io::printfn("  %%%d = LOAD_TRUE", i.dst);
            //
            case CONCAT_STRING: io::printfn("  %%%d = CONCAT_STRING %%%d, %%%d", i.dst, i.src1, i.src2);
            case ADD: io::printfn("  %%%d = ADD %%%d, %%%d", i.dst, i.src1, i.src2);
            case SUB: io::printfn("  %%%d = SUB %%%d, %%%d", i.dst, i.src1, i.src2);
            case MUL: io::printfn("  %%%d = MUL %%%d, %%%d", i.dst, i.src1, i.src2);
            case DIV: io::printfn("  %%%d = DIV %%%d, %%%d", i.dst, i.src1, i.src2);
            case POW: io::printfn("  %%%d = POW %%%d, %%%d", i.dst, i.src1, i.src2);
            case MOD: io::printfn("  %%%d = MOD %%%d, %%%d", i.dst, i.src1, i.src2);
            //
            case CMP_EQ: io::printfn("  %%%d = CMP_EQ %%%d, %%%d", i.dst, i.src1, i.src2);
            case CMP_NE: io::printfn("  %%%d = CMP_NE %%%d, %%%d", i.dst, i.src1, i.src2);
            case CMP_LT: io::printfn("  %%%d = CMP_LT %%%d, %%%d", i.dst, i.src1, i.src2);
            case CMP_LE: io::printfn("  %%%d = CMP_LE %%%d, %%%d", i.dst, i.src1, i.src2);
            case CMP_GT: io::printfn("  %%%d = CMP_GT %%%d, %%%d", i.dst, i.src1, i.src2);
            case CMP_GE: io::printfn("  %%%d = CMP_GE %%%d, %%%d", i.dst, i.src1, i.src2);
            case JUMP: io::printfn("  JUMP %d", i.src1);
            case BRANCH_BOOL: io::printfn("  BRANCH_BOOL %%%d, %d, %d", i.src1, i.src2, i.src3);
            case NEG: io::printfn("  %%%d = NEG %%%d", i.dst, i.src1);
            case NOT: io::printfn("  %%%d = NOT %%%d", i.dst, i.src1);
            //
            case STOP: io::printfn("  STOP");
            //
            case CALL_NATIVE: io::printfn("  CALL_NATIVE %d, %%%d, %d", i.src1, i.src2, i.src3);
            case MOV: io::printfn("  MOV %%%d, %%%d", i.dst, i.src1);
            //
            case CALL_USER: io::printfn("  CALL_USER %d, %%%d, %d", i.src1, i.src2, i.src3);
            case RET: io::printfn("  RET %%%d", i.src1);
            case RET_VOID: io::printn("  RET_VOID");
            //
            default:
                image.diagnostics.report_vm_dump_unknown_instruction(i.op);
                io::printn(i.op);
                return BC_ERROR~;
        }
    }

    io::printn("");

}



//-----------------------------------------------------------------------------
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
}


//-----------------------------------------------------------------------------
fn void ProgramImage.init(ProgramImage* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
}


//-----------------------------------------------------------------------------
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


//-----------------------------------------------------------------------------
fn void ProgramImage.reserve_globals(ProgramImage* self, int count) {
    self.global_count = count;
}