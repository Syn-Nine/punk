//---------------------------------------------------------
// vm executive loop
//---------------------------------------------------------
module punk;
import std::io;
import std::math;

extern fn double fmod(double x, double y);

//---------------------------------------------------------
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


//---------------------------------------------------------
fn void? Vm.execute(Vm* vm) {
    bool debug = false;
    if (debug) io::printn("VM Execute:");

    while (vm.frame_ptr >= 0 && !vm.diagnostics.has_errors && !vm.restart_requested) {
        VmInst* inst = &vm.image.code[vm.inst_ptr++];
        vm.cursor_span = &inst.span;
        if (vm.limit_instructions && vm.instructions_remaining-- <= 0) {
            vm.diagnostics.error(VM, inst.span, "headless instruction limit exceeded.");
            return VM_ERROR~;
        }
        // io::printn(*vm.cursor_span);
        if (vm.cursor_span.line == 0) io::printn(inst.op);
        if (debug) io::printn(inst.op);
        switch (inst.op) {

            //---------------------------------------------
            case LOAD_INT:
            case LOAD_FLOAT:
            case LOAD_ENUM:
            case LOAD_STRING:
            case LOAD_TYPE:
                vm.reg(inst.dst)!.copy_value(vm.image.statics[inst.src1]);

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
                VmValue[] parts = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                bool inclusive = inst.src1 < 0;
                TypeId type_id = inclusive ? ~inst.src1 : inst.src1;
                VmValue value = vm.make_range_list(inst.span, type_id,
                    parts[0].data.ival, parts[1].data.ival, parts[2].data.ival, inclusive)!;
                vm.reg(inst.dst)!.replace_value(value);

            //---------------------------------------------
            case RANGE_TEST:
            case RANGE_ADVANCE:
                bool inclusive = inst.src3 < 0;
                int step = vm.reg(inclusive ? ~inst.src3 : inst.src3)!.data.ival;
                vm.check_sequence_step(inst.span, step, false)!;
                VmValue* cursor = vm.reg(inst.src1)!;
                int end = vm.reg(inst.src2)!.data.ival;
                bool advance = inst.op == RANGE_ADVANCE;
                long candidate = (long)cursor.data.ival + (advance ? step : 0);
                bool more = range_contains(candidate, end, step, inclusive);
                if (advance && more) cursor.data.ival = (int)candidate;
                vm.reg(inst.dst)!.replace_value({ .kind = BOOL, .data.bval = more });

            //---------------------------------------------
            case SLICE_VALUE:
                VmValue[] parts = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&part : parts) part.clear_value();
                VmValue result = vm.slice_collection(inst.span, parts[0], parts[1], parts[2],
                    parts[3].data.ival, inst.src1 != 0)!;
                vm.reg(inst.dst)!.replace_value(result);

            //---------------------------------------------
            case LIST_LENGTH:
                VmValue* dst = vm.reg(inst.dst)!;
                VmList* list = vm.require_list(inst.span, *vm.reg(inst.src1)!)!;
                dst.replace_value({ .kind = INT, .data.ival = (int)list.items.len() });

            //---------------------------------------------
            case ENTER_FOR_STORAGE:
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&index : path) index.clear_value();
                vm.guard_storage(inst.span, inst.dst, path, *vm.reg(inst.src1)!)!;

            //---------------------------------------------
            case FOR_STORAGE_VALUE:
                VmValue* value = vm.for_storage_value(inst.span)!;
                vm.reg(inst.dst)!.copy_value(*value);

            //---------------------------------------------
            case LEAVE_FOR_STORAGE:
                vm.leave_for_storage();

            //---------------------------------------------
            case MAKE_REFERENCE:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : operands) operand.clear_value();
                TypeId type = operands[operands.len - 1].data.ival;
                VmValue reference = vm.capture_reference(inst.span, inst.src1, operands[:operands.len - 1], type)!;
                vm.reg(inst.dst)!.replace_value(reference);

            //---------------------------------------------
            case OBJECT_NEW:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : operands) operand.clear_value();
                VmValue object = new_object();
                defer (catch err) object.clear_value();
                for (sz i = 0; i < operands.len; i += 3) {
                    vm.insert_member(inst.span, &object, operands[i], operands[i + 1], operands[i + 2].data.ival)!;
                }
                vm.reg(inst.dst)!.replace_value(object);

            //---------------------------------------------
            case OBJECT_LENGTH:
                VmObject* object = vm.require_object(inst.span, *vm.reg(inst.src1)!)!;
                vm.reg(inst.dst)!.replace_value({ .kind = INT, .data.ival = (int)object.members.len() });

            //---------------------------------------------
            case OBJECT_KEY:
                VmObject* object = vm.require_object(inst.span, *vm.reg(inst.src1)!)!;
                int index = vm.reg(inst.src2)!.data.ival;
                vm.reg(inst.dst)!.copy_value(object.members[index].key);

            //---------------------------------------------
            case OBJECT_INSERT:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : operands) operand.clear_value();
                VmValue* value = vm.reg(inst.src1)!;
                vm.write_storage(inst.span, inst.dst, {}, {
                    .kind = INSERT_MEMBER, .value = *value, .index = operands[0], .member_type = operands[1].data.ival,
                })!;

            //---------------------------------------------
            case LIST_NEW:
            case VECTOR_NEW:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue[] items = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : items) operand.clear_value();
                dst.replace_value(inst.op == VECTOR_NEW ? make_vector(vm.image.value_types[inst.src1].vector, items)
                                                        : new_list_value(inst.src1, items));

            //---------------------------------------------
            case INDEX_VALUE:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                VmValue* index = vm.reg(inst.src2)!;
                dst.replace_value(vm.read_index(inst.span, *base, *index)!);

            //---------------------------------------------
            case BEGIN_ASSIGNMENT:
                vm.assignment_active = true;

            //---------------------------------------------
            case END_ASSIGNMENT:
                vm.finish_assignment(true);

            //---------------------------------------------
            case INDEX_STORE:
                VmValue* source = vm.reg(inst.src1)!;
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : path) operand.clear_value();
                vm.write_storage(inst.span, inst.dst, path, { .value = *source })!;

            //---------------------------------------------
            case LIST_MUTATE:
                StorageWrite write = { .kind = (StorageWriteKind)inst.src3 };
                if (inst.src1 >= 0) write.value = *vm.reg(inst.src1)!;
                if (inst.src2 >= 0) write.index = *vm.reg(inst.src2)!;
                vm.write_storage(inst.span, inst.dst, {}, write)!;

            //---------------------------------------------
            case LIST_CONTAINS:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                VmValue* needle = vm.reg(inst.src2)!;
                if (base.kind == OBJ) {
                    bool found = vm.object_contains(inst.span, base.data.object, *needle)!;
                    dst.replace_value({ .kind = BOOL, .data.bval = found });
                    break;
                }
                VmList* list = vm.require_list(inst.span, *base)!;
                dst.replace_value({ .kind = BOOL, .data.bval = list.find_value(*needle) >= 0 });

            //---------------------------------------------
            case LIST_IS_EMPTY:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* base = vm.reg(inst.src1)!;
                bool empty = base.kind == OBJ ? base.data.object.members.is_empty() :
                    vm.require_list(inst.span, *base)!.items.is_empty();
                dst.replace_value({ .kind = BOOL, .data.bval = empty });

            //---------------------------------------------
            case RELEASE_TEMPS:
                VmValue[] temps = vm.instruction_operands(inst.span, inst.src1, inst.src2)!;
                foreach (&temp : temps) temp.clear_value();

            //---------------------------------------------
            case COERCE_VALUE:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* src = vm.reg(inst.src1)!;
                dst.replace_value(vm.coerce_value(inst.span, *src, inst.src2, explicit_vector_cast: inst.src3 != 0)!);

            //---------------------------------------------
            case BEGIN_STATIC:
                VmValue* stored = vm.global_at(inst.src1)!;
                bool ready = stored.kind != INVALID;
                if (!ready) {
                    foreach (slot : vm.static_initializers) {
                        if (slot != inst.src1) continue;
                        vm.diagnostics.error(VM, inst.span, "static initializer re-entered its own declaration.");
                        return VM_ERROR~;
                    }
                    vm.static_initializers.push(inst.src1);
                }
                vm.reg(inst.dst)!.replace_value({ .kind = BOOL, .data.bval = ready });

            //---------------------------------------------
            case END_STATIC:
                vm.static_initializers.pop()!!;

            //---------------------------------------------
            case LOAD_GLOBAL:
                VmValue* src = vm.global_at(inst.src1)!;
                if (src.kind == INVALID) {
                    vm.diagnostics.error(VM, inst.span, "global variable was read before initialization.");
                    return VM_ERROR~;
                }
                VmValue* dst = vm.reg(inst.dst)!;
                dst.copy_value(*src);

            //---------------------------------------------
            case STORE_GLOBAL:
                VmValue* src = vm.reg(inst.src1)!;
                vm.write_storage(inst.span, ~inst.dst, {}, { .value = *src })!;
            
            //---------------------------------------------
            case LOAD_FALSE:
            case LOAD_TRUE:
                vm.reg(inst.dst)!.replace_value({ .kind = BOOL, .data.bval = inst.op == LOAD_TRUE });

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
            case ADD:
            case SUB:
            case MUL:
            case DIV:
            case POW:
            case MOD:
                VmValue* dst = vm.reg(inst.dst)!;
                VmValue* lhs = vm.reg(inst.src1)!;
                VmValue* rhs = vm.reg(inst.src2)!;
                if (inst.op == ADD && lhs.kind == STRING && rhs.kind == STRING) {
                    dst.replace_value(vm.concat_string_values(inst.span, lhs.data.sval.text, rhs.data.sval.text)!);
                    break;
                }
                if (lhs.kind == VECTOR || rhs.kind == VECTOR) {
                    dst.replace_value(vm.vector_arithmetic(inst.span, inst.op, *lhs, *rhs)!);
                    break;
                }
                if ((lhs.kind != INT && lhs.kind != FLOAT) || (rhs.kind != INT && rhs.kind != FLOAT)) {
                    vm.diagnostics.error(VM, inst.span, "arithmetic requires numeric operands.");
                    return VM_ERROR~;
                }
                bool lhs_int = lhs.kind == INT;
                bool rhs_int = rhs.kind == INT;

                // Read operands before clearing the destination, which may alias either register.
                if (lhs_int && rhs_int && inst.op != DIV) {
                    int left = lhs.data.ival;
                    int right = rhs.data.ival;
                    dst.clear_value();
                    dst.kind = INT;
                    switch (inst.op) {
                        case ADD: dst.data.ival = left + right;
                        case SUB: dst.data.ival = left - right;
                        case MUL: dst.data.ival = left * right;
                        case POW: dst.data.ival = (int)math::pow(left, right);
                        case MOD:
                            if (!right) {
                                vm.diagnostics.report_vm_runtime_modulus_by_zero(inst.span);
                                return VM_ERROR~;
                            }
                            dst.data.ival = left % right;
                        default: break;
                    }
                    break;
                }

                float left = lhs_int ? (float)lhs.data.ival : lhs.data.fval;
                float right = rhs_int ? (float)rhs.data.ival : rhs.data.fval;
                dst.clear_value();
                dst.kind = FLOAT;
                switch (inst.op) {
                    case ADD: dst.data.fval = left + right;
                    case SUB: dst.data.fval = left - right;
                    case MUL: dst.data.fval = left * right;
                    case DIV: dst.data.fval = left / right;
                    case POW: dst.data.fval = math::pow(left, right);
                    case MOD: dst.data.fval = (float)fmod(left, right);
                    default: break;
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
                if (src.kind == VECTOR) {
                    dst.replace_value(vm.negate_vector(inst.span, *src)!);
                    break;
                }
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
            case LOCAL_IS_UNSET:
                VmValue* local = vm.reg(inst.src1)!;
                vm.reg(inst.dst)!.replace_value({ .kind = BOOL, .data.bval = local.kind == INVALID });

            case LOAD_LOCAL:
                VmValue* src = vm.reg(inst.src1)!;
                if (src.kind == REFERENCE) src = vm.resolve_reference(inst.span, src.data.reference)!;
                vm.reg(inst.dst)!.copy_value(*src);

            case STORE_LOCAL:
                vm.write_storage(inst.span, inst.dst, {}, { .value = *vm.reg(inst.src1)! })!;

            case MOV:
                vm.reg(inst.dst)!.copy_value(*vm.reg(inst.src1)!);

            //---------------------------------------------
            case CALL_NATIVE:
                VmValue[] args = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer foreach (&operand : args) operand.clear_value();
                vm.validate_call_references(inst.span, args)!;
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
            case CALL_USER:
                vm.call_user(*inst)!;

            case VALIDATE_PARAMETERS:
                VmValue[] parameters = vm.instruction_operands(inst.span, 0, inst.src1)!;
                SourceSpan call_span = inst.span;
                int call_ip = vm.current_frame().return_ip - 1;
                if (call_ip >= 0 && call_ip < vm.image.code.len() && vm.image.code[call_ip].op == CALL_USER) {
                    call_span = vm.image.code[call_ip].span;
                }
                vm.validate_call_references(call_span, parameters)!;

            //---------------------------------------------
            case STOP:
                vm.unwind_frames();
            case RET:
                vm.return_from_frame(vm.reg(inst.src1)!)!;
            case RET_VOID:
                vm.return_from_frame(null)!;

            //---------------------------------------------
            default:
                vm.diagnostics.report_vm_unrecognized_inst_in_executive(*inst);
                return VM_ERROR~;
        }
    }

}
