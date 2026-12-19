//---------------------------------------------------------
// runtime logical comparison operation
//---------------------------------------------------------
module punk;

//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn bool? Vm.compare_values(Vm* vm, VmInst* inst, VmValue* lhs, VmValue* rhs) {
    bool equality = inst.op == CMP_EQ || inst.op == CMP_NE;
    bool numeric = (lhs.kind == INT || lhs.kind == FLOAT) && (rhs.kind == INT || rhs.kind == FLOAT);
    bool same_value_kind = lhs.kind == rhs.kind &&
        (lhs.kind == BOOL || lhs.kind == ENUM || lhs.kind == STRING || lhs.kind == LIST || lhs.kind == OBJ || lhs.kind == TYPE_VALUE || lhs.kind == VECTOR);
    if (equality && (numeric || same_value_kind)) {
        bool equal = VmValue.content_equals(*lhs, *rhs);
        return inst.op == CMP_EQ ? equal : !equal;
    }

    if (!numeric) {
        vm.diagnostics.report_vm_invalid_comparison(inst.span);
        return VM_ERROR~;
    }


    // Keep int/int comparisons exact. Mixed comparisons use the float promotion rule.
    double left;
    double right;
    if (lhs.kind == INT && rhs.kind == INT) {
        left = (double)lhs.data.ival;
        right = (double)rhs.data.ival;
    } else {
        left = lhs.kind == INT ? (float)lhs.data.ival : lhs.data.fval;
        right = rhs.kind == INT ? (float)rhs.data.ival : rhs.data.fval;
    }

    bool? result = compare_numbers(inst.op, left, right);
    if (catch err = result) {
        vm.diagnostics.report_vm_unrecognized_inst_in_executive(*inst);
        return VM_ERROR~;
    }
    return result;
}


//---------------------------------------------------------
fn bool? compare_numbers(VmOp op, double left, double right) {
    switch (op) {
        case CMP_EQ: return left == right;
        case CMP_NE: return left != right;
        case CMP_LT: return left < right;
        case CMP_LE: return left <= right;
        case CMP_GT: return left > right;
        case CMP_GE: return left >= right;
        default: return VM_ERROR~;
    }
}
