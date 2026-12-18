module punk;
import std::math;

fn void Compiler.register_assertion_natives(Compiler* self) {
    TypeId variable = self.checker.basic_types.type_var;
    self.register_builtin("expect_eq", { variable, variable }, TYPE_INVALID, &native_expect_eq);
}

fn VmValue native_expect_eq(Vm* vm, VmValue[]* args) {
    VmValue left = (*args)[0];
    VmValue right = (*args)[1];
    if (VmValue.content_equals(left, right)) return {};

    bool left_numeric = left.kind == INT || left.kind == FLOAT;
    bool right_numeric = right.kind == INT || right.kind == FLOAT;
    if (left_numeric && right_numeric && (left.kind == FLOAT || right.kind == FLOAT)) {
        float a = left.kind == FLOAT ? left.data.fval : (float)left.data.ival;
        float b = right.kind == FLOAT ? right.data.fval : (float)right.data.ival;
        // A positive tolerance check rejects unordered comparisons involving NaN.
        if (math::abs(a - b) <= 1e-6f) return {};
    }

    vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
    return {};
}
