import ./cleanup_support
import std/[unittest, os, osproc, tempfiles, json, strutils, tables]
when defined(posix): import std/posix
import leaf/[core, project, pack, package_files, checksum]
import ../../src/leaf/vendor/zippy/zippy/ziparchives

import ./archive_reader

let root = createTempDir("leaf-packaging-", "")
removeDirectoryOnExit(root)
proc fixture(label: string): Project =
  let p = root / label
  createDir(p / "src"); createDir(p / "assets")
  writeFile(p / "src/main.nim", "discard")
  writeFile(p / "assets/message.txt", "relocatable content")
  writeFile(p / "LICENSE", "application license")
  writeFile(p / "third-party-licenses.json", "{\"application_dependencies\": []}")
  var elf = newString(64)
  elf[0..6] = "\x7fELF\x02\x01\x01"; elf[16] = '\x02'; elf[18] = '\x3e'; elf[52] = '\x40'
  writeFile(p / "linux", elf)
  var mac = newString(32)
  mac[0..3] = "\xcf\xfa\xed\xfe"; mac[4] = '\x07'; mac[7] = '\x01'; mac[12] = '\x02'
  writeFile(p / "macos", mac)
  var pe = newString(392)
  pe[0..1] = "MZ"; pe[60] = '\x80'; pe[128..131] = "PE\0\0"
  pe[132] = '\x64'; pe[133] = '\x86'; pe[148] = '\xf0'; pe[150] = '\x02'
  pe[152] = '\x0b'; pe[153] = '\x02'; writeFile(p / "windows", pe)
  writeFile(p / "leaf.json", $(%*{"name": "My App", "identifier": "org.example.app", "version": "1.2.3",
    "entry": "src/main.nim", "include": ["src", "assets"],
    "platforms": {"linux": {"binary": "linux"}, "macos": {"binary": "macos"}, "windows": {"binary": "windows"}}}))
  readProject(p)

suite "Offline Web packages":
  test "custom entry builds only declared inputs and publishes only runtime files and notices":
    let app = root / "WebExample"
    initProject(app)
    let manifest = app / "leaf.json"
    var cfg = parseFile(manifest)
    cfg["identifier"] = %"org.example.site"
    cfg["include"] = %["src/main.nim", "src/site.nim", "assets"]
    cfg["platforms"] = %*{"web": {"entry": "src/site.nim"}}
    writeFile(manifest, $cfg)
    writeFile(app / "src/site.nim", "import ./private_module\necho secretValue")
    writeFile(app / "src/private_module.nim", "const secretValue* = 123")
    let output = root / "web releases"
    let project = readProject(app)
    # An existing sibling module not in include must not satisfy this import.
    var compileError = ""
    try: discard pack(project, "web", output)
    except UiError as e: compileError = e.msg
    check "private_module" in compileError
    for kind, file in walkDir(output): check false
    writeFile(app / "src/site.nim", "proc customWebEntryMarker() {.exportc.} = discard")
    writeFile(app / "NOTICE", "application notice")
    let products = pack(project, "web", output)
    let archive = output / "site-0.1.0-web.zip"
    check products == @[archive]
    let sum = sha256File(archive)
    check readFile(archive & ".sha256") == sum & "  " & archive.extractFilename & "\n"
    let zip = openZipArchive(archive)
    defer: zip.close()
    check "app.js" in zip.extractFile("site/index.html")
    check "customWebEntryMarker" in zip.extractFile("site/app.js")
    check zip.extractFile("site/licenses/application/NOTICE") == "application notice"
    check zip.extractFile("site/licenses/inventory.json").len > 0
    for name in zip.walkFiles:
      check name in ["site/index.html","site/app.js","site/README.txt"] or name.startsWith("site/licenses/")
    expect UiError: discard pack(project, "web", output)
    check sha256File(archive) == sum
    let blocked = root / "sidecar-only"
    createDir(blocked)
    let sidecar = blocked / (archive.extractFilename & ".sha256")
    writeFile(sidecar, "owned by user")
    expect UiError: discard pack(project, "web", blocked)
    check readFile(sidecar) == "owned by user"
    check not fileExists(blocked / archive.extractFilename)
    check not dirExists(app / "target")

suite "Atomic relocatable native releases":
  test "Windows ZIP preserves assets licenses architecture and checksums without a bridge":
    let p = fixture("windows")
    let output = root / "releases"
    let artifacts = pack(p, "windows", output)
    check artifacts.len == 1
    check readFile(artifacts[0] & ".sha256") == sha256File(artifacts[0]) & "  " & artifacts[0].extractFilename & "\n"
    let windows = openZipArchive(artifacts[0])
    defer: windows.close()
    check windows.extractFile("app/app/assets/message.txt") == "relocatable content"
    check windows.extractFile("app/bin/app.exe")[0..1] == "MZ"
    check windows.extractFile("app/licenses/application/LICENSE") == "application license"
    check windows.extractFile("app/licenses/Nim-LICENSE.txt").len > 0
    check "GPUI" notin windows.extractFile("app/licenses/inventory.json")
    check parseJson(windows.extractFile("app/app/leaf.json"))["backend"].getStr == "native"
    for name in windows.walkFiles:
      check "gpui" notin name.toLowerAscii

  when defined(linux) and defined(amd64):
    test "Linux tarball carries executable, relocatable data, notices and runtime requirements":
      let p = fixture("linux-archive")
      let output = root / "linux releases"
      # A supplied executable is inspected, never run. This fixture isn't a GTK acceptance test.
      let binary = getAppFilename()
      let archive = output / "app-1.2.3-linux-x86_64.tar.gz"
      check pack(p, "linux", output, binary) == @[archive]
      check readFile(archive & ".sha256") == sha256File(archive) & "  " & archive.extractFilename & "\n"
      let unpacked = root / "relocated" / "app"
      extractTar(archive, unpacked.parentDir)
      check sha256File(unpacked / "bin/app") == sha256File(binary)
      check fpUserExec in getFilePermissions(unpacked / "bin/app")
      check readFile(unpacked / "app/assets/message.txt") == "relocatable content"
      check fileExists(unpacked / "app/leaf.json")
      check not fileExists(unpacked / "app/src/main.nim")
      check readFile(unpacked / "licenses/application/LICENSE") == "application license"
      let readme = readFile(unpacked / "README.txt")
      check "GTK 4" in readme and "libsqlite3.so.0" in readme
      expect UiError: discard pack(p, "linux", output, binary)
      removeFile(archive)
      writeFile(archive & ".sha256", "user-owned")
      expect UiError: discard pack(p, "linux", output, binary)
      check not fileExists(archive)
      check readFile(archive & ".sha256") == "user-owned"
      for kind, file in walkDir(output): check file == archive & ".sha256"
      expect UiError: discard pack(p, "linux", p.root / "assets/output", binary)
      check not dirExists(p.root / "assets/output")

    test "Linux rejects interior parent components before creating any output":
      let p = fixture("linux-output")
      let previous = getCurrentDir()
      setCurrentDir(p.root)
      defer: setCurrentDir(previous)
      let binary = getAppFilename()
      # This same-parent alias stays wholly inside the fixture.
      createDir(p.root / "scratch")
      createSymlink(p.root / "scratch", p.root / "scratch-alias")
      for path in ["unused/../dest", p.root & "/unused/../absolute-dest",
          p.root & "/scratch-alias/../alias-dest"]:
        var reason = ""
        try: discard pack(p, "linux", path, binary)
        except UiError as error: reason = error.msg
        check "parent component" in reason
      for path in ["unused", "dest", "absolute-dest", "alias-dest"]:
        check not dirExists(p.root / path)
      # An alias without any parent component still receives the existing resource guard.
      createSymlink(p.root / "assets", p.root / "input-alias")
      expect UiError: discard pack(p, "linux", "input-alias/output", binary)
      check not dirExists(p.root / "assets/output")
      check readFile(p.root / "assets/message.txt") == "relocatable content"
      let products = pack(p, "linux", "../sibling release", binary)
      check products.len == 1 and fileExists(products[0])
      check products[0].parentDir == root / "sibling release"

    test "Linux rejects foreign CPUs, shared libraries and truncated executable headers":
      let p = fixture("linux-elf")
      let output = root / "invalid ELF"
      var elf = readFile(p.root / "linux")
      for machine in [183, 62]:
        elf[18] = chr(machine)
        writeFile(p.root / "linux", elf)
        expect UiError: discard pack(p, "linux", output)
      elf = readFile(getAppFilename()) # Valid segment table, but no executable entry.
      elf[16] = chr(3)
      for i in 24..31: elf[i] = chr(0)
      writeFile(p.root / "linux", elf)
      expect UiError: discard pack(p, "linux", output)
      expect UiError: discard pack(p, "linux", output, p.root / "windows")
      for kind, file in walkDir(output): check false

  test "missing Windows executables are rejected":
    let p = fixture("binary-check")
    removeFile(p.root / "windows")
    expect CatchableError: discard pack(p, "windows", root / "missing-binary")

  test "overlapping includes and generated manifest collisions fail before output":
    var p = fixture("overlap")
    p.includedPaths.add("src/main.nim")
    expect UiError: discard pack(p, "windows", root / "overlap-out")
    p = fixture("manifest"); p.includedPaths.add("leaf.json")
    expect UiError: discard pack(p, "windows", root / "manifest-out")
  test "case and Unicode case collisions cannot produce ambiguous portable payloads":
    var p = fixture("collision")
    writeFile(p.root / "assets/Ä.txt", "a"); writeFile(p.root / "assets/ä.txt", "b")
    # Case-insensitive filesystems expose one file for these two writes.
    # Directory collisions are possible only when both files actually exist.
    if not sameFile(p.root / "assets/Ä.txt", p.root / "assets/ä.txt"):
      expect UiError: discard pack(p, "windows", root / "collision-directory-out")
    # Explicit portable names must remain unambiguous on either filesystem.
    p.includedPaths = @["src", "assets/Ä.txt", "assets/ä.txt"]
    expect UiError: discard pack(p, "windows", root / "collision-out")
  test "output inside included or implicit license directories is rejected":
    let p = fixture("output")
    for output in [p.root / "assets/releases", p.root / "src/releases"]:
      expect UiError: discard pack(p, "windows", output)
      check not dirExists(output)
    createDir(p.root / "third-party-licenses")
    writeFile(p.root / "third-party-licenses/NOTICE", "required notice")
    expect UiError: discard pack(p, "windows", p.root / "third-party-licenses/releases")
  test "republishing leaves every existing release byte unchanged":
    let p = fixture("existing")
    let output = root / "existing-out"
    let artifacts = pack(p, "windows", output)
    let previous = sha256File(artifacts[0])
    expect UiError: discard pack(p, "windows", output)
    check sha256File(artifacts[0]) == previous
    var count = 0
    for kind, path in walkDir(output):
      check kind == pcFile
      inc count
    check count == 2
  test "partial hardlink commit removes only artifacts published by this operation":
    let p = root / "publish"
    createDir(p); writeFile(p / "source", "new"); writeFile(p / "existing", "old")
    expect OSError:
      publishArtifacts(@[(p / "source", p / "created"), (p / "source", p / "existing")])
    check not fileExists(p / "created")
    check readFile(p / "existing") == "old"
  test "wrong native target and unknown target do not leave staging artifacts":
    let p = fixture("wrong")
    expect UiError: discard pack(p, "windows", root / "wrong-out", p.root / "linux")
    expect UiError: discard pack(p, "android", root / "wrong-out")
    if dirExists(root / "wrong-out"):
      for kind, path in walkDir(root / "wrong-out"): check false
  when defined(posix):
    test "source links parent aliases and implicit license links are all refused":
      for location in ["assets/link", "LICENSE", "third-party-licenses"]:
        let p = fixture("links-" & location.replace('/', '-'))
        if fileExists(p.root / location): removeFile(p.root / location)
        let target = if location == "third-party-licenses": p.root / "assets" else: p.root / "linux"
        createSymlink(target, p.root / location)
        expect UiError: discard pack(p, "windows", root / ("links-out-" & location.replace('/', '-')))
      var p = fixture("parent-alias")
      createSymlink(p.root / "src", p.root / "alias")
      p.includedPaths = @["alias/main.nim", "assets"]
      p.entryRelative = "alias/main.nim"
      expect UiError: discard pack(p, "windows", root / "parent-alias-out")

  when defined(windows):
    test "native compilation cannot silently use modules excluded from the staged payload":
      let path = root / "excluded-module"
      initProject(path)
      var p = readProject(path)
      p.includedPaths = @["src/main.nim", "assets"]
      let output = root / "excluded-module-out"
      expect UiError: discard pack(p, nativeTarget(), output)
      check not dirExists(path / "target")
      if dirExists(output):
        for kind, file in walkDir(output): check false

    test "ancestor Nim configs cannot expose excluded modules during staged release builds":
      let path = root / "ancestor-config"
      initProject(path)
      writeFile(path / "src/main.nim", "import leaf\nimport hidden\nwhen isMainModule: quit(run(hidden.app()))\n")
      writeFile(path / "src/hidden.nim", "import leaf\nproc app*(): Application = Application(title: \"hidden\", width: 480, height: 320, render: proc(c: BuildContext): Node = text(\"hidden\"))\n")
      writeFile(path / "nim.cfg", "--path:src\n")
      var p = readProject(path)
      p.includedPaths = @["src/main.nim", "assets"]
      expect UiError: discard pack(p, nativeTarget(), path / "dist")
      check not dirExists(path / "target")
      if dirExists(path / "dist"):
        for kind, file in walkDir(path / "dist"): check false

    test "included entry-local build configuration is retained in release compilation":
      let path = root / "entry-config"
      initProject(path)
      writeFile(path / "src/main.nim.cfg", "--define:releaseConfigPresent\n")
      writeFile(path / "src/main.nim", "when not defined(releaseConfigPresent):\n  {.error: \"missing included entry config\".}\n" & readFile(path / "src/main.nim"))
      let artifacts = pack(readProject(path), nativeTarget(), root / "entry-config-out")
      check artifacts.len == 1 and fileExists(artifacts[0])
      check not dirExists(path / "target")

    test "a relative output directory supports real compilation and packaged self-check":
      let path = root / "relative-native"
      initProject(path)
      let previous = getCurrentDir()
      setCurrentDir(root)
      defer: setCurrentDir(previous)
      let artifacts = pack(readProject(path), nativeTarget(), "relative output")
      check artifacts.len == 1
      check isAbsolute(artifacts[0]) and fileExists(artifacts[0])
      check artifacts[0].parentDir == root / "relative output"
      check not dirExists(path / "target")
      var entries = 0
      for kind, file in walkDir(root / "relative output"):
        check kind == pcFile
        inc entries
      check entries == 2 # archive and checksum; temporary stage is gone

  when defined(posix):
    test "special implicit license files cannot be silently omitted":
      for name in ["LICENSE", "NOTICE", "third-party-licenses", "third-party-licenses.json"]:
        let p = fixture("fifo-" & name)
        if fileExists(p.root / name): removeFile(p.root / name)
        check posix.mkfifo(cstring(p.root / name), posix.Mode(0o600)) == 0
        expect UiError: discard pack(p, "windows", root / ("fifo-out-" & name))
    test "external native application binary parent aliases are rejected":
      let p = fixture("binary-parent")
      createDir(root / "native-parent")
      copyFile(p.root / "linux", root / "native-parent/app")
      createSymlink(root / "native-parent", root / "native-alias")
      expect UiError: discard pack(p, "windows", root / "binary-parent-out", root / "native-alias/app")
