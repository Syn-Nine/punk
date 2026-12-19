module punk;
import std::math;

//---------------------------------------------------------
fn VmValue? native_sample(Vm* vm, VmValue[] args) {
    VmList* source = vm.require_list(*vm.cursor_span, args[0])!;
    int count = args[1].ival;
    bool replacement = args[2].kind == BOOL && args[2].bval;
    sz population = source.items.len();
    if (count < 0) return vm.native_error("sample count cannot be negative.");
    if (count && !population) return vm.native_error("cannot sample from an empty list.");
    if (!replacement && count > population) return vm.native_error("sample count exceeds the population without replacement.");
    if ((usz)count > (usz)int::max / VmValue::size) return vm.native_error("sample result exceeds the maximum supported allocation size.");

    if (!count) return new_list_value(source.type_id, {});
    VmValue[]? selected = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = selected) {
        return vm.native_error("could not allocate a random sample.");
    }
    VmValue result = wrap_list_items(source.type_id, selected);
    foreach (&item : selected) *item = { .kind = INVALID };
    if (replacement || count == 1) {
        foreach (&item : selected) item.copy_value(source.items[(sz)vm.random_below((ulong)population)]);
        return result;
    }

    // A partial Fisher-Yates shuffle picks positions without modifying the source.
    int[]? indices = alloc::alloc_array_try(mem, int, population);
    if (catch err = indices) {
        result.clear_value();
        return vm.native_error("could not allocate sample positions.");
    }
    defer free(indices.ptr);
    foreach (i, &position : indices) *position = (int)i;
    foreach (i, &item : selected) {
        sz next = i + (sz)vm.random_below((ulong)(population - i));
        item.copy_value(source.items[indices[next]]);
        indices[next] = indices[i];
    }
    return result;
}


//---------------------------------------------------------
fn VmValue? native_weighted_index(Vm* vm, VmValue[] args) {
    VmList* weights = vm.require_list(*vm.cursor_span, args[0])!;

    ulong integer_total = 0;
    double real_total = 0.0;
    bool all_integer = true;
    int last_positive = -1;
    foreach (i, weight : weights.items) {
        if (weight.kind == INT) {
            if (weight.ival < 0) return vm.native_error("weighted_index requires nonnegative weights.");
            integer_total += (ulong)weight.ival;
            if (weight.ival > 0) last_positive = (int)i;
        } else if (weight.kind == FLOAT) {
            all_integer = false;
            float value = weight.fval;
            if (math::is_nan(value) || math::is_inf(value)) return vm.native_error("weighted_index requires finite weights.");
            if (value < 0.0f) return vm.native_error("weighted_index requires nonnegative weights.");
            real_total += (double)value;
            if (value > 0.0f) last_positive = (int)i;
        } else {
            return vm.native_error("weighted_index requires numeric weights.");
        }
    }
    if (last_positive < 0) return vm.native_error("weighted_index requires at least one positive weight.");

    if (all_integer) {
        ulong roll = vm.random_below(integer_total);
        foreach (i, weight : weights.items) {
            ulong width = (ulong)weight.ival;
            if (roll < width) return int_value((int)i);
            roll -= width;
        }
    } else {
        double roll = vm.random_unit() * (real_total + (double)integer_total);
        foreach (i, weight : weights.items) {
            double width = weight.kind == INT ? (double)weight.ival : (double)weight.fval;
            if (roll < width) return int_value((int)i);
            roll -= width;
        }
    }
    // Rounding across very different floating-point weights may exhaust the walk.
    return int_value(last_positive);
}


//---------------------------------------------------------
fn VmValue? native_grid(Vm* vm, VmValue[] args) {
    int width = args[0].ival;
    int height = args[1].ival;
    if (width < 0 || height < 0) return vm.native_error("grid dimensions cannot be negative.");
    long count = (long)width * height;
    if (count > (long)int::max / (VmList::size + 3 * VmValue::size)) {
        return vm.native_error("grid exceeds the maximum supported allocation size.");
    }

    TypeId cell_type = vm.image.list_result_type(INT);
    TypeId grid_type = vm.image.list_type_for_element(cell_type);
    if (!count) return new_list_value(grid_type, {});
    VmValue[]? cells = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = cells) {
        return vm.native_error("could not allocate grid coordinates.");
    }
    VmValue result = wrap_list_items(grid_type, cells);
    sz index = 0;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            cells[index++] = new_list_value(cell_type, {
                int_value(x), int_value(y),
            });
        }
    }
    return result;
}
