//-----------------------------------------------------------------------------
// bindings to native function calls
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::math;

alias NativeFnPtr = fn VmValue(Vm*, VmValue[] args);

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct NativeFn {
    String name;
    int min_param_count;
    NativeFnPtr func;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------

//-----------------------------------------------------------------------------
fn VmValue native_expect_eq(Vm* vm, VmValue[] args) {
    if (2 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }
    
    int ival0, ival1;
    float fval0, fval1;
    VmValueKind kind = INT;
    
    switch (args[0].kind) {
        case INT:
            ival0 = args[0].data.ival;
            fval0 = ival0;
        case FLOAT:
            fval0 = args[0].data.fval;
            ival0 = (int)fval0;
            kind = FLOAT;
        default:
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            break;
    }

    switch (args[1].kind) {
        case INT:
            ival1 = args[1].data.ival;
            fval1 = ival1;
        case FLOAT:
            fval1 = args[1].data.fval;
            ival1 = (int)fval1;
            kind = FLOAT;
        default:
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
            break;
    }
    
    if (kind == INT) {
        if (ival0 != ival1) {
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
        }
    }
    else if (kind == FLOAT) {
        if (math::abs(fval0 - fval1) > 1e-6) {
            vm.diagnostics.report_langtest_expect_eq_failed(vm.cursor_span);
        }
    }

    return {};
}


//-----------------------------------------------------------------------------
fn VmValue native_print(Vm* vm, VmValue[] args) {
    DString out = dstring::new(mem); defer out.free();
    foreach (a : args) {
        out.appendf("%s", a);
    }
    io::printn(out);
    return {};
}