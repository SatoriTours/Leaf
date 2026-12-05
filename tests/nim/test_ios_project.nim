import std/[os, json, tempfiles, unittest, strutils]
import leaf/[cli_options, core, ios_build, project]

suite "iOS Simulator project contract":
  test "only build accepts ios and it owns its output and backend":
    check parseCli(@["build", "--target", "ios"]).kind == ccBuild
    for command in ["run", "doctor", "--watch", "pack"]:
      expect UiError: discard parseCli(@[command, "--target", "ios"])
    for option in ["--output", "--backend", "--device"]:
      expect UiError: discard parseCli(@["build", "--target", "ios", option, "native"])
  test "init includes a thin entry and recognizes the exact preceding web template":
    let tmp = createTempDir("leaf-ios-project-", "")
    defer: removeDir(tmp)
    let root = tmp / "Counter"
    initProject(root)
    let manifest = root / "leaf.json"
    var config = parseFile(manifest)
    require "ios" in config["platforms"]
    check config["platforms"]["ios"] == %*{"entry":"src/ios.nim"}
    check "projectDemoApp" in readFile(root / "src/ios.nim")
    check matchesMinimalTemplate(root)
    writeFile(root / "src/ios.nim", "discard")
    check not matchesMinimalTemplate(root)
    config["platforms"]["ios"]["other"] = %true
    writeFile(manifest, config.pretty & "\n")
    expect UiError: discard readProject(root)
    config["platforms"].delete("ios")
    writeFile(manifest, config.pretty & "\n")
    removeFile(root / "src/ios.nim")
    check matchesMinimalTemplate(root)

  test "invalid entries and asset links fail before publishing any output":
    let tmp = createTempDir("leaf-ios-source-", "")
    defer: removeDir(tmp)
    let root = tmp / "Counter"
    initProject(root)
    let manifest = root / "leaf.json"
    let original = parseFile(manifest)
    writeFile(root / "excluded.nim", "discard")
    for bad in [%*{}, %*{"entry":false}, %*{"entry":"../outside.nim"},
                %*{"entry":"excluded.nim"}, %*{"entry":"assets/message.txt"}]:
      var config = original.copy()
      config["platforms"]["ios"] = bad
      writeFile(manifest, config.pretty)
      expect UiError: discard readProject(root)
    writeFile(manifest, original.pretty)
    when defined(posix):
      createSymlink(root / "excluded.nim", root / "assets/alias")
      expect UiError: stageIosContents(readProject(root), tmp / "private")
      check not dirExists(tmp / "private")
