// Idiomatic C3 baselines for the section 5.6 interpreter workloads.
module punk;

import std::time::clock;

enum PerfWorkload {
    SCALAR, SCRIPT_CALLS, BRANCHES, SEQUENTIAL, ENTITIES, INDIRECT,
    REFERENCES, SNAPSHOTS, TEMPORARIES, STRINGS, VECTORS,
}

struct PerfSample {
    long elapsed_ns;
    int checksum;
}

const int PERF_ROW_WIDTH = 32;

fn void Compiler.register_perf_workload_natives(Compiler* self) {
    BasicTypeIds types = self.checker.basic_types;
    self.register_builtin("perf::native_workload",
        { types.type_int, types.type_int, types.type_int }, types.type_obj, &perf_native_workload);
}

fn VmValue? perf_native_workload(Vm* vm, VmValue[] args) {
    int workload = args[0].ival;
    int seed = args[1].ival;
    int count = args[2].ival;
    if (workload < 0 || workload > (int)PerfWorkload.VECTORS ||
        seed < 1 || seed > 251 || count < 1 || count > 8192) {
        return vm.native_error("invalid native workload benchmark inputs.");
    }
    PerfSample sample;
    switch ((PerfWorkload)workload) {
        case SCALAR: sample = perf_scalar(seed, count);
        case SCRIPT_CALLS: sample = perf_script_calls(seed, count);
        case BRANCHES: sample = perf_branches(seed, count);
        case SEQUENTIAL: sample = perf_sequential(seed, count);
        case ENTITIES: sample = perf_entities(seed, count);
        case INDIRECT: sample = perf_indirect(seed, count);
        case REFERENCES: sample = perf_references(seed, count);
        case SNAPSHOTS: sample = perf_snapshots(seed, count);
        case TEMPORARIES: sample = perf_temporaries(seed, count);
        case STRINGS: sample = perf_strings(seed, count);
        case VECTORS: sample = perf_vectors(seed, count);
    }
    if (sample.elapsed_ns <= 0 || sample.elapsed_ns > int::max) {
        return vm.native_error("native workload duration out of range.");
    }
    VmValue result = new_object();
    result.object.members.push({
        .key = { .kind = STRING, .sval.text = "checksum" },
        .value = int_value(sample.checksum), .type_id = vm.image.integer_type,
    });
    result.object.members.push({
        .key = { .kind = STRING, .sval.text = "elapsed_ns" },
        .value = int_value((int)sample.elapsed_ns), .type_id = vm.image.integer_type,
    });
    return result;
}

fn PerfSample perf_measured(Clock started, int checksum) => {
    .elapsed_ns = (long)(clock::now() - started), .checksum = checksum,
};

fn int perf_scalar_kernel(int seed, int count) @noinline {
    int position = seed;
    int velocity = seed % 16 + 1;
    for (int i = 0; i < count; i++) {
        velocity = (velocity * 5 + 7) % 256;
        position = (position + velocity) % 65536;
    }
    return position * 256 + velocity;
}

fn PerfSample perf_scalar(int seed, int count) {
    Clock started = clock::now();
    return perf_measured(started, perf_scalar_kernel(seed, count));
}

fn int perf_step(int state, int input) => (state * 17 + input * 13 + 7) % 65536;

fn int perf_script_kernel(int seed, int count) @noinline {
    int state = seed;
    for (int i = 0; i < count; i++) state = perf_step(state, seed + i);
    return state;
}

fn PerfSample perf_script_calls(int seed, int count) {
    Clock started = clock::now();
    return perf_measured(started, perf_script_kernel(seed, count));
}

fn int perf_branch_kernel(int seed, int count) @noinline {
    int total = 0;
    for (int i = 0; i < count; i++) {
        int value = (seed + i * 17 + i % 13) % 256;
        if (value < 64) {
            total += value * 3;
        } else if (value < 128) {
            total -= value;
        } else if (value < 192) {
            total += value - 80;
        } else {
            total += value + seed;
        }
    }
    return total;
}

fn PerfSample perf_branches(int seed, int count) {
    Clock started = clock::now();
    return perf_measured(started, perf_branch_kernel(seed, count));
}

fn int perf_sequential_kernel(int[] values) @noinline {
    int total = 0;
    foreach (value : values) total += (value * value + value) % 1024;
    return total;
}

fn PerfSample perf_sequential(int seed, int count) {
    int[] values = mem::new_array(int, count);
    defer free(values.ptr);
    for (int i = 0; i < count; i++) values[i] = (seed + i * 13 + i % 19) % 256;
    Clock started = clock::now();
    return perf_measured(started, perf_sequential_kernel(values));
}

struct PerfEntity {
    int x;
    int y;
    int vx;
    int vy;
    int energy;
}

fn void perf_entity_kernel(PerfEntity[] entities) @noinline {
    foreach (&entity : entities) {
        entity.x += entity.vx;
        entity.y += entity.vy;
        entity.energy -= entity.x > entity.y ? 2 : 1;
    }
}

fn PerfSample perf_entities(int seed, int count) {
    PerfEntity[] entities = mem::new_array(PerfEntity, count);
    defer free(entities.ptr);
    foreach (i, &entity : entities) {
        *entity = { seed + (int)i, (int)i * 2, ((int)i % 8) - 3, 2, 100 };
    }
    Clock started = clock::now();
    perf_entity_kernel(entities);
    long elapsed_ns = (long)(clock::now() - started);
    int total = 0;
    foreach (entity : entities) total += entity.x + 3 * entity.y + 7 * entity.energy;
    return { elapsed_ns, total };
}

fn int perf_indirect_kernel(int[] values, int[] indices) @noinline {
    int total = 0;
    foreach (index : indices) total += values[index];
    return total;
}

fn PerfSample perf_indirect(int seed, int count) {
    int[] values = mem::new_array(int, 4096);
    defer free(values.ptr);
    int[] indices = mem::new_array(int, count);
    defer free(indices.ptr);
    foreach (i, &value : values) *value = (seed + (int)i * 29 + (int)i % 23) % 1024;
    foreach (i, &index : indices) *index = ((int)i * 1629 + (int)i % 71 + seed) % 4096;
    Clock started = clock::now();
    return perf_measured(started, perf_indirect_kernel(values, indices));
}

fn int perf_reference_kernel(int* target, int count) @noinline {
    for (int i = 0; i < count; i++) *target = (*target * 17 + (i % 32)) % 65536;
    return *target;
}

fn PerfSample perf_references(int seed, int count) {
    PerfEntity entity = { .energy = seed };
    int* target = &entity.energy;
    Clock started = clock::now();
    return perf_measured(started, perf_reference_kernel(target, count));
}

struct PerfRow {
    int[PERF_ROW_WIDTH] values;
}

fn void perf_snapshot_kernel(PerfRow* source, PerfRow[] snapshots) @noinline {
    foreach (i, &snapshot : snapshots) {
        *snapshot = *source;
        snapshot.values[i % PERF_ROW_WIDTH] += (int)i + 1;
    }
}

fn PerfSample perf_snapshots(int seed, int count) {
    PerfRow source;
    foreach (i, &value : source.values) *value = (seed + (int)i * 7) % 256;
    PerfRow[] snapshots = mem::new_array(PerfRow, count);
    defer free(snapshots.ptr);
    Clock started = clock::now();
    perf_snapshot_kernel(&source, snapshots);
    long elapsed_ns = (long)(clock::now() - started);
    int total = 0;
    foreach (j, value : source.values) total += value * (int)(j + 1);
    foreach (i, snapshot : snapshots) {
        foreach (j, value : snapshot.values) total += value * (int)(j + 1) + (int)(i % 8);
    }
    return { elapsed_ns, total };
}

struct PerfSmallResult {
    int length;
    int[8] values;
}

fn PerfSmallResult perf_make_small(int seed, int row) {
    PerfSmallResult result = { .length = 4 + (row % 4) };
    for (int j = 0; j < result.length; j++) result.values[j] = (seed + row * 3 + j * 7) % 256;
    return result;
}

fn void perf_temporary_kernel(int seed, PerfSmallResult[] results) @noinline {
    foreach (i, &result : results) *result = perf_make_small(seed, (int)i);
}

fn PerfSample perf_temporaries(int seed, int count) {
    PerfSmallResult[] results = mem::new_array(PerfSmallResult, count);
    defer free(results.ptr);
    Clock started = clock::now();
    perf_temporary_kernel(seed, results);
    long elapsed_ns = (long)(clock::now() - started);
    int total = 0;
    foreach (i, result : results) {
        total += result.length;
        for (int j = 0; j < result.length; j++) total += result.values[j] * (j + 1) + (int)(i % 8);
    }
    return { elapsed_ns, total };
}

fn int perf_string_kernel(String[] labels) @noinline {
    int total = 0;
    foreach (label : labels) {
        if (label.starts_with("enemy:")) {
            sz separator = label.rindex_of_char(':') ?? 0;
            total += (int)(label.len - separator - 1);
        }
    }
    return total;
}

fn PerfSample perf_strings(int seed, int count) {
    String[8] choices = {
        "enemy:scout:ready", "ally:medic:ready", "enemy:guard:patrol", "prop:door:closed",
        "enemy:captain:alert", "ally:scout:idle", "enemy:bat:asleep", "prop:lamp:lit",
    };
    String[] labels = mem::new_array(String, count);
    defer free(labels.ptr);
    foreach (i, &label : labels) *label = choices[((int)i + seed) % 8];
    Clock started = clock::now();
    return perf_measured(started, perf_string_kernel(labels));
}

struct PerfPoint {
    float x;
    float y;
    float z;
}

fn int perf_vector_kernel(PerfPoint[] points) @noinline {
    int total = 0;
    foreach (point : points) {
        float x = 2 * point.x - point.y + point.z + 7;
        float y = point.x + 2 * point.y - point.z + 3;
        float z = -point.x + point.y + 2 * point.z + 1;
        total += (int)(x + 2 * y + 3 * z);
    }
    return total;
}

fn PerfSample perf_vectors(int seed, int count) {
    PerfPoint[] points = mem::new_array(PerfPoint, count);
    defer free(points.ptr);
    foreach (i, &point : points) {
        *point = { (float)((seed + (int)i) % 64), (float)(((int)i * 3) % 64), (float)(((int)i * 7) % 64) };
    }
    Clock started = clock::now();
    return perf_measured(started, perf_vector_kernel(points));
}
