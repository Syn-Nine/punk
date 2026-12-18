module punk;
import std::collections;
import std::io;
import std::math;

const HEADLESS_SNAPSHOT_LIMIT = 1024 * 1024;
faultdef HEADLESS_OPTIONS, HEADLESS_SNAPSHOT_SIZE;

struct HeadlessOptions {
    int ticks;
    int seed;
    long instructions;
    List{TimedInput} inputs;
    List{String} inspect;
}

fn TimedInput? parse_timed_input(String text) {
    sz first = text.index_of_char(':')!;
    String tail = (String)text[first + 1..];
    sz second = tail.index_of_char(':')!;
    int tick = ((String)text[:first]).to_int()!;
    InputAction action = input_action((String)tail[:second]);
    String edge = (String)tail[second + 1..];
    if (action == INVALID || (edge != "down" && edge != "up")) return HEADLESS_OPTIONS~;
    return { .tick = tick, .action = action, .down = edge == "down" };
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
        if (++i >= args.len) return HEADLESS_OPTIONS~;
        String value = args[i];
        switch (option) {
            case "--ticks": options.ticks = value.to_int()!;
            case "--seed": options.seed = value.to_int()!;
            case "--max-instructions": options.instructions = value.to_long()!;
            case "--input": options.inputs.push(parse_timed_input(value)!);
            case "--inspect":
                if (!options.inspect.contains(value)) options.inspect.push(value);
            default: return HEADLESS_OPTIONS~;
        }
    }
    if (!headless || options.ticks < 0 || options.instructions < 1) return HEADLESS_OPTIONS~;
}

fn int run_headless_cli(String[] args) {
    HeadlessOptions options;
    defer options.inputs.free();
    defer options.inspect.free();
    if (!args.len || @catch(parse_headless_options(&options, args[1..]))) {
        io::fprintfn(io::stderr(), "usage: punk run FILE --headless --ticks N [--seed N] [--input TICK:ACTION:down|up] [--inspect GLOBAL] [--max-instructions N]");
        return 2;
    }

    Session session = { .diagnostics.quiet = true };
    defer session.close_headless();
    defer if (session.diagnostics.has_errors) io::fprintfn(io::stderr(), "%s", &session.diagnostics);
    if (catch err = validate_headless_inputs(&session.diagnostics, options.ticks, options.inputs.array_view())) return 1;
    DString snapshot = dstring::new(mem);
    defer snapshot.free();
    if (catch err = session.launch_headless(args[0], options.seed, options.instructions)) return 1;
    if (catch err = session.game.run_headless(options.ticks, options.inputs.array_view())) return 1;
    if (catch err = build_headless_snapshot(&session.platform.vm, &snapshot, &options)) {
        if (err == HEADLESS_SNAPSHOT_SIZE) io::fprintfn(io::stderr(), "headless snapshot exceeds its size or nesting limit.");
        return 1;
    }
    io::printn(snapshot);
    return 0;
}

fn void? build_headless_snapshot(Vm* vm, DString* out, HeadlessOptions* options) {
    out.appendf("{\"format_version\":1,\"ticks\":%d,\"simulation_ticks\":%d,\"seed\":%d,\"restart_pending\":%s,\"inputs\":[",
        options.ticks, vm.simulation_ticks, options.seed, vm.restart_requested ? "true" : "false");
    foreach (index, event : options.inputs) {
        if (out.len() >= HEADLESS_SNAPSHOT_LIMIT) return HEADLESS_SNAPSHOT_SIZE~;
        if (index) out.append_char(',');
        out.appendf("{\"tick\":%d,\"action\":\"%s\",\"down\":%s}", event.tick,
            InputAction::names[event.action], event.down ? "true" : "false");
    }
    out.append("],\"state\":{");
    foreach (index, name : options.inspect) {
        VmValue* value = vm.inspect_global(name)!;
        if (index) out.append_char(',');
        write_snapshot_string(out, name)!;
        out.append_char(':');
        write_snapshot_value(out, *value, 0)!;
    }
    out.append("}}");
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
