#!/usr/bin/env python3
"""Build and drive the actual desktop example projects, with JSONL measurements."""

import argparse
from contextlib import closing, contextmanager
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import sqlite3
import subprocess
import sys
import time

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "benchmarks"))
from desktop_host import native_host, require

APPS = {
    "bookshelf": ("bookshelf", "Leaf · 我的书架"),
    "notes": ("native_notes", "Leaf Notes"),
    "gallery": ("component_gallery", "Leaf · 原生组件画廊"),
}
WINDOWS = sys.platform == "win32"
SUFFIX = ".exe" if WINDOWS else ""


def now():
    return time.perf_counter_ns()


def ms(start):
    return round((now() - start) / 1_000_000, 3)


def run(command, log, cwd=ROOT, env=None, deadline=300):
    with log.open("wb") as stream:
        print(*command, flush=True)
        result = subprocess.run(command, cwd=cwd, env=env, stdout=stream,
                                stderr=subprocess.STDOUT, timeout=deadline)
    print(f"exit={result.returncode} log={log}", flush=True)
    require(result.returncode == 0, f"command failed; see {log}")


def build(output):
    nim = shutil.which(os.environ.get("NIM", "nim"))
    require(nim, "Nim is required to build the desktop examples")
    run([nim, "--version"], output / "nim-version.log")
    cli = output / f"leaf{SUFFIX}"
    env = dict(os.environ, NIM=nim, LEAF_LIBRARY=str(ROOT / "src"))
    run([nim, "c", "-d:release", "--parallelBuild:2", f"--nimcache:{output / 'cli-cache'}",
         f"--out:{cli}", "src/leaf_cli.nim"], output / "build-cli.log", env=env)
    for app, (directory, _) in APPS.items():
        project = output / "projects" / directory
        shutil.copytree(ROOT / "examples" / directory, project,
                        ignore=shutil.ignore_patterns("target", "dist"))
        target = "windows" if WINDOWS else "linux"
        run([str(cli), "build", "--target", target, "--output", str(output / f"{app}{SUFFIX}")],
            output / f"build-{app}.log", cwd=project, env=env)


def tree_nodes(node):
    yield node
    for child in node["children"]:
        yield from tree_nodes(child)


class Session:
    def __init__(self, host, process, window, directory, scale, measurements):
        self.host = host
        self.process = process
        self.window = window
        self.directory = directory
        self.scale = scale
        self.measurements = measurements

    def tree(self):
        try:
            return list(tree_nodes(json.loads((self.directory / "tree.json").read_text(
                encoding="utf-8"))["root"]))
        except (FileNotFoundError, PermissionError):
            return []

    def wait(self, label, check, seconds=6):
        deadline = time.monotonic() + seconds
        while time.monotonic() < deadline:
            code = self.process.poll()
            require(code is None, f"app exited with code {code} while waiting for {label}")
            value = check()
            if value:
                return value
            time.sleep(0.02)
        raise RuntimeError(f"timeout waiting for {label}; see {self.directory}")

    def text(self, expected):
        return any(node["text"] == expected for node in self.tree())

    def search(self, expected):
        return any(node["kind"] == "input" and node["id"].endswith("/k:6:search")
                   and node["text"] == expected for node in self.tree())

    def rows(self):
        return next((tuple(child["list_index"] for child in node["children"])
                     for node in self.tree() if node["id"].endswith("/k:5:notes")
                     and node["kind"] == "virtual_list"), ())

    def mouse(self, x, y, button=1, count=1):
        self.host.mouse(self.window, round(x * self.scale), round(y * self.scale), button, count)

    def click(self, point, kind, caption=None):
        if WINDOWS:
            self.host.mouse(self.window, *self.host.control_point(self.window, kind, caption))
        else:
            self.mouse(*point)

    def measure(self, phase, start=None, **data):
        if start is not None:
            data["elapsed_ms"] = ms(start)
        self.measurements.append({"phase": phase, **data,
                                  **self.host.resources(self.process)})

    def resize(self, width, height):
        desired = round(width * self.scale), round(height * self.scale)
        start = now()
        self.host.resize(self.window, *desired)
        self.wait(f"native client {desired}", lambda: self.host.size(self.window) == desired)
        self.measure("resize_client", start, client_px=desired)

    def idle(self, seconds):
        log = self.directory / "events.jsonl"
        before = self.host.resources(self.process)
        size = log.stat().st_size if log.exists() else 0
        start = now()
        time.sleep(seconds)
        after = self.host.resources(self.process)
        with log.open("rb") as stream:
            stream.seek(size)
            records = stream.readlines()
        self.measure("idle", start, cpu_delta_ms=round(after["cpu_ms"] - before["cpu_ms"], 3),
                     rss_delta_bytes=after["rss_bytes"] - before["rss_bytes"],
                     diagnostic_records=len(records))

    def verify_log(self):
        records = [json.loads(line) for line in (self.directory / "events.jsonl").read_bytes().splitlines()]
        require(not any(record["status"] == "error" for record in records),
                f"native diagnostics contain a failure; see {self.directory}")


@contextmanager
def launched(host, binary, title, args, directory, scale, measurements):
    directory.mkdir()
    env = dict(os.environ, LEAF_WATCH_READY=str(directory / "ready.json"),
               LEAF_WATCH_TOKEN="desktop-test", LEAF_PROJECT_ROOT=str(binary.parent))
    if not WINDOWS:
        env.update(GDK_BACKEND="x11", GDK_SCALE=str(int(scale)), GTK_THEME="Adwaita",
                   GSK_RENDERER="cairo", G_DEBUG="fatal-criticals", GTK_A11Y="none")
    command = [str(binary), *args, "--log-file", str(directory / "events.jsonl"),
               "--dump-tree", str(directory / "tree.json")]
    print(f"{directory.name}: {command}", flush=True)
    with (directory / "process.log").open("wb") as log:
        start = now()
        process = subprocess.Popen(command, cwd=directory, env=env, stdout=log, stderr=subprocess.STDOUT)
        session = Session(host, process, None, directory, scale, measurements)
        try:
            def ready():
                try:
                    return json.loads((directory / "ready.json").read_text(encoding="utf-8")) == {
                        "version": 1, "pid": process.pid, "token": env["LEAF_WATCH_TOKEN"]}
                except (FileNotFoundError, PermissionError):
                    return False

            session.wait("mapped native host readiness", ready, seconds=15)
            session.measure("startup_ready", start)
            session.window = session.wait(f"native window {title!r}",
                                          lambda: host.window(process.pid, title))
            host.prepare(session.window, scale)
            session.measure("startup_client", client_px=host.size(session.window))
            yield session
            host.close(session.window)
            code = process.wait(timeout=8)
            print(f"{directory.name}: application exit={code}", flush=True)
            require(code == 0, f"{title} exited with code {code}")
            session.verify_log()
        finally:
            if process.poll() is None:
                process.kill()
                print(f"{directory.name}: forced cleanup exit={process.wait(timeout=5)}", flush=True)


def filter_empty(session, point, empty_check, reset_check):
    session.click(point, "EDIT")
    start = now()
    session.host.type("zzleaf")
    session.wait("input changes search to an empty result", lambda: session.search("zzleaf") and empty_check())
    session.measure("input_empty", start)
    start = now()
    session.host.key("ctrl+a")
    session.host.key("BackSpace")
    session.wait("clearing search restores results", lambda: session.search("") and reset_check())
    session.measure("input_reset", start)


def bookshelf(session):
    def count():
        return next((node["list"]["count"] for node in session.tree()
                     if node["kind"] == "virtual_list"), None)

    session.wait("four books", lambda: count() == 4)
    filter_empty(session, (100, 70), lambda: count() == 0, lambda: count() == 4)
    session.resize(420, 300)
    session.wait("book list remains after resize", lambda: count() == 4)


def notes(session):
    session.wait("64 Notes rows", lambda: session.text("64 份笔记") and session.rows())
    filter_empty(session, (65, 80), lambda: session.text("0 份笔记"),
                 lambda: session.text("64 份笔记") and session.rows())
    session.resize(860, 610)
    before = session.wait("initial mounted notes", session.rows)
    start = now()
    session.mouse(290, 350, button=5, count=6)
    after = session.wait("wheel maps different Notes rows",
                         lambda: (rows := session.rows()) and max(rows) > max(before) and rows)
    session.measure("scroll_down", start, before=before, after=after)
    start = now()
    session.mouse(290, 350, button=4, count=6)
    after = session.wait("reverse wheel returns to the start",
                         lambda: (rows := session.rows()) and min(rows) == min(before) and rows)
    session.measure("scroll_up", start, after=after)


def gallery(session, theme):
    session.wait("Gallery button demo", lambda: session.text("本地动作次数：0；关闭请求：0"))
    if theme == "dark":
        start = now()
        width = session.host.size(session.window)[0] / session.scale
        session.click((width - 48, 70), "BUTTON", "切换深色")
        session.wait("Gallery switched to dark", lambda: session.text("切换浅色"))
        session.measure("switch_theme", start)
    session.resize(780, 525)
    start = now()
    session.click((75, 359), "BUTTON", "新建草稿")
    session.wait("Gallery action changes the model", lambda: session.text("本地动作次数：1；关闭请求：0"))
    session.measure("button_action", start)


def modal(host, binary, output):
    with launched(host, binary, "Modal fixture", [], output, 1, []) as session:
        session.mouse(85, 20)
        popup = session.wait("mapped X11 confirmation dialog",
                             lambda: host.window(session.process.pid, "安全确认"))
        session.mouse(570, 360)
        host.xdo("windowfocus", popup)
        session.host.key("Escape")
        session.wait("first Escape asks for dismissal", lambda: session.text("requests=1 confirms=0 cancels=0"))
        session.host.key("Escape")
        session.wait("second Escape closes", lambda: session.text("requests=2 confirms=0 cancels=0")
                     and not host.window(session.process.pid, "安全确认"))
        host.xdo("windowfocus", session.window)
        session.mouse(85, 20)
        popup = session.wait("reopened modal", lambda: host.window(session.process.pid, "安全确认"))
        host.xdo("windowfocus", popup)
        host.key("space")
        session.wait("focused Cancel requests dismissal and invokes cancel",
                     lambda: session.text("requests=3 confirms=0 cancels=1")
                     and not host.window(session.process.pid, "安全确认"))


def notes_fixture(binary, output):
    seed = output / "notes-fixture.sqlite3"
    run([str(binary), "--database", str(seed), "--check"], output / "notes-fixture.log",
        cwd=output, deadline=20)
    with closing(sqlite3.connect(seed)) as db, db:
        db.execute("DELETE FROM notes")
        db.executemany("INSERT INTO notes(title,body,tag,updated,favorite,archived) VALUES(?,?,?,?,0,0)",
                       [(f"Desktop fixture {i:02}", "Native desktop test body", "项目",
                         f"2026-01-{i // 24 + 1:02} {i % 24:02}:00") for i in range(64)])
    return seed


def drive(options, host, output):
    if not options.binaries:
        build(output)
    binaries = Path(options.binaries).resolve() if options.binaries else output
    names = options.app or list(APPS)
    paths = {app: binaries / f"{app}{SUFFIX}" for app in names}
    fixture = notes_fixture(paths["notes"], output) if "notes" in paths else None
    sha = {app: hashlib.sha256(path.read_bytes()).hexdigest() for app, path in paths.items()}
    failures = 0
    with (output / "measurements.jsonl").open("w", encoding="utf-8") as report:
        for scale in options.scale or [1]:
            for theme in options.theme or ["light", "dark"]:
                for iteration in range(1, options.repeat + 1):
                    for app, binary in paths.items():
                        case = output / f"{app}-{theme}-{scale:g}x-{iteration}"
                        measurements = []
                        args = []
                        if app == "notes":
                            database = output / (case.name + ".sqlite3")
                            shutil.copyfile(fixture, database)
                            args = ["--database", str(database), "--theme", theme]
                        elif app == "bookshelf" and theme == "dark":
                            args = ["--dark"]
                        status = "failed"
                        error = None
                        try:
                            with launched(host, binary, APPS[app][1], args, case, scale, measurements) as session:
                                if app == "bookshelf":
                                    bookshelf(session)
                                elif app == "notes":
                                    notes(session)
                                else:
                                    gallery(session, theme)
                                session.idle(options.idle_seconds)
                            status = "passed"
                        except (RuntimeError, OSError, subprocess.SubprocessError) as exc:
                            failures += 1
                            error = str(exc)
                            print(f"{case.name}: {error}", file=sys.stderr, flush=True)
                        finally:
                            report.write(json.dumps({
                                "app": app, "theme": theme, "scale": scale, "iteration": iteration,
                                "platform": platform.platform(), "binary_sha256": sha[app],
                                "status": status, "error": error, "measurements": measurements,
                            }) + "\n")
                            report.flush()
    require(not failures, f"{failures} desktop cases failed; see {output / 'measurements.jsonl'}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", required=True, help="new directory for logs, build and measurements")
    parser.add_argument("--build-only", action="store_true")
    parser.add_argument("--binaries", help="reuse a previous build-only directory")
    parser.add_argument("--modal", type=Path, help="drive the Linux modal fixture instead of examples")
    parser.add_argument("--app", action="append", choices=APPS)
    parser.add_argument("--theme", action="append", choices=["light", "dark"])
    parser.add_argument("--scale", action="append", type=float,
                        choices=[1, 1.25, 1.5, 1.75, 2] if WINDOWS else [1, 2])
    parser.add_argument("--repeat", type=int, default=1)
    parser.add_argument("--idle-seconds", type=float, default=2)
    options = parser.parse_args()
    require(1 <= options.repeat <= 25 and 0 < options.idle_seconds <= 60, "invalid repeat/idle bounds")
    output = Path(options.output).resolve()
    if options.modal:
        modal(native_host(), options.modal.resolve(), output)
        return
    output.mkdir()
    if options.build_only:
        build(output)
    else:
        drive(options, native_host(), output)


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, OSError, subprocess.SubprocessError) as error:
        print(f"Desktop test failed: {error}", file=sys.stderr)
        sys.exit(1)
