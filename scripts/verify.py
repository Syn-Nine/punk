#!/usr/bin/env python3
"""Build and verify Punk in a disposable Linux workspace."""

import argparse
import json
import math
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


ROOT = Path(__file__).resolve().parents[1]


def stage(root, work, bindings):
    shutil.copy2(root / "project.json", work)
    for name in ("src", "test", "examples"):
        shutil.copytree(root / name, work / name)
    library = work / "lib" / "sdl3.c3l"
    shutil.copytree(bindings, library)
    manifest = library / "manifest.json"
    data = json.loads(manifest.read_text(encoding="utf-8"))
    for name, target in data["targets"].items():
        if name.startswith("linux-"):
            target["linked-libraries"] = [
                lib for lib in target.get("linked-libraries", []) if lib.lower() != "sdl3"
            ]
    manifest.write_text(json.dumps(data), encoding="utf-8")

    # Keep the repository's real CLI dispatch and remove only its SDL fallback.
    entry = work / "src/app/app.c3"
    source = entry.read_text(encoding="utf-8")
    source, changes = re.subn(
        r"(?m)^    return sdl3::enterAppMainCallbacks\([^\n]+\);$",
        "    return 2;",
        source,
    )
    if changes != 1:
        raise ValueError("SDL entry point changed. Update the headless staging rule.")
    entry.write_text(source, encoding="utf-8")


def stage_smoke(work):
    fixture = work / "test/lang/smoke.punk"
    cases = []
    names = []
    pairs = [
        (-5, 3), (-1, 0), (0, 0), (1, 2), (4, -2), (2147483646, 2147483647),
        (-2147483648, -2147483646), (-2147483648, -2147483648), (2147483647, 2147483647),
    ]
    for lo, hi in pairs:
        for inclusive in (False, True):
            name = f"range-{len(names) + 1:02d}"
            names.append(f'        "{name}",')
            op = "..=" if inclusive else ".."
            expected = list(range(lo, hi + int(inclusive)))
            cases.append(f'''@test "smoke/{name}" {{
    list<int> direct = []
    for n in {lo}{op}{hi} {{
        direct.push(n)
    }}
    list<int> materialized = {lo}{op}{hi}
    expect_eq(direct, {expected})
    expect_eq(materialized, direct)
}}''')
    names.append('        "function-pipeline",')
    cases.append('''list<int> smoke_items = make_smoke_items()

fn make_smoke_items() -> list<int> {
    return [3, 8, 11]
}

fn pick_smoke_item(list<int> items) -> int {
    for item in items {
        if item > 5 {
            return item
        }
    }
    return -1
}

@test "smoke/function-pipeline" {
    expect_eq(pick_smoke_item(smoke_items), 8)
    expect_eq(pick_smoke_item(make_smoke_items()), 8)
    expect_eq(pick_smoke_item([]), -1)
}''')
    names.append('        "static-first-visit",')
    cases.append('''int smoke_visits = 0

fn smoke_capture(int seed) -> int {
    smoke_visits += 1
    return seed
}

fn smoke_static(int seed) -> int {
    static int retained = smoke_capture(seed)
    retained += 1
    return retained
}

@test "smoke/static-first-visit" {
    expect_eq(smoke_static(4), 5)
    expect_eq(smoke_static(10), 6)
    expect_eq(smoke_visits, 1)
}''')
    names.append('        "inference",')
    cases.append('''int smoke_inference_calls = 0

fn smoke_inference_source() -> list<int> {
    smoke_inference_calls += 1
    return [1, 2]
}

@test "smoke/inference" {
    auto items = smoke_inference_source()
    expect_eq(typeof(items) == list<int>, true)
    expect_eq(typeof(smoke_inference_source()) == list<int>, true)
    expect_eq(smoke_inference_calls, 1)
    var enabled = is_list(items)
    if enabled {
        expect_eq(items, [1, 2])
    } else {
        expect_eq(false, true)
    }
}''')
    names.extend(('        "conversion-scalar",', '        "conversion-nested",'))
    cases.append('''fn smoke_half_distance(float value) -> float {
    return value / 2
}
@test "smoke/conversion-scalar" {
    float distance = smoke_half_distance(7)
    expect_eq(distance, 3.5)
    expect_eq(distance as int as string, "3")
}
@test "smoke/conversion-nested" {
    var source = [[2]]
    auto typed = source as list<list<float>>
    expect_eq(is_float(typed[0][0]), true)
    typed[0].push(0.5)
    expect_eq(source, [[2]])
}''')
    names.extend(('        "object-fields-copy",', '        "object-keyed-traversal",'))
    cases.append('''@test "smoke/object-fields-copy" {
    obj player = { float .hp = 6, list<int> .loot = [1] }
    auto copy = player
    copy.hp += 0.5
    copy.loot.push(2)
    expect_eq(typeof(copy.hp) == float, true)
    expect_eq(copy.hp, 6.5)
    expect_eq(player.loot, [1])
}
@test "smoke/object-keyed-traversal" {
    obj source = { .hp = 4 }
    source.insert(-1, 7)
    obj copy = {}
    for key, value in source { copy.insert(key, value) }
    expect_eq(copy.contains(:hp), true)
    expect_eq(copy[-1], 7)
    expect_eq(copy == source, true)
}''')
    names.extend([
        '        "reference-named-forwarding",',
        '        "reference-nested-value-copy",',
        '        "reference-receiver-equivalence",',
    ])
    cases.append('''fn smoke_reference_add(int& value, int points = 2) {
    value += points
}

fn smoke_reference_forward(int& value) {
    smoke_reference_add(value = &value)
}

@test "smoke/reference-named-forwarding" {
    list<int> scores = [4, 6]
    int& selected = &scores[1]
    smoke_reference_forward(&selected)
    expect_eq(scores, [4, 8])
}

@test "smoke/reference-nested-value-copy" {
    obj player = { .stats = { .hp = 15 } }
    obj snapshot = player
    int& hp = &player.stats.hp
    smoke_reference_add(&hp, points = 4)
    expect_eq(player.stats.hp, 19)
    expect_eq(snapshot.stats.hp, 15)
}

@test "smoke/reference-receiver-equivalence" {
    obj player = { list<int> .items = [1] }
    list<int>& items = &player.items
    items.push(2)
    list::push(&items, 3)
    expect_eq(player.items, [1, 2, 3])
}''')
    names.extend((
        '        "traversal-live-elements",',
        '        "traversal-detached-source",',
        '        "traversal-mutation-copies",',
    ))
    cases.append('''@test "smoke/traversal-live-elements" {
    list<int> values = [2, 4]
    list<int> visited = []
    for value in values {
        visited.push(value)
        if value == 2 {
            values[1] = 6
        }
    }
    expect_eq(visited, [2, 6])
}

list<list<int>> smoke_routes = [[3, 5]]

fn smoke_select_old_route() -> int {
    smoke_routes = [[9]]
    return 0
}

@test "smoke/traversal-detached-source" {
    int total = 0
    for value in smoke_routes[smoke_select_old_route()] {
        total += value
    }
    expect_eq(total, 8)
    expect_eq(smoke_routes, [[9]])
}

@test "smoke/traversal-mutation-copies" {
    list<int> values = [5, 2, 4]
    list<int> saved = values
    list<int>& live = &values
    live.sort()
    list::erase_at(&live, 1)
    live.insert_at(1, 9)
    expect_eq(values, [2, 9, 5])
    expect_eq(saved, [5, 2, 4])
}''')
    names.extend((
        '        "range-stepped-boundary",',
        '        "slice-independent-nested-values",',
        '        "slice-unicode-reversal",',
        '        "slice-contextual-bound",',
    ))
    cases.append('''@test "smoke/range-stepped-boundary" {
    list<int> visited = []
    for value in 0..=-2_147_483_648 by -2_147_483_648 {
        visited.push(value)
    }
    expect_eq(visited, [0, -2_147_483_648])
    expect_eq(visited, 0..=-2_147_483_648 by -2_147_483_648)
}

@test "smoke/slice-independent-nested-values" {
    list<list<int>> original = [[1], [2], [3]]
    auto selected = original[.. by -2]
    selected[0].push(4)
    expect_eq(selected, [[3, 4], [1]])
    expect_eq(original, [[1], [2], [3]])
}

@test "smoke/slice-unicode-reversal" {
    string source = "A🌟éB"
    expect_eq(source[99..=1 by -1], "Bé🌟")
    expect_eq(source[.. by 2], "Aé")
}

@test "smoke/slice-contextual-bound" {
    list<int> by = [2]
    expect_eq("ABCDE"[..by[0]], "AB")
    expect_eq("ABCDE"[.. by by[0]], "ACE")
}''')
    names.extend((
        '        "qualified-math-composition",',
        '        "qualified-math-named-order",',
        '        "qualified-math-user-name",',
    ))
    cases.append('''@test "smoke/qualified-math-composition" {
    list<int> tiles = 0..=math::abs(-4) by math::div(6, 3)
    expect_eq(tiles, [0, 2, 4])
    expect_eq(math::sqrt(math::pow(tiles[2], 2)), 4.0)
}

int smoke_math_trace = 0

fn record_smoke_math(int digit, int value) -> int {
    smoke_math_trace = smoke_math_trace * 10 + digit
    return value
}

@test "smoke/qualified-math-named-order" {
    int value = math::clamp(high = record_smoke_math(1, 7), x = record_smoke_math(2, 9), low = record_smoke_math(3, 2))
    expect_eq(value, 7)
    expect_eq(smoke_math_trace, 123)
}

fn abs(int x) -> int {
    return x + 1
}

@test "smoke/qualified-math-user-name" {
    expect_eq(abs(-4), -3)
    expect_eq(math::abs(x = -4), 4)
}''')
    names.extend((
        '        "string-escaped-lines-join",',
        '        "string-unicode-find-replace",',
        '        "string-parse-and-format",',
        '        "string-zero-with-wide-exponent",',
    ))
    cases.append(r'''@test "smoke/string-escaped-lines-join" {
    auto lines = " start\r\nend\n".trim().lines()
    expect_eq(typeof(lines) == list<string>, true)
    expect_eq(str::join(lines, " > "), "start > end")
}

@test "smoke/string-unicode-find-replace" {
    string label = "é🚀::exit"
    expect_eq(label.find("::"), 2)
    expect_eq(label.replace(needle = "::", replacement = "/"), "é🚀/exit")
}

@test "smoke/string-parse-and-format" {
    obj config = { int .score = 3 }
    expect_eq("+42".try_as_int(&config.score), true)
    expect_eq(str::try_as_int("+42pts", &config.score), false)
    expect_eq(str::format_int(value = config.score, width = 4), "0042")
}

@test "smoke/string-zero-with-wide-exponent" {
    float delay = 2.0
    expect_eq(str::try_as_float("-0e99999999999999999999", &delay), true)
    expect_eq(str::format_float(delay), "-0.00")
}''')
    names.extend((
        '        "list-search-and-set-composition",',
        '        "object-keys-values-and-membership",',
        '        "list-permutation-and-qualified-sort",',
        '        "list-set-nested-snapshot",',
    ))
    cases.append('''@test "smoke/list-search-and-set-composition" {
    list<int> slots = list::fill(2, 3)
    slots[1] = 4
    expect_eq(slots.find_all(2), [0, 2])
    expect_eq(list::count(slots, 4), 1)
    expect_eq(list::union(slots, [1, 4]), [2, 4, 1])
    expect_eq(list::difference(slots, [2]), [4])
}

@test "smoke/object-keys-values-and-membership" {
    obj inventory = { .COIN = false, .count = 2 }
    expect_eq(obj::contains(inventory, :COIN), true)
    expect_eq(inventory.keys().intersect(["COIN"]), ["COIN"])
    expect_eq(obj::values(inventory).count(false), 1)
}

@test "smoke/list-permutation-and-qualified-sort" {
    list<int> scores = [10, 25, 12]
    auto order = list::permsort(scores, descending = true)
    expect_eq(order, [1, 2, 0])
    list::sort(&scores)
    expect_eq(scores, [10, 12, 25])
    expect_eq(order, [1, 2, 0])
}

@test "smoke/list-set-nested-snapshot" {
    list<list<int>> source = [[1, 2], [1, 2]]
    list<list<int>> unique = list::unique(source)
    unique[0][1] = 5
    expect_eq(unique, [[1, 5]])
    expect_eq(source, [[1, 2], [1, 2]])
}''')
    names.extend((
        '        "random-seeded-replay",',
        '        "random-dynamic-sample-contract",',
        '        "random-grid-and-weighted-selection",',
        '        "random-shuffle-value-copy",',
    ))
    cases.append('''@test "smoke/random-seeded-replay" {
    random::srand(91)
    list first = [rand(), rand(-3..4), random::chance(0.5)]
    random::srand(91)
    expect_eq([random::rand(), random::rand(-3..4), random::chance(0.5)], first)
}

@test "smoke/random-dynamic-sample-contract" {
    list<int> typed = [9]
    var pool = typed
    auto picked = random::sample(pool, 2, replacement = true)
    picked.push(false)
    expect_eq(picked, [9, 9, false])
    expect_eq(typed, [9])
}

@test "smoke/random-grid-and-weighted-selection" {
    auto cells = grid(height = 2, width = 2)
    int chosen = random::weighted_index([0, 0, 1, 0])
    expect_eq(typeof(cells) == list<list<int>>, true)
    expect_eq(cells[chosen], [0, 1])
}

@test "smoke/random-shuffle-value-copy" {
    list<int> original = [1, 2, 2, 3]
    list<int> deck = original
    random::shuffle(xs = &deck)
    expect_eq(deck.count(2), 2)
    expect_eq(len(deck), 4)
    expect_eq(original, [1, 2, 2, 3])
}''')
    names.extend((
        '        "chrono-fixed-step-duration",',
        '        "chrono-calendar-boundary",',
        '        "chrono-sim-clock-before-ticks",',
    ))
    cases.append('''@test "smoke/chrono-fixed-step-duration" {
    const float second = dt * 60
    expect_eq(typeof(dt) == float, true)
    expect_eq(math::abs(second - 1.0) < 0.00001, true)
}

@test "smoke/chrono-calendar-boundary" {
    obj leap = chrono::date(day = 29, month = 2, year = 2000)
    expect_eq(leap, { .year = 2000, .month = 2, .day = 29 })
}

@test "smoke/chrono-sim-clock-before-ticks" {
    expect_eq(chrono::ticks(), 0)
    expect_eq(chrono::elapsed(), 0.0)
    expect_eq(chrono::monotonic() >= 0.0, true)
}''')
    fixture.write_text("\n\n".join(cases) + "\n", encoding="utf-8")
    suite_dir = work / "src/testing/lang"
    (suite_dir / "smoke.c3").write_text(
        'module punk::testing::lang;\n\nfn SuiteResult run_smoke_suite() {\n'
        '    String[*] cases = {\n' + "\n".join(names) + '\n    };\n'
        '    return run_suite("smoke", &cases);\n}\n',
        encoding="utf-8",
    )
    runner = suite_dir / "langtest.c3"
    source = runner.read_text(encoding="utf-8")
    anchor = "    LanguageSuite[*] suites = {\n"
    if source.count(anchor) != 1:
        raise ValueError("Language suite registry changed. Update the smoke staging rule.")
    runner.write_text(
        source.replace(anchor, anchor + "        &run_smoke_suite,\n"), encoding="utf-8"
    )


def compact_language_output(output):
    details, summary, in_diagnostic, in_summary = [], [], False, False
    for line in output.splitlines():
        if line == "Language test summary":
            in_summary = True
        if in_summary:
            summary.append(line)
        elif line == "[DIAGNOSTICS]":
            in_diagnostic = True
            details.append(line)
        elif line.startswith("[INFO]"):
            in_diagnostic = False
        elif in_diagnostic or line.startswith(("Failed Case:", "Expected ", "ERROR")):
            details.append(line)
    return "\n".join(details + summary)


def run(name, command, work, options):
    print(f"== {name} ==", flush=True)
    try:
        result = subprocess.run(
            command, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            encoding="utf-8", errors="replace", timeout=options.timeout, check=False,
        )
    except subprocess.TimeoutExpired as error:
        output = (error.stdout or b"").decode("utf-8", errors="replace")
        if options.log_dir:
            (options.log_dir / f"{name}.log").write_text(output, encoding="utf-8")
        print("\n".join(output.splitlines()[-30:]))
        print(f"{name} timed out after {options.timeout} seconds.", file=sys.stderr)
        return 124

    if options.log_dir:
        (options.log_dir / f"{name}.log").write_text(result.stdout, encoding="utf-8")
    if options.verbose:
        print(result.stdout.rstrip())
    elif name == "test-lang":
        compact = compact_language_output(result.stdout)
        if result.returncode and ("Language test summary" not in compact or
                                  not compact.startswith(("[DIAGNOSTICS]", "Failed Case:", "Expected ", "ERROR"))):
            print("\n".join(result.stdout.splitlines()[-35:]))
        elif compact:
            print(compact)
        else:
            print("Missing language test summary.", file=sys.stderr)
            return 1
    elif result.returncode or name == "test-symbols":
        print(result.stdout.rstrip())
    return result.returncode



def check_headless_cli(executable, work, timeout):
    print("== headless-cli ==", flush=True)

    def run_game(fixture, ticks, *args):
        return subprocess.run(
            [executable, "run", f"test/lang/chrono-games/{fixture}.punk",
             "--headless", "--ticks", str(ticks), *args],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )

    def snapshot(result):
        if result.returncode:
            raise ValueError(result.stderr or "headless run failed without a diagnostic")
        def unique_members(pairs):
            members = dict(pairs)
            if len(members) != len(pairs):
                raise ValueError(f"snapshot contained duplicate keys: {pairs}")
            return members

        return json.loads(result.stdout, object_pairs_hook=unique_members)

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    try:
        for statement, flag in (("stop", "stopped"), ("quit", "quit_requested")):
            for handler, body, completed, expected in (
                ("start", f"@start {{ state = 1; {statement}; state = 99 }}\n"
                          "@update { state = 99 }\n", 0, 1),
                ("update", f"@update {{ state += 1; if state == 3 {{ {statement} }} }}\n", 2, 3),
            ):
                fixture = work / f"{statement}-{handler}.punk"
                fixture.write_text("int state = 0\n" + body + "@draw { state = 99 }\n", encoding="utf-8")
                result = subprocess.run(
                    [executable, "run", str(fixture), "--headless", "--ticks", "5",
                     "--draw", "--inspect", "state"],
                    cwd=work, capture_output=True, text=True, timeout=timeout,
                )
                terminal = snapshot(result)
                require(terminal[flag] and not terminal["restart_pending"]
                        and terminal["stopped"] != terminal["quit_requested"]
                        and terminal["simulation_ticks"] == completed
                        and terminal["state"] == {"state": expected} and terminal["draw"] == [],
                        f"{statement} during {handler} produced {terminal}")

        zero = snapshot(run_game("step_counter", 0, "--inspect", "steps", "--inspect", "draws"))
        require(zero["simulation_ticks"] == 0 and zero["state"] == {"steps": 0, "draws": 0},
                f"zero-tick snapshot was {zero}")
        moving = snapshot(run_game("step_counter", 18, "--inspect", "steps", "--inspect", "draws"))
        require(moving["ticks"] == moving["simulation_ticks"] == 18
                and moving["state"] == {"steps": 18, "draws": 0}, f"fixed-tick snapshot was {moving}")

        # Bare returns exit one callback, not the scheduler or the game.
        early = snapshot(run_game("handler_early_return", 3,
                                  "--input", "1:UP:down", "--input", "2:UP:up",
                                  "--draw",
                                  *(arg for name in ("starts", "updates", "update_tail",
                                                     "loop_visits", "timers", "release_a",
                                                     "release_b", "draws", "items")
                                    for arg in ("--inspect", name))))
        require(early["simulation_ticks"] == 3 and not early["stopped"]
                and not early["quit_requested"] and not early["restart_pending"]
                and early["state"] == {"starts": 1, "updates": 3, "update_tail": 1,
                                       "loop_visits": 1, "timers": 3, "release_a": 1,
                                       "release_b": 1, "draws": 1, "items": [1, 2, 3]},
                f"handler early return produced {early}")

        replay = snapshot(run_game("guarded_patrol", 24, "--input", "8:START:down",
                                   "--input", "9:START:up", "--input", "19:START:down",
                                   "--inspect", "moves", "--inspect", "state"))
        require(replay["state"] == {"moves": 2, "state": ":PLAYING"}, f"input replay was {replay}")
        require(replay["format_version"] == 1 and replay["inputs"] == [
            {"tick": 8, "action": "START", "down": True},
            {"tick": 9, "action": "START", "down": False},
            {"tick": 19, "action": "START", "down": True},
        ], f"recorded inputs were {replay.get('inputs')}")

        flags = ("--seed", "42", "--inspect", "seeded", "--inspect", "state", "--inspect", "updates")
        result = run_game("inspect_state", 3, *flags)
        seeded = snapshot(result)
        require(seeded == snapshot(run_game("inspect_state", 3, *flags)), "seeded snapshots differed")
        changed = snapshot(run_game("inspect_state", 3, "--seed", "43", "--inspect", "seeded"))
        require(seeded["state"]["seeded"] != changed["state"]["seeded"], "CLI seed did not change global draws")
        require("start log" in result.stderr and seeded["state"]["updates"] == 3,
                "game logging did not stay separate from the snapshot")
        draws = ("--inspect", "seeded", "--inspect", "scripted")
        unseeded = [snapshot(run_game("inspect_state", 0, *draws)) for _ in range(3)]
        require(len({run["seed"] for run in unseeded}) > 1
                and len({tuple(run["state"]["seeded"]) for run in unseeded}) > 1,
                "unseeded launches used a fixed seed or stream")
        for run in unseeded:
            require(run == snapshot(run_game("inspect_state", 0, "--seed", str(run["seed"]), *draws)),
                    f"generated seed {run['seed']} could not replay the launch")
        zero_seed = snapshot(run_game("inspect_state", 0, "--seed", "0", *draws))
        require(zero_seed["seed"] == 0
                and zero_seed == snapshot(run_game("inspect_state", 0, "--seed", "0", *draws)),
                "explicit seed zero was not reproducible")
        require(all(run["state"]["scripted"] == zero_seed["state"]["scripted"] for run in unseeded),
                "random::srand did not replace the initial sequence")

        entries = seeded["state"]["state"]["$entries"]
        require(entries == [{"key": 1, "value": "integer"}, {"key": "1", "value": [True, 'é\n"quoted"']}],
                f"mixed-key snapshot was {entries}")

        boundaries = snapshot(run_game("review_snapshot_boundaries", 0,
                                       "--inspect", "reserved", "--inspect", "reserved",
                                       "--inspect", "nonfinite"))
        require(boundaries["state"] == {
            "reserved": {"$entries": [{"key": "$entries", "value": [{"key": 1, "value": "ordinary data"}]}]},
            "nonfinite": None,
        }, f"reserved snapshot key or nonfinite value encoded incorrectly: {boundaries}")

        invalid_input = run_game("inspect_state", 0, "--input", "1:START:down")
        require(invalid_input.returncode == 1 and not invalid_input.stdout
                and "headless inputs must use valid actions and ordered ticks" in invalid_input.stderr
                and "start log" not in invalid_input.stderr,
                f"invalid replay ran initialization: {invalid_input.stderr}")

        full_tick = snapshot(run_game("step_counter", 1, *("--input", "1:START:down") * 256,
                                      "--inspect", "steps"))
        require(full_tick["state"] == {"steps": 1} and len(full_tick["inputs"]) == 256,
                "the maximum per-tick input batch did not replay")

        failures = (
            (run_game("instruction_limit", 1, "--max-instructions", "500"), "headless instruction limit exceeded."),
            (run_game("review_instruction_start", 0, "--max-instructions", "500"), "headless instruction limit exceeded."),
            (run_game("review_snapshot_boundaries", 0, "--inspect", "oversize"),
             "headless snapshot exceeds its size or nesting limit."),
            (run_game("review_snapshot_boundaries", 0, "--inspect", "deep"),
             "headless snapshot exceeds its size or nesting limit."),
            (run_game("inspect_state", 1, *("--input", "1:START:down") * 257),
             "too many headless inputs for one tick."),
            (run_game("runtime_failure", 6), "chrono::date requires a valid Gregorian date"),
            (run_game("step_counter", 1, "--inspect", "missing"), "unknown inspectable global"),
            (run_game("step_counter", 3, "--input", "3:START:down", "--input", "2:START:up"),
             "headless inputs must use valid actions and ordered ticks"),
        )
        for failed, diagnostic in failures:
            require(failed.returncode == 1 and not failed.stdout and diagnostic in failed.stderr,
                    f"expected {diagnostic!r}, got exit {failed.returncode}: {failed.stderr}")
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Headless CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Headless CLI tests passed.")
    return 0



def check_audio_cli(executable, work, timeout):
    print("== audio-cli ==", flush=True)
    fixture = work / "test/audio_probe.punk"

    def run_probe(source, *options):
        fixture.write_text(source, encoding="utf-8")
        return subprocess.run(
            [executable, "run", str(fixture), "--headless", "--ticks", "0", *options],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )

    try:
        result = run_probe(
            'int pickup = audio::load("../examples/games/snake/pickup.ogg")\n'
            'int dead = audio::load("../examples/games/snake/dead.ogg")\n'
            'int cached = audio::load("../examples/games/snake/pickup.ogg")\n'
            '@start { audio::play(pickup); audio::play(dead) }\n',
            "--inspect", "pickup", "--inspect", "dead", "--inspect", "cached",
        )
        if result.returncode or json.loads(result.stdout)["state"] != {
            "pickup": 0, "dead": 1, "cached": 0,
        }:
            raise ValueError(f"loading and playing cached Ogg clips failed: {result.stderr}")

        for source, diagnostic, options in (
            ('@start { audio::load("missing.ogg") }', "could not open audio clip.", ()),
            ('@start { audio::load("audio_probe.punk") }', "could not decode Ogg Vorbis clip", ()),
            ("@start { audio::play(-1) }", "audio clip handle is not loaded.", ()),
            ("@draw { audio::play(0) }", "audio commands require a game", ("--draw",)),
        ):
            result = run_probe(source + "\n", *options)
            if result.returncode != 1 or diagnostic not in result.stderr:
                raise ValueError(f"{source}: expected {diagnostic!r}, got {result.stderr}")
    except (ValueError, OSError, KeyError, subprocess.TimeoutExpired) as error:
        print(f"Audio CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Audio CLI tests passed.")
    return 0


def check_input_drawing_cli(executable, work, timeout):
    print("== input-drawing-cli ==", flush=True)

    def run_game(path, ticks=0, *args, draw=False):
        command = [executable, "run", f"{path}.punk", "--headless", "--ticks", str(ticks), *args]
        if draw:
            command.append("--draw")
        return subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)

    def snapshot(path, ticks=0, *args, draw=False):
        result = run_game(path, ticks, *args, draw=draw)
        if result.returncode:
            raise ValueError(result.stderr or f"{path} failed without a diagnostic")
        return json.loads(result.stdout)

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def visible(frame):
        require(frame["draw"][0] == {"op": "clear", "color": 0, "implicit": True}, "missing frame reset")
        return frame["draw"][1:]

    def rectangle(x, y, w, h, color, **options):
        return {"op": "rect", "pos": [x, y], "size": [w, h], "color": color, **options}

    def label(value, x, y, color, align="LEFT"):
        return {"op": "text", "pos": [x, y], "color": color, "align": align, "label": value}

    try:
        title = snapshot("examples/input/start_action", 1, "--inspect", "state")
        play = snapshot("examples/input/start_action", 1, "--inspect", "state", "--input", "1:START:down")
        require(title["state"] == {"state": ":TITLE"} and play["state"] == {"state": ":PLAYING"},
                f"start action produced {title} and {play}")

        pause = snapshot("examples/input/pause", 6, "--inspect", "steps", "--inspect", "state",
                         "--input", "2:START:down", "--input", "3:START:up", "--input", "5:START:down")
        require(pause["state"] == {"steps": 3, "state": ":PLAYING"}, f"pause replay produced {pause}")

        movement = snapshot("examples/input/directional_movement", 4, "--inspect", "x", "--inspect", "y",
                            "--input", "1:RIGHT:down", "--input", "3:RIGHT:up",
                            "--input", "3:UP:down", "--input", "4:UP:up", draw=True)
        require(movement["state"] == {"x": 42, "y": 39}
                and visible(movement)[-1] == rectangle(42, 39, 8, 8, 14), f"movement produced {movement}")

        focus = snapshot("test/lang/input-games/focus_and_edges", 5,
                         "--inspect", "directions", "--inspect", "presses", "--inspect", "releases",
                         "--input", "1:RIGHT:down", "--input", "1:LEFT:down", "--input", "2:LEFT:up",
                         "--input", "3:FOCUS:lost", "--input", "4:RIGHT:down", "--input", "4:UP:down",
                         "--input", "5:RIGHT:up")
        require(focus["state"] == {"directions": [[0, 0], [1, 0], [0, 0], [1, 0], [0, -1]],
                                    "presses": 2, "releases": 1}, f"focus and key arbitration produced {focus}")

        devices = snapshot("examples/input/pointer_and_pad", 4, "--inspect", "clicks", "--inspect", "confirmations",
                           "--inspect", "releases", "--inspect", "cursor_x", "--inspect", "hover",
                           "--input", "1:POINTER:40:20", "--input", "1:MOUSE_LEFT:down",
                           "--input", "1:PAD:connect", "--input", "1:AXIS:0.5:0",
                           "--input", "1:START:down", "--input", "2:MOUSE_LEFT:up",
                           "--input", "2:PAD:START:down", "--input", "3:POINTER:320:20",
                           "--input", "3:MOUSE_LEFT:down", "--input", "3:START:up",
                           "--input", "4:PAD:disconnect", draw=True)
        require(devices["state"] == {"clicks": 1, "confirmations": 1, "releases": 1,
                                     "cursor_x": 161.5, "hover": False}, f"mixed device replay produced {devices}")
        require(devices["inputs"][0] == {"tick": 1, "kind": "POINTER", "x": 40, "y": 20}
                and not any(cmd["op"] == "pixel" for cmd in visible(devices)),
                f"pointer coordinates or letterbox rejection were lost: {devices}")

        # Multiple listeners must see the same release edge. Distinct input
        # transitions in a single tick must also remain visible to polling.
        event_names = (
            "up_pressed_a", "up_pressed_b", "up_released_a", "up_released_b",
            "down_pressed", "down_released", "left_pressed", "left_released",
            "right_pressed", "right_released", "poll_up_pressed", "poll_up_released",
            "poll_down_pressed", "poll_down_released", "poll_left_pressed",
            "poll_left_released", "poll_right_pressed", "poll_right_released", "updates",
        )
        events = snapshot("test/lang/input-games/input_event_dispatch", 7,
                          *(value for name in event_names for value in ("--inspect", name)),
                          "--input", "1:UP:down", "--input", "1:DOWN:down",
                          "--input", "2:UP:up", "--input", "2:DOWN:up",
                          "--input", "3:LEFT:down", "--input", "3:RIGHT:down",
                          "--input", "4:LEFT:up", "--input", "4:RIGHT:up",
                          "--input", "5:UP:down", "--input", "6:UP:up")
        expected_events = {name: (7 if name == "updates" else
                                  2 if name.startswith(("up_", "poll_up_")) else 1)
                           for name in event_names}
        require(events["state"] == expected_events,
                f"input event handler fanout or polling differed: {events['state']} != {expected_events}")

        clear = {"op": "clear", "color": 0}
        require(visible(snapshot("examples/drawing/primitive_marker", draw=True)) ==
                [clear, rectangle(20, 30, 8, 8, 14), label("FIXED RED MARKER", 160, 145, 7, "CENTER")], "primitive marker commands differed")
        require(visible(snapshot("examples/drawing/rectangle_player", draw=True)) ==
                [rectangle(30, 40, 8, 6, 14), label("RECTANGLE FROM POSITION AND SIZE", 160, 145, 7, "CENTER")], "rectangle position or extent differed")
        require(visible(snapshot("examples/drawing/hazard_map", draw=True)) ==
                [clear, *(rectangle(x, 32, 6, 6, 14) for x in (16, 40, 64)),
                 label("ONE RECTANGLE PER HAZARD", 160, 145, 7, "CENTER")], "hazard traversal order differed")
        require(visible(snapshot("examples/drawing/layered_rectangles", draw=True)) ==
                [clear, rectangle(20, 20, 30, 20, 7), rectangle(25, 25, 10, 30, 14),
                 label("RED DRAWS OVER WHITE", 160, 145, 7, "CENTER"),
                 rectangle(25, 25, 30, 10, 52, alpha=0.5),
                 label("50% BLUE OVER RED, WHITE, AND BLACK", 160, 160, 7, "CENTER")], "layer order differed")
        score = snapshot("examples/drawing/score_display", 0, "--inspect", "score", draw=True)
        require(score["state"] == {"score": 120} and visible(score) ==
                [clear, label("SCORE 120", 4, 4, 7), label("YOU WIN", 160, 72, 14, "CENTER")],
                f"score or alignment differed: {score}")
        require(visible(snapshot("test/lang/drawing-games/multiline_text", draw=True)) ==
                [label("ONE\nTWO", 160, 10, 7, "RIGHT"), label("NEXT", 160, 44, 14, "CENTER")],
                "multiline text or text alignment differed")

        toggled = snapshot("examples/drawing/input_and_drawing", 1, "--input", "1:START:down", "--inspect", "x", draw=True)
        no_draw = snapshot("examples/drawing/input_and_drawing", 1, "--input", "1:START:down", "--inspect", "x")
        require(toggled["state"] == no_draw["state"] == {"x": 80}
                and rectangle(80, 40, 8, 8, 14) in visible(toggled), "draw changed input-driven state")

        motion_cases = [
            (0, (), 0, 1, 0, 0),
            (7, ("1:RIGHT:down",), 2, 1, 16, 0),
            (7, ("1:LEFT:down",), 2, -1, 16, 12),
            (3, ("1:LEFT:down", "2:LEFT:up"), 0, -1, 0, 12),
            (4, ("1:LEFT:down", "3:LEFT:up", "3:RIGHT:down"), 1, 1, 8, 0),
            (18, ("1:LEFT:down",), 1, -1, 8, 12),
        ]
        for ticks, inputs, frame, facing, src_x, src_y in motion_cases:
            replay = [value for event in inputs for value in ("--input", event)]
            walk = snapshot("examples/drawing/sprite_walk", ticks, "--inspect", "frame",
                            "--inspect", "facing", *replay, draw=True)
            sprite = visible(walk)[-1]
            require(walk["state"] == {"frame": frame, "facing": facing}
                    and sprite["src"] == [src_x, src_y, 8, 12] and not sprite["flip_x"],
                    f"walking sprite used the wrong frame: {walk}")

        alpha = visible(snapshot("test/lang/drawing-games/alpha_and_circle_smoke", draw=True))
        require([(cmd["op"], cmd.get("alpha")) for cmd in alpha] ==
                [("clear", None), ("pixel", 0.5), ("line", 0.25), ("rect", None),
                 ("circle", 0.5), ("circle", None), ("circle", None), ("circle", None),
                 ("circle", None), ("text", 0.5), ("text", None), ("sprite", 0.5), ("sprite", None)],
                f"opacity defaults, transparent no-ops, or alpha modifiers differed: {alpha}")
        require(alpha[9]["align"] == "LEFT" and alpha[11]["src"] == [16, 0, 8, 12],
                f"opacity disturbed optional alignment or sprite frame binding: {alpha}")

        atlas = visible(snapshot("test/lang/drawing-games/sprite_atlas_rows_smoke", draw=True))
        require([cmd["src"] for cmd in atlas[1:]] ==
                [[x, y, 8, 12] for y in (0, 12) for x in (0, 8, 16, 24)],
                f"sprite frames must traverse both atlas rows in order: {atlas}")

        whole = visible(snapshot("test/lang/drawing-games/sprite_whole_image", draw=True))
        require([(cmd["src"], cmd.get("size"), cmd["color"]) for cmd in whole] == [
            ([0, 0, 32, 24], None, 7),
            ([0, 0, 32, 24], None, 14),
            ([16, 12, 8, 12], [16, 6], 7),
            ([0, 0, 32, 24], [12.5, 10], 7),
        ], f"sprite source rectangles, destination sizes, or palette colors differed: {whole}")

        sprite_probe = work / "sprite_probe.punk"
        for size in ("frame_width = 8", "frame_height = 12"):
            sprite_probe.write_text(
                f'int atlas = sprite::load("examples/drawing/walk.png", {size})\n',
                encoding="utf-8",
            )
            failed = run_game("sprite_probe")
            require(failed.returncode == 1 and
                    "sprite frame_width and frame_height must be provided together." in failed.stderr,
                    f"{size}: expected paired dimensions, got {failed.stderr}")

        for size, diagnostic in (
            ("width = 8", "sprite width and height must be provided together."),
            ("height = 12", "sprite width and height must be provided together."),
            ("width = -1, height = 12", "sprite dimensions must be finite and nonnegative."),
            ("width = 8, height = math::exp(1000.0)", "sprite dimensions must be finite and nonnegative."),
        ):
            sprite_probe.write_text(
                'int atlas = sprite::load("examples/drawing/walk.png")\n'
                f'@draw {{ sprite::draw(atlas, [0, 0], {size}) }}\n',
                encoding="utf-8",
            )
            failed = run_game("sprite_probe", draw=True)
            require(failed.returncode == 1 and diagnostic in failed.stderr,
                    f"{size}: expected {diagnostic!r}, got {failed.stderr}")

        sprite_probe.write_text(
            'int atlas = sprite::load("examples/drawing/walk.png")\n'
            '@draw { sprite::draw(atlas, [0, 0], frame = 1) }\n',
            encoding="utf-8",
        )
        failed = run_game("sprite_probe", draw=True)
        require(failed.returncode == 1 and "sprite frame index is out of range." in failed.stderr,
                f"filename-only load should have one frame: {failed.stderr}")

        for source, parameter in (
            ("fn points(int bonus = 1) {}\n@start { points(2) }", "bonus"),
            ('@draw { text("x", 0, 0, WHITE, :CENTER) }', "align"),
            ("@draw { sprite::draw(0, [0, 0], 0) }", "frame"),
        ):
            sprite_probe.write_text(source + "\n", encoding="utf-8")
            failed = run_game("sprite_probe", draw=True)
            require(failed.returncode == 1 and
                    f"optional parameter `{parameter}` must be passed by name." in failed.stderr,
                    f"{source}: expected a named argument diagnostic, got {failed.stderr}")

        blend_probe = work / "blend_probe.punk"
        blend_probe.write_text(
            'int atlas = sprite::load("examples/drawing/walk.png")\n'
            '@draw {\n'
            '    clear(INK, mode = :SCREEN)\n'
            '    pixel([0, 0], RED, mode = :DARKEN)\n'
            '    line([1, 0], [4, 0], GREEN, mode = :ADDITION)\n'
            '    rectangle([0, 2], [5, 5], WHITE, mode = :MULTIPLY)\n'
            '    circle([10, 10], 2, BLUE, mode = :EXCLUSION)\n'
            '    text("blend", 0, 12, WHITE, mode = :SOFT_LIGHT)\n'
            '    sprite::draw(atlas, [20, 20], frame = 0, mode = :LUMINOSITY)\n'
            '    pixel([9, 9], WHITE, mode = :NORMAL)\n'
            '}\n', encoding="utf-8",
        )
        blended = visible(snapshot("blend_probe", draw=True))
        require([(cmd["op"], cmd.get("mode")) for cmd in blended] == [
            ("clear", "SCREEN"), ("pixel", "DARKEN"), ("line", "ADDITION"),
            ("rect", "MULTIPLY"), ("circle", "EXCLUSION"), ("text", "SOFT_LIGHT"),
            ("sprite", "LUMINOSITY"), ("pixel", None),
        ], f"blend modes were bound incorrectly: {blended}")
        blend_probe.write_text('@draw { clear(WHITE, mode = :NO_SUCH_MODE) }\n', encoding="utf-8")
        failed = run_game("blend_probe", draw=True)
        require(failed.returncode == 1 and "unknown drawing blend mode." in failed.stderr,
                f"invalid blend mode was accepted: {failed.stderr}")

        commands = visible(snapshot("examples/drawing/primitive_gallery", draw=True))
        require([cmd["op"] for cmd in commands] ==
                ["clear", "text", "text", "line", "rect", "circle", "pixel", "text", "text", "text"],
                f"primitive gallery commands differed: {commands}")
        blank = visible(snapshot("test/lang/drawing-games/transparent_and_zero_extent", draw=True))
        require(blank == [{"op": "clear", "color": 63}, {"op": "circle", "pos": [3, 3], "radius": 0, "color": 14}],
                f"transparent or zero-area commands differed: {blank}")
        exact = visible(snapshot("test/lang/drawing-games/text_buffer_exact_capacity", draw=True))
        require([cmd["label"] for cmd in exact] == ["A", "B" * 65535],
                "text exactly filling the draw buffer overwrote an earlier label")

        vectors = visible(snapshot("test/lang/drawing-games/vector_coordinates", draw=True))
        require(vectors[:5] == [
            rectangle(23, 51, 8, 8, 14),
            rectangle(40, 50, 8, 8, 7),
            {"op": "pixel", "pos": [2, 3], "color": 14},
            {"op": "line", "from": [7, 27], "to": [60.5, 30.25], "color": 7},
            {"op": "circle", "pos": [60.5, 30.25], "radius": 3, "color": 14},
        ] and len(vectors) == 6 and vectors[5]["op"] == "sprite"
                and vectors[5]["pos"] == [15, 35] and vectors[5]["src"] == [16, 0, 8, 12],
                f"vector coordinates or mixed list/vector drawing differed: {vectors}")

        no_frame = snapshot("test/lang/drawing-games/invalid_color")
        require("draw" not in no_frame, "headless execution drew without an explicit draw request")
        cases = {
            "negative_rect": "rectangle extents cannot be negative.",
            "invalid_color": "palette color is out of range.",
            "invalid_pair": "drawing coordinates must be a pair of finite numbers.",
            "nonfinite_pair": "drawing coordinates must be a pair of finite numbers.",
            "invalid_vector_pair": "drawing coordinates must be a pair of finite numbers.",
            "nonfinite_vector_pair": "drawing coordinates must be a pair of finite numbers.",
            "negative_radius": "circle radius cannot be negative.",
            "invalid_align": "text alignment must be :LEFT, :CENTER, or :RIGHT.",
            "missing_sprite": "could not open sprite atlas.",
            "malformed_sprite": "sprite atlas PNG has an invalid size.",
            "misaligned_atlas": "sprite frame dimensions must divide the atlas dimensions.",
            "bad_frame": "sprite frame index is out of range.",
            "bad_atlas_handle": "sprite atlas handle is not loaded.",
            "load_during_draw": "sprite loading requires a game and may not run during draw.",
            "text_limit": "draw text buffer is full.",
            "queue_limit": "draw command queue is full.",
        }
        for game, diagnostic in cases.items():
            failed = run_game(f"test/lang/drawing-games/{game}", draw=True)
            require(failed.returncode == 1 and not failed.stdout and diagnostic in failed.stderr,
                    f"{game}: expected {diagnostic!r}, got {failed.returncode}: {failed.stderr}")
        alpha_errors = [
            ("pixel([0, 0], WHITE, alpha = -0.01)", "drawing alpha must be a finite number between 0 and 1."),
            ("rectangle([0, 0], [4, 4], WHITE, alpha = 255)", "drawing alpha must be a finite number between 0 and 1."),
            ("line([0, 0], [4, 4], WHITE, alpha = 1.0 / zero)", "drawing alpha must be a finite number between 0 and 1."),
            ("circle([0, 0], 4, WHITE, alpha = zero / zero)", "drawing alpha must be a finite number between 0 and 1."),
            ('text("A", 0, 0, WHITE, alpha = "half")', "expected argument type `float`."),
            ("pixel([0, 0], WHITE, alpha = true)", "expected argument type `float`."),
            ("rectangle([0, 0], [4, 4], WHITE, alpha = 1, alpha = 0)",
             "parameter `alpha` of function `rectangle` already has an argument."),
            ("pixel([0, 0], WHITE, opacity = 0.5)", "function `pixel` has no parameter named `opacity`."),
        ]
        invalid_alpha = work / "invalid_alpha.punk"
        for expression, diagnostic in alpha_errors:
            invalid_alpha.write_text(f"float zero = 0.0\n@draw {{\n    {expression}\n}}\n", encoding="utf-8")
            failed = run_game("invalid_alpha", draw=True)
            require(failed.returncode == 1 and not failed.stdout and diagnostic in failed.stderr,
                    f"{expression}: expected {diagnostic!r}, got {failed.returncode}: {failed.stderr}")
        outside = run_game("test/lang/drawing-games/outside_draw", 1)
        require(outside.returncode == 1 and not outside.stdout
                and "drawing commands may only run during draw." in outside.stderr,
                "drawing during a simulation update was accepted")

        invalid = run_game("examples/input/pointer_and_pad", 1, "--input", "1:AXIS:1.01:0")
        require(invalid.returncode == 2 and not invalid.stdout, "out-of-range replay axis was accepted")
    except (ValueError, KeyError, IndexError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Input/drawing CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Input and drawing CLI tests passed.")
    return 0



def check_math_cli(executable, work, timeout):
    print("== math-cli ==", flush=True)

    def run_game(path, ticks, options=(), draw=False, inspect=()):
        command = [executable, "run", f"{path}.punk", "--headless", "--ticks", str(ticks), *options]
        for name in inspect:
            command.extend(("--inspect", name))
        if draw:
            command.append("--draw")
        return subprocess.run(command, cwd=work, text=True, capture_output=True, timeout=timeout)

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def demo(name, ticks, *options, inspect):
        result = run_game(f"examples/math/{name}", ticks, options, draw=True, inspect=inspect)
        require(result.returncode == 0, f"{name}: {result.stderr}")
        frame = json.loads(result.stdout)
        require(frame["simulation_ticks"] == ticks, f"{name}: incorrect tick count")
        require(any(command["op"] == "text" for command in frame["draw"]),
                f"{name}: missing on-screen instructions")
        return frame["state"], frame["draw"]

    def close(actual, expected):
        return math.isclose(actual, expected, rel_tol=0.0, abs_tol=0.0002)

    try:
        fields = ("heading", "tip_x", "tip_y")
        down, commands = demo("orbit_dial", 18, "--input", "1:RIGHT:down", inspect=fields)
        require(down["heading"] == 90 and close(down["tip_x"], 166) and close(down["tip_y"], 146)
                and any(cmd["op"] == "line" and close(cmd["to"][1], 146) for cmd in commands),
                f"90-degree orbit or rendered dial differed: {down}")
        reverse, _ = demo("orbit_dial", 1, "--input", "1:LEFT:down", inspect=fields)
        require(reverse["heading"] == 355 and reverse["tip_x"] > 166 and reverse["tip_y"] < 98,
                f"counterclockwise wrap differed: {reverse}")
        reset, _ = demo("orbit_dial", 8, "--input", "1:LEFT:down", "--input", "7:LEFT:up",
                        "--input", "8:START:down", inspect=fields)
        require(reset == {"heading": 0, "tip_x": 214, "tip_y": 98}, f"orbit reset differed: {reset}")

        fields = ("page", "elapsed_ticks", "marker_x")
        quarter_factors = [
            ("QUADRATIC", (0.0625, 0.4375, 0.125)),
            ("CUBIC", (0.015625, 0.578125, 0.0625)),
            ("QUARTIC", (0.00390625, 0.68359375, 0.03125)),
            ("QUINTIC", (0.0009765625, 0.7626953125, 0.015625)),
            ("SINE", (0.0761204675, 0.3826834324, 0.1464466094)),
            ("EXPONENTIAL", (0.0055242717, 0.8232233047, 0.015625)),
            ("CIRCULAR", (0.0317541634, 0.6614378278, 0.0669872981)),
            ("BACK", (-0.0641365625, 0.8174096875, -0.09968184375)),
            ("ELASTIC", (-0.0055242717, 0.9116116524, 0.0119694444)),
            ("BOUNCE", (0.02734375, 0.47265625, 0.1171875)),
            ("SMOOTHING", (0.15625, 0.103515625)),
        ]

        def check_race(ticks, replay, page, elapsed, factors):
            state, commands = demo("easing_race", ticks, *replay, inspect=fields)
            family = quarter_factors[page][0]
            markers = [cmd["pos"][0] for cmd in commands if cmd["op"] == "circle"]
            positions = [90 + 158 * value for value in factors]
            require(state["page"] == page and state["elapsed_ticks"] == elapsed
                    and any(cmd.get("label") == f"EASING RACE / {family}" for cmd in commands)
                    and len(markers) == len(positions) == len(state["marker_x"])
                    and all(close(actual, expected) and close(saved, expected)
                            for actual, saved, expected in zip(markers, state["marker_x"], positions)),
                    f"{family} at tick {ticks}: {state}, draw markers {markers}")

        for page, (_, factors) in enumerate(quarter_factors):
            replay = tuple(value for i in range(page) for value in (
                "--input", f"{2 * i + 1}:RIGHT:down", "--input", f"{2 * i + 2}:RIGHT:up"))
            check_race(max(1, 2 * page - 1) + 14, replay, page, 15, (0.25, *factors))

        check_race(15, ("--input", "1:LEFT:down"), 10, 15, (0.25, 0.15625, 0.103515625))
        check_race(17, ("--input", "1:LEFT:down", "--input", "2:LEFT:up", "--input", "3:RIGHT:down"),
                   0, 15, (0.25, *quarter_factors[0][1]))
        check_race(95, ("--input", "80:START:down"), 0, 16,
                   (16 / 60, (16 / 60)**2, 1 - (1 - 16 / 60)**2, 2 * (16 / 60)**2))
        check_race(90, (), 0, 60, (1, 1, 1, 1))

        def check_graph(ticks, events, family, curve, elapsed, value, playing, title):
            replay = tuple(arg for event in events for arg in ("--input", event))
            state, commands = demo("easing_graph", ticks, *replay,
                                   inspect=("family", "curve", "elapsed_ticks", "playing"))
            markers = [cmd["pos"] for cmd in commands if cmd["op"] == "circle"]
            expected = (52 + 2 * elapsed, 122 - 52 * value)
            require(state == {"family": family, "curve": curve, "elapsed_ticks": elapsed,
                              "playing": playing}
                    and any(cmd.get("label") == title for cmd in commands)
                    and len(markers) == 1
                    and all(close(actual, wanted) for actual, wanted in zip(markers[0], expected)),
                    f"easing graph at tick {ticks}: {state}, marker {markers}, expected {expected}")
            return commands

        check_graph(20, (), 0, 0, 0, 0, False, "LINEAR")
        check_graph(1, ("1:START:down",), 0, 0, 0, 0, True, "LINEAR")
        check_graph(61, ("1:START:down",), 0, 0, 60, 0.5, True, "LINEAR")
        check_graph(121, ("1:START:down",), 0, 0, 120, 1, False, "LINEAR")
        check_graph(145, ("1:START:down",), 0, 0, 120, 1, False, "LINEAR")
        check_graph(140, ("1:START:down", "2:START:up", "140:START:down"), 0, 0, 0, 0, True, "LINEAR")
        check_graph(33, ("1:RIGHT:down", "2:DOWN:down", "3:START:down"),
                    1, 1, 30, 0.4375, True, "QUADRATIC / OUT")
        check_graph(33, ("1:RIGHT:down", "2:UP:down", "3:START:down"),
                    1, 2, 30, 0.125, True, "QUADRATIC / IN-OUT")
        check_graph(33, ("1:LEFT:down", "2:DOWN:down", "3:START:down"),
                    11, 1, 30, 0.103515625, True, "SMOOTHING / SMOOTHERSTEP")
        check_graph(20, ("1:START:down", "20:RIGHT:down"), 1, 0, 0, 0, False, "QUADRATIC / IN")

        # Verify that each family draws all of its curve segments.
        for page, (family_name, _) in enumerate(quarter_factors, start=1):
            events = tuple(event for i in range(page) for event in (
                f"{2 * i + 1}:RIGHT:down", f"{2 * i + 2}:RIGHT:up"))
            count = 2 if family_name == "SMOOTHING" else 3
            suffix = "SMOOTHSTEP" if count == 2 else "IN"
            graph = check_graph(2 * page, events, page, 0, 0, 0, False, f"{family_name} / {suffix}")
            segments = [cmd for cmd in graph if cmd["op"] == "line"
                        and close(cmd["to"][0] - cmd["from"][0], 3)]
            require(len(segments) == 80 * count, f"{family_name}: incomplete graph")
            if family_name == "BACK":
                require(any(cmd["to"][1] > 122 for cmd in segments)
                        and any(cmd["to"][1] < 70 for cmd in segments),
                        "back graph clipped anticipation or overshoot")
            if family_name == "ELASTIC":
                check_graph(2 * page + 14, (*events, f"{2 * page + 1}:DOWN:down",
                                          f"{2 * page + 2}:START:down"),
                            page, 1, 12, 1.25, True, "ELASTIC / OUT")

        fields = ("x", "y", "target_x", "target_y", "distance")
        diagonal, _ = demo("target_chase", 1, "--input", "1:RIGHT:down", "--input", "1:UP:down",
                           inspect=fields)
        require(diagonal["target_x"] == 99 and diagonal["target_y"] == 97
                and close(diagonal["x"], 96 + math.sqrt(2)) and close(diagonal["y"], 100 - math.sqrt(2))
                and close(diagonal["distance"], math.sqrt(18) - 2), f"diagonal pursuit differed: {diagonal}")
        arrived, _ = demo("target_chase", 24, "--input", "1:RIGHT:down", "--input", "13:RIGHT:up",
                          inspect=fields)
        require(arrived == {"x": 132, "y": 100, "target_x": 132, "target_y": 100, "distance": 0},
                f"arrival overshot or drifted at coincidence: {arrived}")
        bounded, _ = demo("target_chase", 200, "--input", "1:RIGHT:down", "--input", "1:UP:down",
                          inspect=fields)
        require(bounded == {"x": 310, "y": 57, "target_x": 310, "target_y": 57, "distance": 0},
                f"target or follower escaped the playfield: {bounded}")

        for ticks, expected in ((60, 0.5), (120, 0.25)):
            decay, commands = demo("signal_decay", ticks, inspect=("signal",))
            bars = [cmd["size"][0] for cmd in commands if cmd["op"] == "rect"]
            require(close(decay["signal"], expected) and len(bars) == 2 and close(bars[1], 240 * expected),
                    f"half-life or meter width at tick {ticks}: {decay}, render widths {bars}")
        recharged, _ = demo("signal_decay", 121, "--input", "121:START:down", inspect=("signal",))
        require(close(recharged["signal"], 2 ** (-1 / 60)), f"signal did not recharge: {recharged}")

        require(run_game("test/lang/math-games/update_domain_error", 2).returncode == 0,
                "square-root fault occurred before the invalid update")
        require(run_game("test/lang/math-games/draw_domain_error", 1).returncode == 0,
                "logarithm ran without a draw request")
        require(run_game("test/lang/math-games/easing_draw_error", 2, draw=True).returncode == 0,
                "easing rejected the exact final endpoint")
        require(run_game("test/lang/math-games/easing_draw_error", 3).returncode == 0,
                "easing ran without a draw request")
        for name, ticks, draw, diagnostic in (
            ("easing_draw_error", 3, True, "easing progress must be finite and between 0 and 1."),
            ("update_domain_error", 3, False, "sqrt requires a nonnegative value."),
            ("draw_domain_error", 1, True, "log requires a positive value."),
        ):
            failure = run_game(f"test/lang/math-games/{name}", ticks, draw=draw)
            require(failure.returncode == 1 and not failure.stdout and diagnostic in failure.stderr,
                    f"{name}: expected {diagnostic!r}, got exit {failure.returncode}: {failure.stderr}")
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Math CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Math CLI tests passed.")
    return 0


def check_vectors_cli(executable, work, timeout):
    print("== vectors-cli ==", flush=True)

    def run(path, ticks, events=(), fields=(), draw=False):
        command = [executable, "run", f"{path}.punk", "--headless", "--ticks", str(ticks)]
        for event in events:
            command.extend(("--input", event))
        for field in fields:
            command.extend(("--inspect", field))
        if draw:
            command.append("--draw")
        return subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def demo(name, ticks, events, fields):
        result = run(f"examples/vectors/{name}", ticks, events, fields, draw=True)
        require(result.returncode == 0, f"{name}: {result.stderr}")
        frame = json.loads(result.stdout)
        require(frame["simulation_ticks"] == ticks and any(cmd["op"] == "text" for cmd in frame["draw"]),
                f"{name}: missing expected tick count or on-screen text")
        return frame["state"], frame["draw"]

    def close(actual, expected):
        return math.isclose(actual, expected, rel_tol=0.0, abs_tol=0.001)

    try:
        fields = ("position", "movement", "speed")
        cardinal, _ = demo("normalized_drive", 30, ("1:RIGHT:down",), fields)
        diagonal, commands = demo("normalized_drive", 30, ("1:RIGHT:down", "1:DOWN:down"), fields)
        require(cardinal == {"position": [205, 100], "movement": [90, 0], "speed": 90},
                f"cardinal movement differed: {cardinal}")
        require(close(diagonal["speed"], 90)
                and all(close(a, b) for a, b in zip(diagonal["position"], (160 + 45 / math.sqrt(2),
                                                                           100 + 45 / math.sqrt(2))))
                and any(cmd["op"] == "circle" and cmd["pos"] == diagonal["position"] for cmd in commands),
                f"diagonal normalization or rendered position differed: {diagonal}")
        reset, _ = demo("normalized_drive", 12,
                        ("1:RIGHT:down", "11:RIGHT:up", "12:START:down"), fields)
        require(reset == {"position": [160, 100], "movement": [0, 0], "speed": 0},
                f"movement reset differed: {reset}")
        opposing, _ = demo("normalized_drive", 12,
                           ("1:LEFT:down", "1:RIGHT:down", "1:UP:down", "1:DOWN:down"), fields)
        require(opposing == reset, f"opposing directions failed to cancel: {opposing}")
        corner, _ = demo("normalized_drive", 180, ("1:RIGHT:down", "1:DOWN:down"), fields)
        require(corner["position"] == [308, 142] and close(corner["speed"], 90),
                f"diagonal movement failed to clamp to the playfield: {corner}")

        fields = ("position", "closest", "contact")
        outside, _ = demo("segment_contact", 7, ("1:DOWN:down",), fields)
        contact, commands = demo("segment_contact", 8, ("1:DOWN:down",), fields)
        require(outside["contact"] is False
                and contact == {"position": [155, 91], "closest": [155, 103], "contact": True}
                and any(cmd.get("label") == "CONTACT" for cmd in commands),
                f"exact contact rule differed: {outside}, {contact}")
        beyond, _ = demo("segment_contact", 40, ("1:LEFT:down",), fields)
        require(beyond["closest"] == [80, 103] and beyond["contact"] is False,
                f"projection failed to clamp to the endpoint: {beyond}")
        beyond_right, _ = demo("segment_contact", 40, ("1:RIGHT:down",), fields)
        require(beyond_right["closest"] == [232, 103] and not beyond_right["contact"],
                f"projection failed to clamp to the opposite endpoint: {beyond_right}")

        fields = ("normal", "swapped")
        normal, _ = demo("cross_product", 0, (), fields)
        swapped, commands = demo("cross_product", 1, ("1:START:down",), fields)
        require(normal == {"normal": [0, 0, 2100], "swapped": False}
                and swapped == {"normal": [0, 0, -2100], "swapped": True}
                and any(cmd.get("label") == "NORMAL Z -2100" for cmd in commands),
                f"cross product orientation differed: {normal}, {swapped}")
        collinear, _ = demo("cross_product", 15, ("1:UP:down",), fields)
        crossed, _ = demo("cross_product", 16, ("1:UP:down",), fields)
        require(collinear["normal"] == [0, 0, 0] and crossed["normal"] == [0, 0, -140],
                f"cross product failed at the collinear transition: {collinear}, {crossed}")

        path = "test/lang/drawing-games/vector_reference_smoke"
        idle = run(path, 60, fields=("frames", "points"))
        require(idle.returncode == 0 and json.loads(idle.stdout)["state"] ==
                {"frames": 0, "points": [[20, 32], [64, 32]]}, f"vector draw ran early: {idle.stderr}")
        drawn = run(path, 60, fields=("frames", "points"), draw=True)
        require(drawn.returncode == 0, f"vector draw failed: {drawn.stderr}")
        frame = json.loads(drawn.stdout)
        require(frame["state"] == {"frames": 1, "points": [[21, 32], [64, 32]]}
                and any(cmd["op"] == "circle" and cmd["pos"] == [21, 32] for cmd in frame["draw"]),
                f"vector component alias did not reach the rendered state: {frame}")

        before = run("test/lang/vectors-games/overflow", 1, fields=("cursor",))
        require(before.returncode == 0 and json.loads(before.stdout)["state"]["cursor"] == [2147483647, 0],
                "the last representable integer update failed")
        require(run("test/lang/vectors-games/draw_product_error", 1).returncode == 0,
                "the vector draw handler ran without --draw")
        for fixture, ticks, draw, diagnostic in (
            ("overflow", 2, False, "integer vector component is outside the range of int."),
            ("draw_product_error", 1, True, "dot requires equal vector component counts."),
        ):
            result = run(f"test/lang/vectors-games/{fixture}", ticks, draw=draw)
            require(result.returncode == 1 and not result.stdout and diagnostic in result.stderr,
                    f"{fixture}: expected {diagnostic!r}, got {result.returncode}: {result.stderr}")
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Vector CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Vector CLI tests passed.")
    return 0


def check_matrices_cli(executable, work, timeout):
    print("== matrices-cli ==", flush=True)

    def run(path, ticks, *options):
        return subprocess.run(
            [executable, "run", f"{path}.punk", "--headless", "--ticks", str(ticks), *options],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def snapshot(result):
        require(result.returncode == 0, result.stderr)
        return json.loads(result.stdout)

    def multiply(left, right):
        return [[sum(row[k] * column[k] for k in range(3)) for column in zip(*right)] for row in left]

    try:
        games = "test/lang/matrices-games"
        frame = snapshot(run(f"{games}/matrix_playback", 4, "--inspect", "scale",
                             "--inspect", "transformed", "--inspect", "updates", "--draw"))
        expected_scale = {"columns": 2, "rows": 2, "components": [5, 0, 0, 1]}
        require(frame["state"] == {"scale": expected_scale, "transformed": [10, 3], "updates": 4}
                and any(cmd["op"] == "circle" and cmd["pos"] == [20, 23] for cmd in frame["draw"]),
                f"matrix reference update did not reach the transform and draw: {frame}")

        shape_switch = f"{games}/review_shape_switch"
        fields = ("--inspect", "active", "--inspect", "selected", "--draw")
        identity = snapshot(run(shape_switch, 2, *fields))
        switched = snapshot(run(shape_switch, 2, "--input", "2:START:down", *fields))
        require(identity["state"] ==
                {"active": {"columns": 2, "rows": 2, "components": [1, 0, 0, 1]}, "selected": 0}
                and switched["state"] == {"active": [5, 6, 7], "selected": 6}
                and any(cmd["op"] == "circle" and cmd["pos"] == [46, 80] for cmd in switched["draw"]),
                f"shape switch did not update indexing and draw: {switched}")

        aliases = f"{games}/review_reference_switch"
        original = {"columns": 2, "rows": 2, "components": [1, 2, 3, 4]}
        changed = {"columns": 2, "rows": 2, "components": [1, 2, 3, 6]}
        frame = snapshot(run(aliases, 2, "--inspect", "baseline", "--inspect", "world"))
        require(frame["state"] == {"baseline": original, "world": {"gain": changed}},
                f"matrix cell writes modified the original matrix: {frame}")
        stale = run(aliases, 2, "--input", "2:START:down", "--inspect", "world")
        require(stale.returncode == 1 and not stale.stdout
                and "reference target was invalidated by replacement or structural mutation." in stale.stderr
                and "lane = 7.5" in stale.stderr,
                f"matrix member replacement did not invalidate the cell reference: {stale.stderr}")

        values = snapshot(run(f"{games}/review_nonfinite_snapshot", 0, "--inspect", "nested"))
        require(values["state"] == {"nested": {"matrix": {
            "columns": 2, "rows": 2, "components": [None, None, -1, 0],
        }}}, f"nonfinite matrix components did not serialize as JSON null: {values}")

        cube = "examples/matrices/wireframe_cube"
        fields = ("--inspect", "pitch", "--inspect", "yaw", "--inspect", "roll",
                  "--inspect", "orientation", "--inspect", "paused", "--draw")
        spinning = snapshot(run(cube, 24, *fields))
        state = spinning["state"]
        angles = [state[axis] for axis in ("pitch", "yaw", "roll")]
        require(all(math.isclose(angle, speed * 24 / 60, abs_tol=1e-6)
                    for angle, speed in zip(angles, (0.73, 1.07, 0.43))),
                f"three independent cube angles expected: {angles}")
        x, y, z = angles
        cx, sx = math.cos(x), math.sin(x)
        cy, sy = math.cos(y), math.sin(y)
        cz, sz = math.cos(z), math.sin(z)
        pitch = ((1, 0, 0), (0, cx, -sx), (0, sx, cx))
        yaw = ((cy, 0, sy), (0, 1, 0), (-sy, 0, cy))
        roll = ((cz, -sz, 0), (sz, cz, 0), (0, 0, 1))
        orientation = multiply(multiply(roll, yaw), pitch)
        actual = state["orientation"]
        require(actual["columns"] == actual["rows"] == 3 and len(actual["components"]) == 9
                and all(math.isclose(a, b, abs_tol=1e-6)
                        for a, b in zip(actual["components"], (v for row in orientation for v in row))),
                f"cube rotation order differed: {actual}")

        points = []
        for vertex in ((-1, -1, -1), (1, -1, -1), (1, 1, -1), (-1, 1, -1),
                       (-1, -1, 1), (1, -1, 1), (1, 1, 1), (-1, 1, 1)):
            a, b, depth = [sum(v * component for v, component in zip(row, vertex)) for row in orientation]
            perspective = 106 / (depth + 4.5)
            points.append((160 + a * perspective, 96 + b * perspective))
        lines = [cmd for cmd in spinning["draw"] if cmd["op"] == "line"]

        def identify(point):
            return next((i for i, expected in enumerate(points)
                         if all(math.isclose(a, b, abs_tol=0.001) for a, b in zip(point, expected))), -1)

        connections = {tuple(sorted((identify(line["from"]), identify(line["to"])))) for line in lines}
        require(len(lines) == 12 and connections ==
                {(0, 1), (1, 2), (2, 3), (0, 3), (4, 5), (5, 6), (6, 7), (4, 7),
                 (0, 4), (1, 5), (2, 6), (3, 7)},
                f"cube projected incorrect wireframe edges: {connections}")
        require(any(cmd["op"] == "text" and "ENTER PAUSES" in cmd["label"] for cmd in spinning["draw"]),
                "cube did not render its controls")
        pause = ("--input", "25:START:down", "--input", "26:START:up")
        frozen = snapshot(run(cube, 40, *pause, *fields))
        require(frozen["state"]["paused"] and frozen["state"]["orientation"] == actual,
                f"cube kept rotating after pause: {frozen['state']}")
        resumed = snapshot(run(cube, 41, *pause, "--input", "41:START:down", *fields))
        require(not resumed["state"]["paused"] and resumed["state"]["orientation"] != actual,
                f"cube did not resume: {resumed['state']}")

        wrapped = snapshot(run(cube, 420, *fields))
        require(math.isclose(wrapped["state"]["yaw"], (420 * 1.07 / 60) % math.tau, abs_tol=0.00006)
                and sum(cmd["op"] == "line" for cmd in wrapped["draw"]) == 12,
                f"cube rotation did not wrap while retaining its projected edges: {wrapped}")

        order = "examples/matrices/transform_order"
        initial = snapshot(run(order, 1, "--inspect", "swapped", "--draw"))
        switched = snapshot(run(order, 1, "--input", "1:START:down", "--inspect", "swapped", "--draw"))
        before = [cmd for cmd in initial["draw"] if cmd["op"] == "line"]
        after = [cmd for cmd in switched["draw"] if cmd["op"] == "line"]
        require(initial["state"] == {"swapped": False} and switched["state"] == {"swapped": True}
                and len(before) == len(after) == 7 and before[0] == after[0],
                "transform demo did not swap its two triangles")
        for source, target, shift in ((before[1:4], after[4:7], 160), (before[4:7], after[1:4], -160)):
            require(all(math.isclose(a[endpoint][0] + shift, b[endpoint][0], abs_tol=0.001)
                        and math.isclose(a[endpoint][1], b[endpoint][1], abs_tol=0.001)
                        for a, b in zip(source, target) for endpoint in ("from", "to")),
                    "transform demo did not exchange the two composition orders")
        require(any(cmd["op"] == "text" and "ENTER SWAPS" in cmd["label"] for cmd in initial["draw"]),
                "transform demo did not render its controls")

        require(snapshot(run(f"{games}/runtime_product_error", 1, "--inspect", "updates"))["state"] ==
                {"updates": 1}, "matrix error occurred before reaching the failing update")
        require(run(f"{games}/draw_row_error", 1).returncode == 0, "matrix draw ran without --draw")
        for fixture, ticks, flags, phase, diagnostic in (
            ("runtime_product_error", 2, (), "VM", "matrix multiplication requires left columns to equal right rows."),
            ("draw_row_error", 1, ("--draw",), "VM", "matrix row is out of bounds."),
            ("known_product_error", 0, (), "CHECKER", "matrix multiplication requires left columns to equal right rows."),
        ):
            result = run(f"{games}/{fixture}", ticks, *flags)
            require(result.returncode == 1 and not result.stdout
                    and f"ERROR({phase})" in result.stderr and diagnostic in result.stderr,
                    f"{fixture}: expected {diagnostic!r}, got {result.returncode}: {result.stderr}")
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Matrix CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Matrix CLI tests passed.")
    return 0


def check_lifetimes_cli(executable, work, timeout):
    print("== lifetimes-cli ==", flush=True)

    def run(fixture, ticks, *options):
        command = [executable, "run", f"test/lang/lifetimes-games/{fixture}.punk",
                   "--headless", "--ticks", str(ticks), *options]
        return subprocess.run(command, cwd=work, capture_output=True, text=True, timeout=timeout)

    def require(condition, message):
        if not condition:
            raise ValueError(message)

    def snapshot(result):
        require(result.returncode == 0, result.stderr)
        return json.loads(result.stdout)

    stale = "reference target was invalidated by replacement or structural mutation."
    try:
        inspect = ("--inspect", "roster", "--inspect", "hits", "--draw")
        one = snapshot(run("stable_selection", 1, "--input", "1:START:down", *inspect))
        require(one["state"] == {"roster": [{"id": 30, "hp": 7}, {"id": 44, "hp": 12}], "hits": 1},
                f"first reference targeted the wrong unit: {one}")
        two = snapshot(run("stable_selection", 4, "--input", "1:START:down",
                           "--input", "2:RIGHT:down", "--input", "3:START:up",
                           "--input", "4:START:down", *inspect))
        bars = [(command["pos"], command["size"]) for command in two["draw"] if command["op"] == "rect"]
        require(two["state"] == {"roster": [{"id": 44, "hp": 12}, {"id": 30, "hp": 6}], "hits": 2}
                and bars == [([50, 50], [120, 8]), ([50, 90], [60, 8])],
                f"reordering targeted the prior slot or rendered stale state: {two}")

        before_fault = run("default_fault", 1, "--inspect", "status", "--inspect", "ticks")
        require(snapshot(before_fault)["state"] == {"status": {"hp": 10}, "ticks": 1}
                and "default ran" not in before_fault.stderr,
                f"the default ran before the scheduled call: {before_fault.stderr}")
        failed_call = run("default_fault", 2, "--inspect", "status")
        require(failed_call.returncode == 1 and not failed_call.stdout
                and stale in failed_call.stderr
                and "apply_reward(&status.hp)" in failed_call.stderr
                and "default ran" in failed_call.stderr and "body ran" not in failed_call.stderr,
                f"default invalidation affected the function body or diagnostic: {failed_call.stderr}")

        undrawn = snapshot(run("draw_fault", 3, "--inspect", "points"))
        require(undrawn["state"] == {"points": [[30, 40]]}, f"draw ran without --draw: {undrawn}")
        failed_draw = run("draw_fault", 3, "--draw", "--inspect", "points")
        require(failed_draw.returncode == 1 and not failed_draw.stdout and stale in failed_draw.stderr,
                f"a vector lane survived a structural change during draw: {failed_draw.stderr}")

        valid = run("review_indexed_store", 2, "--inspect", "state")
        require(snapshot(valid)["state"] == {"state": {"slots": [55, 20]}}
                and valid.stderr.splitlines() == ["source ran", "selector ran"],
                f"valid indexed write or evaluation order differed: {valid.stderr}")
        for event, expected_logs in (
            ("1:START:down", ["source ran"]),
            ("1:RIGHT:down", ["source ran", "selector ran"]),
        ):
            fault = run("review_indexed_store", 2, "--input", event, "--inspect", "state")
            logs = [line for line in fault.stderr.splitlines() if line in ("source ran", "selector ran")]
            require(fault.returncode == 1 and not fault.stdout and stale in fault.stderr
                    and logs == expected_logs,
                    f"stale indexed write produced unexpected evaluation or diagnostics: {fault.stderr}")
    except (ValueError, KeyError, TypeError, subprocess.TimeoutExpired) as error:
        print(f"Lifetime CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Lifetime CLI tests passed.")
    return 0


def check_diagnostic_spans(executable, work, timeout):
    cases = (
        ("second-target",
         'game "Span"\n@update {\n    int first = 0; list<int> xs = [0]; first, xs[1] = 5, 6\n}\n',
         "VM", 3, 47, 5, "list index is out of bounds."),
        ("utf8-and-crlf",
         'game "Span"\r\n@update {\r\n    string title = "é"; int value = "é"\r\n}\r\n',
         "CHECKER", 3, 37, 3, "assignment type is incompatible with target type `int`."),
        ("missing-expression-at-eof",
         'game "Span"\nconst int VALUE',
         "PARSER", 2, 16, 1, "expected a constant initializer."),
        ("missing-return",
         'game "Span"\nfn score() -> int {\n    int points = 1\n}\n',
         "CHECKER", 4, 1, 1, "function `score` can reach its end without returning int."),
        ("dynamic-condition",
         'game "Span"\n@update {\n    var ready = 0; if ready { int points = 1 }\n}\n',
         "VM", 3, 23, 5, "expected a bool operand."),
    )
    for name, source, component, line, column, width, message in cases:
        path = work / f"span-{name}.punk"
        path.write_bytes(source.encode("utf-8"))
        result = subprocess.run(
            [executable, "run", path.name, "--headless", "--ticks", "1"],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )
        # Check the caret beneath the intended source line and its diagnostic header.
        gutter = " " * (len(str(line)) + 1)
        source_line = source.splitlines()[line - 1]
        rendered = f" {line} │ {source_line}\n{gutter} │ {' ' * (column - 1)}{'^' * width}\n"
        rendered += f"{gutter} └🞂ERROR({component}):{path.name}:{line}:{column}: {message}"
        if result.returncode != 1 or result.stdout or rendered not in result.stderr:
            print(f"{path.name}: expected diagnostic location and carets:\n{rendered}\n"
                  f"Received exit {result.returncode}:\n{result.stderr}", file=sys.stderr)
            return 1
    print("Diagnostic span CLI tests passed.")
    return 0


def check_identifier_diagnostics(executable, work, timeout):
    cases = (
        ("missing_namespace", "@start { srand(42) }", "random::srand"),
        ("bare_typo", "fn award_bonus() {}\n@start { award_bonuss() }", "award_bonus"),
        ("qualified_member_typo", "@start { random::srnad(42) }", "random::srand"),
        ("qualified_namespace_typo", "@start { randm::srand(42) }", "random::srand"),
        ("shadowed_native", "@start { int rectangle = 0; rectangl() }", None),
        ("non_callable_candidate", "int reward = 0\n@start { rewardd() }", None),
        ("distant_call", "@start { zebras_on_the_moon() }", None),
        ("unresolved_variable", "int seed_value = srand", None),
    )
    cases = [(name, source, suggestion, "failed to resolve identifier") for name, source, suggestion in cases]
    cases += [
        ("local_typo", "@start { int health = 1; int hp = heath }", "health", "failed to resolve identifier"),
        ("constant_typo", "const int SCORE_LIMIT = 1\nint x = SCORE_LIMT", "SCORE_LIMIT", "failed to resolve identifier"),
        ("hidden_local", "fn setup() { int stamina = 1 }\nint value = stamin",
         None, "failed to resolve identifier"),
        ("sprite_alpha", "@draw { sprite::draw(0, [0, 0], color = RED, alha = 0.5) }",
         "alpha", "function `sprite::draw` has no parameter named `alha`."),
        ("user_parameter", "fn score(int bonus = 2) {}\n@start { score(bonuz = 4) }",
         "bonus", "has no parameter named `bonuz`."),
        ("distant_parameter", "@draw { sprite::draw(0, [0, 0], zzzzzzzzz = 0.5) }",
         None, "has no parameter named `zzzzzzzzz`."),
        ("list_method_typo", "@start { list<int> xs = []; xs.psuh(1) }",
         "push", "unknown list method."),
        ("string_method_typo", 'string title = " x " \nstring clean = title.tim()',
         "trim", "unknown string method."),
        ("object_member_typo", "obj chest = { .health = 10 }\nint hp = chest.heath",
         "health", "object key does not exist."),
        ("handler_typo", "@udpate {}", "@update", "unexpected handler kind"),
        ("input_edge_typo", "@on presed(:LEFT) {}", "pressed", "input condition must be"),
        ("input_action_typo", "@on pressed(:LETF) {}", ":LEFT", "unknown input action."),
    ]
    for handler in ("start {}", "update {}", "draw {}", "every 0.25 {}",
                    "on pressed(:FIRE) {}", "entry {}", 'test "bare" {}'):
        name = handler.split()[0]
        cases.append((f"bare_{name}", handler, None, f"handler `{name}` requires `@`."))
    for name, source, suggestion, message in cases:
        path = work / f"identifier-{name}.punk"
        path.write_text(source + "\n", encoding="utf-8")
        result = subprocess.run(
            [executable, "run", path.name, "--headless", "--ticks", "0"],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )
        hints = re.findall(r"Did you mean `([^`]+)`\?", result.stderr)
        if (result.returncode != 1 or result.stdout
                or message not in result.stderr
                or hints != ([suggestion] if suggestion is not None else [])):
            print(f"{path.name}: expected {message!r} with suggestion {suggestion!r}\n"
                  f"Received exit {result.returncode}:\n{result.stderr}", file=sys.stderr)
            return 1
    print("Handler and identifier diagnostic CLI tests passed.")
    return 0


def check_imports(executable, work, timeout):
    directory = work / "import-cart"
    nested = directory / "lib"
    nested.mkdir(parents=True)
    root = directory / "game.punk"
    child = nested / "module.punk"
    shared = directory / "shared.punk"

    def write(path, source):
        path.write_text(source, encoding="utf-8")

    def run():
        return subprocess.run(
            [executable, "run", str(root.relative_to(work)), "--headless", "--ticks", "0",
             "--inspect", "result", "--draw"],
            cwd=work, capture_output=True, text=True, timeout=timeout,
        )

    def expect_error(path, line, message, source=None):
        result = run()
        if (result.returncode != 1 or result.stdout or f"{path}:{line}:" not in result.stderr
                or message not in result.stderr or (source is not None and source not in result.stderr)):
            raise ValueError(f"expected {path}:{line}: {message}, got {result.stderr}")

    try:
        shutil.copyfile(work / "examples/drawing/walk.png", nested / "atlas.png")
        write(root, 'game "Imports"\nconst int BEFORE = 2\nimport "lib/module.punk"\n'
                    'import "./shared.punk"\nint result = imported()\n')
        write(child, 'import "../shared.punk"\nconst int OFFSET = BEFORE + BASE\n'
                     'int atlas = sprite::load("atlas.png")\nfn imported() -> int { return OFFSET }\n'
                     '@draw { sprite::draw(atlas, [0, 0]) }\n')
        write(shared, "const int BASE = 40\n")
        result = run()
        if result.returncode:
            raise ValueError(result.stderr)
        snapshot = json.loads(result.stdout)
        if snapshot["state"] != {"result": 42} or snapshot["draw"][-1]["src"] != [0, 0, 32, 24]:
            raise ValueError("nested import, shared scope, deduplication, or relative sprite load failed")

        write(shared, '\nint invalid = no_such_imported_name\n')
        expect_error(shared, 2, "failed to resolve identifier", "int invalid = no_such_imported_name")
        invalid_lexeme = chr(96) + "bad" + chr(96)
        write(shared, f'\nint invalid = {invalid_lexeme}\n')
        expect_error(shared, 2, "unexpected character", f"int invalid = {invalid_lexeme}")
        write(shared, '\nconst int BASE = 40\nint crash = math::div(1, 0)\n')
        expect_error(shared, 3, "divide by zero", "int crash = math::div(1, 0)")
        write(shared, 'import "./game.punk"\n')
        expect_error(shared, 1, "circular import", "module.punk ->")
        write(shared, 'import "missing.punk"\n')
        expect_error(shared, 1, "failed to read file", 'import "missing.punk"')
        write(shared, 'game "Wrong title"\n')
        expect_error(shared, 1, "game title must be declared in the root script.")
        write(shared, 'import "/absolute.punk"\n')
        expect_error(shared, 1, "import requires a relative .punk path.")
        write(shared, 'fn misplaced() { import "game.punk" }\n')
        expect_error(shared, 1, "imports must be declared at module scope.")
        write(shared, 'const int BASE = 40\n@draw {}\n')
        expect_error(child, 5, "game handler is already declared.")
    except (ValueError, OSError, KeyError, IndexError, subprocess.TimeoutExpired) as error:
        print(f"Import CLI verification failed: {error}", file=sys.stderr)
        return 1
    print("Import CLI tests passed.")
    return 0


def check_game_paths_and_examples(executable, work, timeout):
    print("== game paths and examples ==", flush=True)

    def run(path, *args):
        return subprocess.run([executable, "run", str(path), *args], cwd=work,
                              text=True, capture_output=True, timeout=timeout)

    try:
        folder = work / "folder.punk"
        folder.mkdir()
        non_punk = work / "program.txt"
        non_punk.write_text('game "Wrong Extension"\n', encoding="utf-8")
        pipe = work / "pipe.punk"
        import os
        os.mkfifo(pipe, mode=0o600)
        for flags in [(), ("--headless", "--ticks", "0")]:
            for path in ("examples", folder, "missing.punk", non_punk, pipe):
                result = run(path, *flags)
                if (result.returncode != 1 or result.stdout
                        or "game path must refer to a .punk file." not in result.stderr):
                    raise ValueError(f"{path}: received exit {result.returncode}: {result.stderr}")
        named = work / "Valid Example.punk"
        named.write_text('game "Valid Example"\nint result = 42\n', encoding="utf-8")
        result = run(named, "--headless", "--ticks", "0", "--inspect", "result")
        if result.returncode or json.loads(result.stdout)["state"] != {"result": 42}:
            raise ValueError(f"a valid .punk path with spaces failed: {result.stderr}")

        for path in sorted((work / "examples").rglob("*.punk")):
            header = path.read_text(encoding="utf-8").splitlines()[:2]
            if len(header) != 2 or not header[0].startswith("// ") or not header[1].startswith("// Controls: "):
                raise ValueError(f"{path.name} is missing its description or controls")
            result = run(path, "--headless", "--ticks", "3", "--draw")
            if result.returncode or not json.loads(result.stdout)["draw"]:
                raise ValueError(f"{path.name} did not render: {result.stderr}")
    except (ValueError, OSError, KeyError, subprocess.TimeoutExpired) as error:
        print(f"Game path or example verification failed: {error}", file=sys.stderr)
        return 1
    print("Game path and example checks passed.")
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--c3c", default="c3c", help="C3 compiler command or path")
    parser.add_argument("--sdl-bindings", type=Path, default=ROOT / "lib/sdl3.c3l",
                        help="path to the unpacked SDL3 C3 binding directory")
    parser.add_argument("--smoke", action="store_true", help="run smoke cases")
    parser.add_argument("--verbose", action="store_true", help="print full command output")
    parser.add_argument("--log-dir", type=Path, help="also save full build and test logs")
    parser.add_argument("--timeout", type=int, default=120, help="seconds allowed per command")
    options = parser.parse_args()
    if not sys.platform.startswith("linux"):
        parser.error("the headless verification script supports Linux")
    compiler = shutil.which(options.c3c)
    if compiler is None:
        parser.error(f"C3 compiler not found at {options.c3c}")
    compiler = str(Path(compiler).resolve())
    if options.timeout <= 0:
        parser.error("--timeout must be positive")
    if not (options.sdl_bindings / "manifest.json").is_file():
        parser.error(
            "unpacked SDL3 bindings required. Run c3c vendor-fetch sdl3 or pass --sdl-bindings."
        )
    if options.log_dir:
        options.log_dir = options.log_dir.resolve()
        options.log_dir.mkdir(parents=True, exist_ok=True)

    with tempfile.TemporaryDirectory(prefix="punk-verify-") as directory:
        work = Path(directory)
        try:
            stage(ROOT, work, options.sdl_bindings)
            if options.smoke:
                stage_smoke(work)
            status = run("build", [compiler, "build"], work, options)
            if status:
                return status
            executable = str(work / "build/punk")
            language = run("test-lang", [executable, "test-lang"], work, options)
            symbols = run("test-symbols", [executable, "test-symbols"], work, options)
            headless = check_headless_cli(executable, work, options.timeout)
            audio = check_audio_cli(executable, work, options.timeout)
            input_drawing = check_input_drawing_cli(executable, work, options.timeout)
            math_cli = check_math_cli(executable, work, options.timeout)
            vectors_cli = check_vectors_cli(executable, work, options.timeout)
            matrices_cli = check_matrices_cli(executable, work, options.timeout)
            lifetimes_cli = check_lifetimes_cli(executable, work, options.timeout)
            diagnostic_spans = check_diagnostic_spans(executable, work, options.timeout)
            identifier_diagnostics = check_identifier_diagnostics(executable, work, options.timeout)
            imports = check_imports(executable, work, options.timeout)
            paths = check_game_paths_and_examples(executable, work, options.timeout)
            return (language or symbols or headless or audio or input_drawing or math_cli or vectors_cli
                    or matrices_cli or lifetimes_cli or diagnostic_spans or identifier_diagnostics or imports or paths)
        except (OSError, ValueError) as error:
            print(f"Headless verification failed: {error}", file=sys.stderr)
            return 1


if __name__ == "__main__":
    sys.exit(main())
