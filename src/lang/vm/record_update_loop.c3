module punk;

struct RecordUpdatePlan {
    int source;
    int binding;
    int[2] sums;
    int[4] inputs;
    int[2] outputs;
    int conditional_key;
    int when_true;
    int when_false;
    int iteration_cost;
    VmOp comparison;
    VmOp update;
}

fn bool read_record_sum(VmInst[] code, int* position, int receiver, int[] keys, int* target) {
    int i = *position;
    if (i + 5 >= (int)code.len) return false;
    VmInst* op = &code[i];
    if (op[0].op != INDEX_STATIC_ADD_PAIR || op[0].src1 != receiver ||
        op[1].op != CAST_TO_INT || op[1].src1 != op[0].dst ||
        op[2].op != INDEX_STATIC_INT || op[2].src1 != receiver ||
        op[3].op != CAST_TO_INT || op[3].src1 != op[2].dst ||
        op[4].op != ARITHMETIC_STORE || op[4].first_op != ADD ||
        op[4].src1 != op[1].dst || op[4].src2 != op[3].dst ||
        op[5].op != STORE_LOCAL || op[5].src1 != op[4].dst) return false;
    keys[0] = op[0].src2;
    keys[1] = op[2].src2;
    *target = op[5].dst;
    i += 6;
    while (i < (int)code.len && code[i].op == RELEASE_TEMPS) i++;
    *position = i;
    return true;
}

fn bool is_constant_branch_arm(VmInst[] code, int start) {
    return start >= 0 && start + 2 < (int)code.len &&
        code[start].op == LOAD_INT && code[start + 1].op == MOV &&
        code[start + 1].src1 == code[start].dst && code[start + 2].op == JUMP;
}

// Identify fixed-field sums, their stores, and one conditional compound
// member update. Types, layout, aliasing, and arithmetic are checked at use.
fn bool ProgramImage.prepare_record_update(ProgramImage* image, VmInst[] code, int edge_index) {
    VmInst* edge = &code[edge_index];
    int body = edge.src2;
    if (edge.op != RANGE_NEXT_LOCAL || image.record_updates.len() >= 255 ||
        edge_index - body < 16 || edge_index - body > 40) return false;
    VmInst* bind = &code[body + 1];
    if (code[body].op != STORE_LOCAL || bind.op != BIND_LOCAL_LIST_REFERENCE || bind.src2 != code[body].dst) return false;
    RecordUpdatePlan plan = { .source = bind.src1, .binding = bind.src2 };
    if (image.value_types[bind.src3].kind != OBJ) return false;
    int position = body + 2;
    if (!read_record_sum(code, &position, bind.dst, plan.inputs[:2], &plan.sums[0]) ||
        !read_record_sum(code, &position, bind.dst, plan.inputs[2:2], &plan.sums[1]) ||
        position + 4 > edge_index || plan.sums[0] == plan.sums[1]) return false;
    VmInst* stores = &code[position];
    VmInst* comparison = stores + 2;
    VmInst* branch = comparison + 1;
    if (stores[0].op != INDEX_STORE_PAIR || stores[1].op != INDEX_STORE_STATIC ||
        stores[0].dst != bind.dst || stores[1].dst != bind.dst ||
        stores[0].src1 != plan.sums[0] || stores[1].src1 != plan.sums[1] ||
        comparison.op != COMPARE_BRANCH || comparison.src1 != plan.sums[0] ||
        comparison.src2 != plan.sums[1] || branch.op != BRANCH_BOOL ||
        branch.src1 != comparison.dst || !is_constant_branch_arm(code, branch.src2) ||
        !is_constant_branch_arm(code, branch.src3)) return false;
    VmInst* yes = &code[branch.src2];
    VmInst* no = &code[branch.src3];
    if (yes[1].dst != no[1].dst || yes[2].src1 != no[2].src1) return false;
    VmInst* update = &code[yes[2].src1];
    switch (update.op) {
        case TRY_MEMBER_ADD: plan.update = ADD;
        case TRY_MEMBER_SUB: plan.update = SUB;
        case TRY_MEMBER_MUL: plan.update = MUL;
        default: return false;
    }
    if (update.dst != bind.dst || update.src1 != yes[1].dst) return false;
    int next = yes[2].src1 + 1 + update.src3;
    int release_start = next;
    while (next < (int)code.len && code[next].op == RELEASE_TEMPS) next++;
    if (next >= (int)code.len || code[next].op != JUMP || code[next].src1 != edge_index) return false;
    plan.outputs = { stores[0].src2, stores[1].src2 };
    plan.conditional_key = update.src2;
    plan.comparison = comparison.first_op;
    plan.when_true = image.statics[yes[0].src1].ival;
    plan.when_false = image.statics[no[0].src1].ival;
    // Range edge, the body up to and including its branch, a constant arm,
    // the compound member update, and the jump back to the edge.
    plan.iteration_cost = 5 + position + 4 - body + 3 + 1 + update.src3 + (next - release_start) + 1;
    image.record_updates.push(plan);
    edge.run_length = (char)image.record_updates.len();
    return true;
}

fn bool Vm.record_member_indices(Vm* vm, VmObject* object, RecordUpdatePlan* plan, int[] indices) {
    int[7] keys = { plan.inputs[0], plan.inputs[1], plan.inputs[2], plan.inputs[3],
        plan.outputs[0], plan.outputs[1], plan.conditional_key };
    foreach (i, key : keys) {
        int index = vm.find_string_member(object, vm.image.statics[key].sval.text);
        if (index < 0) return false;
        TypeKind kind = vm.image.value_types[object.members[index].type_id].kind;
        if (kind != INT && kind != VAR) return false;
        indices[i] = index;
    }
    return true;
}

fn bool Vm.run_record_update_loop(Vm* vm, VmValue[] frame, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;
    RecordUpdatePlan* plan = &vm.image.record_updates[(sz)edge.run_length - 1];
    VmValue* source = &frame[plan.source];
    VmValue* binding = &frame[plan.binding];
    VmValue* x_slot = &frame[plan.sums[0]];
    VmValue* y_slot = &frame[plan.sums[1]];
    if (source.kind != LIST || source.list.items.packed || source.list.refs != 1 ||
        binding.kind != INT || x_slot.kind != INT || y_slot.kind != INT) return false;
    VmValue[] entries = source.list.items.values.array_view();
    VmValue* cursor = &frame[edge.dst];
    int first = cursor.ival + 1;
    int end = frame[edge.src1].ival;
    if (first < 0 || first >= end - 1 || (uint)end > entries.len) return false;
    // Execute the final iteration normally, including the reference binding.
    int limit = end - 1;
    if (vm.limit_instructions) {
        long affordable = (vm.instructions_remaining + 1) / plan.iteration_cost;
        if (affordable <= 0) return false;
        if (affordable < limit - (long)first) limit = first + (int)affordable;
    }

    VmValue* initial = &entries[first];
    if (initial.kind != OBJ || !initial.object.literal_layout) return false;
    int layout = initial.object.literal_layout;
    int[7] index;
    if (!vm.record_member_indices(initial.object, plan, index[..])) return false;
    int i = first;
    int final_x;
    int final_y;
    for (; i < limit; i++) {
        VmValue* element = &entries[i];
        if (element.kind != OBJ || element.object.refs != 1 || element.object.literal_layout != layout) break;
        VmMember* members = element.object.members.array_view().ptr;
        bool stored_ints = true;
        foreach (field : index) {
            VmValue* value = &members[field].value;
            stored_ints = stored_ints && value.kind == INT && !value.wide;
        }
        if (!stored_ints) break;
        long x = (long)members[index[0]].value.ival + members[index[1]].value.ival;
        long y = (long)members[index[2]].value.ival + members[index[3]].value.ival;
        if (!fits_int(x) || !fits_int(y)) break;
        bool? condition = compare_integers(plan.comparison, x, y);
        if (catch err = condition) break;
        int previous = index[6] == index[5] ? (int)y :
            index[6] == index[4] ? (int)x : members[index[6]].value.ival;
        long result = apply_packed_update(plan.update, previous, condition ? plan.when_true : plan.when_false);
        if (!fits_int(result)) break;
        members[index[4]].value.ival = (int)x;
        members[index[4]].value.revision++;
        members[index[5]].value.ival = (int)y;
        members[index[5]].value.revision++;
        members[index[6]].value.ival = (int)result;
        members[index[6]].value.revision++;
        final_x = (int)x;
        final_y = (int)y;
    }
    if (i == first) return false;
    ulong completed = (ulong)(i - first);
    cursor.ival = i - 1;
    binding.ival = i - 1;
    binding.wide = false;
    binding.revision += completed;
    x_slot.ival = final_x;
    x_slot.wide = false;
    x_slot.revision += completed;
    y_slot.ival = final_y;
    y_slot.wide = false;
    y_slot.revision += completed;
    // Resume at the existing range edge before the first unprocessed record.
    vm.inst_ptr--;
    if (vm.limit_instructions) vm.instructions_remaining -= (long)completed * plan.iteration_cost - 1;
    return true;
}
