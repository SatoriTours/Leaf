# Desktop entry regressions and measurements

The same driver builds the Bookshelf, Notes and Component Gallery projects
through `leaf build` on Windows x64 and Linux x86_64, then starts each
executable as a new process. The builds use staged copies of the example
projects and dedicated caches under the output directory. Notes gets a fresh
copy of the same 64-row database for every run. The driver initializes it
through Notes' own database entry before inserting the fixture rows.

## Run

Use Nim 2.2.6+, Python 3 and the [platform build prerequisites](../docs/development.md#需要哪些工具).
Choose a new output directory for each run. Linux additionally needs Xvfb,
xauth and xdotool, and uses a private X11 display with GTK's Cairo renderer.

```sh
batch=$(mktemp -d)
timeout 20m xvfb-run -a -s '-screen 0 2700x1800x24 -nolisten tcp' \
  python3 -B scripts/test_desktop.py --output "$batch/run" --scale 1 --scale 2 --repeat 3
```

On Windows use an unlocked interactive desktop with a Latin keyboard layout,
space for the windows at the chosen scale and the [MinGW toolchain](../docs/development.md#需要哪些工具).
Leave the desktop free for the driver while it sends mouse and keyboard
input. The driver checks the actual window DPI against the requested scale.

```powershell
$batch = Join-Path $env:TEMP ("leaf-desktop-" + [guid]::NewGuid())
python -B scripts/test_desktop.py --build-only --output "$batch-build"
if ($LASTEXITCODE -ne 0) { throw "Desktop build failed" }
python -B scripts/test_desktop.py --binaries "$batch-build" --output "$batch-100" --scale 1 --repeat 3
if ($LASTEXITCODE -ne 0) { throw "Desktop regression failed" }
# In an existing interactive session configured for 150%, reuse the same three binaries.
python -B scripts/test_desktop.py --binaries "$batch-build" --output "$batch-150" --scale 1.5 --repeat 3
if ($LASTEXITCODE -ne 0) { throw "Scaled desktop regression failed" }
```

The default runs both themes once at 100%. Use `--app`, `--theme` or
`--scale` to select a narrower matrix. Bookshelf and Notes select the theme
on launch. Gallery starts light and the dark case measures a click on its
theme toggle, so Gallery startup rows always describe a light launch.

## Read the evidence

| Phase | Observation |
| --- | --- |
| Startup | Process spawn to the real host's mapped/visible readiness acknowledgment. The driver then finds the PID-owned native window and records its client pixels. |
| Input | Native Latin keystrokes produce the exact search text, filter to no results and restore the original list after keyboard clear. Gallery clicks assert a model counter change. |
| Layout | A resize requests a smaller native client in logical pixels. The driver checks the resulting client dimensions and a working control or list. |
| Scroll | Notes changes its materialized row indexes after wheel-down and returns to the initial range after wheel-up. |
| Idle and resources | Fixed-duration idle interval, CPU and resident-memory deltas and diagnostic record count. Samples also include process CPU, resident/peak resident bytes, Linux thread/file-descriptor counts or Windows handle/USER/GDI counts. |

`measurements.jsonl` keeps per-process phase timings, resource samples,
binary SHA-256 and the result, including completed phases of a failed case.
Per-case process logs, accepted tree and event records support diagnosis.
Run the same matrix with the same machine, toolchain, display, fonts and
renderer for both revisions. Record both source revisions and any uncommitted
changes, keep the raw rows, and compare per-case medians and ranges across
repeats. Startup results include diagnostics, polling granularity and
warm filesystem caches. Times describe observed state changes, native
client dimensions or ready-file publication. Resource counters are
platform-specific. CI collects evidence without enforcing timing budgets.

For visual comparison, inspect light and dark output at each target scale
and record the actual DPI or GTK scale, window size and binary hash. Verify
the text and focus ink, clipped labels, pane widths, scroll reachability and
focus after resizing. Check Chinese IME composition, candidate placement,
commit/cancel, selection and undo on a real desktop. Include physical
Wayland, mixed-monitor DPI, screen reader and GPU behavior when those are in
scope. The driver uses synthetic input and tree/geometry oracles and does
not grade pixels, IME, assistive technology, frame rate, or physical input.
