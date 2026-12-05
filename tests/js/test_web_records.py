#!/usr/bin/env python3
"""Linux integration: python3 tests/js/test_web_records.py LEAF NIM"""
import json
import os
from pathlib import Path
import subprocess
import tempfile
import zipfile

from test_web_run_watch import NIM, ROOT, Watch, page_bytes, page_path, run, succeed


def check_host(tmp):
    # A real mount with a separate, disposable file-storage quota.
    js = tmp / "host.js"
    subprocess.run([NIM, "js", "-d:release", "--jsbigint64:on", "-d:leafWebIdentifier=org.test.host",
                    "--out:" + str(js), "tests/js/test_web_record_host.nim"],
                   cwd=ROOT, check=True, timeout=40)
    html = tmp / "host.html"
    html.write_text('<meta charset="utf-8"><div id="leaf-root"></div><output id="result"></output>'
                    '<script id="leaf-assets" type="application/octet-stream"></script>'
                    '<script src="host.js"></script>')
    subprocess.run(["node", ROOT / "tests/js/browser_dom.mjs", "--records", html,
                    '{"hostCheck":true}', tmp / "quota-profile"], check=True, timeout=50)


def check(tmp):
    env = dict(os.environ, NIM=str(NIM), LEAF_LIBRARY=str(ROOT / "src"))
    source = (ROOT / "examples/web_records/src/app.nim").read_bytes()

    def project(parent):
        root = tmp / "记录 # 空格" / parent / "Notes"
        succeed(run(env, tmp, "init", root))
        (root / "src/app.nim").write_bytes(source)
        return root

    def open_page(page, expected, **action):
        for content in page_bytes(page):
            assert all(str(path).encode() not in content for path in (tmp, ROOT))
        subprocess.run(["node", ROOT / "tests/js/browser_dom.mjs", "--records", page,
                        json.dumps(dict(expected=expected, **action)), tmp / "profile"],
                       check=True, timeout=50)

    def run_page(root):
        return page_path(succeed(run(env, root / "src", "run", "--target", "web",
                                     "--no-open")).strip(), root)

    first, other = project("A"), project("B")
    def edit_manifest(root, **fields):
        path = root / "leaf.json"
        manifest = json.loads(path.read_text())
        manifest.update(fields)
        path.write_text(json.dumps(manifest))
    # Identical display name, slug, code and key; only the full identifier differs.
    edit_manifest(other, identifier="org.other.notes")
    old, second = run_page(first), run_page(other)
    snapshot = page_bytes(old)
    note = '中文 "今日" 🙂'
    open_page(old, "No record", save=note)
    open_page(old, "Saved: " + note)
    open_page(second, "No record", save="Other")
    with Watch(env, first, "--no-open") as watch:
        initial = watch.page()
        open_page(initial, "Saved: " + note)
        edit_manifest(first, name="Renamed Notes")
        updated = watch.page()
        assert len({initial, updated, old}) == 3
        open_page(updated, "Saved: " + note, save="更新")
        watch.quit()
    assert page_bytes(old) == snapshot
    open_page(old, "Saved: 更新", save="")
    open_page(second, "Saved: Other")
    succeed(run(env, first, "pack", "--target", "web"))
    package, = (first / "dist").glob("*.zip")
    with zipfile.ZipFile(package) as archive:
        archive.extractall(tmp / "解包 offline")
    packaged, = (tmp / "解包 offline").glob("*/index.html")
    open_page(packaged, "Saved: ")
    print("PASS process restart, project isolation, new watch pages, old page after watch exit, "
          "empty vs missing, unpacked offline ZIP", flush=True)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="leaf-web-records-") as directory:
        check_host(Path(directory))
        check(Path(directory))
