"""Verify Linux application packaging and desktop launch under Xvfb (GTK 4.14+)."""

import json
import os
from pathlib import Path
import signal
import subprocess
import sys
import tempfile
import time


def run(*args, cwd, env=None):
    return subprocess.run(args, cwd=cwd, env=env, check=True, text=True, timeout=120)


def test(cli, work):
    source = work / "project"
    (source / "assets").mkdir(parents=True)
    (source / "assets/label.txt").write_text("Relocated GTK package")
    icon = '<svg xmlns="http://www.w3.org/2000/svg" width="32" height="32"><rect width="32" height="32"/></svg>'
    (source / "assets/App Icon.svg").write_text(icon)
    (source / "leaf.json").write_text(json.dumps({
        "name": "Leaf's Desktop App", "identifier": "org.leaf.desktopapp", "version": "0.1.0",
        "entry": "main.nim", "include": ["main.nim", "assets"],
        "platforms": {"linux": {"icon": "assets/App Icon.svg"}},
    }))
    (source / "main.nim").write_text('''import leaf
import leaf/project
let title = readFile(asset("label.txt"))
component Example:
  view:
    text title
quit(run(app(Example, title = title)))
''')
    release = work / "release"
    run(cli, "pack", "--target", "linux", "--output", release, cwd=source)
    archive = "desktopapp-0.1.0-linux-x86_64.tar.gz"
    run("sha256sum", "-c", archive + ".sha256", cwd=release)
    run("tar", "-xzf", release / archive, cwd=work)
    xdg = work / "user desktop"
    receipt = work / "ready.json"
    env = dict(os.environ, XDG_DATA_HOME=str(xdg), LEAF_WATCH_READY=str(receipt),
               LEAF_WATCH_TOKEN="package-test", GDK_BACKEND="x11")
    env.pop("LEAF_PROJECT_ROOT", None)
    desktop = xdg / "applications/org.leaf.desktopapp.desktop"
    run("sh", work / "desktopapp/install-desktop.sh", cwd=work, env=env)
    assert f"Icon={work}/desktopapp/resources/App Icon.svg\n" in desktop.read_text()
    relocated = work / "搬迁=新版 $app 'quote' `literal` %"
    (work / "desktopapp").rename(relocated)
    run(relocated / "bin/desktopapp", "--check", cwd=work, env=env)
    assert not (relocated / "app/main.nim").exists()
    assert (relocated / "resources/App Icon.svg").read_text() == icon

    run("sh", relocated / "install-desktop.sh", cwd=work, env=env)
    assert f"Icon={relocated}/resources/App Icon.svg\n" in desktop.read_text()
    run("gio", "launch", desktop, cwd=work, env=env)
    pid = None
    try:
        deadline = time.monotonic() + 10
        while not receipt.exists():
            assert time.monotonic() < deadline, "desktop launch did not open a GTK window"
            time.sleep(0.05)
        record = json.loads(receipt.read_text())
        assert record["token"] == "package-test"
        pid = record["pid"]
        assert Path(f"/proc/{pid}/exe").resolve() == relocated / "bin/desktopapp"
        run("xdotool", "search", "--onlyvisible", "--all", "--pid", str(pid), "--name",
            "^Relocated GTK package$", cwd=work)
        print(f"Registered .desktop launched {relocated / 'bin/desktopapp'} and loaded its bundled asset")
    finally:
        if pid is not None:
            os.kill(pid, signal.SIGTERM)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="leaf-gtk-package-") as workspace:
        test(Path(sys.argv[1]).resolve(), Path(workspace))
