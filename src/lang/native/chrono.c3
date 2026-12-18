module punk;
import std::time::clock;
import std::time::datetime;


//---------------------------------------------------------
fn void Compiler.register_chrono_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_named_builtin("chrono::ticks", {}, types.type_int, &native_chrono_ticks);
    self.register_named_builtin("chrono::elapsed", {}, types.type_float, &native_chrono_elapsed);
    self.register_named_builtin("chrono::monotonic", {}, types.type_float, &native_chrono_monotonic);
    self.register_named_builtin("chrono::utc", {}, types.type_obj, &native_chrono_utc);
    self.register_named_builtin("chrono::date", {
        { .type = types.type_int, .name = "year" },
        { .type = types.type_int, .name = "month" },
        { .type = types.type_int, .name = "day" },
    }, types.type_obj, &native_chrono_date);
}


//---------------------------------------------------------
fn VmValue native_chrono_ticks(Vm* vm, VmValue[]* args) =>
    { .kind = INT, .data.ival = vm.simulation_ticks };


//---------------------------------------------------------
fn VmValue native_chrono_elapsed(Vm* vm, VmValue[]* args) =>
    { .kind = FLOAT, .data.fval = (float)(vm.simulation_ticks * CLOCK_STEP_SECONDS) };


//---------------------------------------------------------
fn VmValue native_chrono_monotonic(Vm* vm, VmValue[]* args) =>
    { .kind = FLOAT, .data.fval = (float)((double)(long)(clock::now() - vm.monotonic_start) / 1_000_000_000.0) };


//---------------------------------------------------------
fn VmValue chrono_date_object(Vm* vm, int year, int month, int day, DateTime* time = null) {
    TypeId integer_type = vm.image.value_types[vm.image.list_result_type(INT)].child_id;
    VmValue result = new_object();
    String[*] names = { "year", "month", "day", "hour", "minute", "second" };
    int[*] fields = { year, month, day, time == null ? 0 : time.hour,
        time == null ? 0 : time.min, time == null ? 0 : time.sec };
    int count = time == null ? 3 : (int)names.len;
    for (int i = 0; i < count; i++) {
        result.data.object.members.push({
            .key = { .kind = STRING, .data.sval.text = names[i] },
            .value = { .kind = INT, .data.ival = fields[i] },
            .type_id = integer_type,
        });
    }
    return result;
}


//---------------------------------------------------------
fn VmValue native_chrono_utc(Vm* vm, VmValue[]* args) {
    DateTime time = datetime::now();
    return chrono_date_object(vm, time.year, (int)time.month + 1, time.day, &time);
}


//---------------------------------------------------------
fn VmValue native_chrono_date(Vm* vm, VmValue[]* args) {
    int year = (*args)[0].data.ival;
    int month = (*args)[1].data.ival;
    int day = (*args)[2].data.ival;
    int[*] days = { 31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31 };
    bool leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0);
    if (year < 1 || year > 9999 || month < 1 || month > 12 ||
        day < 1 || day > days[month - 1] + (int)(month == 2 && leap)) {
        vm.diagnostics.error(VM, *vm.cursor_span, "chrono::date requires a valid Gregorian date in years 1 through 9999.");
        return { .kind = INVALID };
    }
    return chrono_date_object(vm, year, month, day);
}
