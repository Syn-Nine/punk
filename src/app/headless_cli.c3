module punk;
import std::collections;
import std::io;
import std::math;

const HEADLESS_SNAPSHOT_LIMIT = 1024 * 1024;
faultdef HEADLESS_OPTIONS, HEADLESS_SNAPSHOT_SIZE;

struct HeadlessOptions {
    int ticks;
    int seed;
    bool fixed_seed;
    long instructions;
    bool draw;
    List{TimedInput} inputs;
    List{String} inspect;
}

fn TimedInput? parse_timed_input(String text) {
    sz first = text.index_of_char(':')!;
    int tick = ((String)text[:first]).to_int()!;
    String tail = (String)text[first + 1..];
    sz second = tail.index_of_char(':')!;
    String subject = (String)tail[:second];
    String data = (String)tail[second + 1..];
    if (subject == "POINTER" || subject == "AXIS") {
        sz separator = data.index_of_char(':')!;
        float x = ((String)data[:separator]).to_float()!;
        float y = ((String)data[separator + 1..]).to_float()!;
        if (!finite_coordinate(x) || !finite_coordinate(y)) return HEADLESS_OPTIONS~;
        if (subject == "AXIS" && (x < -1 || x > 1 || y < -1 || y > 1)) return HEADLESS_OPTIONS~;
        return { .tick = tick, .kind = subject == "POINTER" ? POINTER : PAD_AXIS, .position = { x, y } };
    }
    if (subject == "PAD") {
        if (data == "connect" || data == "disconnect") {
            return { .tick = tick, .kind = PAD_CONNECTION, .down = data == "connect" };
        }
        sz separator = data.index_of_char(':')!;
        InputAction action = input_action((String)data[:separator]);
        String edge = (String)data[separator + 1..];
        if (action == INVALID || action == MOUSE_LEFT || action == MOUSE_RIGHT ||
            (edge != "down" && edge != "up")) return HEADLESS_OPTIONS~;
        return { .tick = tick, .action = action, .source = GAMEPAD, .down = edge == "down" };
    }
    if (subject == "FOCUS" && data == "lost") return { .tick = tick, .kind = FOCUS_LOST };
    InputAction action = input_action(subject);
    if (action == INVALID || (data != "down" && data != "up")) return HEADLESS_OPTIONS~;
    InputSource source = action == MOUSE_LEFT || action == MOUSE_RIGHT ? MOUSE : KEYBOARD;
    return { .tick = tick, .action = action, .source = source, .down = data == "down" };
}

fn void? parse_headless_options(HeadlessOptions* options, String[] args) {
    bool headless = false;
    options.ticks = -1;
    options.instructions = DEFAULT_HEADLESS_INSTRUCTIONS;
    for (usz i = 0; i < args.len; i++) {
        String option = args[i];
        if (option == "--headless") {
            headless = true;
            continue;
        }
        if (option == "--draw") {
            options.draw = true;
            continue;
        }
        if (++i >= args.len) return HEADLESS_OPTIONS~;
        String value = args[i];
        switch (option) {
            case "--ticks": options.ticks = value.to_int()!;
            case "--seed":
                options.seed = value.to_int()!;
                options.fixed_seed = true;
            case "--max-instructions": options.instructions = value.to_long()!;
            case "--input": options.inputs.push(parse_timed_input(value)!);
            case "--inspect":
                if (!options.inspect.contains(value)) options.inspect.push(value);
            default: return HEADLESS_OPTIONS~;
        }
    }
    if (!headless || options.ticks < 0 || options.instructions < 1) return HEADLESS_OPTIONS~;
    if (!options.fixed_seed) options.seed = new_game_seed();
}

fn int run_headless_cli(String[] args) {
    HeadlessOptions options;
    defer options.inputs.free();
    defer options.inspect.free();
    if (!args.len || @catch(parse_headless_options(&options, args[1..]))) {
        io::fprintfn(io::stderr(), "usage: punk run FILE --headless --ticks N [--seed N] [--input TICK:ACTION:down|up] [--inspect GLOBAL] [--draw] [--max-instructions N]");
        return 2;
    }

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    defer if (session.diagnostics.has_errors) io::fprintfn(io::stderr(), "%s", &session.diagnostics);
    if (catch err = validate_headless_inputs(&session.diagnostics, options.ticks, options.inputs.array_view())) return 1;
    DString snapshot = dstring::new(mem);
    defer snapshot.free();
    if (catch err = session.launch_headless(args[0], options.seed, options.instructions, options.fixed_seed)) return 1;
    if (catch err = session.game.run_headless(options.ticks, options.inputs.array_view())) return 1;
    if (options.draw && session.platform.vm.control == RUNNING) {
        if (catch err = session.game.build_draw_frame()) return 1;
    }
    if (catch err = build_headless_snapshot(&session.platform.vm, &snapshot, &options)) {
        if (err == HEADLESS_SNAPSHOT_SIZE) io::fprintfn(io::stderr(), "headless snapshot exceeds its size or nesting limit.");
        return 1;
    }
    io::printn(snapshot);
    return 0;
}

fn void? build_headless_snapshot(Vm* vm, DString* out, HeadlessOptions* options) {
    out.appendf("{\"format_version\":1,\"ticks\":%d,\"simulation_ticks\":%d,\"seed\":%d,\"restart_pending\":%s,\"stopped\":%s,\"quit_requested\":%s,\"inputs\":[",
        options.ticks, vm.simulation_ticks, options.seed, vm.control == RESTART ? "true" : "false",
        vm.control == STOP ? "true" : "false", vm.control == QUIT ? "true" : "false");
    foreach (index, event : options.inputs) {
        if (out.len() >= HEADLESS_SNAPSHOT_LIMIT) return HEADLESS_SNAPSHOT_SIZE~;
        if (index) out.append_char(',');
        out.appendf("{\"tick\":%d,", event.tick);
        switch (event.kind) {
            case ACTION:
                out.appendf("\"action\":\"%s\",\"down\":%s", InputAction::names[event.action], event.down ? "true" : "false");
                if (event.source != KEYBOARD) out.appendf(",\"source\":\"%s\"", InputSource::names[event.source]);
            case POINTER:
            case PAD_AXIS:
                out.appendf("\"kind\":\"%s\",\"x\":%.9g,\"y\":%.9g", InputEventKind::names[event.kind], event.position.x, event.position.y);
            case PAD_CONNECTION:
                out.appendf("\"kind\":\"PAD_CONNECTION\",\"connected\":%s", event.down ? "true" : "false");
            case FOCUS_LOST: out.append("\"kind\":\"FOCUS_LOST\"");
        }
        out.append_char('}');
    }
    out.append("],\"state\":{");
    foreach (index, name : options.inspect) {
        VmValue* value = vm.inspect_global(name)!;
        if (index) out.append_char(',');
        write_snapshot_string(out, name)!;
        out.append_char(':');
        write_snapshot_value(out, *value, 0)!;
    }
    out.append_char('}');
    if (options.draw) {
        out.append(",\"draw\":");
        write_draw_trace(out, vm.game)!;
    }
    out.append_char('}');
}

fn void? write_snapshot_string(DString* out, String value) {
    out.append_char('"');
    foreach (byte : value) {
        if (out.len() >= HEADLESS_SNAPSHOT_LIMIT) return HEADLESS_SNAPSHOT_SIZE~;
        switch (byte) {
            case '"': out.append("\\\"");
            case '\\': out.append("\\\\");
            default:
                if (byte < 32) {
                    out.appendf("\\u%04X", (uint)byte);
                } else {
                    out.append_char(byte);
                }
        }
    }
    out.append_char('"');
}

fn void? write_snapshot_value(DString* out, VmValue value, int depth) {
    if (depth > 64 || out.len() >= HEADLESS_SNAPSHOT_LIMIT) return HEADLESS_SNAPSHOT_SIZE~;
    switch (value.kind) {
        case INT: out.appendf("%d", value.data.ival);
        case FLOAT:
            float number = value.data.fval;
            if (math::is_nan(number) || math::is_inf(number)) {
                out.append("null");
            } else {
                out.appendf("%.9g", number);
            }
        case BOOL: out.append(value.data.bval ? "true" : "false");
        case STRING: write_snapshot_string(out, value.data.sval.text)!;
        case ENUM: write_snapshot_string(out, value.data.eval.spelling)!;
        case MATRIX:
            MatrixShape shape = value.data.matrix.shape;
            out.appendf("{\"columns\":%d,\"rows\":%d,\"components\":[", shape.columns, shape.rows);
            for (int i = 0; i < shape.columns * shape.rows; i++) {
                if (i) out.append_char(',');
                write_snapshot_value(out, matrix_component(value, i), depth + 1)!;
            }
            out.append("]}");
        case VECTOR:
            out.append_char('[');
            for (int i = 0; i < value.vector.lanes; i++) {
                if (i) out.append_char(',');
                write_snapshot_value(out, vector_lane_value(value, i), depth + 1)!;
            }
            out.append_char(']');
        case LIST:
            out.append_char('[');
            foreach (index, item : value.data.list.items) {
                if (index) out.append_char(',');
                write_snapshot_value(out, item, depth + 1)!;
            }
            out.append_char(']');
        case OBJ:
            bool tagged = false;
            foreach (member : value.data.object.members) {
                if (member.key.kind == INT ||
                    (member.key.kind == STRING && member.key.data.sval.text == "$entries")) {
                    tagged = true;
                    break;
                }
            }
            out.append(tagged ? "{\"$entries\":[" : "{");
            foreach (index, member : value.data.object.members) {
                if (index) out.append_char(',');
                if (tagged) out.append("{\"key\":");
                write_snapshot_value(out, member.key, depth + 1)!;
                out.append(tagged ? ",\"value\":" : ":");
                write_snapshot_value(out, member.value, depth + 1)!;
                if (tagged) out.append_char('}');
            }
            out.append(tagged ? "]}" : "}");
        default: out.append("null");
    }
}
