#!/usr/bin/env python3
"""Build or sample a Punk runtime benchmark."""

import argparse
import json
from pathlib import Path
import runpy
import shutil
import subprocess


def build(args):
    bindings = args.bindings or args.checkout / "lib/sdl3.c3l"
    if not (bindings / "manifest.json").is_file():
        raise ValueError(f"unpacked SDL3 bindings missing at {bindings}; pass --bindings")
    stage = runpy.run_path(str(args.checkout / "scripts/verify.py"))["stage"]
    args.work.mkdir(parents=True, exist_ok=False)
    stage(args.checkout, args.work, bindings)
    dispatch = []
    if args.drawing:
        # Restore the SDL link for the off-screen renderer and add a test-only CLI.
        shutil.copy2(bindings / "manifest.json", args.work / "lib/sdl3.c3l/manifest.json")
        shutil.copy2(Path(__file__).with_name("draw_harness.c3"), args.work / "src/app")
        dispatch.append('    if (argv.len > 1 && argv[1] == "perf-draw") return perf_draw_cli(argv[2..]);\n')
    if args.allocations:
        shutil.copy2(Path(__file__).with_name("allocation_harness.c3"), args.work / "src/app")
        inject(args.work / "src/lang/native/native.c3",
               "fn void Compiler.register_punk_natives(Compiler* self) {\n",
               "    self.register_perf_allocation_natives();\n")
        dispatch.append('    if (argv.len > 1 && argv[1] == "perf-alloc") return perf_alloc_cli(argv[2..]);\n')
    if args.native_baseline:
        shutil.copy2(Path(__file__).with_name("native_baseline.c3"), args.work / "src/app")
        inject(args.work / "src/lang/native/native.c3",
               "fn void Compiler.register_punk_natives(Compiler* self) {\n",
               "    self.register_perf_baseline_natives();\n")
    if args.native_calls:
        shutil.copy2(Path(__file__).with_name("native_calls.c3"), args.work / "src/app")
        inject(args.work / "src/lang/native/native.c3",
               "fn void Compiler.register_punk_natives(Compiler* self) {\n",
               "    self.register_perf_call_natives();\n")
    if args.native_workloads:
        shutil.copy2(Path(__file__).with_name("native_workloads.c3"), args.work / "src/app")
        inject(args.work / "src/lang/native/native.c3",
               "fn void Compiler.register_punk_natives(Compiler* self) {\n",
               "    self.register_perf_workload_natives();\n")
    if dispatch:
        inject(args.work / "src/app/app.c3", "fn int main(String[] argv) {\n", "".join(dispatch))
    result = subprocess.run(
        [args.c3c, "build", "-O2"], cwd=args.work, capture_output=True, text=True, timeout=180
    )
    if result.returncode:
        raise ValueError(result.stdout + result.stderr)
    print(args.work / "build/punk")


def inject(path, marker, code):
    source = path.read_text(encoding="utf-8")
    if source.count(marker) != 1:
        raise ValueError(f"could not add the benchmark hooks to staged {path.name}")
    path.write_text(source.replace(marker, marker + code, 1), encoding="utf-8")


def sample(args):
    ticks = args.warmup + args.executions
    if args.drawing:
        command = [str(args.executable), "perf-draw", str(args.fixture), str(ticks)]
        if args.screenshot:
            command.append(str(args.screenshot))
        data = run_sample(args.executable, command)
        if len(data["frames"]) != ticks:
            raise ValueError("unexpected number of drawing benchmark frames")
        submission, flush, presentation = zip(*data["frames"][args.warmup:])
        print(json.dumps({
            "calls_per_execution": data["calls_per_execution"],
            "seconds": submission,
            "extra_seconds": {
                "renderer_flush_seconds": flush,
                "presentation_seconds": presentation,
            },
        }, allow_nan=False))
        return

    profiling = args.allocation_series or args.peak_live_series
    mode = "perf-alloc" if profiling else "run"
    command = [str(args.executable), mode, str(args.fixture), "--headless", "--ticks", str(ticks),
               "--seed", "0", "--inspect", "perf_seconds", "--inspect", "perf_calls", "--inspect", "perf_bad"]
    timings = ["control_seconds"] if args.control else args.timing
    for name in timings + args.allocation_series + args.peak_live_series + args.observation:
        command.extend(["--inspect", f"perf_{name}"])
    snapshot = run_sample(args.executable, command)
    state = snapshot["state"]
    if snapshot["simulation_ticks"] != ticks or len(state["perf_seconds"]) != ticks:
        raise ValueError("unexpected number of completed benchmark executions")
    if state["perf_bad"] != 0:
        raise ValueError("benchmark fixture failed its runtime result check")
    output = {
        "calls_per_execution": state["perf_calls"],
    }
    if profiling:
        output["allocation_counts"] = snapshot_series(state, args.allocation_series, ticks, args.warmup)
        if args.peak_live_series:
            output["peak_live_bytes"] = snapshot_series(state, args.peak_live_series, ticks, args.warmup)
    else:
        output["seconds"] = state["perf_seconds"][args.warmup:]
        if timings:
            output["extra_seconds"] = snapshot_series(state, timings, ticks, args.warmup)
    if args.observation:
        output["observations"] = snapshot_series(state, args.observation, ticks, args.warmup)
    print(json.dumps(output, allow_nan=False))


def snapshot_series(state, names, ticks, warmup):
    result = {}
    for name in names:
        values = state[f"perf_{name}"]
        if len(values) != ticks:
            raise ValueError(f"unexpected length for {name} series")
        result[name] = values[warmup:]
    return result


def run_sample(executable, command):
    result = subprocess.run(
        command, cwd=executable.parent.parent, capture_output=True, text=True, timeout=30,
    )
    if result.returncode:
        raise ValueError(result.stdout + result.stderr)
    return json.loads(result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    builder = modes.add_parser("build")
    builder.add_argument("--checkout", required=True, type=Path)
    builder.add_argument("--work", required=True, type=Path)
    builder.add_argument("--c3c", required=True)
    builder.add_argument("--bindings", type=Path)
    builder.add_argument("--drawing", action="store_true")
    builder.add_argument("--allocations", action="store_true")
    builder.add_argument("--native-baseline", action="store_true")
    builder.add_argument("--native-calls", action="store_true")
    builder.add_argument("--native-workloads", action="store_true")
    sampler = modes.add_parser("sample")
    sampler.add_argument("--executable", required=True, type=Path)
    sampler.add_argument("--fixture", required=True, type=Path)
    sampler.add_argument("--warmup", required=True, type=int)
    sampler.add_argument("--executions", required=True, type=int)
    sample_modes = sampler.add_mutually_exclusive_group()
    sample_modes.add_argument("--drawing", action="store_true")
    sample_modes.add_argument("--control", action="store_true")
    sample_modes.add_argument("--timing", action="append", default=[],
                              help="extra timed fixture series, read from perf_<name>")
    sample_modes.add_argument("--allocation-series", action="append", default=[],
                              help="counted fixture series, read from perf_<name>")
    sampler.add_argument("--peak-live-series", action="append", default=[],
                         help="peak live byte series, read from perf_<name> in the allocation pass")
    sampler.add_argument("--observation", action="append", default=[],
                         help="non-timing fixture series, read from perf_<name>")
    sampler.add_argument("--screenshot", type=Path)
    args = parser.parse_args()
    if args.mode == "sample" and args.peak_live_series and (args.drawing or args.control or args.timing):
        sampler.error("--peak-live-series is only available for allocation profiling")
    if args.mode == "sample" and args.observation and (args.drawing or args.allocation_series or args.peak_live_series):
        sampler.error("--observation requires a headless timing run")
    try:
        if args.mode == "build":
            build(args)
        else:
            sample(args)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
