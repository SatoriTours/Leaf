import std/[unittest, os, tempfiles, json, options, osproc, strutils, strtabs, monotimes, times]
import leaf/[core, project, targets, build, doctor, pack, process_io]
import leaf/components
import leaf_cli as cli

let args = commandLineParams()
if args.len > 0 and args[0] == "--watch-rejection-fixture":
  cli.exitCli(cli.main(args[1..^1]))

proc checkWatchRejection(root: string, args: seq[string], reason: string) =
  let child = startSplitManaged(getAppFilename(), @["--watch-rejection-fixture"] & args, root)
  defer: child.closeSplit()
  let deadline = getMonoTime() + initDuration(seconds = 10)
  while not child.pollSplit():
    if getMonoTime() >= deadline:
      raise newException(IOError, "watch rejection timed out: " & args.join(" "))
    sleep(10)
  child.drainSplit()
  checkpoint child.stderrText
  check child.code == 1
  check reason in child.stderrText

suite "explicit backend and headless toolchain selection":
  test "current-directory CLI builds native headless and rejects unsupported watch modes":
    let root = createTempDir("leaf-native-cli-", "")
    let previous = getCurrentDir()
    defer:
      setCurrentDir(previous)
      removeDir(root)
    writeFile(root / "main.nim", "import leaf\nimport leaf/components\nlet Root = defineComponent[int, int](\"NativeCliRoot\",\n  proc(ctx: MountContext, p: int): int = p,\n  proc(ctx: ComponentContext, p, m: int): UiDescription = host(text(\"CLI native headless\")))\nquit run(componentApplication(component(Root, 0), \"native\", 320, 200))\n")
    writeFile(root / "leaf.json", $(%*{"name":"NativeCli", "identifier":"org.leaf.nativecli",
      "version":"0.1.0", "entry":"main.nim", "include":["main.nim"], "backend":"native"}))
    let desktop = root / "target/nim" / "app".addFileExt(ExeExt)
    let headless = root / "target/nim" / "app-headless".addFileExt(ExeExt)
    createDir(desktop.parentDir)
    writeFile(desktop, "desktop")
    setCurrentDir(root)
    check cli.main(@["build", "--headless"]) == 0
    check fileExists(headless)
    check cli.main(@["--check"]) == 0
    check cli.main(@["run", "--check", "--dump-tree", "main.nim"]) == 1
    check cli.main(@["run", "--headless", "--target", hostTarget(), "--stats",
      "--dump-tree", "tree.json"]) == 0
    check parseFile(root / "tree.json").hasKey("performance")
    let untouched = readFile(desktop) == "desktop"
    check untouched
    for command in ["--watch", "dev"]:
      when defined(amd64) and (defined(windows) or defined(linux)):
        checkWatchRejection(root, @[command, "--headless"],
          command & " cannot be combined with headless or event commands")
      else:
        checkWatchRejection(root, @[command], "requires a Windows x64 or Linux x86_64 host")
    check not fileExists(root / "target/nim/leaf_gpui.dll")
    check not fileExists(root / "target/nim/libleaf_gpui.so")

  test "default native backend cannot be overridden by a removed backend":
    check resolveBuild(backendNative).backend == backendNative
    check resolveBuild(backendNative, backend="native").backend == backendNative
    expect UiError: discard resolveBuild(backendNative, backend="gpui")
    expect UiError: discard resolveBuild(backendNative, backend="unknown")
    check resolveBuild(backendNative, target="android").backend == backendNative
    expect UiError: discard resolveBuild(backendNative, target="android", backend="gpui")
    expect UiError: discard resolveBuild(backendNative, target="android", headlessOnly=true)
    expect UiError: discard resolveBuild(backendNative, target="unknown")

  test "subdirectory CLI and maintenance builds accept relative toolchain overrides":
    let nim = compiler().absolutePath
    let sources = libraryPath().absolutePath
    let root = createTempDir("leaf-relative 中文 $ tools-", "")
    let previous = getCurrentDir()
    let hadNim = existsEnv("NIM")
    let hadLibrary = existsEnv("LEAF_LIBRARY")
    let oldNim = getEnv("NIM")
    let oldLibrary = getEnv("LEAF_LIBRARY")
    defer:
      setCurrentDir(previous)
      if hadNim: putEnv("NIM", oldNim)
      else: delEnv("NIM")
      if hadLibrary: putEnv("LEAF_LIBRARY", oldLibrary)
      else: delEnv("LEAF_LIBRARY")
      removeDir(root)
    createDir(root / "nested")
    # Keep sources below the fixture root: paths that traverse all the way to
    # the filesystem root can accidentally work from either cwd.
    copyDir(sources, root / "sdk/src")
    writeFile(root / "main.nim", "import leaf\nimport leaf/components\nlet Root = defineComponent[int, int](\"RelativeTools\",\n  proc(ctx: MountContext, p: int): int = p,\n  proc(ctx: ComponentContext, p, m: int): UiDescription = host(text(\"relative paths\")))\nquit run(componentApplication(component(Root, 0), \"relative\", 320, 200))\n")
    writeFile(root / "leaf.json", $(%*{"name":"RelativeTools", "identifier":"org.leaf.relative",
      "version":"0.1.0", "entry":"main.nim", "include":["main.nim"], "backend":"native"}))
    setCurrentDir(root / "nested")
    putEnv("NIM", relativePath(nim, getCurrentDir()))
    putEnv("LEAF_LIBRARY", "../sdk/src")
    check cli.main(@["--check"]) == 0
    # Database commands use this separate build entry, with the same cwd change.
    writeFile(root / "maintenance.nim", "import leaf/core\necho \"maintenance ok\"\n")
    let job = startHeadlessBuild(readProject(root), root / "maintenance.nim",
      root / "maintenance".addFileExt(ExeExt), root / "target/maintenance-cache")
    defer: job.close()
    while not job.pollBuild(): sleep(10)
    checkpoint job.output
    require job.code == 0
    let run = execCmdEx(quoteShell(job.binary))
    check run.exitCode == 0
    check run.output.strip == "maintenance ok"
  test "native configuration is strict and unsupported packaging rejects before staging":
    let root = createTempDir("leaf-native-config-", "")
    defer: removeDir(root)
    writeFile(root / "main.nim", "discard")
    let config = %*{"name":"NativeTest", "identifier":"org.leaf.native", "version":"0.1.0",
      "entry":"main.nim", "include":["main.nim"], "backend":"native"}
    writeFile(root / "leaf.json", $config)
    check readProject(root).backend == backendNative
    expect UiError: discard pack(readProject(root), "all", root / "dist")
    when not (defined(macosx) and not defined(ios)):
      expect UiError: discard pack(readProject(root), "macos", root / "dist")
    check not dirExists(root / "dist")
    config["backend"] = %false
    writeFile(root / "leaf.json", $config)
    expect UiError: discard readProject(root)
  test "native doctor does not probe or load the GPUI bridge":
    let old = getEnv("LEAF_GPUI_LIBRARY")
    putEnv("LEAF_GPUI_LIBRARY", "/nonexistent/native-must-not-load-gpui")
    defer:
      if old.len > 0: putEnv("LEAF_GPUI_LIBRARY", old)
      else: delEnv("LEAF_GPUI_LIBRARY")
    let report = doctorReport(some(resolveBuild(backendNative)))
    check report["desktop_backend"].getStr == "native"
    check "gpui" notin report
    check "cargo" notin report["tools"]
    check "rustc" notin report["tools"]
  when defined(linux) and defined(amd64):
    test "GTK development floor applies to native but not headless":
      let pc = createTempDir("leaf-gtk-version-", "")
      defer: removeDir(pc)
      let oldPath = getEnv("PKG_CONFIG_PATH")
      let hadPath = existsEnv("PKG_CONFIG_PATH")
      let oldLib = getEnv("PKG_CONFIG_LIBDIR")
      let hadLib = existsEnv("PKG_CONFIG_LIBDIR")
      defer:
        if hadPath: putEnv("PKG_CONFIG_PATH", oldPath)
        else: delEnv("PKG_CONFIG_PATH")
        if hadLib: putEnv("PKG_CONFIG_LIBDIR", oldLib)
        else: delEnv("PKG_CONFIG_LIBDIR")
      putEnv("PKG_CONFIG_PATH", "")
      putEnv("PKG_CONFIG_LIBDIR", pc)
      for version in ["missing", "4.12.5", "4.14.0", "4.14.5", "4.18.1"]:
        if version != "missing":
          writeFile(pc / "gtk4.pc", "Name: gtk4\nDescription: version fixture\nVersion: " & version & "\n")
        if version in ["missing", "4.12.5"] or findExe("pkg-config").len == 0:
          expect UiError: resolveBuild(backendNative).validateHost()
        else:
          resolveBuild(backendNative).validateHost()
        resolveBuild(backendNative, headlessOnly = true).validateHost()
  test "unsupported native host is refused before starting build":
    when (defined(windows) and defined(amd64)) or
        (defined(macosx) and not defined(ios) and (defined(arm64) or defined(amd64))):
      resolveBuild(backendNative).validateHost()
    elif defined(linux) and defined(amd64):
      # Developer machines may or may not have the optional GTK4 SDK.
      if findExe("pkg-config").len > 0 and execCmdEx("pkg-config --atleast-version=4.14 gtk4").exitCode == 0:
        resolveBuild(backendNative).validateHost()
      else:
        expect UiError: resolveBuild(backendNative).validateHost()
    else:
      expect UiError: resolveBuild(backendNative).validateHost()
    when defined(linux):
      expect UiError: resolveBuild(backendNative, target = "macos").validateHost()
      resolveBuild(backendNative, headlessOnly = true).validateHost()
  test "native project headless build runs without GPUI or Cargo":
    let root = createTempDir("leaf-native-headless-", "")
    defer: removeDir(root)
    writeFile(root / "main.nim", "import leaf\nimport leaf/components\nlet Root = defineComponent[int, int](\"NativeHeadlessRoot\",\n  proc(ctx: MountContext, p: int): int = p,\n  proc(ctx: ComponentContext, p, m: int): UiDescription = host(text(\"native headless\")))\nquit run(componentApplication(component(Root, 0), \"native\", 320, 200))\n")
    let project = Project(root: root, entry: root / "main.nim", backend: backendNative)
    let binary = build(project, selection=some(resolveBuild(backendNative, headlessOnly=true)))
    let result = execCmdEx(quoteShell(binary) & " --check")
    check result.exitCode == 0
    check not fileExists(binary.parentDir / "leaf_gpui.dll")
    check not fileExists(binary.parentDir / "libleaf_gpui.so")
    when defined(linux):
      let libraries = execCmdEx("ldd " & quoteShell(binary))
      checkpoint libraries.output
      check libraries.exitCode == 0
      let symbols = execCmdEx("nm -u " & quoteShell(binary))
      checkpoint symbols.output
      check symbols.exitCode == 0
      for forbidden in ["leaf_gpui", "vulkan", "libgtk", "user32", "gdi32", "comctl32"]:
        check forbidden notin libraries.output.toLowerAscii
        check forbidden notin symbols.output.toLowerAscii
      let instructions = parseFile(binary.parentDir / "cache" / binary.extractFilename.changeFileExt("json"))
      let link = instructions["linkcmd"].getStr.toLowerAscii
      check "leaf_gpui" notin link and "vulkan" notin link
      var generated = ""
      for file in walkFiles(binary.parentDir / "cache" / "*.c"):
        generated.add(readFile(file))
      check "leaf_gpui_abi_version" notin generated
      check "gpui_bridge.nim" notin generated
      check "backends/win32/host.nim" notin generated

  test "the default init build and .app hierarchy resolve assets outside their cwd":
    let root = createTempDir("leaf-native-assets-", "")
    defer: removeDir(root)
    let projectRoot = root / "AppKitCounter"
    initProject(projectRoot)
    let project = readProject(projectRoot)
    let binary = build(project, selection = some(resolveBuild(backendNative, headlessOnly = true)))
    let env = newStringTable(modeCaseSensitive)
    for key, value in envPairs():
      if key != "LEAF_PROJECT_ROOT": env[key] = value
    let contents = root / "Relocated.app" / "Contents"
    let packaged = contents / "MacOS" / binary.extractFilename
    createDir(packaged.parentDir)
    copyFileWithPermissions(binary, packaged)
    createDir(contents / "Resources/app/assets")
    copyFile(projectRoot / "leaf.json", contents / "Resources/app/leaf.json")
    copyFile(projectRoot / "assets/message.txt", contents / "Resources/app/assets/message.txt")
    # This is an asset lookup test, not a test of an Apple binary or pack.
    for entry in [binary, packaged]:
      let run = execCmdEx(quoteShell(entry) & " --headless --click add --click add",
        env = env, workingDir = root)
      checkpoint run.output
      require run.exitCode == 0
      check "Count: 2" in run.output
      check "多文件应用 · 资源随发布包迁移" in run.output
