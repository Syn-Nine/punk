module punk;
import std::math;

fn void Compiler.register_assertion_natives(Compiler* self) {
    TypeId variable = self.checker.basic_types.type_var;
    self.register_builtin("expect_eq", { variable, variable }, TYPE_INVALID, &native_expect_eq);
}

fn VmValue native_expect_eq(Vm* vm, VmValue[]* args) {
    int ival0, ival1;
    float fval0, fval1;
    VmValueKind kind = INT;

    VmValueKind lhs_kind = (*args)[0].kind;
    VmValueKind rhs_kind = (*args)[1].kind;

    if (lhs_kind == LIST || rhs_kind == LIST) {
        if (!VmValue.content_equals((*args)[0], (*args)[1])) {
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
        }
        return {};
    }

    if (lhs_kind == rhs_kind) {
        if (lhs_kind == INT) {
            ival0 = (*args)[0].data.ival;
            ival1 = (*args)[1].data.ival;
            if (ival0 != ival1) {
                vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            }
            return {};
        }
        else if (lhs_kind == FLOAT) {
            fval0 = (*args)[0].data.fval;
            fval1 = (*args)[1].data.fval;
            if (math::abs(fval0 - fval1) > 1e-6) {
                vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            }
            return {};
        }
        else if (lhs_kind == BOOL) {
            bool bval0 = (*args)[0].data.bval;
            bool bval1 = (*args)[1].data.bval;
            if (bval0 != bval1) {
                vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            }
            return {};
        }
        else if (lhs_kind == ENUM) {
            if ((*args)[0].data.eval.id != (*args)[1].data.eval.id) {
                vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            }
            return {};
        }
        else if (lhs_kind == STRING) {
            String sval0 = (*args)[0].data.sval.text;
            String sval1 = (*args)[1].data.sval.text;
            if (sval0 != sval1) {
                vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            }
            return {};
        }

    }

    switch ((*args)[0].kind) {
        case INT:
            ival0 = (*args)[0].data.ival;
            fval0 = ival0;
        case FLOAT:
            fval0 = (*args)[0].data.fval;
            ival0 = (int)fval0;
            kind = FLOAT;
        default:
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            return {};
    }

    switch ((*args)[1].kind) {
        case INT:
            ival1 = (*args)[1].data.ival;
            fval1 = ival1;
        case FLOAT:
            fval1 = (*args)[1].data.fval;
            ival1 = (int)fval1;
            kind = FLOAT;
        default:
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            return {};
    }

    if (kind == INT) {
        // io::printfn("%d ?= %d ", ival0, ival1);
        if (ival0 != ival1) {
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
        }
    }
    else if (kind == FLOAT) {
        // io::printfn("%f ?= %f ", fval0, fval1);
        if (math::abs(fval0 - fval1) > 1e-6) {
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
        }
    }

    return {};
}
