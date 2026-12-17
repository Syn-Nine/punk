//-----------------------------------------------------------------------------
// utilities for lowering IR into VM bytecode
//-----------------------------------------------------------------------------
module punk;
import std::io;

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

    // load static values
    for (int i = 0; i < self.ir.statics.len(); i++) {
        IrValue* src = &self.ir.statics[i];
        if (src.kind == INT) {
            self.image.statics.push({
                .kind = INT,
                .data = { .ival = src.data.ival }
            });
        } else if (src.kind == FLOAT) {
            self.image.statics.push({
                .kind = FLOAT,
                .data = { .fval = src.data.fval }
            });
        } else if (src.kind == STRING) {
            self.image.statics.push({
                .kind = STRING,
                .data = { .sval = { .text = src.data.sval } }
            });
        }
    }

    // gen functions
    foreach (i, f : self.ir.funcs) {
        self.image.func_lookup.set(f.name, (int)i);
        self.codegen_func((int)i)!;
    }
    
}


//-----------------------------------------------------------------------------
fn void? BcBuilder.codegen_func(BcBuilder* self, int ftn) {
    VmFunction func = {
        .name = self.ir.funcs[ftn].name,
        .code_start = (int)self.image.code.len(),
        .param_count = 0,
    };

    foreach (bidx : self.ir.funcs[ftn].block_ptrs) {
        self.codegen_block(ftn, bidx)!;
    }

    func.register_count = (int)self.ir.funcs[ftn].values.len();
    func.code_count = (int)self.image.code.len() - func.code_start;
    self.image.functions.push(func);
}


//-----------------------------------------------------------------------------
fn void? BcBuilder.codegen_block(BcBuilder* self, int ftn, int bidx) {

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
            case LOAD_STRING: vm_inst.op = LOAD_STRING;
            case CONCAT_STRING: vm_inst.op = CONCAT_STRING;
            //
            case CAST_INT_TO_FLOAT: vm_inst.op = CAST_INT_TO_FLOAT;
            //
            case LOAD_GLOBAL: vm_inst.op = LOAD_GLOBAL;
            case STORE_GLOBAL: vm_inst.op = STORE_GLOBAL;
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
            case NEG: vm_inst.op = NEG;
            case NOT: vm_inst.op = NOT;
            //
            case STOP: vm_inst.op = STOP;
            //
            case CALL_NATIVE:
                // make mov instructions
                int start_addr = self.ir.funcs[ftn].next_addr();
                int count = ir_inst.src3;
                for (int i = 0; i < count; i++) {
                    sz operidx = (sz)(ir_inst.src2 + i);
                    sz validx = self.ir.operands[operidx];
                    IrValue v = self.ir.funcs[ftn].values[validx]; // clone contents
                    self.ir.funcs[ftn].values.push(v); // allocate register
                    VmInst mov_inst = {
                        .op = MOV,
                        .dst = start_addr + i,
                        .src1 = self.ir.operands[operidx],
                        .span = ir_inst.span
                    };
                    self.image.code.push(mov_inst);
                }
                vm_inst.op = CALL_NATIVE;
                vm_inst.src1 = ir_inst.src1;
                vm_inst.src2 = start_addr;
                vm_inst.src3 = count;

            //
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

