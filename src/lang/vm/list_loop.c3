module punk;
import std::math;

// A straight-line list loop with scalar or vector work can share one dispatch
// for its back edge and body. The original bytecode remains the fallback.
fn bool code_is_list_loop(VmInst[] code, int edge_ip) {
    VmInst* edge = &code[edge_ip];
    if (edge.op != RANGE_NEXT) return false;
    int body = edge.src2;
    int count = edge_ip - body - 1;
    if (count < 3 || count > 48 || code[edge_ip - 1].op != JUMP ||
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
        } else if (op.op == MUL && next.op == ADD && (next.src1 == op.dst) != (next.src2 == op.dst)) {
            op.op = LOOP_MUL_ADD;
        } else if (op.op == INT_RIGHT_CONST && op.src2 == (int)VmOp.MOD && op.src3 > 0 &&
            (op.src3 & (op.src3 - 1)) == 0 && next.op == ADD_STORE_LOCAL &&
            next.src2 == op.dst && next.src1 != op.dst) {
            op.op = LOOP_MOD_ACCUMULATE;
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
                if (slot >= vm.stack.count) return false;
                collection = &vm.stack.data[slot];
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
    if (cursor.ival < 0 || (usz)bound > (usz)items.len()) return false;

    VmValue* value = &frame[read.dst];
    VmValue* binding = &frame[instructions[1].dst];
    bool budgeted = vm.limit_instructions;
    int body_cost = (int)instructions.len + 1; // Include the jump to the back edge.
    foreach (&inst : instructions) {
        // All writes made by the loop keep these destinations non-owning.
        if (frame[inst.dst].kind.owns_storage()) return false;
    }
    if (budgeted) body_cost += list_loop_operand_cost(instructions);
    if (budgeted && vm.instructions_remaining < 4) return false;
    int initial = cursor.ival;
    long iterations = (long)bound - initial - 1;
    if (iterations < 0) return false;
    long iteration_cost = (long)body_cost + 5;
    // The dispatcher already charged one unit for the first edge.
    long entire_cost = iterations * iteration_cost + 4;
    bool bulk = budgeted && vm.instructions_remaining >= entire_cost;
    bool reduced = false;
    if ((!budgeted || bulk) && iterations > 0) {
        if (integers.ptr != null) {
            int[] input = integers[initial + 1:(sz)iterations];
            reduced = run_packed_index_reduction(frame, instructions, input) ||
                run_packed_remainder_reduction(frame, instructions, input);
        } else {
            reduced = vm.run_vector_projection_reduction(frame, instructions,
                items.values.array_view()[initial + 1:(sz)iterations]);
        }
    }
    if (reduced) {
        cursor.ival = bound;
        vm.inst_ptr = edge.src3;
        if (bulk) vm.instructions_remaining -= entire_cost;
        return true;
    }
    bool incremental = budgeted && !bulk;
    int edge_cost = 4;
    while (true) {
        if (incremental) {
            if (vm.instructions_remaining < edge_cost) {
                vm.inst_ptr = next;
                return true;
            }
            vm.instructions_remaining -= edge_cost;
        }
        int index = ++cursor.ival;
        if (index >= bound) {
            vm.inst_ptr = edge.src3;
            if (bulk) vm.instructions_remaining -= entire_cost;
            return true;
        }
        if (incremental && vm.instructions_remaining < body_cost) {
            vm.inst_ptr = body;
            return true;
        }

        if (integers.ptr != null) {
            int element = integers[index];
            value.kind = INT;
            value.revision = 0;
            value.wide = false;
            value.ival = element;
            binding.kind = INT;
            binding.revision++;
            binding.wide = false;
            binding.ival = element;
        } else {
            VmValue element = items.values[index];
            if (!list_loop_value(element.kind)) {
                vm.inst_ptr = body;
                if (bulk) vm.instructions_remaining -= ((long)index - initial - 1) * iteration_cost + 4;
                return true;
            }
            *value = element;
            if (!list_loop_store(binding, value)) {
                vm.inst_ptr = body + 1;
                if (bulk) vm.instructions_remaining -= ((long)index - initial - 1) * iteration_cost + 4;
                if (budgeted) vm.instructions_remaining--;
                return true;
            }
        }

        for (int i = 2; i < instructions.len;) {
            VmInst* inst = &instructions[i];
            int consumed = 1;
            if (!vm.list_loop_instruction(frame, inst, &consumed)) {
                vm.inst_ptr = body + i;
                if (bulk) vm.instructions_remaining -= ((long)index - initial - 1) * iteration_cost + 4;
                if (budgeted) vm.instructions_remaining -= (long)i + list_loop_operand_cost(instructions[:i]);
                return true;
            }
            i += consumed;
        }
        if (incremental) vm.instructions_remaining -= body_cost;
        edge_cost = 5;
    }
}

fn int list_loop_operand_cost(VmInst[] instructions) {
    int cost = 0;
    foreach (&inst : instructions) {
        if (inst.op == DOT_VECTOR || inst.op == LOOP_DOT_PACK) cost += 2;
        if (inst.op == VECTOR_NEW) cost += inst.src3;
    }
    return cost;
}

fn bool list_loop_value(VmValueKind kind) @inline {
    return kind == INT || kind == FLOAT || kind == VECTOR;
}

fn long list_loop_integer(VmValue* value) @inline {
    return value.wide ? value.wide_int : value.ival;
}

fn void list_loop_set_integer(VmValue* dst, long result) @inline {
    dst.revision = 0;
    dst.kind = INT;
    dst.wide = !fits_int(result);
    if (dst.wide) {
        dst.wide_int = result;
    } else {
        dst.ival = (int)result;
    }
}

fn bool list_loop_store(VmValue* dst, VmValue* src) @inline {
    if (!list_loop_value(src.kind) || src.wide) return false;
    ulong revision = dst.revision + 1;
    *dst = *src;
    dst.revision = revision;
    return true;
}

fn bool Vm.list_loop_instruction(Vm* vm, VmValue[] frame, VmInst* inst, int* consumed) @inline {
    VmValue* dst = &frame[inst.dst];
    switch (inst.op) {
        case LOAD_INT:
        case LOAD_FLOAT:
            *dst = vm.image.statics[inst.src1];
        case LOAD_LOCAL:
            VmValue* lhs = &frame[inst.src1];
            if (!list_loop_value(lhs.kind)) return false;
            *dst = *lhs;
        case STORE_LOCAL:
            return list_loop_store(dst, &frame[inst.src1]);
        case INDEX_VALUE:
            VmValue* list = &frame[inst.src1];
            VmValue* index = &frame[inst.src2];
            if (list.kind != LIST || index.kind != INT || index.wide ||
                (usz)index.ival >= (usz)list.list.items.len()) return false;
            VmValue element = list.list.items[index.ival];
            if (!list_loop_value(element.kind)) return false;
            *dst = element;
        case LOOP_DOT_PACK:
            if (!vm.pack_three_dots(frame, inst)) return false;
            *consumed = 4;
        case DOT_VECTOR:
            VmValue* lhs = &frame[inst.src1];
            VmValue* rhs = &frame[inst.src2];
            if (lhs.kind != VECTOR || rhs.kind != VECTOR || lhs.vector.integral || rhs.vector.integral ||
                lhs.vector.lanes != rhs.vector.lanes) return false;
            *dst = float_value(dot_float_lanes(lhs.fvec, rhs.fvec, lhs.vector.lanes));
            vm.cursor_span = &inst.span;
        case VECTOR_NEW:
            VectorShape shape = vm.image.value_types[inst.src1].vector;
            if (shape.integral) return false;
            VectorFloats lanes = {};
            for (int lane = 0; lane < inst.src3; lane++) {
                int reg = vm.image.vector_operands[(sz)inst.src2 + lane];
                VmValue* value = &frame[reg];
                if (value.kind != FLOAT || value.wide) return false;
                lanes[lane] = value.fval;
            }
            *dst = { .kind = VECTOR, .vector = shape, .fvec = lanes };
        case CAST_TO_INT:
            VmValue* lhs = &frame[inst.src1];
            if (lhs.kind == INT && !lhs.wide) {
                *dst = *lhs;
            } else if (lhs.kind == FLOAT) {
                int? value = checked_float_to_int(lhs.wide ? lhs.wide_float : (double)lhs.fval);
                if (catch err = value) return false;
                *dst = int_value(value);
            } else {
                return false;
            }
        case ADD_STORE_LOCAL:
            VmValue* target = &frame[inst.src1];
            VmValue* rhs = &frame[inst.src2];
            if (target.kind != INT || target.wide || rhs.kind != INT || rhs.wide) return false;
            long sum = (long)target.ival + rhs.ival;
            if (!fits_int(sum)) return false;
            target.ival = (int)sum;
            target.revision++;
            *consumed = 2;
        case LOOP_MUL_ADD:
            VmInst* add = inst + 1;
            VmValue* lhs = &frame[inst.src1];
            VmValue* rhs = &frame[inst.src2];
            VmValue* plus = &frame[add.src1 == inst.dst ? add.src2 : add.src1];
            if (lhs.kind != INT || rhs.kind != INT || plus.kind != INT ||
                lhs.wide || rhs.wide || plus.wide) return false;
            long product = (long)lhs.ival * rhs.ival;
            long total = product + plus.ival;
            list_loop_set_integer(dst, product);
            list_loop_set_integer(&frame[add.dst], total);
            *consumed = 2;
        case LOOP_MOD_ACCUMULATE:
            VmValue* lhs = &frame[inst.src1];
            VmValue* target = &frame[(inst + 1).src1];
            if (lhs.kind != INT || target.kind != INT || target.wide) return false;
            long value = list_loop_integer(lhs);
            long remainder = (long)((ulong)value & (uint)(inst.src3 - 1));
            if (value < 0 && remainder != 0) remainder -= inst.src3;
            long sum = (long)target.ival + remainder;
            if (!fits_int(sum)) return false;
            dst.ival = (int)remainder;
            dst.kind = INT;
            dst.wide = false;
            dst.revision = 0;
            target.ival = (int)sum;
            target.revision++;
            *consumed = 3;
        case ADD:
        case SUB:
        case MUL:
        case INT_RIGHT_CONST:
            VmOp op = inst.op;
            VmValue* lhs = &frame[inst.src1];
            long right;
            bool narrow = !lhs.wide;
            if (op == INT_RIGHT_CONST) {
                if (lhs.kind != INT) return false;
                op = (VmOp)inst.src2;
                right = inst.src3;
            } else {
                VmValue* rhs = &frame[inst.src2];
                if (op == ADD && lhs.kind == VECTOR && rhs.kind == VECTOR &&
                    !lhs.vector.integral && !rhs.vector.integral && lhs.vector.same_dimensions(rhs.vector)) {
                    WideVectorFloats sum = (WideVectorFloats)lhs.fvec + (WideVectorFloats)rhs.fvec;
                    *dst = pack_float_vector(lhs.vector, sum);
                    return true;
                }
                if (lhs.kind != INT || rhs.kind != INT) return false;
                narrow = narrow && !rhs.wide;
                right = list_loop_integer(rhs);
            }
            long left = list_loop_integer(lhs);
            long? value;
            switch (op) {
                case ADD: value = narrow ? left + right : left.overflow_add(right);
                case SUB: value = narrow ? left - right : left.overflow_sub(right);
                case MUL: value = narrow ? left * right : left.overflow_mul(right);
                case MOD:
                    if (right <= 0 || (right & (right - 1)) != 0) return false;
                    long residue = (long)((ulong)left & (ulong)(right - 1));
                    value = left < 0 && residue != 0 ? residue - right : residue;
                default: return false;
            }
            if (catch err = value) return false;
            list_loop_set_integer(dst, value);
        default: return false;
    }
    return true;
}

// Fuse a checked remainder reduction over packed integers. Work stays in
// unboxed locals until all increments fit, so overflow can replay at the
// original storage instruction with the original source span.
fn bool run_packed_remainder_reduction(VmValue[] frame, VmInst[] body, int[] elements) {
    if (body.len != 7 || body[2].op != LOOP_MUL_ADD || body[4].op != LOOP_MOD_ACCUMULATE) return false;
    VmInst* product = &body[2];
    VmInst* add = &body[3];
    VmInst* modulo = &body[4];
    VmInst* accumulate = &body[5];
    int binding = body[1].dst;
    int plus = add.src1 == product.dst ? add.src2 : add.src1;
    if (modulo.src1 != add.dst || accumulate.src1 == binding || accumulate.src1 == body[0].dst ||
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
        if (operand.kind != INT || operand.wide) return false;
        constants[i] = operand.ival;
    }
    VmValue* target = &frame[accumulate.src1];
    if (target.kind != INT || target.wide) return false;
    int divisor = modulo.src3;
    uint mask = (uint)(divisor - 1);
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
        residue = (int)((ulong)last_sum & mask);
        if (last_sum < 0 && residue != 0) residue -= divisor;
        total += residue;
        if (!fits_int(total)) return false;
    }

    int last_element = elements[elements.len - 1];
    frame[body[0].dst].set_stored_int(last_element);
    ulong revision = frame[binding].revision + (ulong)elements.len;
    frame[binding].set_stored_int(last_element);
    frame[binding].revision = revision;
    list_loop_set_integer(&frame[product.dst], last_product);
    list_loop_set_integer(&frame[add.dst], last_sum);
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
    if (target.kind != INT || target.wide || offset.kind != VECTOR || weights.kind != VECTOR ||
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
    if (table.kind != LIST || !table.list.items.packed || target.kind != INT || target.wide) return false;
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
    VmValue* binding = &frame[body[1].dst];
    ulong revision = binding.revision + (ulong)indices.len;
    binding.set_stored_int(index);
    binding.revision = revision;
    frame[body[2].dst].set_stored_int(last);
    target.ival = (int)sum;
    target.revision += (ulong)indices.len;
    return true;
}
