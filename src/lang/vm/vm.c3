//-----------------------------------------------------------------------------
// virtual machine structures and utilities
//-----------------------------------------------------------------------------
module punk;
import std::collections;
import std::io;

//-----------------------------------------------------------------------------
// CONSTANTS
//-----------------------------------------------------------------------------

const int MAX_FRAME_DEPTH = 1024;
const int MAX_STRING_SCRATCH_BYTES = 64 * 1024;
const int MAX_STACK_SIZE = 64 * 1024 * 1024;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum VmOp {
    LOAD_INT,
    LOAD_FLOAT,
    LOAD_STRING,
    LOAD_ENUM,
    CONCAT_STRING,
    LIST_NEW,
    LIST_LENGTH,
    RANGE_LIST,
    CHECK_FOR_WRITE,
    INDEX_VALUE,
    INDEX_STORE,
    LIST_PUSH,
    LIST_CONTAINS,
    LIST_IS_EMPTY,
    COERCE_VALUE,
    RELEASE_TEMPS,

    LOAD_GLOBAL,
    STORE_GLOBAL,

    LOAD_LOCAL,
    STORE_LOCAL,

    LOAD_FALSE,
    LOAD_TRUE,

    CAST_INT_TO_FLOAT,
    CAST_TO_INT,
    CAST_TO_STRING,

    ADD,
    SUB,
    MUL,
    DIV,
    POW,
    MOD,

    CMP_EQ,
    CMP_NE,
    CMP_LT,
    CMP_LE,
    CMP_GT,
    CMP_GE,
    JUMP,
    BRANCH_BOOL,

    NEG,
    NOT,

    STOP,

    CALL_NATIVE,
    MOV,

    RET,
    RET_VOID,
}

enum VmValueKind {
    BOOL, INT, FLOAT, STRING, ENUM, LIST,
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


struct RuntimeString {
    int refs; // string reference counter
}


struct VmString {
    String text;
    RuntimeString* owner; // null for a borrowed static literal
}


struct VmEnum {
    int id;
    String spelling; // borrowed from the cart source, like a static string literal
}


struct VmList {
    List{VmValue} items;
    usz refs;
    TypeId type_id;
}


struct VmType {
    TypeKind kind;
    TypeId child_id;
}


union VmValueData {
    int ival;
    float fval;
    bool bval;
    VmString sval;
    VmEnum eval;
    VmList* list;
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


struct VmFrame {
    int function; 
    int register_base;
    int register_count;
    int return_ip;
    int return_register;
}

struct Handler {
    int  function;
    bool has_guard;
}

struct Vm {
    ProgramImage* image;
    Diagnostics* diagnostics;
    RegisterStack stack;
    VmFrame[MAX_FRAME_DEPTH] frames;
    HashMap{int,Handler} handler_lookup;
    SourceSpan* cursor_span;
    List{VmValue} globals;
    char* string_scratch;
    int frame_ptr;
    int inst_ptr;
    int register_count;
}



//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void? Vm.ensure_frame_capacity(Vm* self, int count) {
    if ((long)self.frame_ptr + count >= MAX_FRAME_DEPTH) {
        self.diagnostics.error(VM, {}, "call frame limit exceeded.");
        return VM_ERROR~;
    }
}


//-----------------------------------------------------------------------------
fn void? Vm.init(Vm* self, Diagnostics* diagnostics, ProgramImage* image) {
    self.diagnostics = diagnostics;
    self.image = image;
    char[]? scratch = alloc::alloc_array_try(mem, char, MAX_STRING_SCRATCH_BYTES);
    if (catch err = scratch) {
        self.diagnostics.error(VM, {}, "could not allocate the string scratch buffer.");
        return VM_ERROR~;
    }
    self.string_scratch = scratch.ptr;
    if (catch err = self.stack.create()) {
        self.diagnostics.error(VM, {}, "could not initialize the register stack.");
        free(self.string_scratch);
        self.string_scratch = null;
        return VM_ERROR~;
    }
    self.reserve_globals();
    io::printn("Output:");
}


//-----------------------------------------------------------------------------
fn void Vm.destroy(Vm* self) {
    free(self.string_scratch);
    foreach (&value : self.globals) {
        value.clear_value();
    }
    self.globals.free();
    self.stack.destroy();
}


//-----------------------------------------------------------------------------
fn void? Vm.dispatch_global(Vm* self) {
    int? ftn = self.image.func_lookup.get("__global");
    if (catch err = ftn) {
        self.diagnostics.error(VM, {}, "program image has no global initializer.");
        return VM_ERROR~;
    }
    self.inst_ptr = self.image.functions[ftn].code_start;
    self.push_root_frame(ftn)!;
    defer self.pop_root_frame();
    self.execute()!;
}


//-----------------------------------------------------------------------------
fn void? Vm.dispatch_if_defined(Vm* self, String name) {
    int? ftn = self.image.func_lookup.get(name);
    if (catch err = ftn) return; // An optional handler may be absent.
    self.inst_ptr = self.image.functions[ftn].code_start;
    self.push_root_frame(ftn)!;
    defer self.pop_root_frame();
    self.execute()!;
}


//-----------------------------------------------------------------------------
fn void? Vm.dispatch_test(Vm* self, String name) {
    int? ftn = self.image.func_lookup.get(string::format(tmem, "__test_%s", name));
    if (catch err = ftn) {
        self.diagnostics.error(LANG_TEST, {}, string::format(mem, "test case `%s` not found.", name));
        return VM_ERROR~;
    }
    self.inst_ptr = self.image.functions[ftn].code_start;
    self.push_root_frame(ftn)!;
    defer self.pop_root_frame();
    self.execute()!;
}



//-----------------------------------------------------------------------------
fn void? Vm.push_root_frame(Vm* self, int func_idx) {
    VmFunction* func = &self.image.functions[func_idx];
    if (catch err = self.stack.ensure_capacity(func.register_count)) {
        String message = err == VM_ERROR ? "register stack limit exceeded." : "could not grow the register stack.";
        self.diagnostics.error(VM, {}, message);
        return VM_ERROR~;
    }
    
    VmFrame frame = {
        .function = func_idx,
        .register_base = 0,
        .register_count = func.register_count,
        .return_ip = -1,
        .return_register = -1
    };
    
    for (int i = 0; i < frame.register_count; i++) {
        self.stack.data[frame.register_base + i] = { .kind = INVALID };
    }

    self.frames[0] = frame;
    self.frame_ptr = 0;
    self.register_count = frame.register_count;
}


//-----------------------------------------------------------------------------
fn void Vm.pop_root_frame(Vm* self) {
    // RET and STOP may already have set frame_ptr to -1.
    VmFrame* frame = &self.frames[0];
    for (int i = 0; i < frame.register_count; i++) {
        VmValue* value = &self.stack.data[frame.register_base + i];
        value.clear_value();
    }
    self.frame_ptr = -1;
    self.register_count = 0;
}


//-----------------------------------------------------------------------------
fn void Vm.reserve_globals(Vm* self) {
    for (int i = 0; i < self.image.global_count; i++) {
        self.globals.push({ .kind = INVALID });
    }
}


//-----------------------------------------------------------------------------
fn VmFrame* Vm.current_frame(Vm* self) {
    return &self.frames[self.frame_ptr];
}


//-----------------------------------------------------------------------------
fn VmValue*? Vm.reg(Vm* self, int idx) {
    if (self.frame_ptr < 0) {
        self.diagnostics.report_vm_invalid_frame_ptr();
        return VM_ERROR~;
    }

    VmFrame* frame = self.current_frame();
    if (idx < 0 || idx >= frame.register_count) {
        self.diagnostics.report_vm_invalid_register_address(idx, frame.register_count);
        return VM_ERROR~;
    }
    return &self.stack.data[frame.register_base + idx];
}


//-----------------------------------------------------------------------------
fn VmValue*? Vm.global_at(Vm* self, int idx) {
    if (idx < 0 || idx >= self.globals.len()) {
        self.diagnostics.report_vm_invalid_global_address(idx, (int)self.globals.len());
        return VM_ERROR~;
    }
    return &self.globals[idx];
}


//-----------------------------------------------------------------------------
fn sz? VmValue.to_format(&self, Formatter* formatter) @dynamic {
    DString out = dstring::new(mem); defer out.free();
    switch (self.kind) {
        case BOOL: out.appendf(self.data.bval ? "true" : "false");
        case INT: out.appendf("%d", self.data.ival);
        case FLOAT: out.appendf("%.8f", self.data.fval);
        case STRING: out.append(self.data.sval.text);
        case ENUM: out.append(self.data.eval.spelling);
        case LIST:
            out.append("[");
            foreach (i, item : self.data.list.items) {
                if (i > 0) out.append(", ");
                out.appendf("%s", item);
            }
            out.append("]");
        default:
            out.appendf("VmValue cannot print type: %s", self.kind);
            break;
    }
    return formatter.print(out.str_view());
}
