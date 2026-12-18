module punk;
import std::math;

//---------------------------------------------------------
fn VmValue native_sample(Vm* vm, VmValue[]* args) {
    VmList*? source = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = source) return { .kind = INVALID };
    int count = (*args)[1].data.ival;
    bool replacement = (*args)[2].kind == BOOL && (*args)[2].data.bval;
    sz population = source.items.len();
    if (count < 0) return random_error(vm, "sample count cannot be negative.");
    if (count && !population) return random_error(vm, "cannot sample from an empty list.");
    if (!replacement && count > population) return random_error(vm, "sample count exceeds the population without replacement.");
    if ((usz)count > (usz)int::max / VmValue::size) return random_error(vm, "sample result exceeds the maximum supported allocation size.");

    VmValue result = new_list_value(source.type_id, {});
    if (!count) return result;
    VmValue[]? selected = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = selected) {
        result.clear_value();
        return random_error(vm, "could not allocate a random sample.");
    }
    result.data.list.items.init_wrapping_array(mem, selected);
    foreach (&item : selected) *item = { .kind = INVALID };
    if (replacement || count == 1) {
        foreach (&item : selected) item.copy_value(source.items[(sz)vm.random_below((ulong)population)]);
        return result;
    }

    // A partial Fisher-Yates shuffle picks positions without modifying the source.
    int[]? indices = alloc::alloc_array_try(mem, int, population);
    if (catch err = indices) {
        result.clear_value();
        return random_error(vm, "could not allocate sample positions.");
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
fn VmValue native_weighted_index(Vm* vm, VmValue[]* args) {
    VmList*? weights = vm.require_list(*vm.cursor_span, (*args)[0]);
    if (catch err = weights) return { .kind = INVALID };

    ulong integer_total = 0;
    double real_total = 0.0;
    bool all_integer = true;
    int last_positive = -1;
    foreach (i, weight : weights.items) {
        if (weight.kind == INT) {
            if (weight.data.ival < 0) return random_error(vm, "weighted_index requires nonnegative weights.");
            integer_total += (ulong)weight.data.ival;
            if (weight.data.ival > 0) last_positive = (int)i;
        } else if (weight.kind == FLOAT) {
            all_integer = false;
            float value = weight.data.fval;
            if (math::is_nan(value) || math::is_inf(value)) return random_error(vm, "weighted_index requires finite weights.");
            if (value < 0.0f) return random_error(vm, "weighted_index requires nonnegative weights.");
            real_total += (double)value;
            if (value > 0.0f) last_positive = (int)i;
        } else {
            return random_error(vm, "weighted_index requires numeric weights.");
        }
    }
    if (last_positive < 0) return random_error(vm, "weighted_index requires at least one positive weight.");

    if (all_integer) {
        ulong roll = vm.random_below(integer_total);
        foreach (i, weight : weights.items) {
            ulong width = (ulong)weight.data.ival;
            if (roll < width) return { .kind = INT, .data.ival = (int)i };
            roll -= width;
        }
    } else {
        double roll = vm.random_unit() * (real_total + (double)integer_total);
        foreach (i, weight : weights.items) {
            double width = weight.kind == INT ? (double)weight.data.ival : (double)weight.data.fval;
            if (roll < width) return { .kind = INT, .data.ival = (int)i };
            roll -= width;
        }
    }
    // Rounding across very different floating-point weights may exhaust the walk.
    return { .kind = INT, .data.ival = last_positive };
}


//---------------------------------------------------------
fn VmValue native_grid(Vm* vm, VmValue[]* args) {
    int width = (*args)[0].data.ival;
    int height = (*args)[1].data.ival;
    if (width < 0 || height < 0) return random_error(vm, "grid dimensions cannot be negative.");
    long count = (long)width * height;
    if (count > (long)int::max / (VmList::size + 3 * VmValue::size)) {
        return random_error(vm, "grid exceeds the maximum supported allocation size.");
    }

    TypeId cell_type = vm.image.list_result_type(INT);
    TypeId grid_type = vm.image.list_type_for_element(cell_type);
    VmValue result = new_list_value(grid_type, {});
    if (!count) return result;
    VmValue[]? cells = alloc::alloc_array_try(mem, VmValue, (sz)count);
    if (catch err = cells) {
        result.clear_value();
        return random_error(vm, "could not allocate grid coordinates.");
    }
    result.data.list.items.init_wrapping_array(mem, cells);
    sz index = 0;
    for (int y = 0; y < height; y++) {
        for (int x = 0; x < width; x++) {
            cells[index++] = new_list_value(cell_type, {
                { .kind = INT, .data.ival = x }, { .kind = INT, .data.ival = y },
            });
        }
    }
    return result;
}
