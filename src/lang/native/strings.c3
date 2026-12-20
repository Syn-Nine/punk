module punk;
import std::collections::list;


//---------------------------------------------------------
fn void Compiler.register_string_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    TypeId text = types.type_string;
    TypeId strings = self.checker.table.list_of(text);
    CallParameter subject = parameter(text, "text");
    CallParameter needle = parameter(text, "needle");
    CallParameter separator = parameter(text, "separator");
    self.register_named_builtin("str::find", { subject, needle }, types.type_int, &native_str_find);
    self.register_named_builtin("str::split", { subject, separator }, strings, &native_str_split);
    self.register_named_builtin("str::lines", { subject }, strings, &native_str_lines);
    self.register_named_builtin("str::join", {
        parameter(types.type_list_input, "parts"), separator,
    }, text, &native_str_join);
    self.register_named_builtin("str::replace", {
        subject, needle, parameter(text, "replacement"),
    }, text, &native_str_replace);
    NativeBinding[] bindings = {
        { "str::trim", &native_str_trim },
        { "str::ltrim", &native_str_ltrim },
        { "str::rtrim", &native_str_rtrim },
        { "str::to_lower", &native_str_to_lower },
        { "str::to_upper", &native_str_to_upper },
    };
    self.register_named_group(bindings, { subject }, text);
    self.register_named_builtin("str::starts_with", {
        subject, parameter(text, "prefix"),
    }, types.type_bool, &native_str_starts_with);
    self.register_named_builtin("str::ends_with", {
        subject, parameter(text, "suffix"),
    }, types.type_bool, &native_str_ends_with);
    self.register_named_builtin("str::repeat", {
        subject, parameter(types.type_int, "count"),
    }, text, &native_str_repeat);
    self.register_string_number_natives();
}


//---------------------------------------------------------

//---------------------------------------------------------
fn VmValue string_slice_value(VmValue source, usz start, usz length) {
    source.sval.text = (String)source.sval.text[start:length];
    source.retain();
    return source;
}


//---------------------------------------------------------
fn VmValue? native_str_find(Vm* vm, VmValue[] args) {
    String text = args[0].sval.text;
    String needle = args[1].sval.text;
    if (!needle.len) return int_value(0);
    sz? offset = text.index_of(needle);
    if (catch err = offset) return int_value(-1);
    int index = vm.string_length(*vm.cursor_span, (String)text[:offset])!;
    return int_value(index);
}


//---------------------------------------------------------
fn VmValue? native_str_split(Vm* vm, VmValue[] args) {
    VmValue source = args[0];
    String text = source.sval.text;
    String separator = args[1].sval.text;
    if (!separator.len) return vm.native_error("string split separator cannot be empty.");

    // Small splits can keep the item array with the list header.
    if (separator.len == 1 && text.len <= 128) {
        char delimiter = separator[0];
        usz[16] offsets @noinit;
        sz count = 0;
        foreach (i, byte : text) {
            if (byte != delimiter) continue;
            if (count == offsets.len) break;
            offsets[count++] = (usz)i;
        }
        if (count < offsets.len) {
            VmValue result = new_inline_value_list(vm.image.string_list_type, count + 1);
            VmValue[] items = result.list.items.values.array_view();
            usz start = 0;
            foreach (i, end : offsets[:count]) {
                items[i] = source;
                items[i].sval.text = (String)text[start:end - start];
                start = end + 1;
            }
            items[count] = source;
            items[count].sval.text = (String)text[start..];
            if (source.sval.owner != null) source.sval.owner.refs += (int)count + 1;
            return result;
        }
    }

    VmValue result = new_list_value(vm.image.string_list_type, {});
    usz start = 0;
    if (separator.len == 1) {
        char delimiter = separator[0];
        foreach (i, byte : text) {
            if (byte != delimiter) continue;
            result.list.items.push(string_slice_value(source, start, (usz)i - start));
            start = (usz)i + 1;
        }
    } else {
        while (try offset = ((String)text[start..]).index_of(separator)) {
            result.list.items.push(string_slice_value(source, start, (usz)offset));
            start += (usz)offset + separator.len;
        }
    }
    result.list.items.push(string_slice_value(source, start, text.len - start));
    return result;
}


//---------------------------------------------------------
fn VmValue? native_str_lines(Vm* vm, VmValue[] args) {
    VmValue source = args[0];
    String text = source.sval.text;
    VmValue result = new_list_value(vm.image.string_list_type, {});
    usz start = 0;
    for (usz i = 0; i < text.len; i++) {
        char byte = text[i];
        if (byte != '\n' && byte != '\r') continue;
        result.list.items.push(string_slice_value(source, start, (usz)i - start));
        if (byte == '\r' && i + 1 < text.len && text[i + 1] == '\n') i++;
        start = i + 1;
    }
    if (start < text.len) result.list.items.push(string_slice_value(source, start, text.len - start));
    return result;
}


//---------------------------------------------------------
fn VmValue? native_str_join(Vm* vm, VmValue[] args) {
    VmList* list = vm.require_list(*vm.cursor_span, args[0])!;
    String separator = args[1].sval.text;
    usz length = 0;
    usz max_bytes = runtime_string_max_bytes();
    foreach (i, value : list.items) {
        if (value.kind != STRING) return vm.native_error("string join requires every list element to be a string.");
        if ((i && separator.len > max_bytes - length)
            || value.sval.text.len > max_bytes - length - (i ? separator.len : 0)) {
            vm.diagnostics.report_vm_runtime_string_too_large(*vm.cursor_span);
            return { .kind = INVALID };
        }
        length += value.sval.text.len + (i ? separator.len : 0);
    }
    VmValue result = vm.allocate_string(*vm.cursor_span, length)!;
    char* output = result.sval.text.ptr;
    foreach (i, value : list.items) {
        if (i) {
            foreach (byte : separator) *output++ = byte;
        }
        foreach (byte : value.sval.text) *output++ = byte;
    }
    return result;
}


//---------------------------------------------------------
fn VmValue? native_str_replace(Vm* vm, VmValue[] args) {
    VmValue source = args[0];
    String text = source.sval.text;
    String needle = args[1].sval.text;
    String replacement = args[2].sval.text;
    if (!needle.len) return vm.native_error("string replacement needle cannot be empty.");

    sz? first = text.index_of(needle);
    if (catch err = first) return string_slice_value(source, 0, text.len);
    usz start = (usz)first + needle.len;
    sz? next = ((String)text[start..]).index_of(needle);
    if (catch err = next) {
        return vm.build_string(*vm.cursor_span, { (String)text[:first], replacement, (String)text[start..] });
    }
    List{String} parts;
    parts.init(mem);
    defer parts.free();
    parts.push((String)text[:first]);
    parts.push(replacement);
    parts.push((String)text[start:(usz)next]);
    parts.push(replacement);
    start += (usz)next + needle.len;
    while (try offset = ((String)text[start..]).index_of(needle)) {
        parts.push((String)text[start:(usz)offset]);
        parts.push(replacement);
        start += (usz)offset + needle.len;
    }
    parts.push((String)text[start..]);
    return vm.build_string(*vm.cursor_span, parts.array_view());
}


//---------------------------------------------------------
fn bool string_ascii_whitespace(char byte) => byte == ' ' || (byte >= '\t' && byte <= '\r');


//---------------------------------------------------------
fn VmValue string_trim(VmValue source, bool left, bool right) {
    String text = source.sval.text;
    usz start = 0;
    usz end = text.len;
    if (left) while (start < end && string_ascii_whitespace(text[start])) start++;
    if (right) while (start < end && string_ascii_whitespace(text[end - 1])) end--;
    return string_slice_value(source, start, end - start);
}


//---------------------------------------------------------
fn VmValue? native_str_trim(Vm* vm, VmValue[] args) => string_trim(args[0], true, true);
fn VmValue? native_str_ltrim(Vm* vm, VmValue[] args) => string_trim(args[0], true, false);
fn VmValue? native_str_rtrim(Vm* vm, VmValue[] args) => string_trim(args[0], false, true);


//---------------------------------------------------------
fn VmValue string_change_case(Vm* vm, VmValue source, bool upper) {
    String text = source.sval.text;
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
    char* output = result.sval.text.ptr;
    foreach (i, byte : text) output[i] = byte >= first && byte <= last ? byte ^ 32 : byte;
    return result;
}


//---------------------------------------------------------
fn VmValue? native_str_to_upper(Vm* vm, VmValue[] args) => string_change_case(vm, args[0], true);
fn VmValue? native_str_to_lower(Vm* vm, VmValue[] args) => string_change_case(vm, args[0], false);


//---------------------------------------------------------
fn VmValue? native_str_starts_with(Vm* vm, VmValue[] args) =>
    bool_value(args[0].sval.text.starts_with(args[1].sval.text));


//---------------------------------------------------------
fn VmValue? native_str_ends_with(Vm* vm, VmValue[] args) =>
    bool_value(args[0].sval.text.ends_with(args[1].sval.text));


//---------------------------------------------------------
fn VmValue? native_str_repeat(Vm* vm, VmValue[] args) {
    VmValue source = args[0];
    String text = source.sval.text;
    int count = args[1].ival;
    if (count < 0) return vm.native_error("string repeat count cannot be negative.");
    if (!count || !text.len) return string_slice_value(source, 0, 0);
    if (count == 1) return string_slice_value(source, 0, text.len);
    if ((usz)count > runtime_string_max_bytes() / (usz)text.len) {
        vm.diagnostics.report_vm_runtime_string_too_large(*vm.cursor_span);
        return { .kind = INVALID };
    }
    VmValue result = vm.allocate_string(*vm.cursor_span, text.len * (usz)count)!;
    char* output = result.sval.text.ptr;
    for (int i = 0; i < count; i++) {
        foreach (byte : text) *output++ = byte;
    }
    return result;
}
