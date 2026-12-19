#!/usr/bin/env python3
"""Verify SDL window titles and software framebuffer output on Linux."""
import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--sdl-include", type=Path, required=True, help="directory containing SDL3/SDL.h")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1]
    games = sorted((root / "examples").rglob("*.punk"))
    games.extend(sorted((root / "test/lang/drawing-games").glob("*_smoke.punk")))
    pixel_cases = {
        "hazard_map": "hazards",
        "vector_reference_smoke": "vector-reference",
        "lifetime_guard_smoke": "lifetime-guard",
        "primitive_gallery": "circle",
        "layered_rectangles": "layers",
        "alpha_and_circle_smoke": "alpha-and-circle",
        "sprite_atlas_rows_smoke": "atlas-rows",
        "mirrored_sprite_smoke": "mirror",
        "orbit_dial": "math-orbit",
        "easing_race": "math-easing",
        "easing_graph": "math-easing-graph",
        "target_chase": "math-chase",
        "signal_decay": "math-decay",
        "normalized_drive": "math-vector-drive",
        "segment_contact": "math-vector-contact",
        "cross_product": "math-vector-cross",
        "wireframe_cube": "math-matrix-cube",
        "transform_order": "math-matrix-order",
    }
    with tempfile.TemporaryDirectory(prefix="punk-desktop-test-") as temporary:
        probe = Path(temporary) / "probe.so"
        subprocess.run(["cc", "-shared", "-fPIC", "-I", str(args.sdl_include),
                        str(root / "scripts/desktop_probe.c"), "-o", str(probe), "-ldl"], check=True)
        for game in games:
            declaration = re.search(r'^game\s+(".*")\s*$', game.read_text(encoding="utf-8"), re.MULTILINE)
            if not declaration:
                raise SystemExit(f"{game}: missing game title")
            title = json.loads(declaration[1])
            env = dict(os.environ, SDL_VIDEODRIVER="offscreen", SDL_RENDER_DRIVER="software",
                       LD_PRELOAD=str(probe), PUNK_SMOKE_TITLE=title, PUNK_SMOKE_MODE=pixel_cases.get(game.stem, "title"))
            process = subprocess.run([str(args.binary.resolve()), "run", str(game)], cwd=root,
                                     env=env, capture_output=True, text=True, timeout=15)
            if process.returncode or f"Desktop probe passed: {title}" not in process.stderr:
                raise SystemExit(f"{game}: desktop check failed ({process.returncode})\n{process.stdout}{process.stderr}")
            print(f"Desktop smoke passed: {game.relative_to(root)}")


if __name__ == "__main__":
    main()
