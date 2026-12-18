module punk;
import std::math;

//---------------------------------------------------------
fn void Compiler.register_random_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    CallParameter[*] bounds = {
        { .type = types.type_var, .name = "lower", .optional = true },
        { .type = types.type_var, .name = "upper", .optional = true },
    };
    self.register_named_builtin("rand", &bounds, types.type_var, &native_rand, &check_rand_result);
    self.register_named_builtin("random::rand", &bounds, types.type_var, &native_rand, &check_rand_result);
    self.register_named_builtin("random::srand", {
        { .type = types.type_int, .name = "seed" },
    }, TYPE_INVALID, &native_srand);
    self.register_named_builtin("random::chance", {
        { .type = types.type_float, .name = "probability" },
    }, types.type_bool, &native_chance);
    self.register_named_builtin("random::shuffle", {
        { .type = types.type_list_input, .name = "xs", .reference = true, .check = STRUCTURAL_WRITE },
    }, TYPE_INVALID, &native_shuffle);
    self.register_named_builtin("random::sample", {
        { .type = types.type_list_input, .name = "xs" },
        { .type = types.type_int, .name = "count" },
        { .type = types.type_bool, .name = "replacement", .optional = true },
    }, types.type_list, &native_sample, &check_sample_result);
    self.register_named_builtin("random::weighted_index", {
        { .type = types.type_list_input, .name = "weights", .check = NUMERIC_WEIGHTS },
    }, types.type_int, &native_weighted_index);
    TypeId row = self.checker.table.list_of(types.type_int);
    self.register_named_builtin("grid", {
        { .type = types.type_int, .name = "width" },
        { .type = types.type_int, .name = "height" },
    }, self.checker.table.list_of(row), &native_grid);
}


//---------------------------------------------------------
fn TypeId? check_rand_result(Checker* checker, CallArgument[] args) {
    BasicTypeIds types = checker.basic_types;
    if (!args.len) return types.type_float;
    TypeId result = types.type_int;
    foreach (arg : args) {
        Expression* value = &checker.ast.expressions[arg.value];
        Type type = checker.table.types[value.type_id];
        if (args.len == 1 && type.kind == LIST) return type.child_id;
        switch (type.kind) {
            case VAR: result = types.type_var;
            case FLOAT:
                if (result != types.type_var) result = types.type_float;
            case INT:
                break;
            default:
                String message = args.len == 1 ? "rand requires a numeric bound or a list." : "rand bounds must be numeric.";
                checker.diagnostics.error(CHECKER, value.span, message);
                return SRC_ERROR~;
        }
    }
    return result;
}


//---------------------------------------------------------
fn TypeId? check_sample_result(Checker* checker, CallArgument[] args) {
    foreach (arg : args) {
        if (arg.parameter != 0) continue;
        TypeId source_type = checker.ast.expressions[arg.value].type_id;
        if (checker.table.types[source_type].kind == LIST) return source_type;
        break;
    }
    return checker.basic_types.type_list;
}


//---------------------------------------------------------
fn void? Checker.check_weight_types(Checker* self, SourceSpan span, Type list) {
    if (list.kind != LIST) return;
    TypeKind element = self.table.types[list.child_id].kind;
    if (element == INT || element == FLOAT || element == VAR) return;
    self.diagnostics.error(CHECKER, span, "weighted_index requires numeric weights.");
    return SRC_ERROR~;
}


//---------------------------------------------------------
fn ulong Vm.next_random(Vm* self) {
    // SplitMix64 gives each VM its own reproducible sequence.
    self.random_state += 0x9E3779B97F4A7C15ul;
    ulong value = self.random_state;
    value = (value ^ (value >> 30)) * 0xBF58476D1CE4E5B9ul;
    value = (value ^ (value >> 27)) * 0x94D049BB133111EBul;
    return value ^ (value >> 31);
}


//---------------------------------------------------------
fn ulong Vm.random_below(Vm* self, ulong bound) {
    // Reject the incomplete residue class to avoid modulo bias.
    ulong threshold = (0ul - bound) % bound;
    ulong value;
    do {
        value = self.next_random();
    } while (value < threshold);
    return value % bound;
}


//---------------------------------------------------------
fn double Vm.random_unit(Vm* self) => (double)(self.next_random() >> 11) * (1.0 / 9007199254740992.0);


//---------------------------------------------------------
fn VmValue random_error(Vm* vm, String message) {
    vm.diagnostics.error(VM, *vm.cursor_span, message);
    return { .kind = INVALID };
}


//---------------------------------------------------------
fn VmValue native_srand(Vm* vm, VmValue[]* args) {
    vm.random_state = (ulong)(long)(*args)[0].data.ival;
    return {};
}


//---------------------------------------------------------
fn VmValue native_rand(Vm* vm, VmValue[]* args) {
    VmValue lower = (*args)[0];
    VmValue upper = (*args)[1];
    if (lower.kind == INVALID && upper.kind == INVALID) {
        // Use exactly the number of random bits that a float can represent.
        float unit = (float)(vm.next_random() >> 40) * (1.0f / 16777216.0f);
        return { .kind = FLOAT, .data.fval = unit };
    }
    if (lower.kind == INVALID || upper.kind == INVALID) {
        VmValue bound = lower.kind == INVALID ? upper : lower;
        if (bound.kind == LIST) {
            VmList* list = bound.data.list;
            if (list.items.is_empty()) return random_error(vm, "cannot select a random value from an empty list.");
            VmValue chosen = { .kind = INVALID };
            chosen.copy_value(list.items[(sz)vm.random_below((ulong)list.items.len())]);
            return chosen;
        }
        lower = { .kind = INT, .data.ival = 0 };
        upper = bound;
    }
    if (lower.kind == INT && upper.kind == INT) {
        long width = (long)upper.data.ival - lower.data.ival;
        if (width <= 0) return random_error(vm, "rand requires the upper bound to be greater than the lower bound.");
        int result = (int)(lower.data.ival + (long)vm.random_below((ulong)width));
        return { .kind = INT, .data.ival = result };
    }
    if ((lower.kind != INT && lower.kind != FLOAT) || (upper.kind != INT && upper.kind != FLOAT)) {
        return random_error(vm, "rand requires numeric bounds or one list argument.");
    }
    float lo = lower.kind == INT ? (float)lower.data.ival : lower.data.fval;
    float hi = upper.kind == INT ? (float)upper.data.ival : upper.data.fval;
    if (math::is_nan(lo) || math::is_nan(hi) || math::is_inf(lo) || math::is_inf(hi)) {
        return random_error(vm, "rand requires finite floating-point bounds.");
    }
    if (lo >= hi) return random_error(vm, "rand requires the upper bound to be greater than the lower bound.");
    float result = (float)((double)lo + ((double)hi - lo) * vm.random_unit());
    if (result >= hi) {
        // Rounding to float can land on the excluded endpoint.
        uint previous = hi == 0.0f ? 0x80000001u : hi > 0.0f ? hi.word() - 1 : hi.word() + 1;
        result = bitcast(previous, float);
    }
    return { .kind = FLOAT, .data.fval = result };
}


//---------------------------------------------------------
fn VmValue native_chance(Vm* vm, VmValue[]* args) {
    float probability = (*args)[0].data.fval;
    if (math::is_nan(probability) || probability < 0.0f || probability > 1.0f) {
        return random_error(vm, "chance requires a probability between 0 and 1, inclusive.");
    }
    bool success = probability == 1.0f || (probability > 0.0f && vm.random_unit() < probability);
    return { .kind = BOOL, .data.bval = success };
}


//---------------------------------------------------------
fn VmValue native_shuffle(Vm* vm, VmValue[]* args) {
    VmReference* target = (*args)[0].data.reference;
    if (catch err = vm.write_resolved_storage(*vm.cursor_span, target.address,
        target.path.array_view(), { .kind = SHUFFLE })) return { .kind = INVALID };
    return {};
}
