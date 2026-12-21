//---------------------------------------------------------
// structures and utilities for the intermediate representation
//---------------------------------------------------------
module punk;
import std::collections;

//---------------------------------------------------------
// ENUMERATIONS
//---------------------------------------------------------

// Ordinary IR instructions use the bytecode opcode directly.
alias IrOp = VmOp;


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

alias IrInst = VmInst;

struct IrValue {
    TypeKind kind;
    union {
        int ival;
        float fval;
    }
    bool constant;
}

struct IrBlock {
    List{IrInst} inst;
    VmInst terminator;
    bool closed;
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
    ProgramImage* image;
    HashMap{String, int} enum_ids;
    Diagnostics* diagnostics;
    int block_ptr;
    int func_ptr;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn void IrBuilder.init(&self, Diagnostics* diagnostics, ProgramImage* image) {
    self.diagnostics = diagnostics;
    self.image = image;
}
    

//---------------------------------------------------------
fn IrBlock* IrBuilder.get_bp(IrBuilder* b) {
    return &b.blocks[b.block_ptr];
}


//---------------------------------------------------------
fn IrFunction* IrBuilder.get_fp(IrBuilder* b) {
    return &b.funcs[b.func_ptr];
}


//---------------------------------------------------------
fn int IrBuilder.next_addr(&self) => self.get_fp().next_addr();

fn int IrFunction.next_addr(IrFunction* fp) {
    return (int)fp.values.len();
}



//---------------------------------------------------------
fn int IrBuilder.make_basic_block(IrBuilder* b) {
    int idx = (int)b.blocks.len();
    b.blocks.push({ .ftn = b.func_ptr });
    b.get_fp().block_ptrs.push(idx);
    return idx;
}


//---------------------------------------------------------
fn int IrBuilder.make_binary(IrBuilder* b, SourceSpan span, IrOp op, int lhs, int rhs) {
    IrFunction* fp = b.get_fp();
    TypeKind k0 = fp.values[lhs].kind;
    TypeKind k1 = fp.values[rhs].kind;
    TypeKind kind = INT;
    if (k0 == FLOAT || k1 == FLOAT) kind = FLOAT;
    if (op == DIV) kind = FLOAT;
    if (k0 == VECTOR || k1 == VECTOR) kind = VECTOR;
    // A product of two vectors can also produce a heap-backed matrix.
    if (k0 == MATRIX || k1 == MATRIX || (op == MUL && k0 == VECTOR && k1 == VECTOR)) kind = MATRIX;
    if (k0 == VAR || k1 == VAR) kind = VAR;
    if (op == CONCAT_STRING) kind = STRING;
    switch (op) {
        case CMP_EQ..CMP_GE: kind = BOOL;
        default: break;
    }
    return b.emit_value(kind, op, span, lhs, rhs);
}


//---------------------------------------------------------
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
        lhs_value = left.kind == FLOAT ? left.fval : (float)left.ival;
        rhs_value = right.kind == FLOAT ? right.fval : (float)right.ival;
    } else {
        lhs_value = (double)left.ival;
        rhs_value = (double)right.ival;
    }

    bool? value = compare_numbers(op, lhs_value, rhs_value);
    if (catch err = value) return dst;
    function.values[dst].constant = true;
    function.values[dst].ival = (int)value;
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.make_bool(IrBuilder* b, SourceSpan span, bool value) {
    IrOp op = value ? LOAD_TRUE : LOAD_FALSE;
    int dst = b.emit_value(BOOL, op, span);
    b.get_fp().values[dst] = { .kind = BOOL, .constant = true, .ival = (int)value };
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.pack_operands(IrBuilder* b, int[] operands) {
    int start = (int)b.operands.len();
    b.operands.push_all(operands);
    return start;
}


//---------------------------------------------------------
fn void IrBuilder.release_temps(IrBuilder* b, SourceSpan span, int first, int end) {
    IrFunction* func = b.get_fp();
    for (int reg = first; reg < end; reg++) {
        TypeKind kind = func.values[reg].kind;
        if (kind == LIST || kind == OBJ || kind == STRING || kind == VAR || kind == REFERENCE || kind == MATRIX) {
            b.emit(RELEASE_TEMPS, span, src1: reg, src2: end - reg);
            return;
        }
    }
}


//---------------------------------------------------------
fn int IrBuilder.make_call(IrBuilder* b, SourceSpan span, IrOp op, int id, List{int} args, TypeKind result_kind) {
    IrBlock* bp = b.get_bp();
    int dst = -1;
    if (result_kind != INVALID) dst = b.reserve_value(result_kind);
    int op_start = b.pack_operands(args.array_view());
    IrInst inst = { .op = op, .dst = dst, .src1 = id, .src2 = op_start, .src3 = (int)args.len(), .span = span };
    bp.inst.push(inst);
    return dst;
}



//---------------------------------------------------------
fn int IrBuilder.make_float(IrBuilder* b, SourceSpan span, float value) {
    int dst = b.load_static(span, LOAD_FLOAT, FLOAT, float_value(value));
    b.get_fp().values[dst] = { .kind = FLOAT, .fval = value, .constant = true };
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.make_function(IrBuilder* b, String name) {
    int ftn = (int)b.funcs.len();
    b.funcs.push({ .name = name });
    return ftn;
}


//---------------------------------------------------------
fn bool IrBuilder.known_stored_int(IrBuilder* b, int value) {
    IrValue type = b.get_fp().values[value];
    if (type.kind == INT && type.constant) return true;
    IrBlock* block = b.get_bp();
    if (block.inst.is_empty()) return false;
    IrInst producer = block.inst[block.inst.len() - 1];
    // The remainder against an int32 divisor always fits in int32.
    return producer.dst == value && producer.op == INT_RIGHT_CONST && producer.src2 == (int)VmOp.MOD;
}


//---------------------------------------------------------

//---------------------------------------------------------
fn int IrBuilder.make_int(IrBuilder* b, SourceSpan span, int value) {
    int dst = b.load_static(span, LOAD_INT, INT, int_value(value));
    b.get_fp().values[dst] = { .kind = INT, .ival = value, .constant = true };
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.add_static(&self, VmValue value) {
    int slot = (int)self.image.statics.len();
    self.image.statics.push(value);
    return slot;
}

fn int IrBuilder.load_static(&self, SourceSpan span, IrOp op, TypeKind kind, VmValue value) {
    return self.emit_value(kind, op, span, self.add_static(value));
}

fn int IrBuilder.add_static_string(&self, String text) {
    return self.add_static({ .kind = STRING, .sval.text = text });
}


//---------------------------------------------------------
fn int IrBuilder.emit_value(IrBuilder* b, TypeKind kind, IrOp op, SourceSpan span,
    int src1 = 0, int src2 = 0, int src3 = 0) {
    int dst = b.reserve_value(kind);
    b.emit(op, span, dst, src1, src2, src3);
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.make_neg(IrBuilder* b, SourceSpan span, int expr) {
    IrFunction* fp = b.get_fp();
    IrValue operand = fp.values[expr];
    int dst = b.emit_value(operand.kind, NEG, span, expr);
    if (operand.constant) {
        if (operand.kind == INT && operand.ival != int::min) {
            fp.values[dst] = { .kind = INT, .constant = true, .ival = -operand.ival };
        } else if (operand.kind == FLOAT) {
            fp.values[dst] = { .kind = FLOAT, .constant = true, .fval = -operand.fval };
        }
    }
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.make_not(IrBuilder* b, SourceSpan span, int expr) {
    IrFunction* fp = b.get_fp();
    IrValue operand = fp.values[expr];
    int dst = b.emit_value(operand.kind, NOT, span, expr);
    if (operand.constant) fp.values[dst] = { .kind = operand.kind, .constant = true, .ival = (int)!operand.ival };
    return dst;
}


//---------------------------------------------------------
fn int IrBuilder.reserve_value(IrBuilder* b, TypeKind kind) {
    IrFunction* func = b.get_fp();
    int dst = func.next_addr();
    func.values.push({ .kind = kind });
    return dst;
}


//---------------------------------------------------------
fn void IrBuilder.emit_mov(IrBuilder* b, SourceSpan span, int dst, int src) {
    b.emit(MOV, span, dst, src);
}


//---------------------------------------------------------
fn void IrBuilder.close_block(&self, VmInst terminator) {
    IrBlock* block = self.get_bp();
    block.terminator = terminator;
    block.closed = true;
}

fn void IrBuilder.end_jump(&self, SourceSpan span, int target) {
    self.close_block(make_instruction(JUMP, span, src1: target));
}

fn void IrBuilder.end_branch(&self, SourceSpan span, int condition, int true_target, int false_target) {
    self.close_block(make_instruction(BRANCH_BOOL, span, src1: condition, src2: true_target, src3: false_target));
}

fn void IrBuilder.end_range_next(&self, SourceSpan span, int cursor, int end, int body, int exit) {
    self.close_block(make_instruction(RANGE_NEXT, span, cursor, end, body, exit));
}

fn void IrBuilder.make_ret_void(&self, SourceSpan span) {
    self.close_block(make_instruction(RET_VOID, span));
}


//---------------------------------------------------------
fn int IrBuilder.make_enum(IrBuilder* b, SourceSpan span, String spelling) {
    int id = b.enum_ids.get(spelling) ?? -1;
    if (id < 0) {
        id = (int)b.enum_ids.len();
        b.enum_ids.set(spelling, id);
    }
    return b.load_static(span, LOAD_ENUM, ENUM, { .kind = ENUM, .eval = { id, spelling } });
}


//---------------------------------------------------------
fn int IrBuilder.make_static_string(IrBuilder* b, SourceSpan span, String value) {
    return b.emit_value(STRING, LOAD_STRING, span, b.add_static_string(value));
}


//---------------------------------------------------------
fn void IrBuilder.end_control(IrBuilder* b, SourceSpan span, IrOp op) {
    b.close_block(make_instruction(op, span));
}


//---------------------------------------------------------

//---------------------------------------------------------
fn void IrBuilder.reserve_slots(IrBuilder* b, int count) {
    IrFunction* fp = b.get_fp();
    for (int i = 0; i < count; i++) {
        fp.values.push({ .kind =  INVALID});
    }
}

//---------------------------------------------------------
fn void IrBuilder.set_block(IrBuilder* b, int idx) {
    b.block_ptr = idx;
}


//---------------------------------------------------------
fn void IrBuilder.set_function(IrBuilder* b, int idx) {
    b.func_ptr = idx;
}



//---------------------------------------------------------
fn void? IrBuilder.verify_func(IrBuilder* b, int ftn) {
    IrFunction* function = &b.funcs[ftn];
    foreach (bidx : function.block_ptrs) {
        IrBlock* block = &b.blocks[bidx];
        if (!block.closed) {
            b.diagnostics.report_irbuilder_func_failed_bb_closed_check(function.name, bidx);
            return IR_ERROR~;
        }

        VmInst term = block.terminator;
        bool range = term.op == RANGE_NEXT;
        bool conditional = range || term.op == BRANCH_BOOL;
        if (!conditional && term.op != JUMP) continue;
        if (!b.valid_target(ftn, conditional ? term.src2 : term.src1)) {
            b.diagnostics.report_irbuilder_func_failed_invalid_branch_jump_target(term.span);
            return IR_ERROR~;
        }
        if (!conditional) continue;
        if (!b.valid_target(ftn, term.src3)) {
            b.diagnostics.report_irbuilder_func_failed_invalid_false_target(term.span);
            return IR_ERROR~;
        }
        int condition = range ? term.dst : term.src1;
        bool valid = (uint)condition < function.values.len();
        if (valid) {
            TypeKind kind = function.values[condition].kind;
            valid = range
                ? kind == INT && (uint)term.src1 < function.values.len() && function.values[term.src1].kind == INT
                : kind == BOOL || kind == VAR;
        }
        if (!valid) {
            b.diagnostics.report_irbuilder_func_failed_invalid_branch_condition(term.span);
            return IR_ERROR~;
        }
    }
}


//---------------------------------------------------------
fn bool IrBuilder.valid_target(IrBuilder* b, int ftn, int target) {
    return target >= 0 && target < b.blocks.len() && b.blocks[target].ftn == ftn;
}

fn void IrBuilder.emit(&self, IrOp op, SourceSpan span, int dst = 0, int src1 = 0, int src2 = 0, int src3 = 0) {
    self.get_bp().inst.push(make_instruction(op, span, dst, src1, src2, src3));
}

fn VmInst make_instruction(VmOp op, SourceSpan span, int dst = 0, int src1 = 0, int src2 = 0, int src3 = 0) {
    return { .op = op, .span = span, .dst = dst, .src1 = src1, .src2 = src2, .src3 = src3 };
}
