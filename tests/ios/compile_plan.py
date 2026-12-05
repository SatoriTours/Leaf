"""Linux offline check: NIM=/absolute/path/to/nim python3 tests/ios/compile_plan.py.

No SDK, Apple compiler, simulator, browser, executable bundle or install is used.
"""
import hashlib
import json
import os
from pathlib import Path
import plistlib
import shlex
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
NIM = os.environ.get("NIM", "nim")


def run(args, cwd=ROOT, ok=True):
    result = subprocess.run(args, cwd=cwd, capture_output=True, text=True, timeout=120)
    if (result.returncode == 0) != ok:
        raise AssertionError((args, result.returncode, result.stderr[-4000:]))
    return result


def check(work):
    def compile_tool(name, source):
        tool = work / name
        run([NIM, "c", "--warnings:off", "--hints:off", "--out:" + str(tool),
             "--nimcache:" + str(work / (name + "-cache")), str(ROOT / source)])
        return tool

    leaf = compile_tool("leaf", "src/leaf_cli.nim")
    inputs = compile_tool("inputs", "tests/ios/build_inputs.nim")
    app = work / "Scene & 中文"
    run([leaf, "init", app], cwd=work)
    rejected = run([leaf, "build", "--target", "ios"], cwd=app, ok=False)
    assert "Apple silicon Mac with Xcode and the iphonesimulator SDK" in rejected.stderr
    assert not (app / "target").exists()
    assert hashlib.sha256((app / "src/app.nim").read_bytes()).hexdigest() == (
        "2a92a6ec714450814be7badec1b7f5225fc895582bbd1de936078ac8f00da364")
    # Unresolved values to inspect quoting and target selection, never created or executed.
    clang, sdk = "/unresolved Xcode/clang", "/unresolved Simulator SDK"
    args = json.loads(run([inputs, app, work, ROOT / "src", clang, sdk]).stdout)
    staged = work / "contents"
    info = plistlib.loads((staged / "Info.plist").read_bytes())
    manifest = json.loads((app / "leaf.json").read_text())
    assert info["CFBundleDisplayName"] == app.name and info["CFBundleIdentifier"] == manifest["identifier"]
    assert info["CFBundleExecutable"] == "LeafApplication"
    assert info["MinimumOSVersion"] == "15.0" and info["CFBundleSupportedPlatforms"] == ["iPhoneSimulator"]
    scenes = info["UIApplicationSceneManifest"]
    assert scenes["UIApplicationSupportsMultipleScenes"] is False
    config, = scenes["UISceneConfigurations"]["UIWindowSceneSessionRoleApplication"]
    assert (config["UISceneClassName"], config["UISceneDelegateClassName"]) == ("UIWindowScene", "LeafSceneDelegate")
    assert sorted(p.relative_to(staged).as_posix() for p in staged.rglob("*") if p.is_file()) == [
        "Info.plist", "assets/message.txt"]
    assert (staged / "assets/message.txt").read_bytes() == (app / "assets/message.txt").read_bytes()
    assert args[-2] == "--out:" + str(work / info["CFBundleExecutable"])
    assert args[-1] == str(app / manifest["platforms"]["ios"]["entry"])
    run([NIM, *args[:-1], "--compileOnly:on", args[-1]], cwd=app)
    ios = json.loads((work / "ios-cache/LeafApplication.json").read_text())
    commands = [shlex.split(cmd) for _, cmd in ios["compile"]] + [shlex.split(ios["linkcmd"])]
    for cmd in commands:
        assert cmd[0] == clang
        assert cmd[cmd.index("-target")+1] == "arm64-apple-ios15.0-simulator"
        assert cmd[cmd.index("-isysroot")+1] == sdk
    bridges = [(p, cmd) for p, cmd in ios["compile"] if p.endswith(".m")]
    assert len(bridges) == 1 and bridges[0][0].endswith("/uikit/bridge.m") and "-fobjc-arc" in bridges[0][1]
    assert "-framework UIKit" in ios["linkcmd"] and "AppKit" not in ios["linkcmd"]
    generated = list((work / "ios-cache").glob("*.nim.c"))
    assert any("projectDemoApp__" in p.read_text() for p in generated if p.name.endswith("app.nim.c"))
    assert not list((work / "ios-cache").glob("*.o")) and not (work / "LeafApplication").exists()
    print(f"iOS: {len(generated)} generated C units, 1 ARC UIKit bridge; clang/triple/SDK in every command")
    for osname, module, headless in [("macosx", "main", False), ("macosx", "main", True)]:
        cache = work / ("headless-cache" if headless else "mac-cache")
        flags = ["-d:leafHeadlessOnly"] if headless else []
        run([NIM, "c", "--compileOnly:on", "--os:"+osname, "--cpu:arm64", "--cc:clang",
             "--skipUserCfg:on", "--skipProjCfg:on", "--skipParentCfg:on", "--deepcopy:on",
             "--path:"+str(ROOT/"src"), "--nimcache:"+str(cache), "--out:"+str(work/"Desktop"),
             *flags, app / f"src/{module}.nim"], cwd=app)
        plan = json.loads((cache/"Desktop.json").read_text())
        assert ("-framework AppKit" in plan["linkcmd"]) != headless and "UIKit" not in plan["linkcmd"]
        assert not any("uikit" in p for p, _ in plan["compile"])
        assert not list(cache.glob("*.o"))
        print(f"macOS {'headless' if headless else 'GUI'}: {len(list(cache.glob('*.nim.c')))} generated C units; no UIKit")
    print("Verified init, Linux toolchain refusal, staged asset bytes and parsed plist. No Apple SDK compilation.")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="leaf-ios-plan-") as tmp:
        check(Path(tmp))
