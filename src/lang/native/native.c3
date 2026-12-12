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
    bool has_return;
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


//-----------------------------------------------------------------------------
fn VmValue native_print(Vm* vm, VmValue[] args) {
    DString out = dstring::new(mem); defer out.free();
    foreach (a : args) {
        out.appendf("%s", a);
    }
    io::printn(out);
    return {};
}


//-----------------------------------------------------------------------------
fn VmValue native_abs(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }
    
    VmValue ret = args[0];
    if (ret.kind == INT && ret.data.ival < 0) ret.data.ival = -ret.data.ival;
    if (ret.kind == FLOAT && ret.data.fval < 0) ret.data.fval = -ret.data.fval;
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_deg2rad(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;

    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = fval * PI / 180 },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_rad2deg(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = fval * 180 / PI },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_cos(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::cos(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_sin(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::sin(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_tan(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::tan(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_acos(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::acos(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_asin(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::asin(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_atan(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::atan(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_atan2(Vm* vm, VmValue[] args) {
    if (2 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::atan2(fval0, fval1) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_sgn(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::sign(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_floor(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::floor(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_ceil(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::ceil(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_round(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::round(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_fract(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;

    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::abs(fval) - math::floor(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_sqrt(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::sqrt(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_pow(Vm* vm, VmValue[] args) {
    if (2 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::pow(fval0, fval1) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_min(Vm* vm, VmValue[] args) {
    if (2 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = min(fval0, fval1) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_max(Vm* vm, VmValue[] args) {
    if (2 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = max(fval0, fval1) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_exp(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::exp(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_log(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::ln(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_log10(Vm* vm, VmValue[] args) {
    if (1 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval;
    if (args[0].kind == FLOAT) fval = args[0].data.fval;
    if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = math::log10(fval) },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_mix(Vm* vm, VmValue[] args) {
    if (3 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

    float fval2;
    if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
    if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

    float fval;
    if (fval0 < fval1) {
        fval = fval0 + (fval1 - fval0) * fval2;
    } else {
        fval1 + (fval0 - fval1) * fval2;
    }
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = fval },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_smoothstep(Vm* vm, VmValue[] args) {
    if (3 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

    float fval2;
    if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
    if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

    fval2 = (fval2 - fval0) / (fval1 - fval0);
    if (fval2 < 0) fval2 = 0;
    if (fval2 > 1) fval2 = 1;
    float fval = fval2 * fval2 * (3.0f - 2.0f * fval2);
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = fval },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_smootherstep(Vm* vm, VmValue[] args) {
    if (3 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    float fval0;
    if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
    if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

    float fval1;
    if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
    if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

    float fval2;
    if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
    if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

    fval2 = (fval2 - fval0) / (fval1 - fval0);
    if (fval2 < 0) fval2 = 0;
    if (fval2 > 1) fval2 = 1;
    float fval = fval2 * fval2 * fval2 * (fval2 * (6.0f * fval2 - 15.0f) + 10.0f);
    
    VmValue ret = {
        .kind = FLOAT,
        .data = { .fval = fval },
    };
    return ret;
}


//-----------------------------------------------------------------------------
fn VmValue native_clamp(Vm* vm, VmValue[] args) {
    if (3 != args.len) {
        vm.diagnostics.report_langtest_argument_count_mismatch();
        return {};
    }

    VmValue ret;
    
    if (args[0].kind == INT && args[1].kind == INT && args[2].kind == INT) {
        int x = args[0].data.ival;
        int lo = args[1].data.ival;
        int hi = args[2].data.ival;
        if (x < lo) x = lo;
        if (x > hi) x = hi;
        ret = {
            .kind = INT,
            .data = { .ival = x },
        };

    } else {
        float fval0;
        if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
        if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

        float fval1;
        if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
        if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

        float fval2;
        if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
        if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

        if (fval0 < fval1) fval0 = fval1;
        if (fval0 > fval2) fval0 = fval2;
        
        ret = {
            .kind = FLOAT,
            .data = { .fval = fval0 },
        };
    }
    
    return ret;
}