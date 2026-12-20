module punk;
import std::math;


//---------------------------------------------------------
fn void Compiler.register_string_number_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    CallParameter text = parameter(types.type_string, "text");
    CallParameter integer = parameter(types.type_int, "value");
    self.register_named_builtin("str::format_int", {
        integer, parameter(types.type_int, "width", optional: true),
    }, types.type_string, &native_str_format_int);
    self.register_named_builtin("str::format_float", {
        parameter(types.type_float, "value"),
        parameter(types.type_int, "precision", optional: true),
    }, types.type_string, &native_str_format_float);
    self.register_named_builtin("str::hex", { integer }, types.type_string, &native_str_hex);
    self.register_named_builtin("str::try_as_int", {
        text, { .type = types.type_int, .name = "result", .reference = true },
    }, types.type_bool, &native_str_try_as_int);
    self.register_named_builtin("str::try_as_float", {
        text, { .type = types.type_float, .name = "result", .reference = true },
    }, types.type_bool, &native_str_try_as_float);
}


//---------------------------------------------------------
fn VmValue? native_str_format_int(Vm* vm, VmValue[] args) {
    VmValue width_arg = args[1];
    int width = width_arg.kind == INT ? width_arg.ival : 0;
    if (width < 0) return vm.native_error("integer format width cannot be negative.");

    int value = args[0].ival;
    String decimal = string::format(mem, "%d", value);
    defer free(decimal.ptr);
    usz length = math::max((usz)decimal.len, (usz)width);
    VmValue result = vm.allocate_string(*vm.cursor_span, length)!;
    char* output = result.sval.text.ptr;
    usz sign = value < 0 ? 1 : 0;
    if (sign) *output++ = '-';
    for (usz zeros = length - decimal.len; zeros; zeros--) *output++ = '0';
    foreach (byte : decimal[sign..]) *output++ = byte;
    return result;
}


//---------------------------------------------------------
fn VmValue? native_str_format_float(Vm* vm, VmValue[] args) {
    VmValue precision_arg = args[1];
    int precision = precision_arg.kind == INT ? precision_arg.ival : 2;
    if (precision < 0 || precision > 32) {
        return vm.native_error("float format precision must be between 0 and 32.");
    }
    float value = args[0].fval;
    if (math::is_nan(value) || math::is_inf(value)) {
        return vm.native_error("float formatting requires a finite value.");
    }

    String text = string::format(mem, "%.*f", precision, value);
    defer free(text.ptr);
    return vm.build_string(*vm.cursor_span, { text });
}


//---------------------------------------------------------
fn VmValue? native_str_hex(Vm* vm, VmValue[] args) {
    long value = args[0].ival;
    uint magnitude = (uint)(value < 0 ? -value : value);
    String text = string::format(mem, "%s%X", value < 0 ? "-" : "", magnitude);
    defer free(text.ptr);
    return vm.build_string(*vm.cursor_span, { text });
}


//---------------------------------------------------------
fn usz skip_decimal_digits(String text, usz start) {
    while (start < text.len && text[start] >= '0' && text[start] <= '9') start++;
    return start;
}


//---------------------------------------------------------
fn usz skip_number_sign(String text, usz start) {
    if (start < text.len && (text[start] == '+' || text[start] == '-')) return start + 1;
    return start;
}


//---------------------------------------------------------
fn bool is_decimal_float(String text, bool* zero) {
    usz start = skip_number_sign(text, 0);
    usz end = skip_decimal_digits(text, start);
    bool has_digits = end > start;
    if (end < text.len && text[end] == '.') {
        start = end + 1;
        end = skip_decimal_digits(text, start);
        has_digits |= end > start;
    }
    if (!has_digits) return false;
    usz mantissa_end = end;
    if (end < text.len && (text[end] == 'e' || text[end] == 'E')) {
        start = skip_number_sign(text, end + 1);
        end = skip_decimal_digits(text, start);
        if (end == start) return false;
    }
    if (end != text.len) return false;
    *zero = true;
    foreach (byte : text[:mantissa_end]) {
        if (byte >= '1' && byte <= '9') {
            *zero = false;
            break;
        }
    }
    return true;
}


//---------------------------------------------------------
fn VmValue write_number_parse_result(Vm* vm, VmReference* reference, VmValue value) {
    if (catch err = vm.write_resolved_storage(*vm.cursor_span, reference.address, reference.path.array_view(), { .value = value })) {
        return { .kind = INVALID };
    }
    return bool_value(true);
}


//---------------------------------------------------------
fn int? parse_decimal_int(String text) {
    usz start = skip_number_sign(text, 0);
    if (start == text.len) return VM_ERROR~;
    bool negative = text[0] == '-';
    ulong limit = (ulong)int::max + (uint)negative;
    ulong magnitude = 0;
    foreach (byte : text[start..]) {
        uint digit = (uint)byte - '0';
        if (digit > 9) return VM_ERROR~;
        magnitude = magnitude * 10 + digit;
        if (magnitude > limit) return VM_ERROR~;
    }
    return negative ? (int)-(long)magnitude : (int)magnitude;
}

fn VmValue? native_str_try_as_int(Vm* vm, VmValue[] args) {
    int? value = parse_decimal_int(args[0].sval.text);
    if (catch err = value) return { .kind = BOOL };
    return write_number_parse_result(vm, args[1].reference, int_value(value));
}


//---------------------------------------------------------
fn VmValue? native_str_try_as_float(Vm* vm, VmValue[] args) {
    String text = args[0].sval.text;
    bool zero;
    if (!is_decimal_float(text, &zero)) return { .kind = BOOL };
    // An all-zero mantissa stays zero even if the exponent cannot fit in a host integer.
    float value = text[0] == '-' ? -0.0f : 0.0f;
    if (!zero) {
        float? converted = text.to_float();
        if (catch err = converted) return { .kind = BOOL };
        if (converted == 0.0f || math::is_nan(converted) || math::is_inf(converted)) return { .kind = BOOL };
        value = converted;
    }
    return write_number_parse_result(vm, args[1].reference, float_value(value));
}
