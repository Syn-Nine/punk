//-----------------------------------------------------------------------------
// structure and utilities for the bytecode image
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum VmOp {
    LOAD_INT,
    LOAD_FLOAT,

    LOAD_GLOBAL,
    STORE_GLOBAL,

    LOAD_LOCAL,
    STORE_LOCAL,

    LOAD_FALSE,
    LOAD_TRUE,

    CAST_INT_TO_FLOAT,

    ADD,
    SUB,
    MUL,
    DIV,
    POW,
    MOD,

    NEG,
    NOT,

    STOP,

    CALL_NATIVE,
    MOV,

    RET,
    RET_VOID,
}

enum VmValueKind {
    BOOL,
    INT,
    FLOAT,
    INVALID,
}


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct VmInst {
    SourceSpan span;
    VmOp op;
    int dst;
    int src1;
    int src2;
    int src3;
}

union VmValueData {
    int ival;
    float fval;
    bool bval;
}

struct VmValue (Printable) {
    VmValueKind kind;
    VmValueData data;
}


struct VmFunction {
    String name;
    int code_start;
    int code_count;
    int register_count;
    int param_count;
}


struct ProgramImage {
    List{VmInst} code;
    List{VmValue} statics;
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
fn sz? VmValue.to_format(&self, Formatter* formatter) @dynamic {
    DString out = dstring::new(mem); defer out.free();
    switch (self.kind) {
        case BOOL: out.appendf(self.data.bval ? "true" : "false");
        case INT: out.appendf("%d", self.data.ival);
        case FLOAT: out.appendf("%.8f", self.data.fval);
        default:
            out.appendf("VmValue cannot print type: %s", self.kind);
            break;
    }
    return formatter.print(out.str_view());
}


//-----------------------------------------------------------------------------
fn void? ProgramImage.dump(ProgramImage* image) {

    io::printn("\nImage Dump:");

    for (int ii = 0; ii < image.code.len(); ii++) {
        VmInst* i = &image.code[ii];
        io::printf("%d:", ii);
        switch (i.op) {
            case LOAD_INT:   io::printfn("  %%%d = LOAD_INT %d", i.dst, image.statics[i.src1].data.ival);
            case LOAD_FLOAT: io::printfn("  %%%d = LOAD_FLOAT %f", i.dst, image.statics[i.src1].data.fval);
            //
            case CAST_INT_TO_FLOAT: io::printfn("  %%%d = CAST_INT_TO_FLOAT %%%d", i.dst, i.src1);
            //
            case LOAD_GLOBAL: io::printfn("  %%%d = LOAD_GLOBAL %d", i.dst, i.src1);
            case STORE_GLOBAL: io::printfn("  STORE_GLOBAL %d, %%%d", i.dst, i.src1);
            //
            case LOAD_LOCAL: io::printfn("  %%%d = LOAD_LOCAL %d", i.dst, i.src1);
            case STORE_LOCAL: io::printfn("  STORE_LOCAL %d, %%%d", i.dst, i.src1);
            //
            case LOAD_FALSE: io::printfn("  %%%d = LOAD_FALSE", i.dst);
            case LOAD_TRUE: io::printfn("  %%%d = LOAD_TRUE", i.dst);
            //
            case ADD: io::printfn("  %%%d = ADD %%%d, %%%d", i.dst, i.src1, i.src2);
            case SUB: io::printfn("  %%%d = SUB %%%d, %%%d", i.dst, i.src1, i.src2);
            case MUL: io::printfn("  %%%d = MUL %%%d, %%%d", i.dst, i.src1, i.src2);
            case DIV: io::printfn("  %%%d = DIV %%%d, %%%d", i.dst, i.src1, i.src2);
            case POW: io::printfn("  %%%d = POW %%%d, %%%d", i.dst, i.src1, i.src2);
            case MOD: io::printfn("  %%%d = MOD %%%d, %%%d", i.dst, i.src1, i.src2);
            //
            case NEG: io::printfn("  %%%d = NEG %%%d", i.dst, i.src1);
            case NOT: io::printfn("  %%%d = NOT %%%d", i.dst, i.src1);
            //
            case STOP: io::printfn("  STOP");
            //
            case CALL_NATIVE: io::printfn("  CALL_NATIVE %d, %%%d, %d", i.src1, i.src2, i.src3);
            case MOV: io::printfn("  MOV %%%d, %%%d", i.dst, i.src1);
            //
            case RET: io::printn("  RET");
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