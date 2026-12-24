module punk;
import std::math;
import std::math::random;
import std::crypto::entropy;

extern fn int browser_getentropy(void* buffer, usz length) @cname("getentropy") @feat(EMSCRIPTEN);

// Keep the full signed 32-bit seed so a generated seed can be replayed via --seed.
fn int new_game_seed() {
    int seed;
    char[] bytes = ((char*)&seed)[:int::size];
    $if $feat(EMSCRIPTEN):
        if (browser_getentropy(bytes.ptr, (usz)bytes.len) == 0) return seed;
    $else
        if (!@catch(entropy::fill(bytes, timeout: true))) return seed;
    $endif

    // Use the standard library's best-effort entropy if the OS source fails.
    random::DefaultRandom fallback;
    random::seed_entropy(&fallback);
    return (int)fallback.next_int();
}

fn void Vm.set_game_seed(&self, int seed) {
    self.initial_seed = seed;
    self.random_state = (ulong)(long)seed;
}

//---------------------------------------------------------
fn void Compiler.register_random_natives(&self) {
    // These two native names share a positional zero-or-one-argument signature.
    SignatureTable* signatures = &self.checker.signatures;
    SignatureId signature = signatures.insert({ parameter(TYPE_VAR, "", optional: true) }, TYPE_VAR, false);
    signatures.sigs[signature].infer_result = &check_rand_result;
    self.image.register_native("rand", signature, &native_rand);
    self.image.register_native("random::rand", signature, &native_rand);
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
    ExprId argument = args[0].value;
    if (checker.ast.ungrouped_expression(argument).kind == RANGE) return TYPE_INT;
    Expression* value = &checker.ast.expressions[argument];
    Type type = checker.table.types[value.type_id];
    if (type.kind == LIST) return type.child_id;
    if (type.kind == VAR) return TYPE_VAR;
    return checker.type_error(value.span, "rand requires a range or a list.")~;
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
    switch (args.len) {
        case 0:
            // Use exactly the number of random bits that a float can represent.
            float unit = (float)(vm.next_random() >> 40) * (1.0f / 16777216.0f);
            return float_value(unit);
        case 1:
            VmValue source = args[0];
            if (source.kind != LIST) return vm.native_error("rand requires a range or a list.");
            VmList* list = source.list;
            if (list.items.is_empty()) return vm.native_error("cannot select a random value from an empty list.");
            VmValue chosen = { .kind = INVALID };
            chosen.copy_value(list.items[(sz)vm.random_below((ulong)list.items.len())]);
            return chosen;
        case 4:
            // Direct range calls carry the bounds, stride, and inclusive flag.
            int lo = args[0].ival;
            int hi = args[1].ival;
            int step = args[2].ival;
            vm.check_sequence_step(*vm.cursor_span, step, false)!;
            long count = sequence_count(lo, hi, step, args[3].bval);
            if (count == 0) return vm.native_error("cannot select a random value from an empty range.");
            return int_value((int)(lo + (long)vm.random_below((ulong)count) * step));
        default:
            unreachable("invalid internal rand argument count");
    }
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
        target.path.keys, { .kind = SHUFFLE })) return { .kind = INVALID };
    return {};
}
