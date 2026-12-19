//---------------------------------------------------------
// vm executive loop
//---------------------------------------------------------
module punk;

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
fn void? Vm.invoke_native(Vm* vm, VmInst* inst, VmValue[] registers, VmValue[] args) @inline {
    NativeFn* native = &vm.image.native_funcs[inst.src1];
    VmValue* dst = inst.dst < 0 ? null : vm.frame_register(registers, inst.dst)!;
    // The result transfers ownership. The argument values are borrowed.
    VmValue result = native.curve ? evaluate_easing(vm, args, native.curve)
        : (native.func(vm, args) ?? { .kind = INVALID });
    if (dst != null) {
        dst.replace_value(result);
    } else {
        result.clear_value();
    }
}


//---------------------------------------------------------
fn void? Vm.execute(Vm* vm) {
    VmInst[] code = vm.image.code.array_view();
    VmValue[] registers = vm.frame_registers();
    while (vm.frame_ptr >= 0 && !vm.diagnostics.has_errors && !vm.restart_requested) {
        VmInst* inst = &code[vm.inst_ptr++];
        vm.cursor_span = &inst.span;
        if (vm.limit_instructions && vm.instructions_remaining-- <= 0) {
            vm.diagnostics.error(VM, inst.span, "headless instruction limit exceeded.");
            return VM_ERROR~;
        }
        VmOp operation = inst.op;
        switch (operation) {

            //---------------------------------------------
            case LOAD_INT:
            case LOAD_FLOAT:
            case LOAD_ENUM:
            case LOAD_STRING:
            case LOAD_TYPE:
                vm.frame_register(registers, inst.dst)!.copy_value(vm.image.statics[inst.src1]);

            //---------------------------------------------
            case CAST_INT_TO_FLOAT:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                long value = src.integer();
                // Conditional promotion stays in the expression. A cast or store rounds.
                if (inst.src2) {
                    dst.replace_value(float_result((double)value));
                } else {
                    dst.replace_value(float_value((float)value));
                }
            
            //---------------------------------------------
            case CAST_TO_INT:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind == INT) {
                    dst.replace_value(vm.narrow_value(inst.span, *src)!);
                    break;
                }
                if (src.kind != FLOAT) {
                    vm.diagnostics.report_vm_cannot_convert_value_to_int(inst.span);
                    return VM_ERROR~;
                }
                int? value = checked_float_to_int(src.floating());
                if (catch err = value) {
                    vm.diagnostics.report_vm_float_to_int_out_of_range(inst.span);
                    return VM_ERROR~;
                }
                dst.replace_value(int_value(value));

            //---------------------------------------------
            case CAST_TO_STRING:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind == STRING) {
                    dst.copy_value(*src);
                    break;
                }
                if (src.kind == ENUM) {
                    dst.replace_value({ .kind = STRING, .sval = { .text = src.eval.spelling } });
                    break;
                }
                VmValue value = vm.narrow_value(inst.span, *src)!;
                String text;
                bool owns_text = src.kind != BOOL;
                switch (src.kind) {
                    case INT: text = string::format(mem, "%d", value.ival);
                    case FLOAT: text = string::format(mem, "%.9g", value.fval);
                    case LIST: text = string::format(mem, "%s", *src);
                    case BOOL: text = src.bval ? "true" : "false";
                    default:
                        vm.diagnostics.report_vm_cannot_convert_value_to_string(inst.span);
                        return VM_ERROR~;
                }
                defer if (owns_text) free(text.ptr);
                dst.replace_value(vm.build_string(inst.span, { text })!);

            //---------------------------------------------
            case RANGE_LIST:
                VmValue[] parts = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                bool inclusive = inst.src1 < 0;
                TypeId type_id = inclusive ? ~inst.src1 : inst.src1;
                VmValue value = vm.make_range_list(inst.span, type_id,
                    parts[0].ival, parts[1].ival, parts[2].ival, inclusive)!;
                vm.frame_register(registers, inst.dst)!.replace_value(value);

            //---------------------------------------------
            case RANGE_TEST:
            case RANGE_ADVANCE:
                bool inclusive = inst.src3 < 0;
                int step = vm.frame_register(registers, inclusive ? ~inst.src3 : inst.src3)!.ival;
                vm.check_sequence_step(inst.span, step, false)!;
                VmValue* cursor = vm.frame_register(registers, inst.src1)!;
                int end = vm.frame_register(registers, inst.src2)!.ival;
                bool advance = inst.op == RANGE_ADVANCE;
                long candidate = (long)cursor.ival + (advance ? step : 0);
                bool more = range_contains(candidate, end, step, inclusive);
                if (advance && more) cursor.ival = (int)candidate;
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(more));

            //---------------------------------------------
            case RANGE_NEXT_NATIVE:
                if (vm.run_native_sum_loop(code, registers, inst)!) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_LOCAL:
            case RANGE_NEXT:
                // Charge for the addition, move, jump, comparison and branch.
                if (vm.limit_instructions) {
                    if (vm.instructions_remaining < 4) {
                        vm.diagnostics.error(VM, inst.span, "headless instruction limit exceeded.");
                        return VM_ERROR~;
                    }
                    vm.instructions_remaining -= 4;
                }
                VmValue* cursor = vm.frame_register(registers, inst.dst)!;
                int end = vm.frame_register(registers, inst.src1)!.ival;
                // The loop body only runs while cursor < end, so this cannot overflow.
                cursor.ival++;
                if (cursor.ival >= end) {
                    vm.inst_ptr = inst.src3;
                    break;
                }
                vm.inst_ptr = inst.src2;
                if (operation == RANGE_NEXT_LOCAL && !vm.assignment_active && vm.for_storage_guards.is_empty() &&
                    (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    // The body begins by copying the cursor to its local binding.
                    VmValue* binding = vm.frame_register(registers, code[inst.src2].dst)!;
                    if (binding.kind == INT && !binding.wide) {
                        binding.ival = cursor.ival;
                        binding.revision++;
                        vm.inst_ptr++;
                        if (vm.limit_instructions) vm.instructions_remaining--;
                    }
                }

            //---------------------------------------------
            case SLICE_VALUE:
                VmValue[] parts = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(parts);
                VmValue result = vm.slice_collection(inst.span, parts[0], parts[1], parts[2],
                    parts[3].ival, inst.src1 != 0)!;
                vm.frame_register(registers, inst.dst)!.replace_value(result);

            //---------------------------------------------
            case LIST_LENGTH:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmList* list = vm.require_list(inst.span, *vm.frame_register(registers, inst.src1)!)!;
                dst.replace_value(int_value((int)list.items.len()));

            //---------------------------------------------
            case ENTER_FOR_STORAGE:
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(path);
                vm.guard_storage(inst.span, inst.dst, path, *vm.frame_register(registers, inst.src1)!)!;

            //---------------------------------------------
            case FOR_STORAGE_VALUE:
                VmValue* value = vm.for_storage_value(inst.span)!;
                vm.frame_register(registers, inst.dst)!.copy_value(*value);

            //---------------------------------------------
            case LEAVE_FOR_STORAGE:
                vm.leave_for_storage();

            //---------------------------------------------
            case MAKE_REFERENCE:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(operands);
                TypeId type = operands[operands.len - 1].ival;
                VmValue reference = vm.capture_reference(inst.span, inst.src1, operands[:operands.len - 1], type)!;
                vm.frame_register(registers, inst.dst)!.replace_value(reference);

            //---------------------------------------------
            case OBJECT_NEW:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(operands);
                VmValue object = new_object();
                defer (catch err) object.clear_value();
                for (sz i = 0; i < operands.len; i += 3) {
                    vm.insert_member(inst.span, &object, operands[i], operands[i + 1], operands[i + 2].ival)!;
                }
                vm.frame_register(registers, inst.dst)!.replace_value(object);

            //---------------------------------------------
            case OBJECT_LENGTH:
                VmObject* object = vm.require_object(inst.span, *vm.frame_register(registers, inst.src1)!)!;
                vm.frame_register(registers, inst.dst)!.replace_value(int_value((int)object.members.len()));

            //---------------------------------------------
            case OBJECT_KEY:
                VmObject* object = vm.require_object(inst.span, *vm.frame_register(registers, inst.src1)!)!;
                int index = vm.frame_register(registers, inst.src2)!.ival;
                vm.frame_register(registers, inst.dst)!.copy_value(object.members[index].key);

            //---------------------------------------------
            case OBJECT_INSERT:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(operands);
                VmValue* value = vm.frame_register(registers, inst.src1)!;
                vm.write_storage(inst.span, inst.dst, {}, {
                    .kind = INSERT_MEMBER, .value = *value, .index = operands[0], .member_type = operands[1].ival,
                })!;

            //---------------------------------------------
            case MATRIX_COORDINATE:
                int column = vm.index_int(inst.span, *vm.frame_register(registers, inst.src1)!)!;
                int row = vm.index_int(inst.span, *vm.frame_register(registers, inst.src2)!)!;
                vm.frame_register(registers, inst.dst)!.replace_value({ .kind = MATRIX_CELL, .coordinate = { column, row } });

            //---------------------------------------------
            case LIST_NEW:
            case MATRIX_NEW:
            case VECTOR_NEW:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue[] items = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(items);
                vm.narrow_operands(inst.span, items)!;
                if (inst.op == MATRIX_NEW) {
                    VmValue matrix = new_matrix_value(vm.image.value_types[inst.src1].matrix);
                    foreach (i, item : items) set_matrix_component(&matrix, (int)i, item);
                    dst.replace_value(matrix);
                } else if (inst.op == VECTOR_NEW) {
                    dst.replace_value(make_vector(vm.image.value_types[inst.src1].vector, items));
                } else {
                    dst.replace_value(new_list_value(inst.src1, items));
                }

            //---------------------------------------------
            case INDEX_VALUE:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* base = vm.frame_register(registers, inst.src1)!;
                VmValue* index = vm.frame_register(registers, inst.src2)!;
                dst.replace_value(vm.read_index(inst.span, *base, *index)!);

            //---------------------------------------------
            case BEGIN_ASSIGNMENT:
                vm.assignment_active = true;

            //---------------------------------------------
            case END_ASSIGNMENT:
                vm.finish_assignment(true);

            //---------------------------------------------
            case INDEX_STORE:
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(path);
                vm.write_storage(inst.span, inst.dst, path, { .value = *source })!;

            //---------------------------------------------
            case LIST_MUTATE:
                StorageWrite write = { .kind = (StorageWriteKind)inst.src3 };
                if (inst.src1 >= 0) write.value = *vm.frame_register(registers, inst.src1)!;
                if (inst.src2 >= 0) write.index = *vm.frame_register(registers, inst.src2)!;
                vm.write_storage(inst.span, inst.dst, {}, write)!;

            //---------------------------------------------
            case LIST_CONTAINS:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* base = vm.frame_register(registers, inst.src1)!;
                VmValue* needle = vm.frame_register(registers, inst.src2)!;
                if (base.kind == OBJ) {
                    bool found = vm.object_contains(inst.span, base.object, *needle)!;
                    dst.replace_value(bool_value(found));
                    break;
                }
                VmList* list = vm.require_list(inst.span, *base)!;
                dst.replace_value(bool_value(list.find_value(*needle) >= 0));

            //---------------------------------------------
            case LIST_IS_EMPTY:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* base = vm.frame_register(registers, inst.src1)!;
                bool empty = base.kind == OBJ ? base.object.members.is_empty() :
                    vm.require_list(inst.span, *base)!.items.is_empty();
                dst.replace_value(bool_value(empty));

            //---------------------------------------------
            case RELEASE_TEMPS:
                VmValue[] temps = vm.instruction_operands(inst.span, inst.src1, inst.src2)!;
                clear_values(temps);

            //---------------------------------------------
            case COERCE_VALUE:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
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
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(ready));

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
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                dst.copy_value(*src);

            //---------------------------------------------
            case STORE_GLOBAL:
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                vm.write_storage(inst.span, ~inst.dst, {}, { .value = *src })!;
            
            //---------------------------------------------
            case LOAD_FALSE:
            case LOAD_TRUE:
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(inst.op == LOAD_TRUE));

            //---------------------------------------------
            case CONCAT_STRING:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                if (lhs.kind != STRING || rhs.kind != STRING) {
                    vm.diagnostics.report_vm_string_concat_expected_two_strings(inst.span);
                    return VM_ERROR~;
                }

                VmValue value = vm.concat_string_values(inst.span, lhs.sval.text, rhs.sval.text)!;
                dst.replace_value(value);

            //---------------------------------------------
            case ADD_STORE_LOCAL:
                VmValue* target = vm.frame_register(registers, inst.src1)!;
                VmValue* operand = vm.frame_register(registers, inst.src2)!;
                if (target.kind == INT && operand.kind == INT && !target.wide && !operand.wide &&
                    !vm.assignment_active && vm.for_storage_guards.is_empty() &&
                    (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    long sum = (long)target.ival + operand.ival;
                    if (fits_int(sum)) {
                        target.ival = (int)sum;
                        target.revision++;
                        vm.inst_ptr++; // The integer result has already reached its destination.
                        if (vm.limit_instructions) vm.instructions_remaining--;
                        break;
                    }
                }
                // Keep the separate store for overflow, guards, or exhausted
                // instruction budgets so that it reports its own source span.
                operation = ADD;
                nextcase ADD;
            case ADD:
            case SUB:
            case MUL:
            case DIV:
            case POW:
            case MOD:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                if (operation == ADD) {
                    if (lhs.kind == INT && rhs.kind == INT && !lhs.wide && !rhs.wide) {
                        // Two stored integers can always be added in a 64-bit intermediate.
                        dst.replace_value(integer_result((long)lhs.ival + rhs.ival));
                        break;
                    }
                    if (lhs.kind == STRING && rhs.kind == STRING) {
                        dst.replace_value(vm.concat_string_values(inst.span, lhs.sval.text, rhs.sval.text)!);
                        break;
                    }
                }
                bool matrix = lhs.kind == MATRIX || rhs.kind == MATRIX ||
                    (operation == MUL && lhs.kind == VECTOR && rhs.kind == VECTOR);
                if (matrix || lhs.kind == VECTOR || rhs.kind == VECTOR) {
                    VmValue left = vm.narrow_value(inst.span, *lhs)!;
                    VmValue right = vm.narrow_value(inst.span, *rhs)!;
                    VmValue result = matrix
                        ? vm.matrix_arithmetic(inst.span, operation, left, right)!
                        : vm.vector_arithmetic(inst.span, operation, left, right)!;
                    dst.replace_value(result);
                    break;
                }
                if (!lhs.kind.scalar_number() || !rhs.kind.scalar_number()) {
                    vm.diagnostics.error(VM, inst.span, "arithmetic requires numeric operands.");
                    return VM_ERROR~;
                }
                dst.replace_value(vm.scalar_arithmetic(inst.span, operation, *lhs, *rhs)!);

            //---------------------------------------------
            case JUMP:
                vm.inst_ptr = inst.src1;

            //---------------------------------------------
            case BRANCH_BOOL:
                VmValue* condition = vm.frame_register(registers, inst.src1)!;
                if (condition.kind != BOOL) {
                    vm.diagnostics.report_vm_boolean_operand_required(inst.span);
                    return VM_ERROR~;
                }
                vm.inst_ptr = condition.bval ? inst.src2 : inst.src3;

            //---------------------------------------------
            case NOT:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind != BOOL) {
                    vm.diagnostics.report_vm_boolean_operand_required(inst.span);
                    return VM_ERROR~;
                }
                bool value = !src.bval;
                dst.replace_value(bool_value(value));

            //---------------------------------------------
            case CMP_EQ:
            case CMP_NE:
            case CMP_LT:
            case CMP_LE:
            case CMP_GT:
            case CMP_GE:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                bool value = vm.compare_values(inst, lhs, rhs)!;
                dst.replace_value(bool_value(value));

            //---------------------------------------------
            case NEG:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind == MATRIX) {
                    VmValue negative = int_value(-1);
                    dst.replace_value(vm.matrix_arithmetic(inst.span, MUL, *src, negative)!);
                    break;
                }
                if (src.kind == VECTOR) {
                    dst.replace_value(vm.negate_vector(inst.span, *src)!);
                    break;
                }
                if (!src.kind.scalar_number()) {
                    vm.diagnostics.report_vm_negation_requires_numeric_operand(inst.span);
                    return VM_ERROR~;
                }
                if (src.kind == INT) {
                    long value = src.integer();
                    if (value == long::min) {
                        vm.diagnostics.error(VM, inst.span, INTEGER_INTERMEDIATE_OVERFLOW);
                        return VM_ERROR~;
                    }
                    dst.replace_value(integer_result(-value));
                } else {
                    dst.replace_value(float_result(-src.floating()));
                }

            //---------------------------------------------
            case LOCAL_IS_UNSET:
                VmValue* local = vm.frame_register(registers, inst.src1)!;
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(local.kind == INVALID));

            case LOAD_LOCAL:
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind == REFERENCE) src = vm.resolve_reference(inst.span, src.reference)!;
                vm.frame_register(registers, inst.dst)!.copy_value(*src);

            case STORE_LOCAL:
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                // Scalars carry no retained data. Preserve the logical storage revision.
                if (src.kind == INT && !src.wide && (dst.kind == INT || dst.kind == INVALID) &&
                    !vm.assignment_active && vm.for_storage_guards.is_empty()) {
                    VmValue value = *src;
                    value.revision = dst.revision + 1;
                    *dst = value;
                    break;
                }
                vm.write_storage(inst.span, inst.dst, {}, { .value = *src })!;

            case MOV:
                vm.frame_register(registers, inst.dst)!.copy_value(*vm.frame_register(registers, inst.src1)!);

            //---------------------------------------------
            case CALL_NATIVE_TEMP:
                // Preserve the charge for staging this argument.
                if (vm.limit_instructions && vm.instructions_remaining-- <= 0) {
                    vm.diagnostics.error(VM, inst.span, "headless instruction limit exceeded.");
                    return VM_ERROR~;
                }
                VmValue* argument = vm.frame_register(registers, inst.src2)!;
                defer if (argument.kind.owns_storage()) argument.clear_value();
                if (argument.wide) *argument = vm.narrow_value(inst.span, *argument)!;
                if (argument.kind == REFERENCE) vm.resolve_reference(inst.span, argument.reference)!;
                vm.invoke_native(inst, registers, argument[:1])!;

            case CALL_NATIVE:
                VmValue[] args = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(args);
                vm.narrow_operands(inst.span, args)!;
                vm.validate_call_references(inst.span, args)!;
                vm.invoke_native(inst, registers, args)!;

            //---------------------------------------------
            case CALL_USER:
                vm.call_user(*inst)!;
                registers = vm.frame_registers();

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
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                if (source.wide) *source = vm.narrow_value(inst.span, *source)!;
                vm.return_from_frame(source)!;
                registers = vm.frame_registers();
            case RET_VOID:
                vm.return_from_frame(null)!;
                registers = vm.frame_registers();

            //---------------------------------------------
            default:
                vm.diagnostics.report_vm_unrecognized_inst_in_executive(*inst);
                return VM_ERROR~;
        }
    }

}
