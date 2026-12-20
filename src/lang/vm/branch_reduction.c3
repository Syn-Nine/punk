module punk;

const int MAX_REDUCTION_ARMS = 6;

struct ReductionArm {
    AffinePlan operand;
    int cost;
    int sign;
    VmOp comparison;
    int threshold;
}

struct BranchReduction {
    AffinePlan selector;
    ReductionArm[MAX_REDUCTION_ARMS] arms;
    int count;
    int binding;
    int selector_slot;
    int accumulator;
    int head_cost;
}

fn bool ProgramImage.read_reduction_arm(ProgramImage* image, VmInst[] code, int start,
        int edge_index, ReductionArm* arm, int* accumulator) {
    for (int ip = start; ip + 2 < (int)code.len && ip - start <= 10; ip++) {
        VmInst* calculation = &code[ip];
        VmInst* store = calculation + 1;
        if (calculation.op == JUMP || calculation.op == BRANCH_BOOL || calculation.op == RET) return false;
        if (store.op != STORE_LOCAL || store.src1 != calculation.dst ||
            store.dst != calculation.src1 || calculation[2].op != JUMP) continue;
        if (calculation.op != ADD_STORE_LOCAL && calculation.op != ADD && calculation.op != SUB) return false;
        int cost = ip - start + 3;
        int target = calculation[2].src1;
        while (target != edge_index && cost < 24 && code[target].op == JUMP) {
            target = code[target].src1;
            cost++;
        }
        if (target != edge_index ||
            (*accumulator >= 0 && *accumulator != store.dst) ||
            !image.build_affine_expression(code[start:ip - start], calculation.src2, -1, &arm.operand)) return false;
        *accumulator = store.dst;
        arm.cost = cost;
        arm.sign = calculation.op == SUB ? -1 : 1;
        return true;
    }
    return false;
}

// Compile a branch cascade over an integer selector into affine operands
// and guarded updates. Its original blocks remain available for bailout.
fn bool ProgramImage.prepare_branch_reduction(ProgramImage* image, VmInst[] code, int edge_index) {
    VmInst* edge = &code[edge_index];
    if (edge.op != RANGE_NEXT_LOCAL || image.branch_reductions.len() >= 255) return false;
    int body = edge.src2;
    if (edge_index - body < 5 || edge_index - body > 26 || code[body].op != STORE_LOCAL) return false;
    int decision = body + 2;
    while (decision + 1 < edge_index && code[decision].op != INT_RIGHT_COMPARE_BRANCH) decision++;
    if (decision + 1 >= edge_index || code[decision - 1].op != STORE_LOCAL) return false;

    VmInst* store = &code[decision - 1];
    BranchReduction plan = {
        .binding = code[body].dst, .selector_slot = store.dst, .head_cost = decision - body, .accumulator = -1,
    };
    if (!image.build_affine_expression(code[body + 1:decision - body - 2],
            store.src1, -1, &plan.selector, periodic_binding: plan.binding)) return false;

    while (plan.count + 1 < MAX_REDUCTION_ARMS) {
        VmInst* comparison = &code[decision];
        VmInst* branch = comparison + 1;
        if (comparison.op != INT_RIGHT_COMPARE_BRANCH || comparison.src1 != store.dst ||
            branch.op != BRANCH_BOOL || branch.src1 != comparison.dst) return false;
        ReductionArm* arm = &plan.arms[plan.count++];
        arm.comparison = (VmOp)comparison.src2;
        arm.threshold = comparison.src3;
        if (!image.read_reduction_arm(code, branch.src2, edge_index, arm, &plan.accumulator)) return false;
        decision = branch.src3;
        if (code[decision].op != INT_RIGHT_COMPARE_BRANCH) break;
    }
    if (!image.read_reduction_arm(code, decision, edge_index, &plan.arms[plan.count++], &plan.accumulator)) return false;
    if (plan.accumulator == plan.binding || plan.accumulator == plan.selector_slot ||
        plan.binding == plan.selector_slot) return false;
    image.branch_reductions.push(plan);
    edge.run_length = (char)image.branch_reductions.len();
    return true;
}

struct BoundReductionExpression {
    long constant;
    long index_factor;
    long selector_factor;
    long periodic_factor;
    int divisor;
    int period;
}

fn bool bind_reduction_expression(AffinePlan* plan, BranchReduction* loop, VmValue[] frame,
        bool selector, BoundReductionExpression* bound) {
    *bound = { .constant = plan.expression.constant, .divisor = plan.divisor, .period = plan.period };
    for (int i = 0; i < plan.slots; i++) {
        int slot = plan.sources[i];
        long factor = plan.expression.factors[i];
        if (slot == -1) {
            bound.periodic_factor = factor;
        } else if (slot == loop.binding) {
            bound.index_factor = factor;
        } else if (slot == loop.selector_slot && !selector) {
            bound.selector_factor = factor;
        } else {
            if (slot == loop.accumulator || slot == loop.selector_slot) return false;
            VmValue* value = &frame[slot];
            if (value.kind != INT || value.wide) return false;
            bound.constant += factor * value.ival;
        }
    }
    return true;
}

fn bool Vm.run_branch_reduction(Vm* vm, VmValue[] frame, VmInst* edge) {
    if (vm.assignment_active || !vm.for_storage_guards.is_empty()) return false;
    BranchReduction* plan = &vm.image.branch_reductions[(sz)edge.run_length - 1];
    VmValue* total = &frame[plan.accumulator];
    VmValue* selector = &frame[plan.selector_slot];
    VmValue* binding = &frame[plan.binding];
    if (total.kind != INT || total.wide || selector.kind != INT || binding.kind != INT) return false;
    VmValue* cursor = &frame[edge.dst];
    int end = frame[edge.src1].ival;
    long count = (long)end - cursor.ival - 1;
    if (count <= 0) return false;

    BoundReductionExpression selection;
    BoundReductionExpression[MAX_REDUCTION_ARMS] operands;
    if (!bind_reduction_expression(&plan.selector, plan, frame, true, &selection)) return false;
    for (int arm = 0; arm < plan.count; arm++) {
        if (!bind_reduction_expression(&plan.arms[arm].operand, plan, frame, false, &operands[arm])) return false;
    }
    int explicit_arms = plan.count - 1;
    long budget = count * (5L + plan.head_cost) + 4;
    long sum = total.ival;
    int last;
    for (int index = cursor.ival + 1; index < end; index++) {
        long selected = selection.constant + selection.index_factor * index;
        if (selection.period) selected += selection.periodic_factor * (index % selection.period);
        selected = affine_remainder(selected, selection.divisor);
        if (!fits_int(selected)) return false;
        last = (int)selected;
        int arm = 0;
        for (; arm < explicit_arms; arm++) {
            ReductionArm* choice = &plan.arms[arm];
            bool taken = choice.comparison == CMP_LT ? selected < choice.threshold :
                (compare_integers(choice.comparison, selected, choice.threshold) ?? false);
            if (taken) break;
        }
        budget += plan.arms[arm].cost + 2L * ((long)arm + (arm < explicit_arms ? 1 : 0));
        BoundReductionExpression* operand = &operands[arm];
        long addend = affine_remainder(operand.constant + operand.index_factor * index +
            operand.selector_factor * selected, operand.divisor);
        sum += addend * plan.arms[arm].sign;
        if (!fits_int(sum)) return false;
    }
    if (vm.limit_instructions && vm.instructions_remaining < budget) return false;
    cursor.ival = end;
    binding.ival = end - 1;
    binding.wide = false;
    binding.revision += (ulong)count;
    selector.ival = last;
    selector.wide = false;
    selector.revision += (ulong)count;
    total.ival = (int)sum;
    total.revision += (ulong)count;
    vm.inst_ptr = edge.src3;
    if (vm.limit_instructions) vm.instructions_remaining -= budget;
    return true;
}
