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
    if (args[0].kind != args[1].kind) {
        vm.diagnostics.report_langtest_argument_kind_mismatch();
        return {};
    }

    if (args[0].kind == INT) {
        if (args[0].data.ival != args[1].data.ival) {
            vm.diagnostics.report_langtest_expect_eq_failed();
        }
    }
    else if (args[0].kind == FLOAT) {
        if (math::abs(args[0].data.fval - args[1].data.fval) > 1e-13) {
            vm.diagnostics.report_langtest_expect_eq_failed();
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