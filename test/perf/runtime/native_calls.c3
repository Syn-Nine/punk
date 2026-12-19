// Benchmark-only calls that use the engine's normal value and reference paths.
module punk;

fn void Compiler.register_perf_call_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    TypeId integer = types.type_int;
    TypeId text = types.type_string;
    TypeId integers = self.checker.table.list_of(integer);

    self.register_builtin("perf::scalar_one", { integer }, integer, &perf_first_int);
    self.register_builtin("perf::scalar_two", { integer, integer }, integer, &perf_first_int);
    self.register_builtin("perf::scalar_four", { integer, integer, integer, integer }, integer, &perf_first_int);
    self.register_builtin("perf::mixed_four", { integer, integer, text, integers }, integer, &perf_first_int);
    self.register_builtin("perf::dynamic_int", { types.type_var }, integer, &perf_first_int);
    self.register_builtin("perf::dynamic_tag", { types.type_var }, integer, &perf_value_tag);

    self.register_builtin("perf::increment_value", { integer }, integer, &perf_increment_value);
    self.register_named_builtin("perf::increment_ref", {
        { .type = integer, .name = "target", .reference = true },
    }, TYPE_INVALID, &perf_increment_ref);
    self.register_named_builtin("perf::increment_first", {
        { .type = self.checker.table.list_of(integers), .name = "target", .reference = true },
        parameter(integer, "index"),
        parameter(integer, "increment"),
    }, TYPE_INVALID, &perf_increment_first);

    self.register_builtin("perf::result_int", { integer }, integer, &perf_increment_value);
    self.register_builtin("perf::result_float", { integer }, types.type_float, &perf_result_float);
    self.register_builtin("perf::result_bool", { integer }, types.type_bool, &perf_result_bool);
    self.register_builtin("perf::existing_string", { text }, text, &perf_existing_string);
    self.register_builtin("perf::fresh_string", { text }, text, &perf_fresh_string);
    self.register_builtin("perf::make_list", { integer, integer }, integers, &perf_make_list);
    self.register_builtin("perf::make_object", { integer, integer }, types.type_obj, &perf_make_object);
}

fn VmValue? perf_first_int(Vm* vm, VmValue[] args) => int_value(args[0].ival);
fn VmValue? perf_value_tag(Vm* vm, VmValue[] args) => int_value((int)args[0].kind);
fn VmValue perf_incremented_int(VmValue value) => integer_result(value.integer() + 1);
fn VmValue? perf_increment_value(Vm* vm, VmValue[] args) => perf_incremented_int(args[0]);

fn VmValue? perf_increment_ref(Vm* vm, VmValue[] args) {
    SourceSpan span = *vm.cursor_span;
    VmReference* target = args[0].reference;
    VmValue* current = vm.resolve_reference(span, target)!;
    vm.write_resolved_storage(span, target.address, target.path.array_view(), {
        .value = perf_incremented_int(*current),
    })!;
    return {};
}

fn VmValue? perf_increment_first(Vm* vm, VmValue[] args) {
    SourceSpan span = *vm.cursor_span;
    VmReference* target = args[0].reference;
    if (target.path.len()) return vm.native_error("benchmark target must be a root list.");
    VmValue* current = vm.resolve_reference(span, target)!;
    VmValue* nested = vm.list_element(span, current.list, args[1].ival)!;
    VmValue* first = vm.list_element(span, nested.list, 0)!;
    VmValue[2] path = { args[1], int_value(0) };
    vm.write_resolved_storage(span, target.address, path[..], {
        .value = integer_result(first.integer() + args[2].integer()),
    })!;
    return {};
}

fn VmValue? perf_result_float(Vm* vm, VmValue[] args) => float_value((float)args[0].ival + 0.5f);
fn VmValue? perf_result_bool(Vm* vm, VmValue[] args) => bool_value((args[0].ival & 1) != 0);

fn VmValue? perf_existing_string(Vm* vm, VmValue[] args) {
    VmValue retained;
    retained.copy_value(args[0]);
    return retained;
}

fn VmValue? perf_fresh_string(Vm* vm, VmValue[] args) {
    String source = args[0].sval.text;
    VmValue result = vm.allocate_string(*vm.cursor_span, source.len)!;
    char* output = result.sval.text.ptr;
    foreach (i, byte : source) output[i] = byte;
    return result;
}

fn VmValue? perf_make_list(Vm* vm, VmValue[] args) {
    int seed = args[0].ival;
    int size = args[1].ival;
    if (size < 2 || size > 512 || seed > int::max - size) {
        return vm.native_error("invalid list benchmark inputs.");
    }
    VmValue result = new_list_value(vm.image.integer_list_type, {});
    result.list.items.reserve(size);
    for (int i = 0; i < size; i++) result.list.items.push(int_value(seed + i));
    return result;
}

fn VmValue? perf_make_object(Vm* vm, VmValue[] args) {
    int seed = args[0].ival;
    int size = args[1].ival;
    if (size < 2 || size > 512 || seed > int::max - size) {
        return vm.native_error("invalid object benchmark inputs.");
    }
    VmValue result = new_object();
    result.object.members.reserve(size);
    for (int i = 0; i < size; i++) {
        result.object.members.push({
            .key = int_value(i), .value = int_value(seed + i), .type_id = vm.image.integer_type,
        });
    }
    return result;
}
