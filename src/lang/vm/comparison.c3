//---------------------------------------------------------
// runtime logical comparison operation
//---------------------------------------------------------
module punk;

//---------------------------------------------------------
// FUNCTIONS
//---------------------------------------------------------

//---------------------------------------------------------
fn bool? Vm.compare_values(Vm* vm, VmOp op, SourceSpan span, VmValue* lhs, VmValue* rhs) {
    if (lhs.kind == INT && rhs.kind == INT) {
        bool? result = compare_integers(op, lhs.integer(), rhs.integer());
        if (try result) return result;
    }
    bool equality = op == CMP_EQ || op == CMP_NE;
    bool numeric = lhs.kind.scalar_number() && rhs.kind.scalar_number();
    bool same_value_kind = lhs.kind == rhs.kind &&
        (lhs.kind == BOOL || lhs.kind == ENUM || lhs.kind == STRING || lhs.kind == LIST || lhs.kind == OBJ || lhs.kind == TYPE_VALUE);
    bool matrices = lhs.kind.matrix_like() && rhs.kind.matrix_like();
    if (equality && (same_value_kind || matrices)) {
        bool equal = VmValue.content_equals(*lhs, *rhs);
        return op == CMP_EQ ? equal : !equal;
    }

    if (!numeric) {
        vm.diagnostics.report_vm_invalid_comparison(span);
        return VM_ERROR~;
    }


    double left = lhs.kind == INT ? comparison_float(lhs.integer()) : lhs.floating();
    double right = rhs.kind == INT ? comparison_float(rhs.integer()) : rhs.floating();
    bool? result = compare_numbers(op, left, right);
    if (catch err = result) {
        vm.diagnostics.report_vm_unrecognized_inst_in_executive({ .op = op });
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
