#!/usr/bin/env python3
"""Build or sample a Punk headless runtime benchmark."""

import argparse
import json
from pathlib import Path
import runpy
import subprocess


def build(args):
    bindings = args.bindings or args.checkout / "lib/sdl3.c3l"
    if not (bindings / "manifest.json").is_file():
        raise ValueError(f"unpacked SDL3 bindings missing at {bindings}; pass --bindings")
    stage = runpy.run_path(str(args.checkout / "scripts/verify.py"))["stage"]
    args.work.mkdir(parents=True, exist_ok=False)
    stage(args.checkout, args.work, bindings)
    result = subprocess.run(
        [args.c3c, "build", "-O2"], cwd=args.work, capture_output=True, text=True, timeout=180
    )
    if result.returncode:
        raise ValueError(result.stdout + result.stderr)
    print(args.work / "build/punk")


def sample(args):
    ticks = args.warmup + args.executions
    result = subprocess.run(
        [str(args.executable), "run", str(args.fixture), "--headless", "--ticks", str(ticks),
         "--inspect", "perf_seconds", "--inspect", "perf_calls", "--inspect", "perf_bad"],
        cwd=args.executable.parent.parent, capture_output=True, text=True, timeout=30,
    )
    if result.returncode:
        raise ValueError(result.stdout + result.stderr)
    snapshot = json.loads(result.stdout)
    state = snapshot["state"]
    if snapshot["simulation_ticks"] != ticks or len(state["perf_seconds"]) != ticks:
        raise ValueError("unexpected number of completed benchmark executions")
    if state["perf_bad"] != 0:
        raise ValueError("benchmark fixture failed its runtime result check")
    print(json.dumps({
        "calls_per_execution": state["perf_calls"],
        "seconds": state["perf_seconds"][args.warmup:],
    }, allow_nan=False))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    modes = parser.add_subparsers(dest="mode", required=True)
    builder = modes.add_parser("build")
    builder.add_argument("--checkout", required=True, type=Path)
    builder.add_argument("--work", required=True, type=Path)
    builder.add_argument("--c3c", required=True)
    builder.add_argument("--bindings", type=Path)
    sampler = modes.add_parser("sample")
    sampler.add_argument("--executable", required=True, type=Path)
    sampler.add_argument("--fixture", required=True, type=Path)
    sampler.add_argument("--warmup", required=True, type=int)
    sampler.add_argument("--executions", required=True, type=int)
    args = parser.parse_args()
    try:
        if args.mode == "build":
            build(args)
        else:
            sample(args)
    except (OSError, ValueError, KeyError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
