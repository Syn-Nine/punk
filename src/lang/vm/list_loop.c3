module punk;
import std::math;

// A straight-line list loop with scalar or vector work can share one dispatch
// for its back edge and body. The original bytecode remains the fallback.
fn bool code_is_list_loop(VmInst[] code, int edge_ip) {
    VmInst* edge = &code[edge_ip];
    if (edge.op != RANGE_NEXT) return false;
    int body = edge.src2;
    int count = edge_ip - body - 1;
    if ((count != 5 && count != 7 && count != 13) || code[edge_ip - 1].op != JUMP ||
        code[edge_ip - 1].src1 != edge_ip) return false;
    VmInst* read = &code[body];
    VmInst* bind = &code[body + 1];
    if ((read.op != INDEX_VALUE_STORE && read.op != FOR_INDEX_VALUE_STORE) || read.src2 != edge.dst ||
        bind.op != STORE_LOCAL || bind.src1 != read.dst || bind.dst == read.dst) return false;

    foreach (i, &inst : code[body:count]) {
        switch (inst.op) {
            case FOR_INDEX_VALUE_STORE:
            case INDEX_VALUE_STORE:
                if (i != 0) return false;
            case INDEX_VALUE:
            case LOAD_INT:
            case LOAD_FLOAT:
            case LOAD_LOCAL:
            case STORE_LOCAL:
            case ADD:
            case SUB:
            case MUL:
            case INT_RIGHT_CONST:
            case DOT_VECTOR:
            case VECTOR_NEW:
            case CAST_TO_INT:
                // The loop's private cursor and captured bound cannot be written.
                if (inst.dst == edge.dst || inst.dst == edge.src1) return false;
            case ADD_STORE_LOCAL:
                if (i + 1 >= count) return false;
                VmInst* store = &code[body + i + 1];
                if (store.op != STORE_LOCAL || store.dst != inst.src1 || store.src1 != inst.dst) return false;
            default: return false;
        }
    }
    return true;
}

// These bytecodes retain the original instructions following them. The normal
// dispatcher can still execute the same operations when the fast loop exits.
fn void fuse_list_loop_body(ProgramImage* image, VmInst[] body) {
    foreach (i, &op : body) {
        if (i + 1 >= body.len) break;
        VmInst* next = &body[i + 1];
        if (op.op == DOT_VECTOR && i + 3 < body.len && can_pack_dots(image, body[i:4])) {
            op.op = LOOP_DOT_PACK;
        }
    }
}

fn bool Vm.try_list_loop(Vm* vm, VmValue[] frame, VmInst[] code, VmInst* edge) {
    if (vm.assignment_active) return false;
    int body = edge.src2;
    int next = vm.inst_ptr - 1;
    VmInst[] instructions = code[body:next - body - 1];
    VmInst* read = &instructions[0];
    VmValue* collection;
    if (read.op == FOR_INDEX_VALUE_STORE) {
        if (vm.for_storage_guards.is_empty()) return false;
        ForStorageGuard* guard = &vm.for_storage_guards[vm.for_storage_guards.len() - 1];
        if (guard.detached) {
            collection = &guard.snapshot;
        } else {
            if (!guard.indices.is_empty()) return false;
            int slot = guard.slot;
            if (slot < 0) {
                if ((usz)~slot >= (usz)vm.globals.len()) return false;
                collection = &vm.globals[(sz)~slot];
            } else {
                if (slot >= vm.count) return false;
                collection = &vm.data[slot];
            }
        }
    } else {
        collection = &frame[read.src1];
    }
    if (collection.kind != LIST) return false;
    VmListItems* items = &collection.list.items;
    int[] integers = items.packed ? items.integers.array_view() : {};

    VmValue* cursor = &frame[edge.dst];
    int bound = frame[edge.src1].ival;
    if (cursor.ival < 0 || (usz)bound > (usz)items.len() || cursor.ival >= bound - 1) return false;

    foreach (&inst : instructions) {
        // All writes made by the loop keep these destinations non-owning.
        if (frame[inst.dst].kind.owns_storage()) return false;
    }
    int first = cursor.ival + 1;
    int count = bound - first;
    // Include the body jump and five range-edge operations per iteration.
    // The dispatcher already charged one unit for the current edge.
    long cost = 0;
    if (vm.limit_instructions) {
        cost = (long)count * ((long)instructions.len + 6 + list_loop_operand_cost(instructions)) + 4;
        if (!vm.can_charge(cost)) return false;
    }
    bool reduced;
    if (integers.ptr != null) {
        int[] input = integers[first:count];
        reduced = run_packed_index_reduction(frame, instructions, input) ||
            run_packed_remainder_reduction(frame, instructions, input);
    } else {
        reduced = vm.run_vector_projection_reduction(frame, instructions, items.values.array_view()[first:count]);
    }
    if (!reduced) return false;
    vm.finish_range(edge, cursor, bound, cost);
    return true;
}

fn int list_loop_operand_cost(VmInst[] instructions) {
    int cost = 0;
    foreach (&inst : instructions) {
        if (inst.op == DOT_VECTOR || inst.op == LOOP_DOT_PACK) cost += 2;
        if (inst.op == VECTOR_NEW) cost += inst.src3;
    }
    return cost;
}

// Reduce a product, addend, and power-of-two remainder over packed integers.
// On failure the ordinary bytecode still owns the original diagnostics.
fn bool run_packed_remainder_reduction(VmValue[] frame, VmInst[] body, int[] elements) {
    if (body.len != 7 || !matches_opcodes(body[2..], { MUL, ADD, INT_RIGHT_CONST, ADD_STORE_LOCAL, STORE_LOCAL })) return false;
    VmInst* product = &body[2];
    VmInst* add = &body[3];
    VmInst* modulo = &body[4];
    VmInst* accumulate = &body[5];
    int binding = body[1].dst;
    bool product_is_left = add.src1 == product.dst;
    int plus = product_is_left ? add.src2 : add.src1;
    int divisor = modulo.src3;
    if (product_is_left == (add.src2 == product.dst) || modulo.src2 != (int)VmOp.MOD ||
        divisor <= 0 || (divisor & (divisor - 1)) != 0 || accumulate.src2 != modulo.dst ||
        modulo.src1 != add.dst || accumulate.src1 == binding || accumulate.src1 == body[0].dst ||
        accumulate.src1 == product.dst || accumulate.src1 == add.dst || accumulate.src1 == modulo.dst) return false;

    int[3] sources = { product.src1, product.src2, plus };
    int[3] constants;
    bool[3] varies;
    foreach (i, source : sources) {
        varies[i] = source == binding;
        if (varies[i]) continue;
        if (source == body[0].dst || source == product.dst || source == add.dst ||
            source == modulo.dst || source == accumulate.src1) return false;
        VmValue* operand = &frame[source];
        if (!operand.is_stored_int()) return false;
        constants[i] = operand.ival;
    }
    VmValue* target = &frame[accumulate.src1];
    if (!target.is_stored_int()) return false;

    long total = target.ival;
    long last_product;
    long last_sum;
    int residue;
    foreach (element : elements) {
        int left = varies[0] ? element : constants[0];
        int right = varies[1] ? element : constants[1];
        int extra = varies[2] ? element : constants[2];
        last_product = (long)left * right;
        last_sum = last_product + extra;
        residue = (int)power_of_two_remainder(last_sum, divisor);
        total += residue;
        if (!fits_int(total)) return false;
    }

    int last_element = elements[elements.len - 1];
    frame[body[0].dst].set_stored_int(last_element);
    frame[binding].store_repeated_int(last_element, (long)elements.len);
    frame[product.dst].set_integer_result(last_product);
    frame[add.dst].set_integer_result(last_sum);
    frame[modulo.dst].set_stored_int(residue);
    target.ival = (int)total;
    target.revision += (ulong)elements.len;
    return true;
}

fn bool can_pack_dots(ProgramImage* image, VmInst[] body) {
    VmInst* constructor = &body[3];
    if (body[1].op != DOT_VECTOR || body[2].op != DOT_VECTOR ||
        constructor.op != VECTOR_NEW || constructor.src3 != 3 ||
        image.value_types[constructor.src1].vector.integral) return false;
    foreach (i, &dot : body[:3]) {
        if (dot.src1 != body[0].src1 ||
            image.vector_operands[(sz)constructor.src2 + i] != dot.dst) return false;
        foreach (&other : body[:3]) {
            if (dot.dst == other.src1 || dot.dst == other.src2) return false;
        }
    }
    return true;
}

struct DotProjection {
    WideVectorFloats[4] coefficients;
    int lanes;
}

fn bool read_dot_projection(VmValue[] frame, VmInst* inst, int lanes, DotProjection* projection) {
    VmValue* a = &frame[inst[0].src2];
    VmValue* b = &frame[inst[1].src2];
    VmValue* c = &frame[inst[2].src2];
    if (a.kind != VECTOR || b.kind != VECTOR || c.kind != VECTOR ||
        a.vector.integral || b.vector.integral || c.vector.integral ||
        a.vector.lanes != lanes || b.vector.lanes != lanes || c.vector.lanes != lanes) return false;
    for (int lane = 0; lane < lanes; lane++) {
        projection.coefficients[lane] = { a.fvec[lane], b.fvec[lane], c.fvec[lane], 0 };
    }
    projection.lanes = lanes;
    return true;
}

fn VectorFloats DotProjection.apply(DotProjection* projection, VectorFloats input) @inline {
    // Each result lane has the same compensated sum and rounding as dot().
    WideVectorFloats sum = projection.coefficients[0] * input[0];
    WideVectorFloats correction = {};
    for (int lane = 1; lane < projection.lanes; lane++) {
        WideVectorFloats term = projection.coefficients[lane] * input[lane];
        WideVectorFloats next = sum + term;
        correction += math::select(math::abs(sum).comp_ge(math::abs(term)), (sum - next) + term, (term - next) + sum);
        sum = next;
    }
    VectorFloats result = (VectorFloats)math::select(math::abs(sum).comp_le((WideVectorFloats)double::max), sum + correction, sum);
    result[3] = 0.0;
    return result;
}

fn bool Vm.pack_three_dots(Vm* vm, VmValue[] frame, VmInst* inst) {
    VmValue* input = &frame[inst.src1];
    if (input.kind != VECTOR || input.vector.integral) return false;
    DotProjection projection;
    if (!read_dot_projection(frame, inst, input.vector.lanes, &projection)) return false;
    VectorFloats result = projection.apply(input.fvec);
    for (int lane = 0; lane < 3; lane++) frame[inst[lane].dst].set_stored_float(result[lane]);
    VectorShape shape = vm.image.value_types[inst[3].src1].vector;
    frame[inst[3].dst] = { .kind = VECTOR, .vector = shape, .fvec = result };
    vm.cursor_span = &inst[2].span;
    return true;
}

// A projection followed by an offset, dot, int conversion, and reduction
// can reuse its invariant coefficients without repeatedly staging vectors.
fn bool Vm.run_vector_projection_reduction(Vm* vm, VmValue[] frame, VmInst[] body, VmValue[] elements) {
    if (body.len != 13 || body[2].op != LOOP_DOT_PACK || body[6].op != STORE_LOCAL ||
        body[7].op != ADD || body[8].op != STORE_LOCAL || body[9].op != DOT_VECTOR ||
        body[10].op != CAST_TO_INT || body[11].op != ADD_STORE_LOCAL || body[12].op != STORE_LOCAL) return false;

    int binding = body[1].dst;
    int transformed = body[6].dst;
    int accumulator = body[11].src1;
    if (body[2].src1 != binding || body[6].src1 != body[5].dst || body[7].src1 != transformed ||
        body[8].src1 != body[7].dst || body[8].dst != transformed || body[9].src1 != transformed ||
        body[10].src1 != body[9].dst || body[11].src2 != body[10].dst ||
        body[12].dst != accumulator || body[12].src1 != body[11].dst) return false;

    // Check the inputs once only when the loop cannot change any coefficient.
    foreach (&op : body) {
        if (op.dst == body[2].src2 || op.dst == body[3].src2 || op.dst == body[4].src2 ||
            op.dst == body[7].src2 || op.dst == body[9].src2) return false;
    }
    VmValue* offset = &frame[body[7].src2];
    VmValue* weights = &frame[body[9].src2];
    VmValue* target = &frame[accumulator];
    VectorShape shape = vm.image.value_types[body[5].src1].vector;
    if (!target.is_stored_int() || offset.kind != VECTOR || weights.kind != VECTOR ||
        offset.vector.integral || weights.vector.integral ||
        !offset.vector.same_dimensions(shape) || weights.vector.lanes != shape.lanes) return false;
    DotProjection projection;
    int lanes = elements[0].vector.lanes;
    if (elements[0].kind != VECTOR || elements[0].vector.integral ||
        !read_dot_projection(frame, &body[2], lanes, &projection)) return false;

    long total = target.ival;
    VectorFloats projected;
    VectorFloats adjusted;
    float weighted;
    int converted;
    foreach (&element : elements) {
        if (element.kind != VECTOR || element.vector.integral || element.vector.lanes != lanes) return false;
        projected = projection.apply(element.fvec);
        adjusted = projected + offset.fvec;
        weighted = dot_float_lanes(adjusted, weights.fvec, shape.lanes);
        int? integer = checked_float_to_int((double)weighted);
        if (catch err = integer) return false;
        converted = integer;
        total += converted;
        if (!fits_int(total)) return false;
    }

    ulong count = (ulong)elements.len;
    ulong binding_revision = frame[binding].revision + count;
    frame[body[0].dst] = elements[elements.len - 1];
    frame[binding] = frame[body[0].dst];
    frame[binding].revision = binding_revision;
    for (int i = 0; i < 3; i++) frame[body[2 + i].dst].set_stored_float(projected[i]);
    frame[body[5].dst] = { .kind = VECTOR, .vector = shape, .fvec = projected };
    frame[body[7].dst] = { .kind = VECTOR, .vector = shape, .fvec = adjusted };
    ulong transformed_revision = frame[transformed].revision + count * 2;
    frame[transformed] = frame[body[7].dst];
    frame[transformed].revision = transformed_revision;
    frame[body[9].dst].set_stored_float(weighted);
    frame[body[10].dst].set_stored_int(converted);
    target.ival = (int)total;
    target.revision += count;
    vm.cursor_span = &body[9].span;
    return true;
}

// Accumulate packed table entries selected by another packed list. Leave all
// registers untouched on failure so an invalid index or sum faults normally.
fn bool run_packed_index_reduction(VmValue[] frame, VmInst[] body, int[] indices) {
    if (body.len != 5 || body[2].op != INDEX_VALUE || body[2].src2 != body[1].dst ||
        body[3].op != ADD_STORE_LOCAL || body[3].src2 != body[2].dst) return false;
    int table_slot = body[2].src1;
    int accumulator = body[3].src1;
    foreach (&op : body[:3]) {
        if (op.dst == table_slot || op.dst == accumulator) return false;
    }
    VmValue* table = &frame[table_slot];
    VmValue* target = &frame[accumulator];
    if (table.kind != LIST || !table.list.packed || !target.is_stored_int()) return false;
    int[] values = table.list.items.integers.array_view();
    long sum = target.ival;
    int last;
    foreach (index : indices) {
        if ((uint)index >= values.len) return false;
        last = values[index];
        sum += last;
        if (!fits_int(sum)) return false;
    }
    int index = indices[indices.len - 1];
    frame[body[0].dst].set_stored_int(index);
    frame[body[1].dst].store_repeated_int(index, (long)indices.len);
    frame[body[2].dst].set_stored_int(last);
    target.ival = (int)sum;
    target.revision += (ulong)indices.len;
    return true;
}
