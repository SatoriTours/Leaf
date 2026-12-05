"""Offline pack regression: run with a Leaf CLI, matching project root and its signed APK."""
import os
import subprocess
import sys
import tempfile
from pathlib import Path
from zipfile import ZIP_DEFLATED, ZipFile

cli, project, original = map(Path, sys.argv[1:])
sdk = Path(os.environ["ANDROID_HOME"])
tools = sdk / "build-tools/36.0.0"

def run(args, **kw):
    return subprocess.run(args, capture_output=True, text=True, timeout=45, **kw)

with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    with ZipFile(original) as src:
        lib = next(n for n in src.namelist() if n.startswith("lib/") and n.endswith(".so"))
        library = src.read(lib)
    for policy in ("false", "true", "absent"):
        attr = "" if policy == "absent" else f'android:extractNativeLibs="{policy}"'
        manifest = root / "AndroidManifest.xml"
        manifest.write_text('<manifest xmlns:android="http://schemas.android.com/apk/res/android" '
                            f'package="dev.leaf.fixture"><application {attr}/></manifest>')
        apk = root / f"{policy}.apk"
        run([tools / "aapt2", "link", "--manifest", manifest, "-I",
             sdk / "platforms/android-36/android.jar", "-o", apk], check=True)
        with ZipFile(apk, "a") as archive:
            archive.writestr(lib, library, compress_type=ZIP_DEFLATED)
        final = root / f"{policy}-aligned.apk"
        run([tools / "zipalign", "-P", "16", "4", apk, final], check=True)
        tree = run([tools / "aapt2", "dump", "xmltree", final, "--file", "AndroidManifest.xml"],
                   check=True).stdout
        flags = [s.strip() for s in tree.splitlines() if ":extractNativeLibs(" in s]
        assert (not flags if policy == "absent" else len(flags) == 1 and flags[0].endswith("=" + policy))
        with ZipFile(final) as archive:
            assert archive.getinfo(lib).compress_type == ZIP_DEFLATED
        out = root / ("output-" + policy)
        p = run([cli, "pack", "--target", "android", "--binary", final, "--output", out], cwd=project)
        log = p.stdout + p.stderr
        expected = ("extractNativeLibs=false requires STORED: " + lib if policy == "false"
                    else "DOES NOT VERIFY")
        assert p.returncode != 0 and expected in log, (policy, log[-900:])
        assert not list(out.iterdir())
        print(policy, "DEFLATED", lib, "->", expected, "(nothing published)")
