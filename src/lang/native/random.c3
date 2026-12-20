module punk;
import std::math;
import std::math::random;

// Use a signed Punk int so a generated seed can be passed back through --seed.
fn int new_game_seed() => (int)(uint)(random::rnd() * 0x1.0p32);

//---------------------------------------------------------
fn void Compiler.register_random_natives(&self) {
    CallParameter[*] bounds = {
        parameter(TYPE_VAR, "lower", optional: true),
        parameter(TYPE_VAR, "upper", optional: true),
    };
    self.register_named_builtin("rand", &bounds, TYPE_VAR, &native_rand, &check_rand_result);
    self.register_named_builtin("random::rand", &bounds, TYPE_VAR, &native_rand, &check_rand_result);
    self.register_named_builtin("random::srand", {
        parameter(TYPE_INT, "seed"),
    }, TYPE_INVALID, &native_srand);
    self.register_named_builtin("random::chance", {
        parameter(TYPE_FLOAT, "probability"),
    }, TYPE_BOOL, &native_chance);
    self.register_named_builtin("random::shuffle", {
        { .type = TYPE_LIST_INPUT, .name = "xs", .reference = true, .check = STRUCTURAL_WRITE },
    }, TYPE_INVALID, &native_shuffle);
    self.register_named_builtin("random::sample", {
        parameter(TYPE_LIST_INPUT, "xs"),
        parameter(TYPE_INT, "count"),
        parameter(TYPE_BOOL, "replacement", optional: true),
    }, TYPE_LIST_DYNAMIC, &native_sample, &check_sample_result);
    self.register_named_builtin("random::weighted_index", {
        parameter(TYPE_LIST_INPUT, "weights", check: NUMERIC_WEIGHTS),
    }, TYPE_INT, &native_weighted_index);
}


//---------------------------------------------------------
fn TypeId? check_rand_result(Checker* checker, CallArgument[] args) {
    if (!args.len) return TYPE_FLOAT;
    TypeId result = TYPE_INT;
    foreach (arg : args) {
        Expression* value = &checker.ast.expressions[arg.value];
        Type type = checker.table.types[value.type_id];
        if (args.len == 1 && type.kind == LIST) return type.child_id;
        switch (type.kind) {
            case VAR: result = TYPE_VAR;
            case FLOAT:
                if (result != TYPE_VAR) result = TYPE_FLOAT;
            case INT:
                break;
            default:
                String message = args.len == 1 ? "rand requires a numeric bound or a list." : "rand bounds must be numeric.";
                return checker.type_error(value.span, message)~;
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
    return TYPE_LIST_DYNAMIC;
}


//---------------------------------------------------------
fn void? Checker.check_weight_types(&self, SourceSpan span, Type list) {
    if (list.kind != LIST) return;
    TypeKind element = self.table.types[list.child_id].kind;
    if (element == INT || element == FLOAT || element == VAR) return;
    return self.type_error(span, "weighted_index requires numeric weights.")~;
}


//---------------------------------------------------------
fn ulong Vm.next_random(&self) {
    // SplitMix64 gives each VM its own reproducible sequence.
    self.random_state += 0x9E3779B97F4A7C15ul;
    ulong value = self.random_state;
    value = (value ^ (value >> 30)) * 0xBF58476D1CE4E5B9ul;
    value = (value ^ (value >> 27)) * 0x94D049BB133111EBul;
    return value ^ (value >> 31);
}


//---------------------------------------------------------
fn ulong Vm.random_below(&self, ulong bound) {
    // Reject the incomplete residue class to avoid modulo bias.
    ulong threshold = (0ul - bound) % bound;
    ulong value;
    do {
        value = self.next_random();
    } while (value < threshold);
    return value % bound;
}


//---------------------------------------------------------
fn double Vm.random_unit(&self) => (double)(self.next_random() >> 11) * (1.0 / 9007199254740992.0);


//---------------------------------------------------------

//---------------------------------------------------------
fn VmValue? native_srand(Vm* vm, VmValue[] args) {
    vm.random_state = (ulong)(long)args[0].ival;
    return {};
}


//---------------------------------------------------------
fn VmValue? native_rand(Vm* vm, VmValue[] args) {
    VmValue lower = args[0];
    VmValue upper = args[1];
    if (lower.kind == INVALID && upper.kind == INVALID) {
        // Use exactly the number of random bits that a float can represent.
        float unit = (float)(vm.next_random() >> 40) * (1.0f / 16777216.0f);
        return float_value(unit);
    }
    if (lower.kind == INVALID || upper.kind == INVALID) {
        VmValue bound = lower.kind == INVALID ? upper : lower;
        if (bound.kind == LIST) {
            VmList* list = bound.list;
            if (list.items.is_empty()) return vm.native_error("cannot select a random value from an empty list.");
            VmValue chosen = { .kind = INVALID };
            chosen.copy_value(list.items[(sz)vm.random_below((ulong)list.items.len())]);
            return chosen;
        }
        lower = int_value(0);
        upper = bound;
    }
    if (lower.kind == INT && upper.kind == INT) {
        long width = (long)upper.ival - lower.ival;
        if (width <= 0) return vm.native_error("rand requires the upper bound to be greater than the lower bound.");
        int result = (int)(lower.ival + (long)vm.random_below((ulong)width));
        return int_value(result);
    }
    if ((!lower.kind.scalar_number()) || (!upper.kind.scalar_number())) {
        return vm.native_error("rand requires numeric bounds or one list argument.");
    }
    float lo = lower.stored_float();
    float hi = upper.stored_float();
    if (math::is_nan(lo) || math::is_nan(hi) || math::is_inf(lo) || math::is_inf(hi)) {
        return vm.native_error("rand requires finite floating-point bounds.");
    }
    if (lo >= hi) return vm.native_error("rand requires the upper bound to be greater than the lower bound.");
    float result = (float)((double)lo + ((double)hi - lo) * vm.random_unit());
    if (result >= hi) {
        // Rounding to float can land on the excluded endpoint.
        uint previous = hi == 0.0f ? 0x80000001u : hi > 0.0f ? hi.word() - 1 : hi.word() + 1;
        result = bitcast(previous, float);
    }
    return float_value(result);
}


//---------------------------------------------------------
fn VmValue? native_chance(Vm* vm, VmValue[] args) {
    float probability = args[0].fval;
    if (math::is_nan(probability) || probability < 0.0f || probability > 1.0f) {
        return vm.native_error("chance requires a probability between 0 and 1, inclusive.");
    }
    bool success = probability == 1.0f || (probability > 0.0f && vm.random_unit() < probability);
    return bool_value(success);
}


//---------------------------------------------------------
fn VmValue? native_shuffle(Vm* vm, VmValue[] args) {
    VmReference* target = args[0].reference;
    if (catch err = vm.write_resolved_storage(*vm.cursor_span, target.address,
        target.path.array_view(), { .kind = SHUFFLE })) return { .kind = INVALID };
    return {};
}
