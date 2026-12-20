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
    vm.cursor_span = &inst.span;
    VmValue result = native.curve ? evaluate_easing(vm, args, native.curve)
        : (native.func(vm, args) ?? { .kind = INVALID });
    if (dst != null) {
        dst.replace_value(result);
    } else {
        result.clear_value();
    }
}


//---------------------------------------------------------
fn void? Vm.charge_argument_staging(Vm* vm, SourceSpan span, int count) @inline {
    if (!vm.limit_instructions) return;
    if (vm.instructions_remaining < count) {
        vm.diagnostics.error(VM, span, "headless instruction limit exceeded.");
        return VM_ERROR~;
    }
    vm.instructions_remaining -= count;
}


//---------------------------------------------------------
fn void? Vm.execute(Vm* vm) {
    VmInst[] code = vm.image.code.array_view();
    if (vm.frame_ptr < 0 || vm.diagnostics.has_errors || vm.control != RUNNING) return;
    VmValue[] registers = vm.frame_registers();
    while (true) {
        VmInst* inst = &code[vm.inst_ptr++];
        if (vm.limit_instructions && vm.instructions_remaining-- <= 0) {
            vm.diagnostics.error(VM, inst.span, "headless instruction limit exceeded.");
            return VM_ERROR~;
        }
        VmOp operation = inst.op;
        switch (operation) {
            case RUN_SCALARS:
                int count = inst.run_length;
                if (vm.limit_instructions && vm.instructions_remaining < (long)count - 1) {
                    count = (int)vm.instructions_remaining + 1;
                }
                int consumed = vm.execute_scalar_run(registers, inst, count);
                if (consumed) {
                    vm.inst_ptr += consumed - 1;
                    if (vm.limit_instructions) vm.instructions_remaining -= (long)consumed - 1;
                    break;
                }
                operation = inst.first_op;
                nextcase operation;

            //---------------------------------------------
            case LOAD_INT:
            case LOAD_FLOAT:
            case LOAD_ENUM:
            case LOAD_STRING:
            case LOAD_TYPE:
            case LOAD_AGGREGATE:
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
                    int value = src.wide ? vm.narrow_value(inst.span, *src)!.ival : src.ival;
                    dst.set_stored_int(value);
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
                dst.set_stored_int(value);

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
            case RANGE_NEXT_RECORD_UPDATE:
                if (vm.run_record_update_loop(registers, inst)) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_BRANCH_REDUCTION:
                if (vm.run_branch_reduction(registers, inst)) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_AFFINE_CALL:
                if (vm.run_affine_call_loop(registers, code, inst)) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_PACKED_COPIES:
                if (vm.run_packed_copy_loop(registers, code, inst)) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_REFERENCE_RECURRENCE:
                if (vm.run_reference_recurrence(registers, code, inst)) break;
                operation = RANGE_NEXT_LOCAL;
                nextcase RANGE_NEXT_LOCAL;
            case RANGE_NEXT_LIST:
                if (vm.try_list_loop(registers, code, inst)) break;
                nextcase RANGE_NEXT;
            case RANGE_NEXT_NATIVE:
                if (vm.run_native_sum_loop(code, registers, inst)!) {
                    if (vm.diagnostics.has_errors || vm.control != RUNNING) return;
                    break;
                }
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
                if (operation == RANGE_NEXT_LOCAL && !vm.assignment_active &&
                    (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    // The integer binding cannot be the root of a collection guard.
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
                vm.charge_argument_staging(inst.span, inst.src3)!;
                int[] operands = vm.image.borrowed_operands.array_view()[inst.src2:inst.src3];
                VmValue* base = vm.frame_register(registers, operands[0])!;
                VmValue* low = vm.frame_register(registers, operands[1])!;
                VmValue* high = vm.frame_register(registers, operands[2])!;
                VmValue* step = vm.frame_register(registers, operands[3])!;
                VmValue result = vm.slice_collection(inst.span, *base, *low, *high, step.ival, inst.src1 != 0)!;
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
            case BIND_LOCAL_LIST_REFERENCE:
                VmValue* root = vm.frame_register(registers, inst.src1)!;
                VmValue* key = vm.frame_register(registers, inst.src2)!;
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                if (vm.bind_local_list_reference(dst, root, key, inst.src1, inst.src3)) break;
                dst.replace_value(vm.capture_reference(inst.span, inst.src1, key[:1], inst.src3)!);

            case MAKE_REFERENCE_SHORT:
                VmValue[] path;
                if (inst.src2 >= 0) path = vm.frame_register(registers, inst.src2)![:1];
                VmValue reference = vm.capture_reference(inst.span, inst.src1, path, inst.src3)!;
                vm.frame_register(registers, inst.dst)!.replace_value(reference);

            case MAKE_REFERENCE:
                VmValue[] operands = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(operands);
                TypeId type = operands[operands.len - 1].ival;
                VmValue reference = vm.capture_reference(inst.span, inst.src1, operands[:operands.len - 1], type)!;
                vm.frame_register(registers, inst.dst)!.replace_value(reference);

            //---------------------------------------------
            case OBJECT_NEW:
                vm.charge_argument_staging(inst.span, inst.src3 * 3)!;
                ObjectFieldInitializer[] fields = vm.image.object_fields.array_view()[inst.src2:inst.src3];
                VmValue object = new_object((sz)fields.len);
                defer (catch err) object.clear_value();
                foreach (&field : fields) {
                    VmValue* source = vm.frame_register(registers, field.source)!;
                    VmValue value = vm.coerce_value(inst.span, *source, field.type)!;
                    // The checker has already validated unique literal keys.
                    object.object.members.push({
                        .key = { .kind = STRING, .sval.text = field.key }, .value = value, .type_id = field.type,
                    });
                }
                object.revision = (ulong)fields.len;
                if (fields.len) object.object.literal_layout = inst.src2 + 1;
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
            case COLLECTION_LENGTH:
                vm.charge_argument_staging(inst.span, 1)!;
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                int length;
                switch (src.kind) {
                    case LIST: length = (int)src.list.items.len();
                    case STRING: length = vm.string_length(inst.span, src.sval.text)!;
                    default:
                        vm.diagnostics.report_vm_list_error(inst.span, "len requires a string or list.");
                        return VM_ERROR~;
                }
                vm.frame_register(registers, inst.dst)!.replace_value(int_value(length));

            case PARSE_INT_LOCAL:
                vm.charge_argument_staging(inst.span, 2)!;
                VmValue* input = vm.frame_register(registers, inst.src1)!;
                VmValue* output = vm.frame_register(registers, inst.src2)!;
                int? number = parse_decimal_int(input.sval.text);
                bool success = false;
                if (try number) {
                    // The target is an ordinary int local, so it is neither a
                    // guard root nor a reference awaiting target resolution.
                    ulong revision = output.revision + 1;
                    output.set_stored_int(number);
                    output.revision = revision;
                    success = true;
                }
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(success));

            case STRING_PREFIX_LITERAL:
                vm.charge_argument_staging(inst.span, 2)!;
                String text = vm.frame_register(registers, inst.src1)!.sval.text;
                String prefix = vm.image.statics[inst.src2].sval.text;
                vm.frame_register(registers, inst.dst)!.set_boolean(text.starts_with(prefix));

            case SPLIT_FIELD_LENGTH:
                vm.charge_argument_staging(inst.span, 3)!;
                String text = vm.frame_register(registers, inst.src1)!.sval.text;
                SplitFieldPlan* plan = &vm.image.split_fields[inst.src2];
                int length = vm.split_field_length(inst.span, text, plan)!;
                vm.frame_register(registers, inst.dst)!.set_stored_int(length);

            case STRING_PREFIX:
                vm.charge_argument_staging(inst.span, 2)!;
                String text = vm.frame_register(registers, inst.src1)!.sval.text;
                String prefix = vm.frame_register(registers, inst.src2)!.sval.text;
                vm.frame_register(registers, inst.dst)!.replace_value(bool_value(text.starts_with(prefix)));

            case LOOP_DOT_PACK:
            case DOT_VECTOR:
                vm.charge_argument_staging(inst.span, 2)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                vm.cursor_span = &inst.span;
                VmValue product;
                if (lhs.kind == VECTOR && rhs.kind == VECTOR && !lhs.vector.integral && !rhs.vector.integral &&
                    lhs.vector.lanes == rhs.vector.lanes) {
                    product = float_value(dot_float_lanes(lhs.fvec, rhs.fvec, lhs.vector.lanes));
                } else {
                    product = vm.dot_values(lhs, rhs);
                }
                vm.frame_register(registers, inst.dst)!.replace_value(product);
                if (vm.diagnostics.has_errors) return;

            case VECTOR_NEW:
                vm.charge_argument_staging(inst.span, inst.src3)!;
                VectorShape shape = vm.image.value_types[inst.src1].vector;
                VmValue vector = { .kind = VECTOR, .vector = shape };
                for (int lane = 0; lane < inst.src3; lane++) {
                    int reg = vm.image.vector_operands[(sz)inst.src2 + lane];
                    VmValue* component = vm.frame_register(registers, reg)!;
                    if (shape.integral) {
                        vector.ivec[lane] = component.wide ? vm.narrow_value(inst.span, *component)!.ival : component.ival;
                    } else {
                        vector.fvec[lane] = component.wide ? (float)component.wide_float : component.fval;
                    }
                }
                vm.frame_register(registers, inst.dst)!.replace_value(vector);

            case LIST_NEW:
            case MATRIX_NEW:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue[] items = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(items);
                vm.narrow_operands(inst.span, items)!;
                if (inst.op == MATRIX_NEW) {
                    VmValue matrix = new_matrix_value(vm.image.value_types[inst.src1].matrix);
                    foreach (i, item : items) set_matrix_component(&matrix, (int)i, item);
                    dst.replace_value(matrix);
                } else {
                    dst.replace_value(vm.new_typed_list(inst.src1, items));
                }

            //---------------------------------------------
            case VECTOR_PRODUCT_PAIR:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 16) &&
                    vm.execute_vector_product_pair(registers, inst)) {
                    vm.inst_ptr += 14;
                    if (vm.limit_instructions) vm.instructions_remaining -= 16;
                    break;
                }
                nextcase INDEX_STATIC_KEY;

            case VECTOR_COMPONENT_PRODUCT:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 2) &&
                    product_of_vector_components(registers, inst)) {
                    vm.inst_ptr += 2;
                    if (vm.limit_instructions) vm.instructions_remaining -= 2;
                    break;
                }
                nextcase INDEX_STATIC_KEY;

            case INDEX_STATIC_ADD_PAIR:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 4) &&
                    vm.add_object_int_pair(registers, inst)) {
                    int skipped = 4;
                    if (inst.run_length == 6 && (!vm.limit_instructions || vm.instructions_remaining >= 5)) {
                        VmValue* sum = &registers[inst[4].dst];
                        VmValue* local = &registers[inst[5].dst];
                        if (!vm.assignment_active && local.kind == INT && !sum.wide) {
                            local.ival = sum.ival;
                            local.wide = false;
                            local.revision++;
                            skipped++;
                        }
                    }
                    vm.inst_ptr += skipped;
                    if (vm.limit_instructions) vm.instructions_remaining -= skipped;
                    break;
                }
                nextcase INDEX_STATIC_INT;

            case INDEX_STATIC_KEY:
            case INDEX_STATIC_INT:
                VmValue* base = vm.frame_register(registers, inst.src1)!;
                if (inst.src3 >= 0 && base.kind == REFERENCE) {
                    base = vm.resolve_reference(vm.image.index_receivers[inst.src3], base.reference)!;
                }
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* key = &vm.image.statics[inst.src2];
                if (base.kind == OBJ) {
                    int index = vm.object_string_member(inst.span, base.object, key.sval.text)!;
                    VmValue* value = &base.object.members[index].value;
                    if ((inst.op == INDEX_STATIC_INT || inst.op == INDEX_STATIC_ADD_PAIR) && value.kind == INT && !value.wide &&
                        (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                        VmInst* cast = &code[vm.inst_ptr++];
                        if (vm.limit_instructions) vm.instructions_remaining--;
                        dst.copy_from(value);
                        vm.frame_register(registers, cast.dst)!.copy_from(dst);
                        break;
                    }
                    dst.copy_from(value);
                } else if (base.kind == VECTOR && key.sval.text.len == 1) {
                    int lane = (int)inst.vector_lane - 1;
                    if ((uint)lane >= (uint)base.vector.lanes) {
                        vm.diagnostics.error(VM, inst.span, "vector component index is out of range or is not a single component.");
                        return VM_ERROR~;
                    }
                    if (base.vector.integral) {
                        dst.set_stored_int(base.ivec[lane]);
                    } else {
                        dst.set_stored_float(base.fvec[lane]);
                    }
                } else {
                    dst.replace_value(vm.read_index(inst.span, *base, *key)!);
                }

            case LIST_DIVIDE_ACCUMULATE:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 3) &&
                    vm.accumulate_list_quotient(registers, inst)) {
                    vm.inst_ptr += 3;
                    if (vm.limit_instructions) vm.instructions_remaining -= 3;
                    break;
                }
                nextcase INDEX_REFERENCE;

            case FOR_INDEX_VALUE_STORE:
            case INDEX_VALUE_STORE:
            case FOR_INDEX_VALUE:
            case INDEX_VALUE:
            case INDEX_REFERENCE:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                bool guarded = inst.op == FOR_INDEX_VALUE || inst.op == FOR_INDEX_VALUE_STORE;
                VmValue* base = guarded
                    ? vm.for_storage_value(inst.span)!
                    : vm.frame_register(registers, inst.src1)!;
                if ((inst.op == INDEX_REFERENCE || inst.op == LIST_DIVIDE_ACCUMULATE) && base.kind == REFERENCE) {
                    base = vm.resolve_reference(vm.image.index_receivers[inst.src3], base.reference)!;
                }
                VmValue* index = vm.frame_register(registers, inst.src2)!;
                if (base.kind == OBJ && index.kind == STRING) {
                    VmValue* value = &base.object.members[vm.object_member(inst.span, base.object, *index)!].value;
                    dst.copy_from(value);
                } else if (base.kind == LIST && index.kind == INT && !index.wide &&
                    (usz)index.ival < (usz)base.list.items.len()) {
                    VmListItems* items = &base.list.items;
                    if (items.packed) {
                        dst.set_stored_int(items.integers[index.ival]);
                    } else {
                        dst.copy_from(&items.values[index.ival]);
                    }
                } else {
                    dst.replace_value(vm.read_index(inst.span, *base, *index)!);
                }
                if ((inst.op == INDEX_VALUE_STORE || inst.op == FOR_INDEX_VALUE_STORE) &&
                    (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    inst = &code[vm.inst_ptr++];
                    nextcase STORE_LOCAL;
                }

            //---------------------------------------------
            case VALIDATE_REFERENCE:
                VmValue* root = inst.src1 < 0 ? vm.global_at(~inst.src1)! : vm.frame_register(registers, inst.src1)!;
                if (root.kind == REFERENCE) vm.resolve_reference(inst.span, root.reference)!;

            case BEGIN_ASSIGNMENT:
                vm.assignment_active = true;

            //---------------------------------------------
            case END_ASSIGNMENT:
                vm.finish_assignment(true);

            //---------------------------------------------
            case TRY_MEMBER_ADD:
            case TRY_MEMBER_SUB:
            case TRY_MEMBER_MUL:
                if (vm.try_execute_member_update(registers, inst) && vm.limit_instructions) {
                    vm.instructions_remaining -= inst.src3;
                }

            case INDEX_UPDATE_INT:
                vm.update_integer_element(registers, inst)!;

            case INDEX_STORE_PAIR:
                if ((!vm.limit_instructions || vm.instructions_remaining > 0) &&
                    vm.try_store_two_int_members(registers, inst)) {
                    vm.inst_ptr++;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    break;
                }
                nextcase INDEX_STORE_STATIC;

            case INDEX_STORE_STATIC:
                VmValue* root = vm.frame_register(registers, inst.dst)!;
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                VmValue* key = &vm.image.statics[inst.src2];
                if (vm.try_store_int_member(root, key, source)) break;
                if (inst.src3 >= 0 && root.kind == REFERENCE) {
                    vm.resolve_reference(vm.image.index_receivers[inst.src3], root.reference)!;
                }
                vm.write_storage(inst.span, inst.dst, key[:1], { .value = *source })!;

            case INDEX_STORE_ONE:
                vm.charge_argument_staging(inst.span, 1)!;
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                VmValue* key = vm.frame_register(registers, inst.src2)!;
                if (inst.dst >= 0) {
                    if (vm.try_store_list_element(registers, inst.dst, key, source)) break;
                    if (key.kind == STRING) {
                        VmValue* root = vm.frame_register(registers, inst.dst)!;
                        if (vm.try_store_int_member(root, key, source)) break;
                    }
                }
                vm.write_storage(inst.span, inst.dst, key[:1], { .value = *source })!;

            case INDEX_STORE:
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                VmValue[] path = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(path);
                vm.write_storage(inst.span, inst.dst, path, { .value = *source })!;

            //---------------------------------------------
            case LIST_MUTATE:
                if ((StorageWriteKind)inst.src3 == PUSH && inst.dst >= 0 && !vm.assignment_active && vm.for_storage_guards.is_empty()) {
                    VmValue* target = vm.frame_register(registers, inst.dst)!;
                    VmValue* source = vm.frame_register(registers, inst.src1)!;
                    if (vm.try_append_list_value(target, source)) break;
                }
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
                foreach (&temp : temps) {
                    if (temp.kind.owns_storage() && (temp.kind != STRING || temp.sval.owner != null)) {
                        temp.clear_value();
                    } else {
                        temp.kind = INVALID;
                        temp.wide = false;
                        temp.revision = 0;
                    }
                }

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
                vm.frame_register(registers, inst.dst)!.set_boolean(inst.op == LOAD_TRUE);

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
            case FLOAT_PAIR_STORE:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 2) &&
                    vm.store_float_pair(registers, inst)) {
                    vm.inst_ptr += 2;
                    if (vm.limit_instructions) vm.instructions_remaining -= 2;
                    break;
                }
                nextcase FLOAT_CONST;

            case FLOAT_CONST:
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                double a = lhs.number_as_double();
                double b = (double)bitcast(inst.src3, float);
                VmOp op = (VmOp)inst.src2;
                double result = op == ADD ? a + b : op == SUB ? a - b : op == MUL ? a * b : a / b;
                vm.frame_register(registers, inst.dst)!.set_wide_float(result);

            case INT_CONST_STORE:
                if ((!vm.limit_instructions || vm.instructions_remaining > 0) &&
                    vm.store_integer_constant_result(registers, inst)) {
                    vm.inst_ptr++;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    break;
                }
                nextcase INT_RIGHT_CONST;

            case INT_CONST_PAIR:
                if ((!vm.limit_instructions || vm.instructions_remaining > 0) &&
                    run_integer_constant_pair(registers, inst)) {
                    vm.inst_ptr++;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    break;
                }
                nextcase INT_RIGHT_CONST;

            case LOOP_MOD_ACCUMULATE:
            case INT_RIGHT_CONST:
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmOp op = (VmOp)inst.src2;
                int right = inst.src3;
                if (source.kind == INT) {
                    if (!source.wide) {
                        long left = source.ival;
                        if (op == ADD) { dst.set_integer_result(left + right); break; }
                        if (op == SUB) { dst.set_integer_result(left - right); break; }
                        if (op == MUL) { dst.set_integer_result(left * right); break; }
                    }
                    if (op == MOD && right > 0 && (right & (right - 1)) == 0) {
                        long left = source.integer();
                        int residue = (int)((ulong)left & (uint)(right - 1));
                        dst.set_stored_int(left < 0 && residue != 0 ? residue - right : residue);
                        break;
                    }
                    if (op == MOD && right != 0 && !source.wide) {
                        dst.set_stored_int(right == -1 ? 0 : source.ival % right);
                        break;
                    }
                } else if (source.kind != FLOAT) {
                    vm.diagnostics.error(VM, inst.span, "arithmetic requires numeric operands.");
                    return VM_ERROR~;
                }
                dst.replace_value(vm.scalar_arithmetic(inst.span, op, *source, int_value(right))!);

            case INT_DIV_CONST:
                vm.charge_argument_staging(inst.span, 2)!;
                VmValue* operand = vm.frame_register(registers, inst.src1)!;
                int dividend = operand.wide ? vm.narrow_value(inst.span, *operand)!.ival : operand.ival;
                vm.frame_register(registers, inst.dst)!.set_stored_int(
                    divide_by_positive_constant(dividend, inst.src2, inst.src3));

            case INT_RIGHT_COMPARE:
            case INT_RIGHT_COMPARE_BRANCH:
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmOp op = (VmOp)inst.src2;
                bool result;
                if (lhs.kind == INT) {
                    result = compare_integers(op, lhs.integer(), inst.src3)!;
                } else {
                    VmInst comparison = { .op = op, .span = inst.span };
                    VmValue right = int_value(inst.src3);
                    result = vm.compare_values(&comparison, lhs, &right)!;
                }
                dst.set_boolean(result);
                if (inst.op == INT_RIGHT_COMPARE_BRANCH && (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    VmInst* branch = &code[vm.inst_ptr];
                    vm.inst_ptr = result ? branch.src2 : branch.src3;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                }

            //---------------------------------------------
            case ADD_STORE_LOCAL:
                VmValue* target = vm.frame_register(registers, inst.src1)!;
                VmValue* operand = vm.frame_register(registers, inst.src2)!;
                // A stored integer local cannot be the root of a collection guard.
                if (target.kind == INT && operand.kind == INT && !target.wide && !operand.wide &&
                    !vm.assignment_active &&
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
                if (target.kind == FLOAT && !target.wide && (operand.kind == INT || operand.kind == FLOAT) &&
                    !vm.assignment_active && (!vm.limit_instructions || vm.instructions_remaining > 0)) {
                    target.fval = (float)((double)target.fval + operand.number_as_double());
                    target.revision++;
                    vm.inst_ptr++;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    break;
                }
                // Keep the separate store for overflow, guards, or exhausted
                // instruction budgets so that it reports its own source span.
                operation = ADD;
                nextcase ADD;
            case ARITHMETIC_STORE:
                if ((!vm.limit_instructions || vm.instructions_remaining > 0) &&
                    vm.store_arithmetic_result(registers, inst)) {
                    vm.inst_ptr++;
                    if (vm.limit_instructions) vm.instructions_remaining--;
                    break;
                }
                operation = inst.first_op;
                nextcase operation;

            case LOOP_MUL_ADD:
                operation = MUL;
                nextcase MUL;
            case ADD:
            case SUB:
            case MUL:
            case DIV:
            case POW:
            case MOD:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                if (lhs.kind == INT && rhs.kind == INT && !lhs.wide && !rhs.wide) {
                    int left = lhs.ival;
                    int right = rhs.ival;
                    // Stored operands fit in int32, so add, subtract and multiply fit in int64.
                    switch (operation) {
                        case ADD: dst.set_integer_result((long)left + right); break;
                        case SUB: dst.set_integer_result((long)left - right); break;
                        case MUL: dst.set_integer_result((long)left * right); break;
                        case MOD:
                            if (right == 0) {
                                vm.diagnostics.report_vm_runtime_modulus_by_zero(inst.span);
                                return VM_ERROR~;
                            }
                            dst.set_stored_int(right == -1 ? 0 : left % right);
                            break;
                        default: break;
                    }
                    if (operation != DIV && operation != POW) break;
                }
                if ((lhs.kind == FLOAT || rhs.kind == FLOAT || operation == DIV) &&
                    (lhs.kind == FLOAT || lhs.kind == INT) && (rhs.kind == FLOAT || rhs.kind == INT) &&
                    (operation == ADD || operation == SUB || operation == MUL || operation == DIV)) {
                    double left = lhs.number_as_double();
                    double right = rhs.number_as_double();
                    double result;
                    switch (operation) {
                        case ADD: result = left + right;
                        case SUB: result = left - right;
                        case MUL: result = left * right;
                        default: result = left / right;
                    }
                    dst.set_wide_float(result);
                    break;
                }
                if (operation == ADD && lhs.kind == STRING && rhs.kind == STRING) {
                    dst.replace_value(vm.concat_string_values(inst.span, lhs.sval.text, rhs.sval.text)!);
                    break;
                }
                if ((operation == ADD || operation == SUB) && lhs.kind == VECTOR && rhs.kind == VECTOR &&
                    !lhs.vector.integral && !rhs.vector.integral && lhs.vector.same_dimensions(rhs.vector)) {
                    VectorFloats a = lhs.fvec;
                    VectorFloats b = rhs.fvec;
                    VectorFloats result = operation == ADD ? a + b : a - b;
                    dst.replace_value({ .kind = VECTOR, .vector = lhs.vector, .fvec = result });
                    break;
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
                if (inst.src3 && (!vm.limit_instructions || vm.instructions_remaining >= inst.src3)) {
                    vm.inst_ptr = inst.src2;
                    if (vm.limit_instructions) vm.instructions_remaining -= inst.src3;
                } else {
                    vm.inst_ptr = inst.src1;
                }

            //---------------------------------------------
            case BRANCH_ADD_LOCAL:
                if ((!vm.limit_instructions || vm.instructions_remaining >= 3) &&
                    vm.try_branch_accumulation(registers, code, inst)) {
                    if (vm.limit_instructions) vm.instructions_remaining -= 3;
                    break;
                }
                nextcase BRANCH_BOOL;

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
            case COMPARE_BRANCH:
            case CMP_EQ:
            case CMP_NE:
            case CMP_LT:
            case CMP_LE:
            case CMP_GT:
            case CMP_GE:
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                VmValue* lhs = vm.frame_register(registers, inst.src1)!;
                VmValue* rhs = vm.frame_register(registers, inst.src2)!;
                bool value;
                if (operation == COMPARE_BRANCH) {
                    if (lhs.kind == INT && rhs.kind == INT) {
                        value = compare_integers(inst.first_op, lhs.integer(), rhs.integer())!;
                    } else {
                        VmInst comparison = *inst;
                        comparison.op = inst.first_op;
                        value = vm.compare_values(&comparison, lhs, rhs)!;
                    }
                    dst.set_boolean(value);
                    if (!vm.limit_instructions || vm.instructions_remaining > 0) {
                        VmInst* branch = &code[vm.inst_ptr];
                        vm.inst_ptr = value ? branch.src2 : branch.src3;
                        if (vm.limit_instructions) vm.instructions_remaining--;
                    }
                } else {
                    dst.set_boolean(vm.compare_values(inst, lhs, rhs)!);
                }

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

            case LOCAL_BRANCH:
                if (!vm.limit_instructions || vm.instructions_remaining > 0) {
                    VmValue* source = vm.frame_register(registers, inst.src1)!;
                    if (source.kind == BOOL) {
                        VmValue* test = vm.frame_register(registers, inst.dst)!;
                        test.copy_from(source);
                        VmInst* branch = &code[vm.inst_ptr];
                        if (branch.op == BRANCH_ADD_LOCAL && (!vm.limit_instructions || vm.instructions_remaining >= 4) &&
                            vm.try_branch_accumulation(registers, code, branch)) {
                            if (vm.limit_instructions) vm.instructions_remaining -= 4;
                        } else {
                            vm.inst_ptr = test.bval ? branch.src2 : branch.src3;
                            if (vm.limit_instructions) vm.instructions_remaining--;
                        }
                        break;
                    }
                }
                nextcase LOAD_LOCAL;

            case LOAD_LOCAL:
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                if (src.kind == REFERENCE) src = vm.resolve_reference(inst.span, src.reference)!;
                vm.frame_register(registers, inst.dst)!.copy_from(src);

            case STORE_LOCAL:
                VmValue* src = vm.frame_register(registers, inst.src1)!;
                VmValue* dst = vm.frame_register(registers, inst.dst)!;
                if (dst.kind != REFERENCE && !vm.assignment_active) {
                    if (dst.kind == INT && src.kind == INT && !src.wide) {
                        dst.ival = src.ival;
                        dst.wide = false;
                        dst.revision++;
                        break;
                    }
                    if (dst.kind == FLOAT && src.kind == FLOAT) {
                        dst.fval = src.wide ? (float)src.wide_float : src.fval;
                        dst.wide = false;
                        dst.revision++;
                        break;
                    }
                    if (!vm.for_storage_guards.is_empty()) {
                        int address = vm.current_frame().register_base + inst.dst;
                        foreach (&guard : vm.for_storage_guards) {
                            if (!guard.detached && guard.slot == address) {
                                vm.report_structural_iteration_write(inst.span, guard.object)!;
                            }
                        }
                    }
                    VmValue value = src.wide ? vm.narrow_value(inst.span, *src)! : *src;
                    value.retain();
                    dst.store_value(value);
                    break;
                }
                vm.write_storage(inst.span, inst.dst, {}, { .value = *src })!;

            case MOV:
                vm.frame_register(registers, inst.dst)!.copy_value(*vm.frame_register(registers, inst.src1)!);

            //---------------------------------------------
            case CALL_READONLY_STRINGS:
                vm.charge_argument_staging(inst.span, inst.src3)!;
                VmValue[3] args @noinit;
                foreach (i, slot : vm.image.borrowed_operands.array_view()[inst.src2:inst.src3]) {
                    args[i] = slot < 0 ? vm.image.statics[(sz)~slot] : *vm.frame_register(registers, slot)!;
                }
                vm.invoke_native(inst, registers, args[:inst.src3])!;
                if (vm.diagnostics.has_errors || vm.control != RUNNING) return;

            case CALL_NATIVE_LOCAL_NUMBER:
                vm.charge_argument_staging(inst.span, 1)!;
                VmValue* source = vm.frame_register(registers, inst.src2)!;
                VmValue[1] args = { source.wide ? vm.narrow_value(inst.span, *source)! : *source };
                vm.invoke_native(inst, registers, args[..])!;
                if (vm.diagnostics.has_errors || vm.control != RUNNING) return;

            case CALL_NATIVE_TEMP:
                vm.charge_argument_staging(inst.span, inst.src3)!;
                if (inst.src3 != 1) nextcase CALL_NATIVE;
                VmValue* argument = vm.frame_register(registers, inst.src2)!;
                defer if (argument.kind.owns_storage()) argument.clear_value();
                if (argument.wide) *argument = vm.narrow_value(inst.span, *argument)!;
                if (argument.kind == REFERENCE) vm.resolve_reference(inst.span, argument.reference)!;
                vm.invoke_native(inst, registers, argument[:1])!;
                // Native bindings can report a diagnostic without returning a fault.
                if (vm.diagnostics.has_errors || vm.control != RUNNING) return;

            case CALL_NATIVE:
                VmValue[] args = vm.instruction_operands(inst.span, inst.src2, inst.src3)!;
                defer clear_values(args);
                vm.narrow_operands(inst.span, args)!;
                vm.validate_call_references(inst.span, args)!;
                vm.invoke_native(inst, registers, args)!;
                // Native bindings can report a diagnostic without returning a fault.
                if (vm.diagnostics.has_errors || vm.control != RUNNING) return;

            //---------------------------------------------
            case CALL_USER_TEMP:
                vm.charge_argument_staging(inst.span, inst.src3)!;
                nextcase CALL_USER;
            case CALL_USER:
                vm.call_user(*inst)!;
                registers = vm.frame_registers();

            case VALIDATE_PARAMETERS:
                VmValue[] parameters = vm.instruction_operands(inst.span, 0, inst.src1)!;
                SourceSpan call_span = inst.span;
                int call_ip = vm.current_frame().return_ip - 1;
                if ((uint)call_ip < code.len) {
                    VmInst* call = &code[call_ip];
                    if (call.op == CALL_USER || call.op == CALL_USER_TEMP) call_span = call.span;
                }
                vm.validate_call_references(call_span, parameters)!;

            //---------------------------------------------
            case RESTART:
            case STOP:
            case QUIT:
                vm.cursor_span = &inst.span;
                vm.control = operation == RESTART ? VmControl.RESTART :
                    operation == STOP ? VmControl.STOP : VmControl.QUIT;
                return;
            case RET:
                VmValue* source = vm.frame_register(registers, inst.src1)!;
                if (source.wide) *source = vm.narrow_value(inst.span, *source)!;
                vm.return_from_frame(source)!;
                if (vm.frame_ptr < 0) return;
                registers = vm.frame_registers();
            case RET_VOID:
                vm.return_from_frame(null)!;
                if (vm.frame_ptr < 0) return;
                registers = vm.frame_registers();

            //---------------------------------------------
            default:
                vm.diagnostics.report_vm_unrecognized_inst_in_executive(*inst);
                return VM_ERROR~;
        }
    }

}
