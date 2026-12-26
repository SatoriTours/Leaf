"""Black-box native watch test: python tests/windows/watch_cli.py path/to/leaf.exe"""
import ctypes
from contextlib import ExitStack
from ctypes import wintypes
from functools import partial
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import time


def window(title, pid):
    user = ctypes.windll.user32
    user.FindWindowW.argtypes = [wintypes.LPCWSTR, wintypes.LPCWSTR]
    user.FindWindowW.restype = wintypes.HWND
    handle = user.FindWindowW(None, title)
    if handle:
        owner = wintypes.DWORD()
        user.GetWindowThreadProcessId(wintypes.HWND(handle), ctypes.byref(owner))
        if owner.value == pid and user.IsWindowVisible(wintypes.HWND(handle)):
            return handle
    return None


def remaining(deadline, maximum):
    left = deadline - time.monotonic()
    if left <= 0:
        raise TimeoutError("whole watch CLI test exceeded its time budget")
    return min(left, maximum)


def wait(proc, deadline, condition, label):
    deadline = min(deadline, time.monotonic() + 180)  # cold release builds can take a minute
    while time.monotonic() < deadline:
        if proc.poll() is not None:
            raise RuntimeError(f"CLI exited ({proc.returncode}) while waiting for {label}")
        result = condition()
        left = deadline - time.monotonic()
        if left <= 0: break
        if result: return result
        time.sleep(min(0.05, left))
    raise TimeoutError(label)


def read_bounded(path, limit):
    with path.open("rb") as stream:
        data = stream.read(limit + 1)
    if len(data) > limit:
        raise ValueError(f"{path.name} exceeds fixture limit of {limit} bytes")
    return data


def event(log, status, generation):
    if log.exists():
        # The last JSONL record may still be in flight.
        for line in read_bounded(log, 4 * 1024 * 1024).split(b"\n")[:-1]:
            record = json.loads(line)
            if (record["phase"] == "watch" and record["status"] == status
                    and record["details"]["generation"] == generation):
                return record["details"]
    return None


def entry(title, preamble="", setup=""):
    return f'''import leaf
import ./app
{preamble}
var demo = projectDemoApp()
demo.title = "{title}"
{setup}
quit(run(demo))
'''


def gate(label):
    return f'''import std/[os, monotimes, times]
writeFile("{label}.tmp", $getCurrentProcessId())
moveFile("{label}.tmp", "{label}.pid")
let until = getMonoTime() + initDuration(seconds = 45)
while not fileExists("{label}.release"):
  if getMonoTime() >= until: quit(90)
  sleep(10)'''


class Processes:
    """Pin the exact live object before retirement; a missing HWND or reused PID is not exit."""
    def __init__(self, stack):
        self.stack = stack
        self.handles = {}
        self.k = ctypes.WinDLL("kernel32", use_last_error=True)
        self.k.OpenProcess.argtypes = [wintypes.DWORD, wintypes.BOOL, wintypes.DWORD]
        self.k.OpenProcess.restype = wintypes.HANDLE
        self.k.QueryFullProcessImageNameW.argtypes = [
            wintypes.HANDLE, wintypes.DWORD, wintypes.LPWSTR, ctypes.POINTER(wintypes.DWORD)]
        self.k.WaitForSingleObject.argtypes = [wintypes.HANDLE, wintypes.DWORD]
        self.k.WaitForSingleObject.restype = wintypes.DWORD
        self.k.CloseHandle.argtypes = [wintypes.HANDLE]

    def pin(self, pid, expected):
        return self.pin_unique([pid], expected)

    def pin_unique(self, pids, expected):
        matches = []
        for pid in pids:
            h = self.open_matching(pid, expected)
            if h is not None:
                matches.append(h)
        assert len(matches) == 1, f"expected one live {expected} among {pids}, found {len(matches)}"
        return matches[0]

    def open_matching(self, pid, expected):
        h = self.k.OpenProcess(0x101000, False, pid)  # QUERY_LIMITED_INFORMATION | SYNCHRONIZE
        if not h:
            raise ctypes.WinError(ctypes.get_last_error())
        self.stack.callback(self.k.CloseHandle, h)
        size = wintypes.DWORD(32768)
        image = ctypes.create_unicode_buffer(size.value)
        if not self.k.QueryFullProcessImageNameW(h, 0, image, ctypes.byref(size)):
            raise ctypes.WinError(ctypes.get_last_error())
        if not expected.samefile(image.value):
            return None
        assert self.k.WaitForSingleObject(h, 0) == 258, f"process {pid} not live"
        self.handles[h] = pid
        return h

    def require_exit(self, h, seconds):
        result = self.k.WaitForSingleObject(h, int(1000 * seconds))
        assert result == 0, f"no exit confirmation for PID {self.handles[h]} (wait={result})"


def cleanup_owned(proc, owned, primary):
    # Only the CLI we created. Its job handles own its children; never
    # kill by PID/name. Teardown gets one separate 20s budget in total.
    cleanup = time.monotonic() + 20
    errors = []
    try:
        if proc.poll() is None:
            proc.kill()
            proc.wait(timeout=remaining(cleanup, 8))
    except Exception as error:
        errors.append(f"CLI: {error}")
    for h, pid in owned.handles.items():
        # Once the shared budget runs out, still poll each pinned object once.
        try:
            owned.require_exit(h, max(0, min(8, cleanup - time.monotonic())))
        except Exception as error:
            errors.append(f"PID {pid}: {error}")
    if errors:
        message = "watch CLI cleanup unconfirmed: " + "; ".join(errors)
        if primary is None: raise RuntimeError(message)
        print(message, file=sys.stderr)


def exercise(cli, root):
    deadline = time.monotonic() + 600
    project = root / "WatchDemo"
    subprocess.run([cli, "init", project], check=True, timeout=remaining(deadline, 30))
    if os.name != "nt":
        for command in ("dev", "--watch"):
            result = subprocess.run([cli, command], cwd=project, capture_output=True, timeout=remaining(deadline, 15))
            assert result.returncode != 0 and b"Windows x64" in result.stderr, result.stderr
        assert not (project / "target").exists()
        print("Unsupported host rejected; Windows window tests NOT RUN")
        return 2

    if ctypes.sizeof(ctypes.c_void_p) != 8:
        raise RuntimeError("use 64-bit Python on the Windows x64 acceptance host")
    forbidden = project / "assets/watch.jsonl"
    for command in ("dev", "--watch"):
        refused = subprocess.run([cli, command, "--log-file", forbidden], cwd=project,
                                 capture_output=True, timeout=remaining(deadline, 15))
        assert refused.returncode != 0 and b"assets" in refused.stderr and not forbidden.exists()
    main = project / "src/main.nim"
    manifest = project / "leaf.json"
    original_manifest = manifest.read_bytes()
    main.write_text("invalid Nim !!!", encoding="utf-8")
    failed = subprocess.run([cli, "--watch"], cwd=project, capture_output=True, timeout=remaining(deadline, 90))
    assert failed.returncode == 1 and b"Error:" in failed.stderr
    assert not list((project / "target/nim").glob("watch-*"))
    first, second = root.name + "-old", root.name + "-new"
    main.write_text(entry(first), encoding="utf-8")
    doctor = subprocess.run([cli, "doctor", "--json"], cwd=project, capture_output=True,
                            check=True, timeout=remaining(deadline, 45))
    compiler = Path(json.loads(doctor.stdout)["nim"])
    powershell = Path(os.environ["SystemRoot"]) / "System32/WindowsPowerShell/v1.0/powershell.exe"
    for interrupt in (False, True):
        log, tree = root / f"events-{interrupt}.jsonl", root / f"tree-{interrupt}.json"
        capture = root / "cli.txt"
        compile_pid = root / "compile.pid"
        env = dict(os.environ, LEAF_WATCH_TEST_MARKER=str(compile_pid))
        command = "dev" if interrupt else "--watch"
        if interrupt:
            manifest.write_bytes(b"{}")
            main.write_text("this is invalid Nim !!!", encoding="utf-8")
        with ExitStack() as stack:
            owned = Processes(stack)
            remaining(deadline, 1)
            # Scope any generated Ctrl+C to a private console, never the caller's.
            with capture.open("wb") as out:
                proc = subprocess.Popen([cli, command, "--log-file", log, "--dump-tree", tree],
                                        cwd=main.parent, stdout=out, stderr=out, env=env,
                                        creationflags=subprocess.CREATE_NEW_CONSOLE)
            until = partial(wait, proc, deadline)
            try:
                if interrupt:
                    error = until(lambda: event(log, "error", 1), "initial manifest error")
                    assert "project field" in error["message"]
                    manifest.write_bytes(original_manifest)
                    error = until(lambda: event(log, "error", 2), "initial compiler error")
                    assert "Error:" in error["message"]
                    main.write_text(entry(first), encoding="utf-8")
                generation = 3 if interrupt else 1
                pid = until(lambda: event(log, "ready", generation), "initial ready")["pid"]
                session, = (project / "target/nim").glob("watch-*")
                old = owned.pin(pid, session / str(generation) / "app.exe")
                assert window(first, pid), f"no visible {first} window for PID {pid}"
                original_tree = read_bounded(tree, 1024 * 1024)
                assert json.loads(original_tree)["title"] == first

                def start_gated(label, generation, setup=""):
                    main.write_text(entry(second, gate(label), setup), encoding="utf-8")
                    marker = project / (label + ".pid")
                    until(marker.exists, label)
                    return owned.pin(int(read_bounded(marker, 32)), session / str(generation) / "app.exe")

                if interrupt:
                    # Measure an ordinary edit without the deliberate startup gates below.
                    main.write_text(entry(second), encoding="utf-8")
                    saved = time.monotonic()
                    ready = until(lambda: event(log, "ready", 4), "dev replacement ready")
                    elapsed_ms = (time.monotonic() - saved) * 1000
                    new_pid = ready["pid"]
                    build_ms = ready["elapsed_ms"]
                    assert type(build_ms) is int and build_ms > 0
                    assert new_pid != pid
                    new = owned.pin(new_pid, session / "4" / "app.exe")
                    assert window(second, new_pid), f"no visible {second} window for PID {new_pid}"
                    assert json.loads(read_bounded(tree, 1024 * 1024))["title"] == second
                    owned.require_exit(old, remaining(deadline, 8))
                    print(f"leaf dev save to observed ready: {elapsed_ms:.0f} ms, "
                          f"build to ready: {build_ms} ms", flush=True)

                    # Keep a real Nim compiler (discovery or compile) and its child
                    # alive across Ctrl+C. The child exits itself if teardown fails.
                    main.write_text('''static:
  discard staticExec("""powershell.exe -NoProfile -NonInteractive -Command "[IO.File]::WriteAllText(($env:LEAF_WATCH_TEST_MARKER + '.tmp'), [string]$PID); [IO.File]::Move(($env:LEAF_WATCH_TEST_MARKER + '.tmp'), $env:LEAF_WATCH_TEST_MARKER); Start-Sleep -Seconds 45" """)
''', encoding="utf-8")
                    until(compile_pid.exists, "compiler fence")
                    helper = owned.pin(int(read_bounded(compile_pid, 32)), powershell)
                    # The private console can add another direct child alongside Nim.
                    query = (f"Get-CimInstance Win32_Process -Filter 'ParentProcessId={proc.pid}' "
                             f"-Property ProcessId | Where-Object {{$_.ProcessId -ne {new_pid}}} "
                             "| ForEach-Object {$_.ProcessId}")
                    result = subprocess.check_output([powershell, "-NoProfile", "-NonInteractive",
                                                      "-Command", query], timeout=remaining(deadline, 10))
                    compiling = owned.pin_unique([int(line) for line in result.splitlines()], compiler)
                    subprocess.run([sys.executable, "-c", """
import ctypes, sys, time
k = ctypes.windll.kernel32
assert k.AttachConsole(int(sys.argv[1]))
assert k.SetConsoleCtrlHandler(None, True)
assert k.GenerateConsoleCtrlEvent(0, 0)
time.sleep(0.25)
""", str(proc.pid)], creationflags=subprocess.DETACHED_PROCESS, check=True,
                                   timeout=remaining(deadline, 10))
                    assert proc.wait(timeout=remaining(deadline, 20)) == 130
                    for handle in (new, compiling, helper):
                        owned.require_exit(handle, remaining(deadline, 8))
                else:
                    main.write_text("this is invalid Nim !!!", encoding="utf-8")
                    error = until(lambda: event(log, "error", 2), "compiler error")
                    assert "Error:" in error["message"] and window(first, pid)
                    broken = start_gated("broken", 3, "demo.width = 0")
                    (project / "broken.release").touch()
                    error = until(lambda: event(log, "error", 3), "startup error")
                    assert "invalid window dimensions" in error["message"] and window(first, pid)
                    owned.require_exit(broken, remaining(deadline, 8))

                    late = start_gated("timeout", 4)  # never release this candidate
                    error = until(lambda: event(log, "error", 4), "real startup timeout")
                    assert "startup timeout" in error["message"] and window(first, pid)
                    owned.require_exit(late, remaining(deadline, 8))
                    assert not event(log, "ready", 4)
                    assert read_bounded(tree, 1024 * 1024) == original_tree

                    new = start_gated("replacement", 5)
                    assert window(first, pid)
                    (project / "replacement.release").touch()
                    new_pid = until(lambda: event(log, "ready", 5), "replacement ready")["pid"]
                    assert new_pid == owned.handles[new] and window(second, new_pid)
                    assert json.loads(read_bounded(tree, 1024 * 1024))["title"] == second
                    owned.require_exit(old, remaining(deadline, 8))
                    hwnd = window(second, new_pid)
                    assert hwnd and ctypes.windll.user32.PostMessageW(wintypes.HWND(hwnd), 0x10, 0, 0)
                    assert proc.wait(timeout=remaining(deadline, 20)) == 0
                    owned.require_exit(new, remaining(deadline, 8))
                output = read_bounded(capture, 4 * 1024 * 1024)
                assert b"Building #1" in output and b"Window ready in " in output and b" ms." in output
                assert b"Save changes to retry" in output
                if interrupt:
                    assert f"Window ready in {build_ms} ms.".encode() in output
                else:
                    assert b"Previous window still running" in output
                assert not list((project / "target/nim").glob("watch-*")), "leaked watch session"
                remaining(deadline, 1)  # do not report late checks as success
            except BaseException:
                try:
                    with capture.open("rb") as stream:
                        stream.seek(max(0, capture.stat().st_size - 8192))
                        print(stream.read(8192).decode(errors="replace"), file=sys.stderr)
                except OSError as error:
                    print(f"watch CLI log unavailable: {error}", file=sys.stderr)
                raise
            finally:
                cleanup_owned(proc, owned, sys.exc_info()[1])
    print("Passed: native watch, rollback/timeout, replacement and owned process exit on close/Ctrl+C")
    return 0


if __name__ == "__main__":
    if not __debug__:
        sys.exit("This test requires Python assertions (do not use -O).")
    with tempfile.TemporaryDirectory(prefix="leaf-watch-cli-") as tmp:
        sys.exit(exercise(Path(sys.argv[1]).resolve(strict=True), Path(tmp)))
