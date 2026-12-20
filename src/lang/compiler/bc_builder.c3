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
            case INT: value = int_value(src.ival);
            case FLOAT: value = float_value(src.fval);
            case VECTOR:
            case MATRIX:
                value = *src.aggregate;
                value.retain();
                break;
            case STRING:
            case TYPE_VALUE:
                value = { .kind = src.kind == STRING ? STRING : TYPE_VALUE, .sval.text = src.sval };
            case ENUM:
                String spelling = src.sval;
                int id = enum_ids.get(spelling) ?? -1;
                if (id < 0) {
                    id = (int)enum_ids.len();
                    enum_ids.set(spelling, id);
                }
                value = { .kind = ENUM, .eval = { .id = id, .spelling = spelling } };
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
            case RANGE_NEXT:
                fixups.push((int)self.image.code.len());
                self.image.code.push({
                    .op = RANGE_NEXT, .span = term.span, .dst = term.condition, .src1 = term.range_end,
                    .src2 = term.jmp_tgt, .src3 = term.false_tgt,
                });
            case BRANCH:
                if ((sz)block_starts.get(bidx)!! < self.image.code.len()) {
                    VmInst* producer = &self.image.code[self.image.code.len() - 1];
                    if (producer.op == INT_RIGHT_COMPARE && producer.dst == term.condition) {
                        producer.op = INT_RIGHT_COMPARE_BRANCH;
                    }
                }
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
            if (inst.op == RANGE_NEXT) {
                VmInst* first_body_inst = &self.image.code[inst.src2];
                if (first_body_inst.op == STORE_LOCAL && first_body_inst.src1 == inst.dst) {
                    inst.op = RANGE_NEXT_LOCAL;
                }
            }
        }
    }

    foreach (ip : fixups) {
        VmInst[] code = self.image.code.array_view();
        if (code_is_native_sum_loop(code, ip)) {
            code[ip].op = RANGE_NEXT_NATIVE;
        } else if (self.image.prepare_branch_reduction(code, ip)) {
            code[ip].op = RANGE_NEXT_BRANCH_REDUCTION;
        } else if (self.image.code_is_affine_call_loop(code, ip)) {
            code[ip].op = RANGE_NEXT_AFFINE_CALL;
        } else if (code_is_packed_copy_loop(code, ip)) {
            code[ip].op = RANGE_NEXT_PACKED_COPIES;
        } else if (code_is_reference_recurrence(code, ip)) {
            code[ip].op = RANGE_NEXT_REFERENCE_RECURRENCE;
        } else if (code_is_list_loop(code, ip)) {
            code[ip].op = RANGE_NEXT_LIST;
            fuse_list_loop_body(self.image, code[(sz)code[ip].src2:ip - code[ip].src2 - 1]);
        }
    }

    foreach (ip : fixups) {
        VmInst[] code = self.image.code.array_view();
        VmInst* jump = &code[ip];
        if (jump.op != JUMP) continue;
        int target = jump.src1;
        int hops = 0;
        while (hops < 16 && code[target].op == JUMP) {
            target = code[target].src1;
            hops++;
        }
        if (hops > 0 && code[target].op != JUMP) {
            jump.src2 = target;
            jump.src3 = hops;
        }
    }

    func.register_count = operand_base + operand_count;
    func.code_count = (int)self.image.code.len() - func.code_start;
    func.integer_leaf = ir_func.user_defined && integer_leaf_body(func,
        self.image.code.array_view()[func.code_start:func.code_count]);
    func.numeric_leaf = ir_func.user_defined && !func.integer_leaf && numeric_leaf_body(self.image, func,
        self.image.code.array_view()[func.code_start:func.code_count]);
    self.image.prepare_affine_plan(&func);
    if (!func.integer_leaf && !func.numeric_leaf) {
        VmInst[] code = self.image.code.array_view();
        foreach (ip : fixups) {
            if (code[ip].op == BRANCH_BOOL) mark_branch_accumulation(code, ip, func.code_start);
        }
        foreach (i, block : ir_func.block_ptrs) {
            int start = block_starts.get(block)!!;
            int end = i + 1 < ir_func.block_ptrs.len()
                ? block_starts.get(ir_func.block_ptrs[i + 1])!! : (int)code.len;
            if (start < end && (code[start].op == INDEX_VALUE_STORE || code[start].op == FOR_INDEX_VALUE_STORE)) continue;
            VmInst[] body = code[start:end - start];
            mark_object_int_pairs(body);
            mark_arithmetic_pairs(self.image, body);
            mark_scalar_runs(body);
        }
        foreach (ip : fixups) {
            if (self.image.prepare_record_update(code, ip)) code[ip].op = RANGE_NEXT_RECORD_UPDATE;
        }
    }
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

    IrInst[] instructions = self.ir.blocks[bidx].inst.array_view();
    foreach (i, ir_inst : instructions) {
        VmInst vm_inst = ir_inst;
        if (ir_inst.op == INDEX_STATIC_KEY) {
            String selector = self.image.statics[ir_inst.src2].sval.text;
            if (selector.len == 1) vm_inst.vector_lane = (char)(vector_component(selector[0]) + 1);
        }
        if ((ir_inst.op == INDEX_VALUE || ir_inst.op == FOR_INDEX_VALUE) && i + 1 < instructions.len) {
            IrInst store = instructions[i + 1];
            if (store.op == STORE_LOCAL && store.src1 == ir_inst.dst) {
                vm_inst.op = ir_inst.op == INDEX_VALUE ? INDEX_VALUE_STORE : FOR_INDEX_VALUE_STORE;
            }
        }
        if (ir_inst.op == INDEX_STATIC_KEY && i + 1 < instructions.len) {
            IrInst cast = instructions[i + 1];
            if (cast.op == CAST_TO_INT && cast.src1 == ir_inst.dst) vm_inst.op = INDEX_STATIC_INT;
        }
        switch (ir_inst.op) {
            case CALL:
            case JUMP:
            case BRANCH_BOOL:
            case RANGE_NEXT:
            case RANGE_NEXT_LOCAL:
            case RANGE_NEXT_NATIVE:
                // Branches are lowered from block terminators, never from IR instructions.
                self.diagnostics.report_bcbuilder_unknown_instruction({}, ir_inst.op);
                return IR_ERROR~;
            case VECTOR_NEW:
                vm_inst.src2 = (int)self.image.vector_operands.len();
                if (ir_inst.src3) {
                    self.image.vector_operands.push_all(self.ir.operands.array_view()[ir_inst.src2:ir_inst.src3]);
                }
                break;
            case CALL_READONLY_STRINGS:
            case SLICE_VALUE:
                vm_inst.src2 = (int)self.image.borrowed_operands.len();
                self.image.borrowed_operands.push_all(self.ir.operands.array_view()[ir_inst.src2:ir_inst.src3]);
                break;
            case CALL_NATIVE_TEMP:
            case CALL_USER_TEMP:
                vm_inst.src2 = self.ir.operands[ir_inst.src2];
                break;
            case INDEX_STORE:
                if (ir_inst.src3 == 1) {
                    vm_inst.op = INDEX_STORE_ONE;
                    vm_inst.src2 = self.ir.operands[ir_inst.src2];
                    break;
                }
                nextcase CALL_NATIVE;
            case CALL_NATIVE:
            case CALL_USER:
            case ENTER_FOR_STORAGE:
            case OBJECT_INSERT:
            case MAKE_REFERENCE:
            case LIST_NEW:
            case MATRIX_NEW:
            case RANGE_LIST:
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

fn void mark_object_int_pairs(VmInst[] block) {
    for (int i = 0; i + 1 < (int)block.len; i++) {
        VmInst* first = &block[i];
        VmInst* next = first + 1;
        if (first.op == INDEX_STORE_STATIC && next.op == INDEX_STORE_STATIC && first.dst == next.dst) {
            first.op = INDEX_STORE_PAIR;
            i++;
            continue;
        }
        if (i + 4 >= (int)block.len) continue;
        VmInst* second = first + 2;
        VmInst* sum = first + 4;
        if (first.op != INDEX_STATIC_INT || second.op != INDEX_STATIC_INT ||
            first.src1 != second.src1 || sum.op != ADD || sum.src1 != first[1].dst || sum.src2 != second[1].dst) continue;
        first.op = INDEX_STATIC_ADD_PAIR;
        if (i + 5 < (int)block.len && first[5].op == STORE_LOCAL && first[5].src1 == sum.dst) {
            first.run_length = 6;
        }
        i += 4;
    }
}
