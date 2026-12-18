```
c3c vendor-fetch sdl3
c3c run
```

## Headless verification helper on Linux:

Requires python 3, C3, and the unpacked SDL3 C3 bindings:

```sh
python3 scripts/verify.py
python3 scripts/verify.py --smoke
```

The script builds in a temporary directory, then runs every language suite and the symbol tests. It prints failure diagnostics and the final suite summary. The working checkout is left untouched. SDL3 bindings are needed at compile time, but the desktop SDL runtime is unnecessary for this check.

Use `--c3c` and `--sdl-bindings` to reuse an installed toolchain or vendor checkout. Add `--log-dir /tmp/punk-logs` to retain full output for debugging. `--smoke` adds a fixed matrix that compares direct and materialized ranges, including the signed integer limits, and checks function calls from global initialization through an early loop return and checks first-visit static initialization.
