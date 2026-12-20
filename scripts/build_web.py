#!/usr/bin/env python3
"""Build the SDL3 Snake player using C3 and an activated Emscripten SDK."""

import argparse
import json
from pathlib import Path
import shutil
import subprocess


ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--c3c", default="c3c")
    parser.add_argument("--sdl-bindings", type=Path, default=ROOT / "lib/sdl3.c3l")
    args = parser.parse_args()

    compiler = shutil.which(args.c3c)
    if compiler is None or shutil.which("emcc") is None:
        parser.error("C3 and emcc must be available on PATH")
    if not (args.sdl_bindings / "manifest.json").is_file():
        parser.error("provide unpacked SDL3 bindings with --sdl-bindings or c3c vendor-fetch sdl3")

    # The bindings include native libraries. For Emscripten, use their C3
    # declarations and let emcc supply the SDL3 library from its port.
    destination = ROOT / "build/web-deps/sdl3.c3l"
    destination.mkdir(parents=True, exist_ok=True)
    for source in args.sdl_bindings.glob("*.c3i"):
        shutil.copyfile(source, destination / source.name)
    (destination / "manifest.json").write_text(
        json.dumps({"provides": "sdl3", "targets": {"emscripten": {}}}) + "\n",
        encoding="utf-8",
    )

    return subprocess.call([compiler, "build", "punk-web"], cwd=ROOT)


if __name__ == "__main__":
    raise SystemExit(main())
