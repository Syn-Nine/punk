//-----------------------------------------------------------------------------
// vm executive loop
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::math;

extern fn double fmod(double x, double y);

//-----------------------------------------------------------------------------
fn VmValue[]? Vm.instruction_operands(Vm* vm, SourceSpan span, int start, int count) {
    VmFrame* frame = vm.current_frame();
    int limit = frame.register_count;
    if (start < 0 || count < 0 || start > limit || count > limit - start) {
        vm.diagnostics.report_vm_invalid_argument_range(span);
        return VM_ERROR~;
    }
    int first = frame.register_base + start;
    return vm.stack.data[first:count];
}


//-----------------------------------------------------------------------------
fn void? Vm.execute(Vm* vm) {
    bool debug = false;
    if (debug) io::printn("VM Execute:");

    while (vm.frame_ptr >= 0 && !vm.diagnostics.has_errors) {
        VmInst* inst = &vm.image.code[vm.inst_ptr++];
        vm.cursor_span = &inst.span;
        // io::printn(*vm.cursor_span);
        if (vm.cursor_span.line == 0) io::printn(inst.op);
        if (debug) io::printn(inst.op);
        switch (inst.op) {

            //---------------------------------------------
            case LOAD_INT:
                VmValue* dst = vm.reg(inst.dst)!;
                dst.copy_value(vm.image.statics[inst.src1]);

            //---------------------------------------------
            case LOAD_FLOAT:
                VmValue* dst = vm.reg(inst.dst)!;
                dst.copy_value(vm.image.statics[inst.src1]);
                
            //---------------------------------------------
            case LOAD_ENUM: nextcase;
            case LOAD_STRING:
                VmValue* dst = vm.reg(inst.dst)!;
                dst.copy_value(vm.image.statics[inst.src1]);
                
            //---------------------------------------------
            case CAST_INT_TO_FLOAT:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                float value = (float)src.data.ival;
                dst.replace_value({ .kind = FLOAT, .data = { .fval = value } });
            
            //---------------------------------------------
            case CAST_TO_INT:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                if (src.kind == INT) {
                    dst.copy_value(*src);
                    break;
                }
                if (src.kind != FLOAT) {
                    vm.diagnostics.report_vm_cannot_convert_value_to_int(inst.span);
                    return VM_ERROR~;
                }
                int? value = checked_float_to_int(src.data.fval);
                if (catch err = value) {
                    vm.diagnostics.report_vm_float_to_int_out_of_range(inst.span);
                    return VM_ERROR~;
                }
                dst.replace_value({ .kind = INT, .data.ival = value });

            //---------------------------------------------
            case CAST_TO_STRING:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                if (src.kind == STRING) {
                    dst.copy_value(*src);
                    break;
                }
                if (src.kind == ENUM) {
                    dst.replace_value({ .kind = STRING, .data.sval = { .text = src.data.eval.spelling } });
                    break;
                }
                String text;
                bool owns_text = src.kind != BOOL;
                switch (src.kind) {
                    case INT: text = string::format(mem, "%d", src.data.ival);
                    case FLOAT: text = string::format(mem, "%.9g", src.data.fval);
                    case LIST: text = string::format(mem, "%s", *src);
                    case BOOL: text = src.data.bval ? "true" : "false";
                    default:
                        vm.diagnostics.report_vm_cannot_convert_value_to_string(inst.span);
                        return VM_ERROR~;
                }
                defer if (owns_text) free(text.ptr);
                VmValue value = vm.build_string(inst.span, { text })!;
                dst.replace_value(value);

            //---------------------------------------------
            case RANGE_LIST:
                VmValue* dst = vm.reg(inst.dst)!;
                int lo = vm.reg(inst.src1)!.data.ival;
                int hi = vm.reg(inst.src2)!.data.ival;
                bool inclusive = inst.src3 < 0;
                TypeId type_id = inclusive ? ~inst.src3 : inst.src3;
                dst.replace_value(vm.make_range_list(inst.span, type_id, lo, hi, inclusive)!);

            //---------------------------------------------
            case LIST_LENGTH:
                VmValue* dst = vm.reg(inst.dst)!;
                VmList* list = vm.require_list(inst.span, *vm.reg(inst.src1)!)!;
                dst.replace_value({ .kind = INT, .data.ival = (int)list.items.len() });

            //---------------------------------------------
            case CHECK_FOR_WRITE:
                VmValue[] indices = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&index : indices) index.clear_value();
                vm.guard_for_write(inst.span, indices)!;

            case LIST_NEW:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue[] items = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : items) operand.clear_value();
                dst.replace_value(new_list_value(inst.src1, items));

            //---------------------------------------------
            case INDEX_VALUE:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                VmValue* index = vm.reg(inst.src2)!;
                dst.replace_value(vm.read_index(inst.span, *base, *index)!);

            //---------------------------------------------
            case INDEX_STORE:
            case LIST_PUSH:
                VmValue* slot = inst.dst < 0 ? vm.global_at(~inst.dst)! : vm.reg(inst.dst)!;
                VmValue* source = vm.reg(inst.src1)!;
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : path) operand.clear_value();
                vm.update_list_path(inst.span, slot, path, *source, inst.op == LIST_PUSH)!;

            //---------------------------------------------
            case LIST_CONTAINS:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                VmValue* needle = vm.reg(inst.src2)!;
                VmList* list = vm.require_list(inst.span, *base)!;
                bool found = false;
                foreach (item : list.items) {
                    if (VmValue.content_equals(item, *needle)) {
                        found = true;
                        break;
                    }
                }
                dst.replace_value({ .kind = BOOL, .data.bval = found });

            //---------------------------------------------
            case LIST_IS_EMPTY:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                VmList* list = vm.require_list(inst.span, *base)!;
                dst.replace_value({ .kind = BOOL, .data.bval = list.items.is_empty() });

            //---------------------------------------------
            case RELEASE_TEMPS:
                VmValue[] temps = vm.instruction_operands(inst.span, inst.src1, inst.src2)!;
                foreach (&temp : temps) temp.clear_value();

            //---------------------------------------------
            case COERCE_VALUE:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                dst.replace_value(vm.coerce_value(inst.span, *src, inst.src2)!);

            //---------------------------------------------
            case LOAD_GLOBAL:
                VmValue* src = vm.global_at(inst.src1)!;
                VmValue* dst = vm.reg(inst.dst)!;
                dst.copy_value(*src);

            //---------------------------------------------
            case STORE_GLOBAL:
                VmValue* src = vm.reg(inst.src1)!;
                VmValue* dst = vm.global_at(inst.dst)!;
                dst.copy_value(*src);
            
            //---------------------------------------------
            case LOAD_FALSE:
                VmValue* dst = vm.reg(inst.dst)!;
                dst.replace_value({ .kind = BOOL, .data = { .bval = false } });
            
            //---------------------------------------------
            case LOAD_TRUE:
                VmValue* dst = vm.reg(inst.dst)!;
                dst.replace_value({ .kind = BOOL, .data = { .bval = true } });
            
            //---------------------------------------------
            case CONCAT_STRING:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* lhs = vm.reg(inst.src1)!;
                VmValue* rhs = vm.reg(inst.src2)!;
                if (lhs.kind != STRING || rhs.kind != STRING) {
                    vm.diagnostics.report_vm_string_concat_expected_two_strings(inst.span);
                    return VM_ERROR~;
                }

                VmValue value = vm.concat_string_values(inst.span, lhs.data.sval.text, rhs.data.sval.text)!;
                dst.replace_value(value);

            //---------------------------------------------
            case ADD: nextcase;
            case SUB: nextcase;
            case MUL: nextcase;
            case DIV: nextcase;
            case POW: nextcase;
            case MOD:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* lhs = vm.reg(inst.src1)!;
                VmValue* rhs = vm.reg(inst.src2)!;
                int ival0, ival1;
                float fval0, fval1;
                VmValueKind kind = INT;
                
                if (lhs.kind == INT) {
                    ival0 = lhs.data.ival;
                    fval0 = ival0;
                } else {
                    fval0 = lhs.data.fval;
                    ival0 = (int)fval0;
                    kind = FLOAT;
                }

                if (rhs.kind == INT) {
                    ival1 = rhs.data.ival;
                    fval1 = ival1;
                } else {
                    fval1 = rhs.data.fval;
                    ival1 = (int)fval1;
                    kind = FLOAT;
                }

                if (inst.op == DIV) kind = FLOAT;

                dst.clear_value();
                dst.kind = kind;
                if (kind == INT) {
                    if (inst.op == ADD) dst.data.ival = ival0 + ival1;
                    if (inst.op == SUB) dst.data.ival = ival0 - ival1;
                    if (inst.op == MUL) dst.data.ival = ival0 * ival1;
                    if (inst.op == POW) dst.data.ival = (int)math::pow(ival0, ival1);
                    if (inst.op == MOD) {
                        if (0 == ival1) {
                            vm.diagnostics.report_vm_runtime_modulus_by_zero(inst.span);
                            return VM_ERROR~;
                        }
                        dst.data.ival = ival0 % ival1;
                    }
                } else if (kind == FLOAT) {
                    if (inst.op == ADD) dst.data.fval = fval0 + fval1;
                    if (inst.op == SUB) dst.data.fval = fval0 - fval1;
                    if (inst.op == MUL) dst.data.fval = fval0 * fval1;
                    if (inst.op == DIV) dst.data.fval = fval0 / fval1;
                    if (inst.op == POW) dst.data.fval = math::pow(fval0, fval1);
                    if (inst.op == MOD) dst.data.fval = (float)fmod(fval0, fval1);
                }
                

            //---------------------------------------------
            case JUMP:
                vm.inst_ptr = inst.src1;

            //---------------------------------------------
            case BRANCH_BOOL:
                VmValue* condition = vm.reg(inst.src1)!;
                if (condition.kind != BOOL) {
                    vm.diagnostics.report_vm_boolean_operand_required(inst.span);
                    return VM_ERROR~;
                }
                vm.inst_ptr = condition.data.bval ? inst.src2 : inst.src3;

            //---------------------------------------------
            case NOT:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                if (src.kind != BOOL) {
                    vm.diagnostics.report_vm_boolean_operand_required(inst.span);
                    return VM_ERROR~;
                }
                bool value = !src.data.bval;
                dst.replace_value({ .kind = BOOL, .data = { .bval = value } });

            //---------------------------------------------
            case CMP_EQ:
            case CMP_NE:
            case CMP_LT:
            case CMP_LE:
            case CMP_GT:
            case CMP_GE:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* lhs = vm.reg(inst.src1)!;
                VmValue* rhs = vm.reg(inst.src2)!;
                bool value = vm.compare_values(inst, lhs, rhs)!;
                dst.replace_value({ .kind = BOOL, .data = { .bval = value } });

            //---------------------------------------------
            case NEG:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                if (src.kind != INT && src.kind != FLOAT) {
                    vm.diagnostics.report_vm_negation_requires_numeric_operand(inst.span);
                    return VM_ERROR~;
                }
                VmValue value = *src;
                if (value.kind == INT) {
                    if (value.data.ival == int::min) {
                        vm.diagnostics.error(VM, inst.span, "integer negation is outside the range of int.");
                        return VM_ERROR~;
                    }
                    value.data.ival = -value.data.ival;
                } else {
                    value.data.fval = -value.data.fval;
                }
                dst.replace_value(value);

            //---------------------------------------------
            case LOAD_LOCAL: nextcase;
            case STORE_LOCAL: nextcase;
            case MOV:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                dst.copy_value(*src);

            //---------------------------------------------
            case CALL_NATIVE:
                VmValue[] args = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : args) operand.clear_value();
                NativeFn* native = &vm.image.native_funcs[inst.src1];
                VmValue* dst = null;
                if (inst.dst >= 0) dst = vm.reg(inst.dst)!;

                // a native result transfers ownership, argument values are borrowed.
                VmValue result = native.func(vm, &args);
                if (dst != null) {
                    dst.replace_value(result);
                } else {
                    result.clear_value();
                }

            //---------------------------------------------
            case STOP:
                vm.frame_ptr = -1;

            //---------------------------------------------
            case RET: vm.frame_ptr = -1;
            
            //---------------------------------------------
            case RET_VOID: vm.frame_ptr = -1;

            //---------------------------------------------
            default:
                vm.diagnostics.report_vm_unrecognized_inst_in_executive(*inst);
                return VM_ERROR~;
        }
    }

}
