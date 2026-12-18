//-----------------------------------------------------------------------------
// runtime logical comparison operation
//-----------------------------------------------------------------------------
module punk;

//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn bool? Vm.compare_values(Vm* vm, VmInst* inst, VmValue* lhs, VmValue* rhs) {
    bool equality = inst.op == CMP_EQ || inst.op == CMP_NE;
    if (equality && lhs.kind == BOOL && rhs.kind == BOOL) {
        bool equal = lhs.data.bval == rhs.data.bval;
        return inst.op == CMP_EQ ? equal : !equal;
    }
    if (equality && lhs.kind == ENUM && rhs.kind == ENUM) {
        bool equal = lhs.data.eval.id == rhs.data.eval.id;
        return inst.op == CMP_EQ ? equal : !equal;
    }
    if (equality && lhs.kind == STRING && rhs.kind == STRING) {
        bool equal = lhs.data.sval.text == rhs.data.sval.text;
        return inst.op == CMP_EQ ? equal : !equal;
    }

    if (equality && (lhs.kind == LIST || rhs.kind == LIST)) {
        bool equal = VmValue.content_equals(*lhs, *rhs);
        return inst.op == CMP_EQ ? equal : !equal;
    }


    if ((lhs.kind != INT && lhs.kind != FLOAT) ||
        (rhs.kind != INT && rhs.kind != FLOAT)) {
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

    switch (inst.op) {
        case CMP_EQ: return left == right;
        case CMP_NE: return left != right;
        case CMP_LT: return left < right;
        case CMP_LE: return left <= right;
        case CMP_GT: return left > right;
        case CMP_GE: return left >= right;
        default: return VM_ERROR~;
    }
}
