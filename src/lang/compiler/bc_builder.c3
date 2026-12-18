//-----------------------------------------------------------------------------
// utilities for lowering IR into VM bytecode
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::collections;

struct BcBuilder {
    IrBuilder* ir;
    ProgramImage* image;
    Diagnostics* diagnostics;
}


//-----------------------------------------------------------------------------
fn void BcBuilder.init(BcBuilder* self, Diagnostics* diagnostics, IrBuilder* ir, ProgramImage* image) {
    self.ir = ir;
    self.image = image;
    self.diagnostics = diagnostics;
}

//-----------------------------------------------------------------------------
fn void? BcBuilder.codegen(BcBuilder* self) {
    self.diagnostics.info("Generating Bytecode Image");

    // Each enum spelling gets one identity for the entire program image.
    HashMap{String, int} enum_ids;
    defer enum_ids.free();

    foreach (src : self.ir.statics) {
        VmValue value;
        switch (src.kind) {
            case INT: value = { .kind = INT, .data.ival = src.data.ival };
            case FLOAT: value = { .kind = FLOAT, .data.fval = src.data.fval };
            case STRING: value = { .kind = STRING, .data.sval.text = src.data.sval };
            case TYPE_VALUE: value = { .kind = TYPE_VALUE, .data.sval.text = src.data.sval };
            case ENUM:
                String spelling = src.data.sval;
                int id = enum_ids.get(spelling) ?? -1;
                if (id < 0) {
                    id = (int)enum_ids.len();
                    enum_ids.set(spelling, id);
                }
                value = { .kind = ENUM, .data.eval = { .id = id, .spelling = spelling } };
            default: continue;
        }
        self.image.statics.push(value);
    }

    // gen functions
    foreach (i, f : self.ir.funcs) {
        if (!f.user_defined) self.image.func_lookup.set(f.name, (int)i);
        self.codegen_func((int)i)!;
    }
    
}


//-----------------------------------------------------------------------------
fn void? BcBuilder.codegen_func(BcBuilder* self, int ftn) {
    IrFunction* ir_func = &self.ir.funcs[ftn];
    VmFunction func = {
        .name = ir_func.name,
        .code_start = (int)self.image.code.len(),
        .param_count = ir_func.param_count,
    };

    HashMap{int, int} block_starts;
    defer block_starts.free();
    List{int} fixups;
    defer fixups.free();

    // Staged operands are consumed by the next instruction, so their registers can be reused.
    int operand_base = ir_func.next_addr();
    int operand_count = 0;
    foreach (bidx : ir_func.block_ptrs) {
        block_starts.set(bidx, (int)self.image.code.len());
        self.codegen_block(bidx, operand_base, &operand_count)!;
        IrTerm term = self.ir.blocks[bidx].term;
        switch (term.kind) {
            case JUMP:
                fixups.push((int)self.image.code.len());
                self.image.code.push({ .op = JUMP, .span = term.span, .src1 = term.jmp_tgt });
            case BRANCH:
                fixups.push((int)self.image.code.len());
                self.image.code.push({
                    .op = BRANCH_BOOL, .span = term.span,
                    .src1 = term.condition, .src2 = term.jmp_tgt, .src3 = term.false_tgt,
                });
            default: break;
        }
    }

    foreach (ip : fixups) {
        VmInst* inst = &self.image.code[ip];
        if (inst.op == JUMP) {
            inst.src1 = self.resolve_block_start(&block_starts, inst.span, inst.src1)!;
        } else {
            inst.src2 = self.resolve_block_start(&block_starts, inst.span, inst.src2)!;
            inst.src3 = self.resolve_block_start(&block_starts, inst.span, inst.src3)!;
        }
    }

    func.register_count = operand_base + operand_count;
    func.code_count = (int)self.image.code.len() - func.code_start;
    self.image.functions.push(func);
}


//-----------------------------------------------------------------------------
fn int? BcBuilder.resolve_block_start(BcBuilder* self, HashMap{int, int}* starts, SourceSpan span, int id) {
    int? address = starts.get(id);
    if (catch err = address) {
        self.diagnostics.error(BC_BUILDER, span, "branch target has no bytecode address.");
        return BC_ERROR~;
    }
    return address;
}


//-----------------------------------------------------------------------------
fn void? BcBuilder.codegen_block(BcBuilder* self, int bidx, int operand_base, int* operand_count) {

    foreach (ir_inst : self.ir.blocks[bidx].inst) {
        VmInst vm_inst = {
            .dst = ir_inst.dst,
            .src1 = ir_inst.src1,
            .src2 = ir_inst.src2,
            .src3 = ir_inst.src3,
            .span = ir_inst.span,
        };

        switch (ir_inst.op) {
            case LOAD_INT: vm_inst.op = LOAD_INT;
            case LOAD_FLOAT: vm_inst.op = LOAD_FLOAT;
            case LOAD_ENUM: vm_inst.op = LOAD_ENUM;
            case LOAD_STRING: vm_inst.op = LOAD_STRING;
            case LOAD_TYPE: vm_inst.op = LOAD_TYPE;
            case CONCAT_STRING: vm_inst.op = CONCAT_STRING;
            //
            case CAST_INT_TO_FLOAT: vm_inst.op = CAST_INT_TO_FLOAT;
            case INDEX_VALUE: vm_inst.op = INDEX_VALUE;
            case LIST_CONTAINS: vm_inst.op = LIST_CONTAINS;
            case LIST_IS_EMPTY: vm_inst.op = LIST_IS_EMPTY;
            case COERCE_VALUE: vm_inst.op = COERCE_VALUE;
            case RELEASE_TEMPS: vm_inst.op = RELEASE_TEMPS;
            case CAST_TO_INT: vm_inst.op = CAST_TO_INT;
            case CAST_TO_STRING: vm_inst.op = CAST_TO_STRING;
            //
            case LOAD_GLOBAL: vm_inst.op = LOAD_GLOBAL;
            case STORE_GLOBAL: vm_inst.op = STORE_GLOBAL;
            case BEGIN_STATIC: vm_inst.op = BEGIN_STATIC;
            case END_STATIC: vm_inst.op = END_STATIC;
            //
            case LOAD_LOCAL: vm_inst.op = LOAD_LOCAL;
            case STORE_LOCAL: vm_inst.op = STORE_LOCAL;
            //
            case LOAD_FALSE: vm_inst.op = LOAD_FALSE;
            case LOAD_TRUE: vm_inst.op = LOAD_TRUE;
            //
            case ADD: vm_inst.op = ADD;
            case SUB: vm_inst.op = SUB;
            case MUL: vm_inst.op = MUL;
            case DIV: vm_inst.op = DIV;
            case POW: vm_inst.op = POW;
            case MOD: vm_inst.op = MOD;
            //
            case CMP_EQ: vm_inst.op = CMP_EQ;
            case CMP_NE: vm_inst.op = CMP_NE;
            case CMP_LT: vm_inst.op = CMP_LT;
            case CMP_LE: vm_inst.op = CMP_LE;
            case CMP_GT: vm_inst.op = CMP_GT;
            case CMP_GE: vm_inst.op = CMP_GE;
            case MOV: vm_inst.op = MOV;
            case NEG: vm_inst.op = NEG;
            case NOT: vm_inst.op = NOT;
            //
            case STOP: vm_inst.op = STOP;
            //
            case CALL_NATIVE:
            case CALL_USER:
                vm_inst.op = ir_inst.op == CALL_USER ? CALL_USER : CALL_NATIVE;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            case RANGE_LIST: vm_inst.op = RANGE_LIST;
            case LIST_LENGTH: vm_inst.op = LIST_LENGTH;
        //
            case LEAVE_GLOBAL_FOR: vm_inst.op = LEAVE_GLOBAL_FOR;
            case ENTER_GLOBAL_FOR:
            case CHECK_GLOBAL_FOR_WRITE:
                vm_inst.op = ir_inst.op == ENTER_GLOBAL_FOR ? ENTER_GLOBAL_FOR : CHECK_GLOBAL_FOR_WRITE;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
        //
            case CHECK_FOR_WRITE:
                vm_inst.op = CHECK_FOR_WRITE;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            case OBJECT_LENGTH: vm_inst.op = OBJECT_LENGTH;
            case OBJECT_KEY: vm_inst.op = OBJECT_KEY;
            case OBJECT_NEW:
            case OBJECT_INSERT:
                vm_inst.op = ir_inst.op == OBJECT_NEW ? OBJECT_NEW : OBJECT_INSERT;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            case LIST_NEW:
                vm_inst.op = LIST_NEW;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            case BEGIN_ASSIGNMENT: vm_inst.op = BEGIN_ASSIGNMENT;
            case END_ASSIGNMENT: vm_inst.op = END_ASSIGNMENT;
            case INDEX_STORE:
                vm_inst.op = INDEX_STORE;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            case LIST_PUSH:
                vm_inst.op = LIST_PUSH;
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);

            case RET: vm_inst.op = RET;
            case RET_VOID: vm_inst.op = RET_VOID;
            //
            default:
                self.diagnostics.report_bcbuilder_unknown_instruction({}, ir_inst.op);
                return IR_ERROR~;
        }

        self.image.code.push(vm_inst);
    }
}


//-----------------------------------------------------------------------------
fn int BcBuilder.stage_operands(BcBuilder* self, IrInst inst, int base, int* capacity) {
    if (inst.src3 > *capacity) *capacity = inst.src3;
    for (int i = 0; i < inst.src3; i++) {
        self.image.code.push({
            .op = MOV,
            .dst = base + i,
            .src1 = self.ir.operands[(sz)inst.src2 + i],
            .span = inst.span,
        });
    }
    return base;
}
