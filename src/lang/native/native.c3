//-----------------------------------------------------------------------------
// bindings to native function calls
//-----------------------------------------------------------------------------
module punk;
import std::io;
import std::math;

alias FuncId = int;
const FuncId FUNC_INVALID = -1;
alias NativeFnPtr = fn VmValue(Vm*, VmValue[]* args);

//-----------------------------------------------------------------------------
// STRUCTURES
//-----------------------------------------------------------------------------

struct NativeFn {
    String name;
    SignatureId sig_id;
    NativeFnPtr func;
}


//-----------------------------------------------------------------------------
// FUNCTIONS
//-----------------------------------------------------------------------------


//-----------------------------------------------------------------------------
fn void Compiler.register_punk_natives(Compiler* self) {

    TypeId type_int = self.checker.basic_types.type_int;
    TypeId type_float = self.checker.basic_types.type_float;
    TypeId type_numeric = self.checker.basic_types.type_numeric;
    TypeId type_var = self.checker.basic_types.type_var;
    TypeId type_void = TYPE_INVALID;

    SignatureId sig_id;

    sig_id = self.checker.signatures.insert( { type_int, type_int }, type_int, false);
    self.image.register_native("div", sig_id, &native_div);

    sig_id = self.checker.signatures.insert({ self.checker.basic_types.type_sized }, type_int, false);
    self.image.register_native("len", sig_id, &native_len);
    
    sig_id = self.checker.signatures.insert( { type_var, type_var }, type_void, false);
    self.image.register_native("expect_eq", sig_id, &native_expect_eq);
    
    sig_id = self.checker.signatures.insert( { }, type_void, true);
    self.image.register_native("print", sig_id, &native_print);
    

        // self.image.register_native("expect_eq", 2, &native_expect_eq, false);
    // self.image.register_native("print", 0, &native_print, false);
    // self.image.register_native("abs", 1, &native_abs, true);
    // self.image.register_native("deg2rad", 1, &native_deg2rad, true);
    // self.image.register_native("rad2deg", 1, &native_rad2deg, true);
    // self.image.register_native("cos", 1, &native_cos, true);
    // self.image.register_native("sin", 1, &native_sin, true);
    // self.image.register_native("tan", 1, &native_tan, true);
    // self.image.register_native("acos", 1, &native_acos, true);
    // self.image.register_native("asin", 1, &native_asin, true);
    // self.image.register_native("atan", 1, &native_atan, true);
    // self.image.register_native("atan2", 2, &native_atan2, true);
    // self.image.register_native("pow", 2, &native_pow, true);
    // self.image.register_native("min", 2, &native_min, true);
    // self.image.register_native("max", 2, &native_max, true);
    // self.image.register_native("sgn", 1, &native_sgn, true);
    // self.image.register_native("floor", 1, &native_floor, true);
    // self.image.register_native("ceil", 1, &native_ceil, true);
    // self.image.register_native("round", 1, &native_round, true);
    // self.image.register_native("fract", 1, &native_fract, true);
    // self.image.register_native("sqrt", 1, &native_sqrt, true);
    // self.image.register_native("exp", 1, &native_exp, true);
    // self.image.register_native("log", 1, &native_log, true);
    // self.image.register_native("log10", 1, &native_log10, true);
    // self.image.register_native("mix", 3, &native_mix, true);
    // self.image.register_native("smoothstep", 3, &native_smoothstep, true);
    // self.image.register_native("smootherstep", 3, &native_smootherstep, true);
    // self.image.register_native("clamp", 3, &native_clamp, true);


    
}


//-----------------------------------------------------------------------------
fn VmValue native_len(Vm* vm, VmValue[]* args) {
    VmValue value = (*args)[0];
    if (value.kind == LIST) return { .kind = INT, .data.ival = (int)value.data.list.items.len() };
    if (value.kind != STRING) {
        vm.diagnostics.report_vm_list_error(*vm.cursor_span, "len requires a string or list.");
        return { .kind = INVALID };
    }
    int? length = vm.string_length(*vm.cursor_span, value.data.sval.text);
    if (catch err = length) return { .kind = INVALID };
    return { .kind = INT, .data.ival = length };
}


//-----------------------------------------------------------------------------
fn VmValue native_div(Vm* vm, VmValue[]* args) {
    VmValue ret = { .kind = INT };
    int ival0 = (*args)[0].data.ival;
    int ival1 = (*args)[1].data.ival;
    if (ival1 == 0) {
        vm.diagnostics.report_vm_runtime_divide_by_zero(vm.cursor_span);
        return {};
    }
    return { .kind = INT, .data = { .ival = (int)(ival0 / ival1) }};
}


//-----------------------------------------------------------------------------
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


//-----------------------------------------------------------------------------
fn VmValue native_print(Vm* vm, VmValue[]* args) {
    DString out = dstring::new(mem); defer out.free();
    foreach (a : *args) {
        out.appendf("%s", a);
    }
    io::printn(out);
    return {};
}


// //-----------------------------------------------------------------------------
// fn VmValue native_abs(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }
    
//     VmValue ret = args[0];
//     if (ret.kind == INT && ret.data.ival < 0) ret.data.ival = -ret.data.ival;
//     if (ret.kind == FLOAT && ret.data.fval < 0) ret.data.fval = -ret.data.fval;
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_deg2rad(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;

//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = fval * PI / 180 },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_rad2deg(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = fval * 180 / PI },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_cos(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::cos(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_sin(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::sin(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_tan(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::tan(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_acos(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::acos(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_asin(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::asin(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_atan(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::atan(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_atan2(Vm* vm, VmValue[] args) {
//     if (2 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::atan2(fval0, fval1) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_sgn(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::sign(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_floor(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::floor(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_ceil(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::ceil(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_round(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::round(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_fract(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;

//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::abs(fval) - math::floor(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_sqrt(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::sqrt(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_pow(Vm* vm, VmValue[] args) {
//     if (2 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::pow(fval0, fval1) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_min(Vm* vm, VmValue[] args) {
//     if (2 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = min(fval0, fval1) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_max(Vm* vm, VmValue[] args) {
//     if (2 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = max(fval0, fval1) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_exp(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::exp(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_log(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::ln(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_log10(Vm* vm, VmValue[] args) {
//     if (1 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval;
//     if (args[0].kind == FLOAT) fval = args[0].data.fval;
//     if (args[0].kind == INT) fval = (float)args[0].data.ival;
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = math::log10(fval) },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_mix(Vm* vm, VmValue[] args) {
//     if (3 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

//     float fval2;
//     if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
//     if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

//     float fval;
//     if (fval0 < fval1) {
//         fval = fval0 + (fval1 - fval0) * fval2;
//     } else {
//         fval1 + (fval0 - fval1) * fval2;
//     }
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = fval },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_smoothstep(Vm* vm, VmValue[] args) {
//     if (3 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

//     float fval2;
//     if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
//     if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

//     fval2 = (fval2 - fval0) / (fval1 - fval0);
//     if (fval2 < 0) fval2 = 0;
//     if (fval2 > 1) fval2 = 1;
//     float fval = fval2 * fval2 * (3.0f - 2.0f * fval2);
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = fval },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_smootherstep(Vm* vm, VmValue[] args) {
//     if (3 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     float fval0;
//     if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//     if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//     float fval1;
//     if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//     if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

//     float fval2;
//     if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
//     if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

//     fval2 = (fval2 - fval0) / (fval1 - fval0);
//     if (fval2 < 0) fval2 = 0;
//     if (fval2 > 1) fval2 = 1;
//     float fval = fval2 * fval2 * fval2 * (fval2 * (6.0f * fval2 - 15.0f) + 10.0f);
    
//     VmValue ret = {
//         .kind = FLOAT,
//         .data = { .fval = fval },
//     };
//     return ret;
// }


// //-----------------------------------------------------------------------------
// fn VmValue native_clamp(Vm* vm, VmValue[] args) {
//     if (3 != args.len) {
//         vm.diagnostics.report_langtest_argument_count_mismatch();
//         return {};
//     }

//     VmValue ret;
    
//     if (args[0].kind == INT && args[1].kind == INT && args[2].kind == INT) {
//         int x = args[0].data.ival;
//         int lo = args[1].data.ival;
//         int hi = args[2].data.ival;
//         if (x < lo) x = lo;
//         if (x > hi) x = hi;
//         ret = {
//             .kind = INT,
//             .data = { .ival = x },
//         };

//     } else {
//         float fval0;
//         if (args[0].kind == FLOAT) fval0 = args[0].data.fval;
//         if (args[0].kind == INT) fval0 = (float)args[0].data.ival;

//         float fval1;
//         if (args[1].kind == FLOAT) fval1 = args[1].data.fval;
//         if (args[1].kind == INT) fval1 = (float)args[1].data.ival;

//         float fval2;
//         if (args[2].kind == FLOAT) fval2 = args[2].data.fval;
//         if (args[2].kind == INT) fval2 = (float)args[2].data.ival;

//         if (fval0 < fval1) fval0 = fval1;
//         if (fval0 > fval2) fval0 = fval2;
        
//         ret = {
//             .kind = FLOAT,
//             .data = { .fval = fval0 },
//         };
//     }
    
//     return ret;
// }