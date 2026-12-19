//---------------------------------------------------------
// utilities for lowering IR into VM bytecode
//---------------------------------------------------------
module punk;
import std::io;
import std::collections;

struct BcBuilder {
    IrBuilder* ir;
    ProgramImage* image;
    Diagnostics* diagnostics;
}


//---------------------------------------------------------
fn void BcBuilder.init(BcBuilder* self, Diagnostics* diagnostics, IrBuilder* ir, ProgramImage* image) {
    self.ir = ir;
    self.image = image;
    self.diagnostics = diagnostics;
}

//---------------------------------------------------------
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


//---------------------------------------------------------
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


//---------------------------------------------------------
fn int? BcBuilder.resolve_block_start(BcBuilder* self, HashMap{int, int}* starts, SourceSpan span, int id) {
    int? address = starts.get(id);
    if (catch err = address) {
        self.diagnostics.error(BC_BUILDER, span, "branch target has no bytecode address.");
        return BC_ERROR~;
    }
    return address;
}


//---------------------------------------------------------
fn void? BcBuilder.codegen_block(BcBuilder* self, int bidx, int operand_base, int* operand_count) {

    foreach (ir_inst : self.ir.blocks[bidx].inst) {
        VmInst vm_inst = {
            .op = ir_inst.op,
            .dst = ir_inst.dst,
            .src1 = ir_inst.src1,
            .src2 = ir_inst.src2,
            .src3 = ir_inst.src3,
            .span = ir_inst.span,
        };

        switch (ir_inst.op) {
            case CALL:
            case JUMP:
            case BRANCH_BOOL:
                // Branches are lowered from block terminators, never from IR instructions.
                self.diagnostics.report_bcbuilder_unknown_instruction({}, ir_inst.op);
                return IR_ERROR~;
            case CALL_NATIVE:
            case CALL_USER:
            case ENTER_FOR_STORAGE:
            case OBJECT_NEW:
            case OBJECT_INSERT:
            case MAKE_REFERENCE:
            case LIST_NEW:
            case MATRIX_NEW:
            case VECTOR_NEW:
            case RANGE_LIST:
            case SLICE_VALUE:
            case INDEX_STORE:
                vm_inst.src2 = self.stage_operands(ir_inst, operand_base, operand_count);
            default: break;
        }

        self.image.code.push(vm_inst);
    }
}


//---------------------------------------------------------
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
