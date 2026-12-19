// Test-only bindings shared by the VM workload and its direct C3 baseline.
module punk;

import std::time::clock;

fn int perf_baseline_kernel(int input) @noinline {
    return (input ^ (input >> 3)) & 1023;
}

fn VmValue? perf_baseline_call(Vm* vm, VmValue[] args) =>
    int_value(perf_baseline_kernel(args[0].ival));

fn VmValue? perf_matched_call(Vm* vm, VmValue[] args) @noinline =>
    int_value(args[0].ival + 17);

fn VmValue? perf_matched_call_alt(Vm* vm, VmValue[] args) @noinline =>
    int_value(args[0].ival + 17);

fn VmValue? perf_direct_loop(Vm* vm, VmValue[] args) {
    int seed = args[0].ival;
    int count = args[1].ival;
    if (seed < 0 || seed > 65535 || count < 1 || count > 10000) {
        return vm.native_error("invalid direct C3 benchmark inputs.");
    }
    int total = 0;
    Clock started = clock::now();
    for (int i = 0; i < count; i++) {
        total += perf_baseline_kernel(seed + i);
    }
    long elapsed_ns = (long)(clock::now() - started);
    if (elapsed_ns <= 0 || elapsed_ns > int::max) {
        return vm.native_error("direct C3 benchmark duration out of range.");
    }

    VmValue result = new_object();
    result.object.members.push({
        .key = { .kind = STRING, .sval.text = "checksum" },
        .value = int_value(total),
        .type_id = vm.image.integer_type,
    });
    result.object.members.push({
        .key = { .kind = STRING, .sval.text = "elapsed_ns" },
        .value = int_value((int)elapsed_ns),
        .type_id = vm.image.integer_type,
    });
    return result;
}

fn void Compiler.register_perf_baseline_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_builtin("perf::baseline_call", { types.type_int }, types.type_int, &perf_baseline_call);
    self.register_builtin("perf::direct_loop", { types.type_int, types.type_int }, types.type_obj, &perf_direct_loop);
    self.register_builtin("perf::matched_call", { types.type_int }, types.type_int, &perf_matched_call);
    self.register_builtin("perf::matched_call_alt", { types.type_int }, types.type_int, &perf_matched_call_alt);
}
