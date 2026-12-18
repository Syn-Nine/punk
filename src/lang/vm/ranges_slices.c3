module punk;
import std::collections;

struct SliceWindow {
    long first;
    long step;
    long count;
}


//---------------------------------------------------------
fn bool range_contains(long value, long end, long step, bool inclusive) {
    if (step > 0) return value < end || (inclusive && value == end);
    return value > end || (inclusive && value == end);
}


//---------------------------------------------------------
fn long sequence_count(long first, long end, long step, bool inclusive) {
    long distance = step > 0 ? end - first : first - end;
    if (!inclusive) distance--;
    if (distance < 0) return 0;
    long stride = step > 0 ? step : -step;
    return 1 + distance / stride;
}


//---------------------------------------------------------
fn void? Vm.check_sequence_step(Vm* self, SourceSpan span, int step, bool slice) {
    if (step != 0) return;
    self.diagnostics.report_vm_list_error(span, slice ? "slice step cannot be zero." : "range step cannot be zero.");
    return VM_ERROR~;
}


//---------------------------------------------------------
fn VmValue? Vm.make_range_list(Vm* self, SourceSpan span, TypeId type_id, int lo, int hi, int step, bool inclusive) {
    self.check_sequence_step(span, step, false)!;
    long count = sequence_count(lo, hi, step, inclusive);
    if (count > int::max || count > sz::max / VmValue::size) {
        self.diagnostics.report_vm_list_error(span, "range has too many elements for a list.");
        return VM_ERROR~;
    }
    VmList*? list = alloc::alloc_try(mem, VmList);
    if (catch err = list) {
        self.diagnostics.error(VM, span, "could not allocate a range list.");
        return VM_ERROR~;
    }
    *list = { .refs = 1, .type_id = type_id };
    defer (catch err) free(list);

    if (count > 0) {
        VmValue[]? items = alloc::alloc_array_try(mem, VmValue, (sz)count);
        if (catch err = items) {
            self.diagnostics.error(VM, span, "could not allocate a range list.");
            return VM_ERROR~;
        }
        foreach (offset, &item : items) {
            *item = { .kind = INT, .data.ival = (int)(lo + (long)offset * step) };
        }
        list.items.init_wrapping_array(mem, items);
    } else {
        list.items.init(mem, 0);
    }
    return { .kind = LIST, .data.list = list };
}


//---------------------------------------------------------
// Convert both directions to exclusive bounds after clamping to the source.
fn SliceWindow slice_window(long len, VmValue lo, VmValue hi, long step, bool inclusive) {
    bool has_lo = lo.kind != INVALID;
    bool has_hi = hi.kind != INVALID;
    long first;
    long end;
    if (step > 0) {
        first = has_lo ? min(len, (long)lo.data.ival) : 0;
        end = has_hi ? min(len, (long)hi.data.ival + (int)inclusive) : len;
    } else {
        first = has_lo ? min(len - 1, (long)lo.data.ival) : len - 1;
        end = has_hi ? min(len - 1, (long)hi.data.ival) - (int)inclusive : -1;
    }
    long count = len == 0 ? 0 : sequence_count(first, end, step, false);
    return { .first = first, .step = step, .count = count };
}


//---------------------------------------------------------
fn VmValue? Vm.slice_collection(Vm* self, SourceSpan span, VmValue base, VmValue lo, VmValue hi, int step, bool inclusive) {
    self.check_sequence_step(span, step, true)!;
    if ((lo.kind != INVALID && lo.data.ival < 0) || (hi.kind != INVALID && hi.data.ival < 0)) {
        self.diagnostics.report_vm_list_error(span, "explicit slice bounds cannot be negative.");
        return VM_ERROR~;
    }
    if (base.kind == STRING) return self.slice_string(span, base.data.sval.text, lo, hi, step, inclusive);
    if (base.kind != LIST) {
        self.diagnostics.report_vm_list_error(span, "slice source must be a list or string.");
        return VM_ERROR~;
    }
    VmList* list = base.data.list;
    SliceWindow window = slice_window(list.items.len(), lo, hi, step, inclusive);
    if (window.step == 1 && window.count) {
        return new_list_value(list.type_id, list.items.array_view()[(sz)window.first:(sz)window.count]);
    }
    VmValue result = new_list_value(list.type_id, {});
    result.data.list.items.reserve((sz)window.count);
    long index = window.first;
    for (long i = 0; i < window.count; i++, index += window.step) {
        VmValue retained;
        retained.copy_value(list.items[(sz)index]);
        result.data.list.items.push(retained);
    }
    return result;
}


//---------------------------------------------------------
fn VmValue? Vm.slice_string(Vm* self, SourceSpan span, String input, VmValue lo, VmValue hi, int step, bool inclusive) {
    if (step == 1) return self.slice_contiguous_string(span, input, lo, hi, inclusive);

    List{usz} offsets;
    defer offsets.free();
    for (usz offset = 0; offset < input.len;) {
        offsets.push(offset);
        offset += self.string_scalar_width(span, input, offset)!;
    }
    SliceWindow window = slice_window(offsets.len(), lo, hi, step, inclusive);
    if (!window.count) return { .kind = STRING, .data.sval.text = "" };
    offsets.push(input.len);
    String[]? parts = alloc::alloc_array_try(mem, String, (sz)window.count);
    if (catch err = parts) {
        self.diagnostics.error(VM, span, "could not allocate a string slice.");
        return VM_ERROR~;
    }
    defer free(parts.ptr);
    long index = window.first;
    foreach (&part : parts) {
        usz start = offsets[(sz)index];
        *part = (String)input[start:offsets[(sz)index + 1] - start];
        index += window.step;
    }
    return self.build_string(span, parts);
}


//---------------------------------------------------------
// Unit-stride slices only need two byte offsets, even for large strings.
fn VmValue? Vm.slice_contiguous_string(Vm* self, SourceSpan span, String input,
    VmValue lo, VmValue hi, bool inclusive) {
    long first = lo.kind == INVALID ? 0 : lo.data.ival;
    long boundary = hi.kind == INVALID ? long::max : (long)hi.data.ival + (int)inclusive;
    if (first >= boundary) return { .kind = STRING, .data.sval.text = "" };

    long position = 0;
    usz start = 0;
    for (; start < input.len && position < first; position++) {
        start += self.string_scalar_width(span, input, start)!;
    }
    usz end = start;
    for (; end < input.len && position < boundary; position++) {
        end += self.string_scalar_width(span, input, end)!;
    }
    if (start == end) return { .kind = STRING, .data.sval.text = "" };
    return self.build_string(span, { (String)input[start:end - start] });
}
