module punk;
import std::collections::list;


//---------------------------------------------------------
fn void Compiler.register_string_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    TypeId text = types.type_string;
    TypeId strings = self.checker.table.list_of(text);
    CallParameter subject = { .type = text, .name = "text" };
    CallParameter needle = { .type = text, .name = "needle" };
    CallParameter separator = { .type = text, .name = "separator" };
    self.register_named_builtin("str::find", { subject, needle }, types.type_int, &native_str_find);
    self.register_named_builtin("str::split", { subject, separator }, strings, &native_str_split);
    self.register_named_builtin("str::lines", { subject }, strings, &native_str_lines);
    self.register_named_builtin("str::join", {
        { .type = types.type_list_input, .name = "parts" }, separator,
    }, text, &native_str_join);
    self.register_named_builtin("str::replace", {
        subject, needle, { .type = text, .name = "replacement" },
    }, text, &native_str_replace);
    self.register_named_builtin("str::trim", { subject }, text, &native_str_trim);
    self.register_named_builtin("str::ltrim", { subject }, text, &native_str_ltrim);
    self.register_named_builtin("str::rtrim", { subject }, text, &native_str_rtrim);
    self.register_named_builtin("str::to_lower", { subject }, text, &native_str_to_lower);
    self.register_named_builtin("str::to_upper", { subject }, text, &native_str_to_upper);
    self.register_named_builtin("str::starts_with", {
        subject, { .type = text, .name = "prefix" },
    }, types.type_bool, &native_str_starts_with);
    self.register_named_builtin("str::ends_with", {
        subject, { .type = text, .name = "suffix" },
    }, types.type_bool, &native_str_ends_with);
    self.register_named_builtin("str::repeat", {
        subject, { .type = types.type_int, .name = "count" },
    }, text, &native_str_repeat);
    self.register_string_number_natives();
}


//---------------------------------------------------------
fn VmValue string_native_error(Vm* vm, String message) {
    vm.diagnostics.error(VM, *vm.cursor_span, message);
    return { .kind = INVALID };
}


//---------------------------------------------------------
fn VmValue string_slice_value(VmValue source, usz start, usz length) {
    VmValue result = { .kind = INVALID };
    result.copy_value(source);
    result.data.sval.text = (String)source.data.sval.text[start:length];
    return result;
}


//---------------------------------------------------------
fn VmValue native_str_find(Vm* vm, VmValue[]* args) {
    String text = (*args)[0].data.sval.text;
    String needle = (*args)[1].data.sval.text;
    if (!needle.len) return { .kind = INT, .data.ival = 0 };
    sz? offset = text.index_of(needle);
    if (catch err = offset) return { .kind = INT, .data.ival = -1 };
    int? index = vm.string_length(*vm.cursor_span, (String)text[:offset]);
    if (catch err = index) return { .kind = INVALID };
    return { .kind = INT, .data.ival = index };
}


//---------------------------------------------------------
fn VmValue native_str_split(Vm* vm, VmValue[]* args) {
    VmValue source = (*args)[0];
    String text = source.data.sval.text;
    String separator = (*args)[1].data.sval.text;
    if (!separator.len) return string_native_error(vm, "string split separator cannot be empty.");

    VmValue result = new_list_value(vm.image.list_result_type(STRING), {});
    usz start = 0;
    while (try offset = ((String)text[start..]).index_of(separator)) {
        result.data.list.items.push(string_slice_value(source, start, (usz)offset));
        start += (usz)offset + separator.len;
    }
    result.data.list.items.push(string_slice_value(source, start, text.len - start));
    return result;
}


//---------------------------------------------------------
fn VmValue native_str_lines(Vm* vm, VmValue[]* args) {
    VmValue source = (*args)[0];
    String text = source.data.sval.text;
    VmValue result = new_list_value(vm.image.list_result_type(STRING), {});
    usz start = 0;
    for (usz i = 0; i < text.len; i++) {
        char byte = text[i];
        if (byte != '\n' && byte != '\r') continue;
        result.data.list.items.push(string_slice_value(source, start, i - start));
        if (byte == '\r' && i + 1 < text.len && text[i + 1] == '\n') i++;
        start = i + 1;
    }
    if (start < text.len) result.data.list.items.push(string_slice_value(source, start, text.len - start));
    return result;
}


//---------------------------------------------------------
fn VmValue native_str_join(Vm* vm, VmValue[]* args) {
    VmList*? list = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = list) return { .kind = INVALID };
    String separator = (*args)[1].data.sval.text;
    usz length = 0;
    usz max_bytes = runtime_string_max_bytes();
    foreach (i, value : list.items) {
        if (value.kind != STRING) return string_native_error(vm, "string join requires every list element to be a string.");
        if ((i && separator.len > max_bytes - length)
            || value.data.sval.text.len > max_bytes - length - (i ? separator.len : 0)) {
            vm.diagnostics.report_vm_runtime_string_too_large(*vm.cursor_span);
            return { .kind = INVALID };
        }
        length += value.data.sval.text.len + (i ? separator.len : 0);
    }
    VmValue? result = vm.allocate_string(*vm.cursor_span, length);
    if (catch err = result) return { .kind = INVALID };
    char* output = result.data.sval.text.ptr;
    foreach (i, value : list.items) {
        if (i) {
            foreach (byte : separator) *output++ = byte;
        }
        foreach (byte : value.data.sval.text) *output++ = byte;
    }
    return result;
}


//---------------------------------------------------------
fn VmValue native_str_replace(Vm* vm, VmValue[]* args) {
    VmValue source = (*args)[0];
    String text = source.data.sval.text;
    String needle = (*args)[1].data.sval.text;
    String replacement = (*args)[2].data.sval.text;
    if (!needle.len) return string_native_error(vm, "string replacement needle cannot be empty.");

    List{String} parts;
    parts.init(mem);
    defer parts.free();
    usz start = 0;
    while (try offset = ((String)text[start..]).index_of(needle)) {
        parts.push((String)text[start:(usz)offset]);
        parts.push(replacement);
        start += (usz)offset + needle.len;
    }
    if (!start) return string_slice_value(source, 0, text.len);
    parts.push((String)text[start..]);
    return vm.build_string(*vm.cursor_span, parts.array_view()) ?? { .kind = INVALID };
}


//---------------------------------------------------------
fn bool string_ascii_whitespace(char byte) => byte == ' ' || (byte >= '\t' && byte <= '\r');


//---------------------------------------------------------
fn VmValue string_trim(VmValue source, bool left, bool right) {
    String text = source.data.sval.text;
    usz start = 0;
    usz end = text.len;
    if (left) while (start < end && string_ascii_whitespace(text[start])) start++;
    if (right) while (start < end && string_ascii_whitespace(text[end - 1])) end--;
    return string_slice_value(source, start, end - start);
}


//---------------------------------------------------------
fn VmValue native_str_trim(Vm* vm, VmValue[]* args) => string_trim((*args)[0], true, true);
fn VmValue native_str_ltrim(Vm* vm, VmValue[]* args) => string_trim((*args)[0], true, false);
fn VmValue native_str_rtrim(Vm* vm, VmValue[]* args) => string_trim((*args)[0], false, true);


//---------------------------------------------------------
fn VmValue string_change_case(Vm* vm, VmValue source, bool upper) {
    String text = source.data.sval.text;
    char first = upper ? 'a' : 'A';
    char last = upper ? 'z' : 'Z';
    bool changes = false;
    foreach (byte : text) {
        if (byte >= first && byte <= last) {
            changes = true;
            break;
        }
    }
    if (!changes) return string_slice_value(source, 0, text.len);
    VmValue? result = vm.allocate_string(*vm.cursor_span, text.len);
    if (catch err = result) return { .kind = INVALID };
    char* output = result.data.sval.text.ptr;
    foreach (i, byte : text) output[i] = byte >= first && byte <= last ? byte ^ 32 : byte;
    return result;
}


//---------------------------------------------------------
fn VmValue native_str_to_upper(Vm* vm, VmValue[]* args) => string_change_case(vm, (*args)[0], true);
fn VmValue native_str_to_lower(Vm* vm, VmValue[]* args) => string_change_case(vm, (*args)[0], false);


//---------------------------------------------------------
fn VmValue native_str_starts_with(Vm* vm, VmValue[]* args) =>
    { .kind = BOOL, .data.bval = (*args)[0].data.sval.text.starts_with((*args)[1].data.sval.text) };


//---------------------------------------------------------
fn VmValue native_str_ends_with(Vm* vm, VmValue[]* args) =>
    { .kind = BOOL, .data.bval = (*args)[0].data.sval.text.ends_with((*args)[1].data.sval.text) };


//---------------------------------------------------------
fn VmValue native_str_repeat(Vm* vm, VmValue[]* args) {
    VmValue source = (*args)[0];
    String text = source.data.sval.text;
    int count = (*args)[1].data.ival;
    if (count < 0) return string_native_error(vm, "string repeat count cannot be negative.");
    if (!count || !text.len) return string_slice_value(source, 0, 0);
    if (count == 1) return string_slice_value(source, 0, text.len);
    if ((usz)count > runtime_string_max_bytes() / (usz)text.len) {
        vm.diagnostics.report_vm_runtime_string_too_large(*vm.cursor_span);
        return { .kind = INVALID };
    }
    VmValue? result = vm.allocate_string(*vm.cursor_span, text.len * (usz)count);
    if (catch err = result) return { .kind = INVALID };
    char* output = result.data.sval.text.ptr;
    for (int i = 0; i < count; i++) {
        foreach (byte : text) *output++ = byte;
    }
    return result;
}
