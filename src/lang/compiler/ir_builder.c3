//-----------------------------------------------------------------------------
// structures and utilities for the intermediate representation
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

//-----------------------------------------------------------------------------
// ENUMERATIONS
//-----------------------------------------------------------------------------

enum IrOp {
    LOAD_INT,
    LOAD_FLOAT,
    LOAD_STRING, LOAD_TYPE,
    LOAD_ENUM,
    CONCAT_STRING,
    LIST_NEW,
    OBJECT_NEW, OBJECT_INSERT, OBJECT_LENGTH, OBJECT_KEY,
    LIST_LENGTH,
    RANGE_LIST,
    CHECK_FOR_WRITE,
    ENTER_GLOBAL_FOR,
    LEAVE_GLOBAL_FOR,
    CHECK_GLOBAL_FOR_WRITE,
    INDEX_VALUE,
    INDEX_STORE,
    BEGIN_ASSIGNMENT, END_ASSIGNMENT,
    LIST_PUSH,
    LIST_CONTAINS,
    LIST_IS_EMPTY,
    COERCE_VALUE,
    RELEASE_TEMPS,

    LOAD_GLOBAL, STORE_GLOBAL,
    BEGIN_STATIC, END_STATIC,
    LOAD_LOCAL, STORE_LOCAL,
    LOAD_FALSE, LOAD_TRUE,

    CAST_INT_TO_FLOAT, CAST_TO_INT, CAST_TO_STRING,

    ADD, SUB, MUL, DIV, POW, MOD,

    CMP_EQ, CMP_NE, CMP_LT, CMP_LE, CMP_GT, CMP_GE,
    MOV,

    NEG, NOT,

    STOP,

    CALL,
    CALL_NATIVE, CALL_USER,

    RET, RET_VOID,
}

enum IrValueKind {
    BOOL, INT, FLOAT, STRING, ENUM, LIST, OBJ, DYNAMIC, TYPE_VALUE,
    INVALID,
}

enum IrTermKind {
    OPEN, JUMP, BRANCH, RET_VALUE, RET_VOID,
}


//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct IrInst {
    SourceSpan span;
    IrOp op;
    int dst;
    int src1;
    int src2;
    int src3;
}

union IrValueData {
    int ival;
    float fval;
    String sval;
}

struct IrValue {
    IrValueKind kind;
    IrValueData data;
    bool constant;
}

struct IrTerm {
    IrTermKind kind;
    SourceSpan span;
    int condition;
    int jmp_tgt;
    int false_tgt;
}

struct IrBlock {
    List{IrInst} inst;
    IrTerm term;
    int ftn;
}

struct IrFunction {
    List{int} block_ptrs;
    List{IrValue} values;
    String name;
    int param_count;
    bool user_defined;
}

struct IrBuilder {
    List{int} operands;
    List{IrBlock} blocks;
    List{IrFunction} funcs;
    List{IrValue} statics;
    ProgramImage* image;
    Diagnostics* diagnostics;
    SymbolTable* symbols;
    int block_ptr;
    int func_ptr;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn void IrBuilder.init(IrBuilder* self, Diagnostics* diagnostics, SymbolTable* symbols, ProgramImage* image) {
    self.diagnostics = diagnostics;
    self.symbols = symbols;
    self.image = image;
}
    

//-----------------------------------------------------------------------------
fn void IrBuilder.destroy(IrBuilder* b) {
    // b.constants.free();
    
    // foreach (b : b.blocks) {
    //     b.inst.free();
    // }
    // b.blocks.free();
    
    // foreach (f : b.funcs) {    
    //     f.values.free();
    //     f.block_ptrs.free();
    // }
    // b.funcs.free();
    
    // b.operands.free();
}


//-----------------------------------------------------------------------------
fn IrBlock* IrBuilder.get_bp(IrBuilder* b) {
    return &b.blocks[b.block_ptr];
}


//-----------------------------------------------------------------------------
fn IrFunction* IrBuilder.get_fp(IrBuilder* b) {
    return &b.funcs[b.func_ptr];
}


//-----------------------------------------------------------------------------
fn int IrFunction.next_addr(IrFunction* fp) {
    return (int)fp.values.len();
}


//-----------------------------------------------------------------------------
fn int IrBuilder.next_static(IrBuilder* b) {
    return (int)b.statics.len();
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_basic_block(IrBuilder* b, int func_ptr = -1) {
    int idx = (int)b.blocks.len();
    b.blocks.push({
        .ftn = func_ptr,
        .term = { .kind = OPEN }
    });
    if (func_ptr > -1) {
        b.funcs[func_ptr].block_ptrs.push(idx);
    }
    return idx;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_binary(IrBuilder* b, SourceSpan span, IrOp op, int lhs, int rhs) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    IrValueKind k0 = fp.values[lhs].kind;
    IrValueKind k1 = fp.values[rhs].kind;
    IrValueKind kind = INT;
    if (k0 == FLOAT || k1 == FLOAT) kind = FLOAT;
    if (op == DIV) kind = FLOAT;
    if (op == CONCAT_STRING) kind = STRING;
    switch (op) {
        case CMP_EQ:
        case CMP_NE:
        case CMP_LT:
        case CMP_LE:
        case CMP_GT:
        case CMP_GE: kind = BOOL;
        default: break;
    }
    IrValue v = { .kind = kind };
    int addr = fp.next_addr();
    fp.values.push(v);
    IrInst inst = { .op = op, .dst = addr, .src1 = lhs, .src2 = rhs, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
// Source expressions use stable operands. Generated loop tests use make_binary
// directly because a range cursor can change on each trip around the loop.
fn int IrBuilder.make_comparison(IrBuilder* b, SourceSpan span, IrOp op, int lhs, int rhs) {
    int dst = b.make_binary(span, op, lhs, rhs);
    IrFunction* function = b.get_fp();
    IrValue left = function.values[lhs];
    IrValue right = function.values[rhs];
    if (!left.constant || !right.constant) return dst;

    bool numeric = (left.kind == INT || left.kind == FLOAT) && (right.kind == INT || right.kind == FLOAT);
    bool boolean_equality = left.kind == BOOL && right.kind == BOOL && (op == CMP_EQ || op == CMP_NE);
    if (!numeric && !boolean_equality) return dst;

    // Match the VM: int pairs compare exactly, mixed pairs promote to float.
    double lhs_value, rhs_value;
    if (left.kind == FLOAT || right.kind == FLOAT) {
        lhs_value = left.kind == FLOAT ? left.data.fval : (float)left.data.ival;
        rhs_value = right.kind == FLOAT ? right.data.fval : (float)right.data.ival;
    } else {
        lhs_value = (double)left.data.ival;
        rhs_value = (double)right.data.ival;
    }

    bool value;
    switch (op) {
        case CMP_EQ: value = lhs_value == rhs_value;
        case CMP_NE: value = lhs_value != rhs_value;
        case CMP_LT: value = lhs_value < rhs_value;
        case CMP_LE: value = lhs_value <= rhs_value;
        case CMP_GT: value = lhs_value > rhs_value;
        case CMP_GE: value = lhs_value >= rhs_value;
        default: return dst;
    }
    function.values[dst].constant = true;
    function.values[dst].data.ival = (int)value;
    return dst;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_bool(IrBuilder* b, SourceSpan span, bool value) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    
    IrValue v = { .kind = BOOL, .constant = true, .data.ival = (int)value };
    int addr = fp.next_addr();
    fp.values.push(v);

    IrOp op = value ? LOAD_TRUE : LOAD_FALSE;    
    IrInst inst = { .op = op, .dst = addr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.pack_operands(IrBuilder* b, int[] operands) {
    int start = (int)b.operands.len();
    foreach (operand : operands) b.operands.push(operand);
    return start;
}


//-----------------------------------------------------------------------------
fn void IrBuilder.release_temps(IrBuilder* b, SourceSpan span, int first, int end) {
    IrFunction* func = b.get_fp();
    for (int reg = first; reg < end; reg++) {
        IrValueKind kind = func.values[reg].kind;
        if (kind == LIST || kind == OBJ || kind == STRING || kind == DYNAMIC) {
            b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = reg, .src2 = end - reg });
            return;
        }
    }
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_call(IrBuilder* b, SourceSpan span, IrOp op, int id, List{int} args, IrValueKind result_kind) {
    IrBlock* bp = b.get_bp();
    int dst = -1;
    if (result_kind != INVALID) dst = b.reserve_value(result_kind);
    int op_start = b.pack_operands(args.array_view());
    IrInst inst = { .op = op, .dst = dst, .src1 = id, .src2 = op_start, .src3 = (int)args.len(), .span = span };
    bp.inst.push(inst);
    return dst;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_empty_string(IrBuilder* b, SourceSpan span) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    
    String value = string::format(mem, "");
    IrValue sval = { .kind = STRING, .data = { .sval = value }, .constant = true };
    int saddr = b.next_static();
    b.statics.push(sval);
    
    IrValue v = { .kind = sval.kind };
    int addr = fp.next_addr();
    fp.values.push(v);

    IrInst inst = { .op = LOAD_STRING, .dst = addr, .src1 = saddr, .span = span };
    bp.inst.push(inst);
    return addr;
}

//-----------------------------------------------------------------------------
fn int IrBuilder.make_float(IrBuilder* b, SourceSpan span, float value) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    
    IrValue sval = { .kind = FLOAT, .data = { .fval = value }, .constant = true };
    int saddr = b.next_static();
    b.statics.push(sval);
    
    int addr = fp.next_addr();
    fp.values.push(sval);

    IrInst inst = { .op = LOAD_FLOAT, .dst = addr, .src1 = saddr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_function(IrBuilder* b, SourceSpan span, String name) {
    int ftn = (int)b.funcs.len();
    b.funcs.push({ .name = name });
    return ftn;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_load_var(IrBuilder* b, IrOp op, IrValueKind kind, SourceSpan span, int slot) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();

    int addr = fp.next_addr();
    fp.values.push({ .kind = kind });

    IrInst inst = { .op = op, .dst = addr, .src1 = slot, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_int(IrBuilder* b, SourceSpan span, int value) {
    // io::printfn("make_int: %d", value);
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    
    IrValue sval = { .kind = INT, .data = { .ival = value }, .constant = true };
    int saddr = b.next_static();
    b.statics.push(sval);
    
    int addr = fp.next_addr();
    fp.values.push(sval);

    IrInst inst = { .op = LOAD_INT, .dst = addr, .src1 = saddr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.emit_value(IrBuilder* b, IrValueKind kind, IrInst inst) {
    inst.dst = b.reserve_value(kind);
    b.get_bp().inst.push(inst);
    return inst.dst;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_neg(IrBuilder* b, SourceSpan span, int expr) {
    // io::printfn("make_neg: %d", expr);
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    IrValueKind kind = fp.values[expr].kind;
    IrValue v = { .kind = kind };
    int addr = fp.next_addr();
    IrValue operand = fp.values[expr];
    if (operand.constant) {
        if (kind == INT && operand.data.ival != int::min) {
            v.constant = true;
            v.data.ival = -operand.data.ival;
        } else if (kind == FLOAT) {
            v.constant = true;
            v.data.fval = -operand.data.fval;
        }
    }
    fp.values.push(v);
    IrInst inst = { .op = NEG, .dst = addr, .src1 = expr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_not(IrBuilder* b, SourceSpan span, int expr) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    IrValueKind kind = fp.values[expr].kind;
    IrValue v = { .kind = kind };
    int addr = fp.next_addr();
    fp.values.push(v);
    if (fp.values[expr].constant) {
        fp.values[addr].constant = true;
        fp.values[addr].data.ival = (int)!fp.values[expr].data.ival;
    }
    IrInst inst = { .op = NOT, .dst = addr, .src1 = expr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn int IrBuilder.reserve_value(IrBuilder* b, IrValueKind kind) {
    IrFunction* func = b.get_fp();
    int dst = func.next_addr();
    func.values.push({ .kind = kind });
    return dst;
}


//-----------------------------------------------------------------------------
fn void IrBuilder.emit_mov(IrBuilder* b, SourceSpan span, int dst, int src) {
    b.get_bp().inst.push({ .op = MOV, .span = span, .dst = dst, .src1 = src });
}


//-----------------------------------------------------------------------------
fn void IrBuilder.end_jump(IrBuilder* b, SourceSpan span, int target) {
    b.get_bp().term = { .kind = JUMP, .span = span, .jmp_tgt = target };
}


//-----------------------------------------------------------------------------
fn void IrBuilder.end_branch(IrBuilder* b, SourceSpan span, int condition, int true_target, int false_target) {
    b.get_bp().term = {
        .kind = BRANCH, .span = span, .condition = condition,
        .jmp_tgt = true_target, .false_tgt = false_target,
    };
}


//-----------------------------------------------------------------------------
fn void IrBuilder.make_ret_void(IrBuilder* b, SourceSpan span) {
    // io::printfn("make_ret_void");
    IrBlock* bp = b.get_bp();
    IrInst inst = { .op = RET_VOID, .span = span };
    bp.inst.push(inst);
    bp.term = { .kind = RET_VOID };
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_enum(IrBuilder* b, SourceSpan span, String spelling) {
    int slot = b.next_static();
    b.statics.push({ .kind = ENUM, .data.sval = spelling, .constant = true });
    return b.emit_value(ENUM, { .op = LOAD_ENUM, .span = span, .src1 = slot });
}


//-----------------------------------------------------------------------------
fn int IrBuilder.make_static_string(IrBuilder* b, SourceSpan span, String value) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();
    
    IrValue sval = { .kind = STRING, .data = { .sval = value }, .constant = true };
    int saddr = b.next_static();
    b.statics.push(sval);
    
    IrValue v = { .kind = sval.kind };
    int addr = fp.next_addr();
    fp.values.push(v);

    IrInst inst = { .op = LOAD_STRING, .dst = addr, .src1 = saddr, .span = span };
    bp.inst.push(inst);
    return addr;
}


//-----------------------------------------------------------------------------
fn void IrBuilder.make_stop(IrBuilder* b, SourceSpan span) {
    // io::printfn("make_halt");
    IrBlock* bp = b.get_bp();
    IrInst inst = { .op = STOP, .span = span };
    bp.inst.push(inst);
}


//-----------------------------------------------------------------------------
fn void IrBuilder.make_store_var(IrBuilder* b, IrOp op, SourceSpan span, int slot, int src) {
    IrFunction* fp = b.get_fp();
    IrBlock* bp = b.get_bp();

    IrInst inst = { .op = op, .dst = slot, .src1 = src, .span = span };
    bp.inst.push(inst);
}


//-----------------------------------------------------------------------------
fn void IrBuilder.reserve_slots(IrBuilder* b, int count) {
    IrFunction* fp = b.get_fp();
    for (int i = 0; i < count; i++) {
        fp.values.push({ .kind =  INVALID});
    }
}

//-----------------------------------------------------------------------------
fn void IrBuilder.set_block(IrBuilder* b, int idx) {
    b.block_ptr = idx;
}


//-----------------------------------------------------------------------------
fn void IrBuilder.set_function(IrBuilder* b, int idx) {
    b.func_ptr = idx;
}



//-----------------------------------------------------------------------------
fn void? IrBuilder.verify_func(IrBuilder* b, int ftn) {
    // make sure all basic blocks are closed
    for (int i = 0; i < b.funcs[ftn].block_ptrs.len(); i++) {
        int bidx = b.funcs[ftn].block_ptrs[i];
        if (b.blocks[bidx].term.kind == OPEN) {
            b.diagnostics.report_irbuilder_func_failed_bb_closed_check(
                b.funcs[ftn].name,
                bidx
            );
            return IR_ERROR~;
        }

        IrTerm term = b.blocks[bidx].term;
        if (term.kind == JUMP || term.kind == BRANCH) {
            if (!b.valid_target(ftn, term.jmp_tgt)) {
                b.diagnostics.report_irbuilder_func_failed_invalid_branch_jump_target(term.span);
                return IR_ERROR~;
            }
        }
        if (term.kind == BRANCH) {
            if (!b.valid_target(ftn, term.false_tgt)) {
                b.diagnostics.report_irbuilder_func_failed_invalid_false_target(term.span);
                return IR_ERROR~;
            }
            if (term.condition < 0 || term.condition >= b.funcs[ftn].values.len() ||
                (b.funcs[ftn].values[term.condition].kind != BOOL &&
                 b.funcs[ftn].values[term.condition].kind != DYNAMIC)) {
                b.diagnostics.report_irbuilder_func_failed_invalid_branch_condition(term.span);
                return IR_ERROR~;
            }
        }
    }
}


//-----------------------------------------------------------------------------
fn bool IrBuilder.valid_target(IrBuilder* b, int ftn, int target) {
    return target >= 0 && target < b.blocks.len() && b.blocks[target].ftn == ftn;
}


//-----------------------------------------------------------------------------
fn void? IrBuilder.dump(IrBuilder* b) {

    io::printn("\nIR Builder Dump:");
    b.dump_statics()!;
    
    for (int i = 0; i < b.funcs.len(); i++) {
        b.dump_func(i)!;
    }

    io::printn("");
}


//-----------------------------------------------------------------------------
fn void? IrBuilder.dump_block(IrBuilder* b, int ftn, int bidx) {
    
    io::printfn("BB_%d:", bidx);
    
    foreach (i : b.blocks[bidx].inst) {
        switch (i.op) {
            case LOAD_INT:   io::printfn("  %%%d = LOAD_INT %d", i.dst, b.statics[i.src1].data.ival);
            case LOAD_FLOAT: io::printfn("  %%%d = LOAD_FLOAT %f", i.dst, b.statics[i.src1].data.fval);
            case LOAD_ENUM: io::printfn("  %%%d = LOAD_ENUM %s", i.dst, b.statics[i.src1].data.sval);
            case LOAD_STRING: io::printfn("  %%%d = LOAD_STRING \"%s\"", i.dst, b.statics[i.src1].data.sval);
            case LOAD_TYPE: io::printfn("  LOAD_TYPE %d", i.src1);
            //
            case CAST_INT_TO_FLOAT: io::printfn("  %%%d = CAST_INT_TO_FLOAT %%%d", i.dst, i.src1);
            case CAST_TO_STRING: io::printfn("  %%%d = CAST_TO_STRING %%%d", i.dst, i.src1);
            case CAST_TO_INT: io::printfn("  %%%d = CAST_TO_INT %%%d", i.dst, i.src1);
            case RANGE_LIST: io::printfn("  %%%d = RANGE_LIST %%%d, %%%d, type %d", i.dst, i.src1, i.src2, i.src3);
            case LIST_LENGTH: io::printfn("  %%%d = LIST_LENGTH %%%d", i.dst, i.src1);
            case CHECK_FOR_WRITE: io::printfn("  CHECK_FOR_WRITE operands %d, count %d", i.src2, i.src3);
            case ENTER_GLOBAL_FOR: io::printfn("  ENTER_GLOBAL_FOR global %d, path %d, count %d", i.dst, i.src2, i.src3);
            case LEAVE_GLOBAL_FOR: io::printn("  LEAVE_GLOBAL_FOR");
            case CHECK_GLOBAL_FOR_WRITE: io::printfn("  CHECK_GLOBAL_FOR_WRITE global %d, push %d, path %d, count %d", i.dst, i.src1, i.src2, i.src3);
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
            case MOV: io::printfn("  %%%d = MOV %%%d", i.dst, i.src1);
            case NEG: io::printfn("  %%%d = NEG %%%d", i.dst, i.src1);
            case NOT: io::printfn("  %%%d = NOT %%%d", i.dst, i.src1);
            //
            case STOP: io::printn("  STOP");
            //
            case CALL_NATIVE: io::printfn("  CALL_NATIVE %s, operand=%d, count=%d", b.image.native_funcs[i.src1].name, i.src2, i.src3);
            //
            case CALL_USER: io::printfn("  CALL_USER %d, operand=%d, count=%d", i.src1, i.src2, i.src3);
            case RET: io::printfn("  RET %%%d", i.src1);
            case RET_VOID: io::printn("  RET_VOID");
            //
            default:
                b.diagnostics.report_irbuilder_dump_unknown_instruction(i);
                return IR_ERROR~;
        }
    }

    IrTerm term = b.blocks[bidx].term;
    switch (term.kind) {
        case JUMP: io::printfn("  JUMP BB_%d", term.jmp_tgt);
        case BRANCH:
            io::printfn("  BRANCH %%%d, BB_%d, BB_%d", term.condition, term.jmp_tgt, term.false_tgt);
        default: break;
    }
}


//-----------------------------------------------------------------------------
fn void? IrBuilder.dump_func(IrBuilder* b, int ftn) {
    
    io::printfn("\nFunction: %s", b.funcs[ftn].name);

    for (int i = 0; i < b.funcs[ftn].block_ptrs.len(); i++) {
        b.dump_block(ftn, b.funcs[ftn].block_ptrs[i])!;
    }
}


//-----------------------------------------------------------------------------
fn void? IrBuilder.dump_statics(IrBuilder* b) {
    io::printn("Static Registers:");
    for (int i = 0; i < b.statics.len(); i++) {
        IrValue entry = b.statics[i];
        switch (entry.kind) {
            case INT: io::printfn("  %d: INT:   %d", i, entry.data.ival);
            case FLOAT: io::printfn("  %d: FLOAT: %f", i, entry.data.fval);
            case STRING: io::printfn("  %d: STRING: %s", i, entry.data.sval);
            case ENUM: io::printfn("  %d: ENUM: %s", i, entry.data.sval);
            default: break;
        }
    }
}
