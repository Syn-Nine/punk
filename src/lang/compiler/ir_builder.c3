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

enum IrValueKind {
    BOOL, INT, FLOAT, STRING, ENUM, LIST, OBJ, DYNAMIC, TYPE_VALUE, REFERENCE, VECTOR, MATRIX,
    INVALID,
}

enum IrTermKind {
    OPEN, JUMP, BRANCH, RANGE_NEXT, RET_VALUE, RET_VOID, CONTROL,
}


//---------------------------------------------------------
// STRUCTURES
//---------------------------------------------------------

alias IrInst = VmInst;

struct IrValue {
    IrValueKind kind;
    union {
        int ival;
        float fval;
        String sval;
        VmValue* aggregate;
    }
    bool constant;
}

struct IrTerm {
    IrTermKind kind;
    SourceSpan span;
    int condition; // Cursor register for RANGE_NEXT.
    int range_end;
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
    Diagnostics* diagnostics;
    int block_ptr;
    int func_ptr;
}


//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn void IrBuilder.init(IrBuilder* self, Diagnostics* diagnostics) {
    self.diagnostics = diagnostics;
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
fn int IrFunction.next_addr(IrFunction* fp) {
    return (int)fp.values.len();
}



//---------------------------------------------------------
fn int IrBuilder.make_basic_block(IrBuilder* b) {
    int idx = (int)b.blocks.len();
    b.blocks.push({ .ftn = b.func_ptr, .term.kind = OPEN });
    b.get_fp().block_ptrs.push(idx);
    return idx;
}


//---------------------------------------------------------
fn int IrBuilder.make_binary(IrBuilder* b, SourceSpan span, IrOp op, int lhs, int rhs) {
    IrFunction* fp = b.get_fp();
    IrValueKind k0 = fp.values[lhs].kind;
    IrValueKind k1 = fp.values[rhs].kind;
    IrValueKind kind = INT;
    if (k0 == FLOAT || k1 == FLOAT) kind = FLOAT;
    if (op == DIV) kind = FLOAT;
    if (k0 == VECTOR || k1 == VECTOR) kind = VECTOR;
    // A product of two vectors can also produce a heap-backed matrix.
    if (k0 == MATRIX || k1 == MATRIX || (op == MUL && k0 == VECTOR && k1 == VECTOR)) kind = MATRIX;
    if (k0 == DYNAMIC || k1 == DYNAMIC) kind = DYNAMIC;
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
        IrValueKind kind = func.values[reg].kind;
        if (kind == LIST || kind == OBJ || kind == STRING || kind == DYNAMIC || kind == REFERENCE || kind == MATRIX) {
            b.get_bp().inst.push({ .op = RELEASE_TEMPS, .span = span, .src1 = reg, .src2 = end - reg });
            return;
        }
    }
}


//---------------------------------------------------------
fn int IrBuilder.make_call(IrBuilder* b, SourceSpan span, IrOp op, int id, List{int} args, IrValueKind result_kind) {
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
    return b.load_static(span, LOAD_FLOAT, { .kind = FLOAT, .fval = value }, true);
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
fn int IrBuilder.make_load_var(IrBuilder* b, IrOp op, IrValueKind kind, SourceSpan span, int slot) {
    return b.emit_value(kind, op, span, slot);
}


//---------------------------------------------------------
fn int IrBuilder.make_int(IrBuilder* b, SourceSpan span, int value) {
    return b.load_static(span, LOAD_INT, { .kind = INT, .ival = value }, true);
}


//---------------------------------------------------------
fn int IrBuilder.load_static(IrBuilder* b, SourceSpan span, IrOp op, IrValue value, bool track_value = false) {
    int slot = (int)b.statics.len();
    value.constant = true;
    b.statics.push(value);
    int reg = b.emit_value(value.kind, op, span, slot);
    if (track_value) b.get_fp().values[reg] = value;
    return reg;
}


//---------------------------------------------------------
fn int IrBuilder.emit_value(IrBuilder* b, IrValueKind kind, IrOp op, SourceSpan span,
    int src1 = 0, int src2 = 0, int src3 = 0) {
    int dst = b.reserve_value(kind);
    b.get_bp().inst.push({ .op = op, .span = span, .dst = dst, .src1 = src1, .src2 = src2, .src3 = src3 });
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
fn int IrBuilder.reserve_value(IrBuilder* b, IrValueKind kind) {
    IrFunction* func = b.get_fp();
    int dst = func.next_addr();
    func.values.push({ .kind = kind });
    return dst;
}


//---------------------------------------------------------
fn void IrBuilder.emit_mov(IrBuilder* b, SourceSpan span, int dst, int src) {
    b.get_bp().inst.push({ .op = MOV, .span = span, .dst = dst, .src1 = src });
}


//---------------------------------------------------------
fn void IrBuilder.end_jump(IrBuilder* b, SourceSpan span, int target) {
    b.get_bp().term = { .kind = JUMP, .span = span, .jmp_tgt = target };
}


//---------------------------------------------------------
fn void IrBuilder.end_branch(IrBuilder* b, SourceSpan span, int condition, int true_target, int false_target) {
    b.get_bp().term = {
        .kind = BRANCH, .span = span, .condition = condition,
        .jmp_tgt = true_target, .false_tgt = false_target,
    };
}


//---------------------------------------------------------
fn void IrBuilder.end_range_next(IrBuilder* b, SourceSpan span, int cursor, int end, int body, int exit) {
    b.get_bp().term = {
        .kind = RANGE_NEXT, .span = span, .condition = cursor, .range_end = end,
        .jmp_tgt = body, .false_tgt = exit,
    };
}


//---------------------------------------------------------
fn void IrBuilder.make_ret_void(IrBuilder* b, SourceSpan span) {
    // io::printfn("make_ret_void");
    IrBlock* bp = b.get_bp();
    IrInst inst = { .op = RET_VOID, .span = span };
    bp.inst.push(inst);
    bp.term = { .kind = RET_VOID };
}


//---------------------------------------------------------
fn int IrBuilder.make_enum(IrBuilder* b, SourceSpan span, String spelling) {
    return b.load_static(span, LOAD_ENUM, { .kind = ENUM, .sval = spelling });
}


//---------------------------------------------------------
fn int IrBuilder.make_static_string(IrBuilder* b, SourceSpan span, String value) {
    return b.load_static(span, LOAD_STRING, { .kind = STRING, .sval = value });
}


//---------------------------------------------------------
fn void IrBuilder.end_control(IrBuilder* b, SourceSpan span, IrOp op) {
    b.get_bp().inst.push({ .op = op, .span = span });
    b.get_bp().term = { .kind = CONTROL, .span = span };
}


//---------------------------------------------------------
fn void IrBuilder.make_store_var(IrBuilder* b, IrOp op, SourceSpan span, int slot, int src) {
    b.get_bp().inst.push({ .op = op, .dst = slot, .src1 = src, .span = span });
}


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
        IrTerm term = b.blocks[bidx].term;
        if (term.kind == OPEN) {
            b.diagnostics.report_irbuilder_func_failed_bb_closed_check(function.name, bidx);
            return IR_ERROR~;
        }

        if (term.kind == JUMP || term.kind == BRANCH || term.kind == RANGE_NEXT) {
            if (!b.valid_target(ftn, term.jmp_tgt)) {
                b.diagnostics.report_irbuilder_func_failed_invalid_branch_jump_target(term.span);
                return IR_ERROR~;
            }
        }
        if (term.kind == BRANCH || term.kind == RANGE_NEXT) {
            if (!b.valid_target(ftn, term.false_tgt)) {
                b.diagnostics.report_irbuilder_func_failed_invalid_false_target(term.span);
                return IR_ERROR~;
            }
            bool valid = term.condition >= 0 && term.condition < function.values.len();
            if (valid) {
                IrValueKind kind = function.values[term.condition].kind;
                valid = term.kind == RANGE_NEXT
                    ? kind == INT && term.range_end >= 0 && term.range_end < function.values.len() &&
                        function.values[term.range_end].kind == INT
                    : kind == BOOL || kind == DYNAMIC;
            }
            if (!valid) {
                b.diagnostics.report_irbuilder_func_failed_invalid_branch_condition(term.span);
                return IR_ERROR~;
            }
        }
    }
}


//---------------------------------------------------------
fn bool IrBuilder.valid_target(IrBuilder* b, int ftn, int target) {
    return target >= 0 && target < b.blocks.len() && b.blocks[target].ftn == ftn;
}
