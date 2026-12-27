import std/[unittest, os, tempfiles, json, strutils, options]
import leaf/[android_tools, doctor, targets]

# Real subprocesses expose which fixture tool doctor selected; no compiler is
# needed to exercise version discovery. Copies keep this portable to Windows.
let fixture = getAppFilename().splitFile.name
if fixture in ["java", "pkg-config"]: quit(0)
if commandLineParams() == @["--version"]:
  if fixture == "nim":
    echo getEnv("DOCTOR_NIM_BANNER")
    quit(parseInt(getEnv("DOCTOR_NIM_EXIT")))
  echo "tool fixture: " & getAppFilename().parentDir.extractFilename
  if fixture == getEnv("DOCTOR_FAIL_TOOL"): quit(7)
  quit(0)

proc tool(directory, name: string) =
  createDir(directory)
  let path = directory / name.addFileExt(ExeExt)
  copyFile(getAppFilename(), path)
  when defined(posix):
    setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})

proc withTools(body: proc(root: string)) =
  let root = createTempDir("leaf doctor 中文 $ ", "")
  var saved: seq[(string, string, bool)]
  for key in ["PATH", "NIM", "LEAF_LIBRARY", "DOCTOR_NIM_BANNER", "DOCTOR_NIM_EXIT",
              "DOCTOR_FAIL_TOOL", "ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_NDK_HOME", "JAVA_HOME", "GRADLE_HOME"]:
    saved.add((key, getEnv(key), existsEnv(key)))
  defer:
    for (key, value, present) in saved:
      if present: putEnv(key, value)
      else: delEnv(key)
    removeDir(root)
  tool(root / "compiler", "gcc")
  delEnv("DOCTOR_FAIL_TOOL")
  putEnv("NIM", getAppFilename())
  putEnv("PATH", root / "compiler" & PathSep & root / "resources")
  body(root)

suite "doctor resource compiler discovery":
  test "windres on PATH is reported when GCC has no sibling tool":
    withTools(proc(root: string) =
      tool(root / "resources", "windres")
      let report = doctorReport(some(resolveBuild(backendNative, "windows")))
      check report["cc"].getStr == root / "compiler" / "gcc".addFileExt(ExeExt)
      check report{"windres"}.getStr == root / "resources" / "windres".addFileExt(ExeExt)
      check report["tools"]["windres"].getStr.strip == "tool fixture: resources"
    )

  test "a sibling windres takes precedence over another PATH tool":
    withTools(proc(root: string) =
      tool(root / "resources", "windres")
      tool(root / "compiler", "windres")
      # Put the unrelated tool first so a PATH-first lookup would fail here.
      putEnv("PATH", root / "resources" & PathSep & root / "compiler")
      let report = doctorReport(some(resolveBuild(backendNative, "windows")))
      check report{"windres"}.getStr == root / "compiler" / "windres".addFileExt(ExeExt)
      check report["tools"]["windres"].getStr.strip == "tool fixture: compiler"
    )

  test "missing windres stays explicitly absent":
    withTools(proc(root: string) =
      let report = doctorReport(some(resolveBuild(backendNative, "windows")))
      check report["windres"].getStr == ""
      check report["tools"]["windres"].kind == JNull
    )

  test "desktop targets diagnose failed tool probes according to host requirements":
    withTools(proc(root: string) =
      tool(root / "resources", "windres")
      check not desktopCompilerReport("windows").hasKey("host_error")
      for broken in ["gcc", "windres"]:
        putEnv("DOCTOR_FAIL_TOOL", broken)
        let report = desktopCompilerReport("windows")
        check broken & " --version failed" in report["host_error"].getStr
        check report[if broken == "gcc": "cc" else: "windres"].getStr in report["host_error"].getStr
        let linuxReport = desktopCompilerReport("linux")
        if defined(linux) and broken == "gcc":
          let error = linuxReport["host_error"].getStr
          let gcc = root / "compiler" / "gcc".addFileExt(ExeExt)
          check "gcc --version failed (" & gcc & ")" in error
          check "build-essential" in error and "PATH" in error
        else:
          check not linuxReport.hasKey("host_error")
    )

  test "missing MinGW tools identify the executable and how to fix PATH":
    withTools(proc(root: string) =
      for missing in ["windres", "gcc"]:
        if missing == "gcc": removeFile(root / "compiler" / "gcc".addFileExt(ExeExt))
        let report = desktopCompilerReport("windows")
        check missing & ".exe not found" in report["host_error"].getStr
        check "PATH" in report["host_error"].getStr
    )

  when defined(windows):
    test "GUI and headless Windows builds both require working manifest tools":
      withTools(proc(root: string) =
        tool(root / "compiler", "nim")
        putEnv("NIM", root / "compiler/nim.exe")
        putEnv("DOCTOR_NIM_BANNER", "Nim Compiler Version 2.2.6")
        putEnv("DOCTOR_NIM_EXIT", "0")
        tool(root / "resources", "windres")
        for headless in [false, true]:
          let selection = some(resolveBuild(backendNative, headlessOnly = headless))
          for broken in ["", "gcc", "windres"]:
            putEnv("DOCTOR_FAIL_TOOL", broken)
            let report = doctorReport(selection)
            check report["host_available"].getBool == (broken == "")
            if broken.len > 0: check broken in report["host_error"].getStr
      )

when defined(linux):
  suite "Linux SDK compiler preflight":
    test "an unusable compiler cannot make the build host available":
      withTools(proc(root: string) =
        let pc = root / "compiler/pkg-config"
        writeFile(pc, "#!/bin/sh\nexit 0\n")
        setFilePermissions(pc, {fpUserRead, fpUserExec})
        let nim = root / "compiler/nim"
        putEnv("NIM", nim)
        for entry in ["no execute bit", "nonzero exit", "not Nim"]:
          writeFile(nim, if entry == "not Nim": "#!/bin/sh\nexit 0\n"
            else: "#!/bin/sh\necho 'Nim Compiler Version 2.2.6 [Linux: amd64]'\nexit 7\n")
          if entry == "no execute bit": setFilePermissions(nim, {fpUserRead, fpUserWrite})
          else: setFilePermissions(nim, {fpUserRead, fpUserWrite, fpUserExec})
          let report = doctorReport()
          check not report["host_available"].getBool
          check "Nim" in report{"host_error"}.getStr
      )

template checkNativeTools(root: string, selection: BuildSelection) =
  when defined(windows): tool(root / "compiler", "windres")
  let nim = root / "compiler" / "nim".addFileExt(ExeExt)
  tool(root / "compiler", "nim")
  putEnv("NIM", nim)
  putEnv("LEAF_LIBRARY", root)
  writeFile(root / "leaf.nim", "")
  for (suffix, code, expected) in [
      ("2.2.6 [Linux: amd64]\nCompiled at 2025-10-31", 0, true),
      ("2.10.0 [Linux: amd64]", 0, true),
      ("fake\nNim Compiler Version 2.2.6", 0, false),
      ("unavailable", 0, false), ("", 0, false), ("\n2.2.6", 0, false),
      ("2.2", 0, false), ("2.2.6x", 0, false), ("2.2.6.1", 0, false),
      ("2.2.5 [Linux: amd64]", 0, false), ("2.2.6 [Linux: amd64]", 7, false)]:
    putEnv("DOCTOR_NIM_BANNER", "Nim Compiler Version " & suffix)
    putEnv("DOCTOR_NIM_EXIT", $code)
    checkpoint "version field=" & suffix & "; exit=" & $code
    let report = doctorReport(some(selection))
    check report["host_available"].getBool == expected
    if not expected: check "Nim" in report{"host_error"}.getStr
    let version = if selection.target == "android": report["nim_version"]
                  else: report["tools"]["nim"]
    check version.getStr.startsWith("Nim Compiler Version ")

  putEnv("NIM", root / "missing")
  let missing = doctorReport(some(selection))
  check not missing["host_available"].getBool
  check "NIM" in missing{"host_error"}.getStr
  putEnv("NIM", nim)
  putEnv("DOCTOR_NIM_BANNER", "Nim Compiler Version 2.2.6")
  putEnv("DOCTOR_NIM_EXIT", "0")
  removeFile(root / "leaf.nim")
  let noSources = doctorReport(some(selection))
  check not noSources["host_available"].getBool
  check "LEAF_LIBRARY" in noSources{"host_error"}.getStr

suite "native build prerequisites":
  test "desktop requires a compatible Nim and Leaf sources":
    withTools(proc(root: string) =
      when defined(linux): tool(root / "compiler", "pkg-config")
      checkNativeTools(root, resolveBuild(backendNative))
    )

  test "headless requires a compatible Nim and Leaf sources without GTK":
    withTools(proc(root: string) =
      checkNativeTools(root, resolveBuild(backendNative, headlessOnly = true))
    )

  test "unsupported desktop host takes precedence over an invalid Nim":
    withTools(proc(root: string) =
      let other = if hostTarget() == "windows": "linux" else: "windows"
      let report = doctorReport(some(resolveBuild(backendNative, other)))
      check not report["host_available"].getBool
      check "cross compilation" in report["host_error"].getStr
    )

  test "Android requires a compatible Nim and Leaf sources but prioritizes toolchain errors":
    withTools(proc(root: string) =
      let android = resolveBuild(backendNative, "android")
      for key in ["ANDROID_HOME", "ANDROID_SDK_ROOT", "ANDROID_NDK_HOME", "JAVA_HOME", "GRADLE_HOME"]:
        putEnv(key, root)
      let bin = root / "toolchains/llvm/prebuilt" / androidNdkHost() / "bin"
      tool(bin, "clang")
      tool(root / "bin", "java")
      let unavailable = doctorReport(some(android))
      check not unavailable["host_available"].getBool
      check "NDK readelf" in unavailable["host_error"].getStr
      for path in [bin / "llvm-readelf".addFileExt(ExeExt), root / "bin/jar".addFileExt(ExeExt),
          root / "platforms/android-36/android.jar", root / "build-tools/36.0.0/aapt2".addFileExt(ExeExt),
          root / "build-tools/36.0.0/zipalign".addFileExt(ExeExt), root / "build-tools/36.0.0/lib/apksigner.jar",
          root / "lib/gradle-gradle-cli-main-9.1.0.jar"]:
        createDir(path.parentDir)
        writeFile(path, "")
      checkNativeTools(root, android)
    )
