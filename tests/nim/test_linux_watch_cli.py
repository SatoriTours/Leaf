"""Run under Xvfb with the Linux CLI, Nim 2.2.6, GTK 4.14+, and xdotool."""

import ctypes as x
import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def wait_for(check, label, budget=75):
    deadline = time.monotonic() + budget
    while time.monotonic() < deadline:
        result = check()
        if result:
            return result
        time.sleep(0.05)
    raise AssertionError(f"timed out waiting for {label}")


def read_records(path):
    # The writer can be between writes when we sample the final record.
    return [json.loads(line) for line in path.read_text().splitlines(keepends=True)
            if line.endswith("\n")]


def window(pid, title):
    found = subprocess.run(["xdotool", "search", "--onlyvisible", "--all", "--pid", str(pid),
                            "--name", f"^{title}$"], capture_output=True, text=True, timeout=4)
    ids = found.stdout.splitlines()
    return int(ids[0]) if ids else None


def close_window(window_id):
    # Xvfb need not run a window manager. Send the same WM_DELETE_WINDOW event
    # a window manager would send after clicking the title bar close button.
    class ClientMessage(x.Structure):
        _fields_ = [("type", x.c_int), ("serial", x.c_ulong), ("send_event", x.c_int),
                    ("display", x.c_void_p), ("window", x.c_ulong), ("message_type", x.c_ulong),
                    ("format", x.c_int), ("data", x.c_long * 5)]

    class Event(x.Union):
        _fields_ = [("message", ClientMessage), ("padding", x.c_long * 24)]

    lib = x.CDLL("libX11.so.6")
    lib.XOpenDisplay.argtypes = [x.c_char_p]
    lib.XOpenDisplay.restype = x.c_void_p
    lib.XInternAtom.argtypes = [x.c_void_p, x.c_char_p, x.c_int]
    lib.XInternAtom.restype = x.c_ulong
    lib.XSendEvent.argtypes = [x.c_void_p, x.c_ulong, x.c_int, x.c_long, x.POINTER(Event)]
    lib.XCloseDisplay.argtypes = [x.c_void_p]
    display = lib.XOpenDisplay(None)
    assert display
    try:
        event = Event()
        event.message = ClientMessage(33, 0, 1, display, window_id,
                                      lib.XInternAtom(display, b"WM_PROTOCOLS", 0), 32,
                                      (x.c_long * 5)(lib.XInternAtom(display, b"WM_DELETE_WINDOW", 0)))
        assert lib.XSendEvent(display, window_id, 0, 0, x.byref(event))
    finally:
        lib.XCloseDisplay(display)


def test(cli, nim, root):
    source = root / "main.nim"
    (root / "leaf.json").write_text(json.dumps({"name": "Watch GTK", "identifier": "org.leaf.watchgtk",
                                                "version": "0.1.0", "entry": "main.nim", "include": ["main.nim"]}))
    gate = root / "hold-compiler"
    compiler_pid = root / "compiler-pid"
    compiler = root / "compiler"
    compiler.write_text('''#!/bin/sh
if [ -f hold-compiler ]; then
    printf '%s\n' "$$" > compiler-pid
    exec sleep 90
fi
exec "$TEST_NIM" "$@"
''')
    compiler.chmod(0o700)
    env = dict(os.environ, NIM=str(compiler), TEST_NIM=str(nim), GDK_BACKEND="x11")
    log = root / "watch.jsonl"
    dump = root / "tree.json"
    stdio = root / "cli.log"
    watch_root = root / "target/nim"

    def write_app(title, startup=""):
        source.write_text(f'''import leaf
{startup}
component Example:
  view:
    text "{title}"
quit(run(app(Example, title = "{title}")))
''')

    def event(status, generation):
        return next((record["details"] for record in read_records(log)
                     if record["phase"] == "watch" and record["status"] == status
                     and record["details"]["generation"] == generation), None)

    def expect_failure(generation, message):
        details = wait_for(lambda: event("error", generation), message)
        assert message in details["message"], details
        assert event("ready", generation) is None
        print(f"generation {generation} rejected: {message}", flush=True)

    def expect_ready(generation, title):
        details = wait_for(lambda: event("ready", generation), title)
        assert details["elapsed_ms"] > 0
        pid = details["pid"]
        xid = wait_for(lambda: window(pid, title), f"mapped {title} owned by {pid}", 5)
        assert title in dump.read_text()
        print(f"generation {generation} mapped: pid={pid} xid={xid} elapsed_ms={details['elapsed_ms']}", flush=True)
        return pid, xid

    def expect_clean(status, process, *pids):
        assert process.wait(timeout=15) == status
        assert not list(watch_root.glob("watch-*"))
        for pid in pids:
            assert not Path(f"/proc/{pid}").exists(), pid

    source.write_text("invalid Leaf syntax here\n")
    fast = subprocess.run([cli, "--watch"], cwd=root, env=env, capture_output=True, text=True, timeout=75)
    assert fast.returncode == 1 and "Nim application build failed" in fast.stderr, fast.stderr
    assert not list(watch_root.glob("watch-*"))
    for closing in (True, False):
        log.write_text("")
        if not closing:
            write_app("Interrupt me")
        with stdio.open("w") as output, subprocess.Popen(
            [cli, "dev", "--log-file", log, "--dump-tree", dump], cwd=root, env=env,
            stdout=output, stderr=output
        ) as process:
            try:
                if closing:
                    expect_failure(1, "Nim application build failed")
                    write_app("First GTK window")
                    first, _ = expect_ready(2, "First GTK window")
                    source.write_text("invalid Leaf syntax again\n")
                    expect_failure(3, "Nim application build failed")
                    assert window(first, "First GTK window")
                    write_app("Startup failure", "quit(42)")
                    expect_failure(4, "candidate exited before readiness (exit 42)")
                    assert window(first, "First GTK window")
                    write_app("Startup timeout", "import std/os\nsleep(60_000)")
                    expect_failure(5, "candidate did not open a window before startup timeout")
                    assert window(first, "First GTK window")
                    assert "First GTK window" in dump.read_text()
                    write_app("Replacement GTK window")
                    current, xid = expect_ready(6, "Replacement GTK window")
                    wait_for(lambda: not Path(f"/proc/{first}").exists(), "old process reaped", 5)
                    session, = watch_root.glob("watch-*")
                    wait_for(lambda: {p.name for p in session.iterdir()} == {"6", "cache", "status.json"},
                             "retired generations removed", 5)
                    close_window(xid)
                    expect_clean(0, process, current)
                    print("window close exited 0 and cleaned the watch session", flush=True)
                else:
                    current, _ = expect_ready(1, "Interrupt me")
                    gate.touch()
                    write_app("Cancelled build")
                    compiler_child = int(wait_for(
                        lambda: compiler_pid.read_text().strip() if compiler_pid.exists() else "",
                        "active compiler", 10))
                    process.send_signal(signal.SIGINT)
                    expect_clean(130, process, current, compiler_child)
                    print("SIGINT exited 130 and reaped both app and compiler", flush=True)
            except BaseException:
                for path in (log, stdio):
                    print(f"{path.name}:\n{path.read_text()}", file=sys.stderr)
                raise
            finally:
                if process.poll() is None:
                    process.send_signal(signal.SIGINT)
                    try:
                        process.wait(timeout=10)
                    except subprocess.TimeoutExpired:
                        process.kill()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="leaf-gtk-watch-") as workspace:
        test(Path(sys.argv[1]).resolve(), Path(sys.argv[2]).resolve(), Path(workspace))
