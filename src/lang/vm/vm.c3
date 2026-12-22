//---------------------------------------------------------
// virtual machine structures and utilities
//---------------------------------------------------------
module punk;
import std::collections;
import std::io;
import std::time::clock;

//---------------------------------------------------------
// CONSTANTS
//---------------------------------------------------------

const int MAX_FRAME_DEPTH = 1024;
const int MAX_STRING_SCRATCH_BYTES = 64 * 1024;
const int MAX_STACK_SIZE = 64 * 1024 * 1024;

//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

enum VmOp : char {
    LOAD_INT,
    LOAD_FLOAT,
    LOAD_STRING, LOAD_TYPE,
    LOAD_ENUM, LOAD_AGGREGATE,
    CONCAT_STRING,
    LIST_NEW, VECTOR_NEW, DOT_VECTOR, COLLECTION_LENGTH, STRING_PREFIX, STRING_PREFIX_LITERAL, SPLIT_FIELD_LENGTH, PARSE_INT_LOCAL, MATRIX_NEW, MATRIX_COORDINATE,
    OBJECT_NEW, OBJECT_INSERT, OBJECT_LENGTH, OBJECT_KEY,
    LIST_LENGTH,
    RANGE_LIST, RANGE_TEST, RANGE_ADVANCE, RANGE_NEXT, RANGE_NEXT_LOCAL, RANGE_NEXT_NATIVE, RANGE_NEXT_LIST, RANGE_NEXT_REFERENCE_RECURRENCE, RANGE_NEXT_PACKED_COPIES, RANGE_NEXT_AFFINE_CALL, RANGE_NEXT_BRANCH_REDUCTION, RANGE_NEXT_RECORD_UPDATE, SLICE_VALUE,
    ENTER_FOR_STORAGE, FOR_STORAGE_VALUE, FOR_INDEX_VALUE, INDEX_VALUE_STORE, FOR_INDEX_VALUE_STORE,
    LEAVE_FOR_STORAGE,
    MAKE_REFERENCE, BIND_LOCAL_LIST_REFERENCE,
    INDEX_VALUE, INDEX_REFERENCE, INDEX_STATIC_KEY, INDEX_STATIC_INT, INDEX_STATIC_ADD_PAIR, VALIDATE_REFERENCE,
    INDEX_STORE, INDEX_STORE_ONE, INDEX_STORE_STATIC, INDEX_UPDATE_INT, MAKE_REFERENCE_SHORT,
    TRY_MEMBER_ADD, TRY_MEMBER_SUB, TRY_MEMBER_MUL,
    BEGIN_ASSIGNMENT, END_ASSIGNMENT,
    LIST_MUTATE,
    LIST_CONTAINS,
    LIST_IS_EMPTY,
    COERCE_VALUE,
    RELEASE_TEMPS,

    LOAD_GLOBAL,
    STORE_GLOBAL,
    BEGIN_STATIC, END_STATIC,

    LOAD_LOCAL,
    STORE_LOCAL, LOCAL_IS_UNSET,

    LOAD_FALSE,
    LOAD_TRUE,

    CAST_INT_TO_FLOAT,
    CAST_TO_INT,
    CAST_TO_STRING,

    ADD, ADD_STORE_LOCAL, INT_RIGHT_CONST, INT_RIGHT_COMPARE, INT_RIGHT_COMPARE_BRANCH,
    SUB, FLOAT_CONST,
    MUL,
    LOOP_DOT_PACK, INT_DIV_CONST,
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
    BRANCH_BOOL, BRANCH_ADD_LOCAL, LOCAL_BRANCH, COMPARE_BRANCH, INDEX_STORE_PAIR,

    NEG,
    NOT,

    STOP, RESTART, QUIT, VECTOR_PRODUCT_PAIR,
    ARITHMETIC_STORE,

    CALL, CALL_NATIVE, CALL_NATIVE_TEMP, CALL_NATIVE_LOCAL_NUMBER, CALL_READONLY_STRINGS, CALL_USER, CALL_USER_TEMP, VALIDATE_PARAMETERS,
    MOV,

    RET,
    RET_VOID,
}

enum VmValueKind : char {
    BOOL, INT, FLOAT, STRING, ENUM, LIST, OBJ, TYPE_VALUE, REFERENCE, VECTOR, MATRIX, MATRIX_CELL,
    INVALID,
}


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------


struct VmInst {
    SourceSpan span;
    VmOp op;
    VmOp first_op;
    char run_length;
    char vector_lane; // Static component index plus one, or zero.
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
    inline VmListItems items;
    usz refs;
    TypeId type_id;
}


struct VmType {
    TypeKind kind;
    TypeId child_id;
    VectorShape vector;
    MatrixShape matrix;
}


union VmValueData {
    int ival;
    float fval;
    long wide_int;
    double wide_float;
    bool bval;
    VmString sval;
    VmEnum eval;
    VmList* list;
    VmObject* object;
    VmMatrix* matrix;
    MatrixCoordinate coordinate;
    VmReference* reference;
    VectorInts ivec;
    VectorFloats fvec;
}


struct VmValue (Printable) {
    inline VmValueData data;
    ulong revision;
    VmValueKind kind;
    VectorShape vector;
    bool wide;
}


struct VmFunction {
    String name;
    int code_start;
    int code_count;
    int register_count;
    int param_count;
    bool integer_leaf;
    bool numeric_leaf;
    int affine_plan; // One plus the image index, or zero.
}


struct VmFrame {
    int function; 
    int register_base;
    int register_count;
    int return_ip;
    int return_register;
    sz for_storage_base;
    sz static_init_base;
}

struct Handler {
    int  function;
    bool has_guard;
}

enum VmControl { RUNNING, RESTART, STOP, QUIT }

fn String VmControl.keyword(VmControl control) {
    switch (control) {
        case RESTART: return "restart";
        case STOP: return "stop";
        case QUIT: return "quit";
        case RUNNING: return "";
    }
}

struct Vm {
    inline RegisterStack stack;
    VmValue reference_lane; // Scalar materialized by a component reference read.
    ProgramImage* image;
    Game* game;
    Diagnostics* diagnostics;
    VmFrame[MAX_FRAME_DEPTH] frames;
    HashMap{int,Handler} handler_lookup;
    SourceSpan* cursor_span;
    List{VmValue} globals;
    List{AssignmentBackup} assignment_backups;
    bool assignment_active;
    List{ForStorageGuard} for_storage_guards;
    List{int} static_initializers;
    int[64] object_member_hints;
    VmControl control;
    int initial_seed;
    ulong random_state;
    int simulation_ticks;
    Clock monotonic_start;
    bool limit_instructions;
    long instructions_remaining;
    char* string_scratch;
    int frame_ptr;
    int inst_ptr;
}



//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn void? Vm.init(&self, Diagnostics* diagnostics, ProgramImage* image, int seed) {
    self.diagnostics = diagnostics;
    self.image = image;
    self.frame_ptr = -1;
    self.initial_seed = seed;
    self.random_state = (ulong)(long)seed;
    self.monotonic_start = clock::now();
    char[]? scratch = alloc::alloc_array_try(mem, char, MAX_STRING_SCRATCH_BYTES);
    if (catch err = scratch) {
        return self.runtime_error({}, "could not allocate the string scratch buffer.")~;
    }
    self.string_scratch = scratch.ptr;
    if (catch err = self.stack.create()) {
        self.diagnostics.error(VM, {}, "could not initialize the register stack.");
        free(self.string_scratch);
        self.string_scratch = null;
        return VM_ERROR~;
    }
    // VM storage survives the temporary allocator pool around each draw.
    self.globals.init(mem, 0);
    self.assignment_backups.init(mem, 0);
    self.for_storage_guards.init(mem, 0);
    self.static_initializers.init(mem, 0);
    self.reserve_globals();
    if (!diagnostics.quiet) io::printn("Output:");
}


//---------------------------------------------------------
fn void Vm.destroy(&self) {
    free(self.string_scratch);
    foreach (&value : self.globals) {
        value.clear_value();
    }
    self.globals.free();
    self.assignment_backups.free();
    self.for_storage_guards.free();
    self.static_initializers.free();
    self.stack.destroy();
}


//---------------------------------------------------------
fn void? Vm.initialize_game(&self) {
    self.dispatch_global()!;
    if (self.control == RUNNING) self.dispatch_game_handler(START)!;
}


//---------------------------------------------------------
fn void? Vm.dispatch_global(&self) {
    int? ftn = self.image.func_lookup.get("__global");
    if (catch err = ftn) {
        return self.runtime_error({}, "program image has no global initializer.")~;
    }
    if (self.control == STOP || self.control == QUIT) return;
    self.control = RUNNING;
    foreach (&value : self.globals) value.clear_value();
    return self.run_root(ftn);
}


//---------------------------------------------------------
fn void? Vm.dispatch_game_handler(&self, HandlerKind kind) {
    int stored = self.image.game_handlers[kind];
    if (stored) self.run_root(stored - 1)!;
}


//---------------------------------------------------------
fn void? Vm.dispatch_test(&self, String name) {
    int? ftn = self.image.func_lookup.get(string::format(tmem, "__test_%s", name));
    if (catch err = ftn) {
        self.diagnostics.error(LANG_TEST, {}, string::format(mem, "test case `%s` not found.", name));
        return VM_ERROR~;
    }
    return self.run_root(ftn);
}



//---------------------------------------------------------
fn void? Vm.run_root(&self, int func_idx) {
    if (self.control != RUNNING) return;
    self.push_frame(func_idx, -1, {})!;
    defer {
        if (self.assignment_active) self.finish_assignment(false);
        self.unwind_frames();
    }
    return self.execute();
}


//---------------------------------------------------------
fn void? Vm.push_frame(&self, int func_idx, int dst, SourceSpan span, int initialized_parameters = 0) {
    if (self.frame_ptr + 1 >= MAX_FRAME_DEPTH) {
        return self.runtime_error(span, "call frame limit exceeded.")~;
    }
    VmFunction* func = &self.image.functions[func_idx];
    if (catch err = self.ensure_capacity(func.register_count)) {
        String message = err == VM_ERROR ? "register stack limit exceeded." : "could not grow the register stack.";
        return self.runtime_error(span, message)~;
    }

    int base = self.count;
    self.frames[++self.frame_ptr] = {
        .function = func_idx,
        .register_base = base,
        .register_count = func.register_count,
        .return_ip = self.inst_ptr,
        .return_register = dst,
        .for_storage_base = self.for_storage_guards.len(),
        .static_init_base = self.static_initializers.len(),
    };
    self.count += func.register_count;
    foreach (&value : self.data[base + initialized_parameters:func.register_count - initialized_parameters]) {
        value.kind = INVALID;
        value.revision = 0;
        value.wide = false;
    }
    self.inst_ptr = func.code_start;
}


//---------------------------------------------------------
fn void Vm.pop_frame(&self) {
    VmFrame frame = self.frames[self.frame_ptr--];
    while (self.static_initializers.len() > frame.static_init_base) self.static_initializers.pop()!!;
    while (self.for_storage_guards.len() > frame.for_storage_base) self.leave_for_storage();
    foreach (&value : self.data[frame.register_base:frame.register_count]) {
        // A subsequent frame initializes any slots it does not receive as arguments.
        if (value.kind.owns_storage()) value.clear_value();
    }
    self.count = frame.register_base;
    self.inst_ptr = frame.return_ip;
}


//---------------------------------------------------------
fn void Vm.unwind_frames(&self) {
    while (self.frame_ptr >= 0) self.pop_frame();
}


//---------------------------------------------------------
fn void? Vm.validate_call_references(&self, SourceSpan span, VmValue[] args) {
    foreach (arg : args) {
        if (arg.kind == REFERENCE) self.resolve_reference(span, arg.reference)!;
    }
}


//---------------------------------------------------------
fn void? Vm.call_user(&self, VmInst inst) {
    if (inst.src1 < 0 || inst.src1 >= self.image.functions.len() ||
        inst.src3 != self.image.functions[inst.src1].param_count) {
        return self.runtime_error(inst.span, "invalid function call target or argument count.")~;
    }
    VmValue[] operands = self.instruction_operands(inst.span, inst.src2, inst.src3)!;
    self.narrow_operands(inst.span, operands, call: true)!;
    VmFunction* function = &self.image.functions[inst.src1];
    if (function.integer_leaf && self.try_integer_leaf(function, operands, inst.dst)!) return;
    if (function.numeric_leaf && self.try_numeric_leaf(function, operands, inst.dst)!) return;
    int args_base = self.current_frame().register_base + inst.src2;
    self.push_frame(inst.src1, inst.dst, inst.span, initialized_parameters: inst.src3)!;
    // Stack growth can move the allocation. Resolve offsets after the push.
    int params_base = self.current_frame().register_base;
    for (int i = 0; i < inst.src3; i++) {
        VmValue* arg = &self.data[args_base + i];
        self.data[params_base + i] = *arg;
        *arg = { .kind = INVALID };
    }
}


//---------------------------------------------------------
fn void? Vm.return_from_frame(&self, VmValue* source) {
    int dst = self.current_frame().return_register;
    VmValue result = { .kind = INVALID };
    if (dst >= 0 && source != null) {
        result = *source;
        *source = { .kind = INVALID };
    }
    self.pop_frame();
    if (dst >= 0) {
        defer (catch err) result.clear_value();
        self.reg(dst)!.replace_value(result);
    }
}


//---------------------------------------------------------
fn void Vm.reserve_globals(&self) {
    for (int i = 0; i < self.image.global_count; i++) {
        self.globals.push({ .kind = INVALID });
    }
}


//---------------------------------------------------------
fn VmFrame* Vm.current_frame(&self) {
    return &self.frames[self.frame_ptr];
}


//---------------------------------------------------------
fn int Vm.absolute_address(&self, int address) @inline {
    return address < 0 ? address : self.current_frame().register_base + address;
}

fn VmValue[] Vm.frame_registers(&self) @inline {
    if (self.frame_ptr < 0) return {};
    VmFrame* frame = self.current_frame();
    return self.data[frame.register_base:frame.register_count];
}


//---------------------------------------------------------
fn VmValue*? Vm.frame_register(&self, VmValue[] registers, int idx) @inline {
    if ((uint)idx >= registers.len) {
        self.diagnostics.report_vm_invalid_register_address(idx, (int)registers.len);
        return VM_ERROR~;
    }
    return &registers[idx];
}


//---------------------------------------------------------
fn VmValue*? Vm.reg(&self, int idx) @inline {
    if (self.frame_ptr < 0) {
        self.diagnostics.report_vm_invalid_frame_ptr();
        return VM_ERROR~;
    }
    return self.frame_register(self.frame_registers(), idx);
}


//---------------------------------------------------------
fn VmValue*? Vm.global_at(&self, int idx) {
    if (idx < 0 || idx >= self.globals.len()) {
        self.diagnostics.report_vm_invalid_global_address(idx, (int)self.globals.len());
        return VM_ERROR~;
    }
    return &self.globals[idx];
}


//---------------------------------------------------------
fn sz? VmValue.to_format(&self, Formatter* formatter) @dynamic {
    DString out = dstring::new(mem); defer out.free();
    switch (self.kind) {
        case BOOL: out.appendf(self.bval ? "true" : "false");
        case INT: out.appendf("%d", self.integer());
        case FLOAT: out.appendf("%.8f", self.floating());
        case STRING:
        case TYPE_VALUE: out.append(self.sval.text);
        case ENUM: out.append(self.eval.spelling);
        case OBJ:
            out.append("{");
            foreach (i, member : self.object.members) {
                if (i > 0) out.append(", ");
                out.appendf("%s: %s", member.key, member.value);
            }
            out.append("}");
        case MATRIX:
            VmMatrix* matrix = self.matrix;
            out.appendf("mat<%d,%d>[", matrix.shape.columns, matrix.shape.rows);
            for (int i = 0; i < matrix.cells.len; i++) {
                if (i) out.append(", ");
                out.appendf("%s", matrix_component(*self, i));
            }
            out.append("]");
        case VECTOR:
            out.append("[");
            for (int i = 0; i < self.vector.lanes; i++) {
                if (i) out.append(", ");
                out.appendf("%s", vector_lane_value(*self, i));
            }
            out.append("]");
        case LIST:
            out.append("[");
            foreach (i, item : self.list.items) {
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

fn bool Vm.execution_interrupted(&self) @inline =>
    self.diagnostics.has_errors || self.control != RUNNING;

fn fault Vm.runtime_error(Vm* vm, SourceSpan span, String message) {
    vm.diagnostics.error(VM, span, message);
    return VM_ERROR;
}

fn bool Vm.can_charge(Vm* vm, long count) @inline => !vm.limit_instructions || vm.instructions_remaining >= count;

fn void Vm.charge(Vm* vm, long count) @inline {
    if (vm.limit_instructions) vm.instructions_remaining -= count;
}
