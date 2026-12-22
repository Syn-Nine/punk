```
c3c vendor-fetch sdl3
c3c run
```

## Start of web builds: play Snake in a browser

Use C3 0.8.7 and activate the Emscripten SDK before building. The web build
was tested with Emscripten 7.0.5, which supplies SDL 3.4.2 through its SDL3 port.

```sh
c3c vendor-fetch sdl3
python3 scripts/build_web.py
python3 -m http.server 8000 --directory build/web
```

Open http://localhost:8000 and click **Play**. Use the arrow keys to steer and
release Space after a collision to restart. The build embeds Snake and both OGG
files in the WebAssembly package. Serve the files in `build/web` together over
HTTP. The browser and desktop builds share Punk's compiler, VM, and SDL platform.

## Headless verification helper on Linux:

Requires python 3, C3, and the unpacked SDL3 C3 bindings:

```sh
python3 scripts/verify.py
python3 scripts/verify.py --smoke
```

The script builds in a temporary directory, then runs the language, symbol, and headless CLI checks. It prints failure diagnostics and the final suite summary. The working checkout is left untouched. SDL3 bindings are needed at compile time, but the desktop SDL runtime is unnecessary for this check.

Use `--c3c` and `--sdl-bindings` to reuse an installed toolchain or vendor checkout. Add `--log-dir /tmp/punk-logs` to retain full output for debugging. `--smoke` adds a fixed matrix for smoke tests.

To check the desktop renderer on Linux, build the desktop binary and run this command with SDL3 available to the dynamic linker. The offscreen checks use a C compiler and the SDL3 development headers.

```sh
python3 scripts/verify_desktop.py build/punk --sdl-include /path/to/SDL/include
```

## Random seeds

Punk chooses a fresh initial seed when a game launches. Call `random::srand(seed)` before the draws you want to reproduce. An in-game `restart` continues the random sequence unless the script seeds it again.

## Headless replay and inspection

```sh
punk run game.punk --headless --ticks 600 --seed 42 --input 8:START:down --input 9:START:up --inspect score
```

Input ticks are 1-based and must be in ascending order. The runner validates the replay before initialization. If startup requests another restart during a replay tick, that tick still updates held input state and its press and release edges expire before the next tick.

Pass `--seed N` to replay a headless run with a chosen initial seed, including draws in global initializers. When omitted, the snapshot’s `seed` field records the generated initial seed so it can be reused. A script’s `random::srand(seed)` sets the sequence from that call onward.

The final JSON snapshot includes each requested global once. Objects with integer keys or a literal `$entries` key use a `$entries` array of key-value records. This keeps integer keys distinct from strings and makes the reserved representation unambiguous.

## Example demos

`punk run` takes a `.punk` file. Each example starts with a description and a `Controls` comment that explains how to exercise it.

Example demos can be run from the repository root after building the desktop binary with SDL3. For example:

```sh
build/punk run examples/drawing/primitive_gallery.punk
build/punk run examples/drawing/layered_rectangles.punk
build/punk run examples/drawing/sprite_walk.punk
```

Add `--draw` to a headless run to collect the final frame’s ordered draw commands in JSON. Input replay accepts logical mouse positions (`T:POINTER:X:Y`), mouse buttons (`T:MOUSE_LEFT:down`), controller connections (`T:PAD:connect`, `T:PAD:disconnect`), controller buttons (`T:PAD:START:down`), left-stick pairs (`T:AXIS:X:Y`), and focus loss (`T:FOCUS:lost`).

```sh
build/punk run examples/input/directional_movement.punk --headless --ticks 4 --input 1:RIGHT:down --inspect x --draw
```

## Desktop cart controls

- **F8** reloads the cart from disk and recompiles it. A read or compile error is
  reported in the console while the current game continues.
- **F9** resets the compiled game and runs `@start` again using the original
  random seed.

## Screenshots

Call `screenshot("filename.png")` from a game to save the scaled game image after drawing. The PNG matches the current window’s pixel dimensions and includes any letterboxing. Use a plain `.png` filename. Punk saves the file in the directory where you launched it.

Press **F12** to capture the current frame. Each launch starts with `screenshot.png`, followed by `screenshot-1.png`, `screenshot-2.png`, and so on. Punk attempts to overwrite existing files and advances to the next name if an existing file cannot be overwritten. The console reports each save or failure. Captures require the desktop renderer.



### Sound assets


Building Punk requires a C compiler for the bundled stb_vorbis decoder.
