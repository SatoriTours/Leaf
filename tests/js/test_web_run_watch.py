#!/usr/bin/env python3
"""Integration: python3 tests/js/test_web_run_watch.py LEAF NIM [SCREENSHOT_DIR].
Uses Linux xdg-open and signal semantics, an installed Chromium/Node, and no desktop/server.
"""
import json
import os
from pathlib import Path
import selectors
import signal
import subprocess
import sys
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
LEAF, NIM = map(lambda p: Path(p).resolve(), sys.argv[1:3])
SCREENSHOTS = Path(sys.argv[3]).resolve() if len(sys.argv) > 3 else None


def run(env, cwd, *args):
    return subprocess.run([LEAF, *args], env=env, cwd=cwd, text=True,
                          capture_output=True, timeout=30)


def succeed(result):
    assert result.returncode == 0, (result.stdout, result.stderr)
    return result.stdout


def page_path(line, root):
    page = Path(line)
    assert page.is_absolute() and page.name == "index.html"
    assert page.parent.parent == root / "target/web", page
    assert set(p.name for p in page.parent.iterdir()) == {"index.html", "app.js"}, page
    return page


def page_bytes(page):
    return tuple(p.read_bytes() for p in [page, page.with_name("app.js")])


def browser(page, expected, tmp, label):
    asset = tmp / "expected.txt"
    asset.write_text(expected, encoding="utf8")
    png_dir = SCREENSHOTS if SCREENSHOTS and label != "run-no-open" else tmp
    png = png_dir / (label + ".png")
    print(f"{label}: {page}", flush=True)
    subprocess.run(["node", ROOT / "tests/js/browser_dom.mjs", "--project", page, asset, png],
                   check=True, timeout=50)


def executable(path, body):
    path.write_text("#!" + sys.executable + "\n" + body, encoding="utf8")
    path.chmod(0o700)


def until(action, seconds=12):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if value := action():
            return value
        time.sleep(0.01)
    raise AssertionError("timed out waiting for test milestone")


class Watch:
    def __init__(self, env, root, *args):
        self.root = root
        self.proc = subprocess.Popen([LEAF, "--watch", "--target", "web", *args],
                                     cwd=root / "src", env=env, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, start_new_session=True)
        self.log = []
        self.buffer = b""
        self.stream = selectors.DefaultSelector()
        self.stream.register(self.proc.stdout, selectors.EVENT_READ)

    def __enter__(self):
        return self

    def __exit__(self, *_):
        try:
            if self.proc.poll() is None:
                os.killpg(self.proc.pid, signal.SIGINT)
                try:
                    self.proc.wait(timeout=5)
                except subprocess.TimeoutExpired:
                    self.proc.kill()
                    self.proc.wait(timeout=5)
        finally:
            self.stream.close()
            self.proc.stdout.close()

    def line(self, predicate, timeout=12):
        deadline = time.monotonic() + timeout
        while True:
            ending = self.buffer.find(b"\n")
            if ending >= 0:
                line = self.buffer[:ending].decode("utf8")
                self.buffer = self.buffer[ending + 1:]
                self.log.append(line)
                if predicate(line):
                    return line
                continue
            if not self.stream.select(max(0, deadline - time.monotonic())):
                return None
            chunk = os.read(self.proc.stdout.fileno(), 65536)
            assert chunk, (self.proc.poll(), self.log)
            self.buffer += chunk

    def page(self):
        line = self.line(lambda s: s.startswith("/") and s.endswith("/index.html"))
        assert line, self.log
        return page_path(line, self.root)

    def failed(self, reason):
        error = self.line(lambda s: "Web watch build failed" in s)
        assert error and reason in error, self.log

    def quit(self):
        os.killpg(self.proc.pid, signal.SIGINT)
        assert self.proc.wait(timeout=8) == 130, self.log
        assert not list((self.root / "target/web").glob(".compile-*")), self.log


def main(tmp):
    env = dict(os.environ, NIM=str(NIM), LEAF_LIBRARY=str(ROOT / "src"))
    calls = tmp / "opener.jsonl"
    bin_dir = tmp / "commands"
    bin_dir.mkdir()
    empty_bin = tmp / "empty bin"
    empty_bin.mkdir()
    executable(bin_dir / "xdg-open", """import json, os, sys
with open(os.environ["CALLS"], "a") as f:
    f.write(json.dumps(sys.argv[1:]) + "\\n")
sys.exit(int(os.environ.get("OPEN_EXIT", "0")))
""")
    env.update(PATH=str(bin_dir) + os.pathsep + env["PATH"], CALLS=str(calls))

    def requests():
        return [json.loads(line) for line in calls.read_text().splitlines()] if calls.exists() else []

    def project(name):
        root = tmp / "空 格 # % + &" / name
        succeed(run(env, tmp, "init", root))
        return root

    help_text = succeed(run(env, tmp, "--help"))
    assert succeed(run(env, tmp)) == succeed(run(env, tmp, "run")) == help_text
    assert run(env, tmp, "pack", "--target", "web").returncode == 1

    root = project("Demo")
    cwd = root / "src"
    source = cwd / "web.nim"
    original = source.read_text(encoding="utf8")
    asset = root / "assets/message.txt"
    initial = asset.read_text(encoding="utf8")
    path = page_path(succeed(run(env, cwd, "run", "--no-open", "--target", "web")).strip(), root)
    assert not requests()
    browser(path, initial, tmp, "run-no-open")

    path = page_path(succeed(run(env, cwd, "run", "--target", "web")).strip(), root)
    assert requests() == [[path.as_uri()]], requests()
    failed = run(dict(env, OPEN_EXIT="7"), cwd, "run", "--target", "web")
    page_path(failed.stdout.strip(), root)
    assert failed.returncode == 1 and "status 7" in failed.stderr and "manually" in failed.stderr
    missing = run(dict(env, PATH=str(empty_bin)), cwd, "run", "--target", "web")
    page_path(missing.stdout.strip(), root)
    assert missing.returncode == 1 and "xdg-open" in missing.stderr and "not found" in missing.stderr
    assert len(requests()) == 2
    print("PASS subdirectory run, --no-open, exact file URL, nonzero and missing launcher", flush=True)

    gate, ready, release = (tmp / name for name in ["hold", "ready", "release"])
    shim = bin_dir / "gated-nim"
    executable(shim, """import os, pathlib, subprocess, sys, time
gate, ready, release = (pathlib.Path(os.environ[k]) for k in ["GATE", "READY", "RELEASE"])
status = subprocess.call([os.environ["REAL_NIM"], *sys.argv[1:]])
if status == 0 and gate.exists():
    gate.unlink()
    temp = ready.with_suffix(".tmp")
    temp.write_text(str(os.getpid()))
    temp.replace(ready)
    for _ in range(300):
        if release.exists():
            break
        time.sleep(.05)
sys.exit(status)
""")
    watch_env = dict(env, NIM=str(shim), REAL_NIM=str(NIM),
                     GATE=str(gate), READY=str(ready), RELEASE=str(release))

    def builds(r=root):
        return set((r / "target/web").glob("build-*"))

    def asset_text(text):
        asset.write_text(text, encoding="utf8")

    with Watch(watch_env, root) as watch:
        first = watch.page()
        until(lambda: len(requests()) == 3)
        assert requests()[-1] == [first.as_uri()]
        previous, existing = page_bytes(first), builds()
        source.write_text("invalid ?? nim syntax\n", encoding="utf8")
        watch.failed("Nim JS compile failed")
        assert watch.line(lambda s: "web.nim(" in s and "Error:" in s)
        assert builds() == existing and page_bytes(first) == previous
        browser(first, initial, tmp, "watch-old-after-failure")

        source.write_text(original, encoding="utf8")
        fixed = watch.page()
        assert fixed != first and builds() == existing | {fixed.parent}

        asset_text("资产：重建版本\n")
        asset_only = watch.page()
        assert asset_only not in [fixed, first] and page_bytes(asset_only)[0] != previous[0]

        # Hold a candidate after the real compiler has consumed staged inputs.
        # Edits after its staging must not publish that candidate as latest.
        existing = builds()
        gate.touch()
        asset_text("过期候选：禁止发布\n")
        until(ready.exists)
        asset_text("又一次快速修改\n")
        asset_text("最新资产 # % 中文\n")
        release.touch()
        latest = watch.page()
        assert builds() == existing | {latest.parent}, (builds(), watch.log)
        browser(latest, "最新资产 # % 中文\n", tmp, "watch-latest")
        assert page_bytes(first) == previous

        # The manifest itself triggers a build, excluding output/non-input edits.
        manifest = root / "leaf.json"
        manifest.write_bytes(manifest.read_bytes() + b"\n")
        watch.page()
        existing = builds()
        (root / "dist").mkdir()
        for folder in ["dist", "target", "."]:
            (root / folder / "unrelated.nim").write_text("not an input", encoding="utf8")
        assert watch.line(lambda s: s.endswith("/index.html"), timeout=1) is None
        assert builds() == existing and len(requests()) == 3

        ready.unlink()
        release.unlink()
        gate.touch()
        asset_text("停止时的未发布候选\n")
        until(ready.exists)
        pid = int(ready.read_text())
        watch.quit()
        assert builds() == existing
        # The compiler stand-in must be gone (not merely left in the background).
        try:
            os.kill(pid, 0)
        except ProcessLookupError:
            pass
        else:
            raise AssertionError("compiler remained alive after watch exited")
    print("PASS watch replacement, old page after compile failure, asset/manifest edits, "
          "supersession, no self-trigger, one open, and Ctrl+C cleanup", flush=True)

    broken = project("Recovery")
    manifest = broken / "leaf.json"
    good = manifest.read_bytes()
    manifest.write_text("{broken", encoding="utf8")
    with Watch(env, broken, "--no-open") as watch:
        watch.failed("leaf.json")
        assert not builds(broken)
        entry = broken / "src/web.nim"
        entry.write_text("invalid ?? nim syntax\n", encoding="utf8")
        manifest.write_bytes(good)
        watch.failed("Nim JS compile failed")
        assert not builds(broken)
        entry.write_text(original, encoding="utf8")
        watch.page()
        assert len(builds(broken)) == 1 and len(requests()) == 3
        watch.quit()
    print("PASS initially broken manifest and first compile failure recover in the same watch", flush=True)


if __name__ == "__main__":
    assert sys.platform.startswith("linux"), "test requires Linux"
    if SCREENSHOTS:
        SCREENSHOTS.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="leaf-web-run-watch-") as directory:
        main(Path(directory))
