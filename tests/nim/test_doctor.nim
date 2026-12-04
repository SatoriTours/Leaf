import std/[unittest, os, tempfiles, json, strutils]
import leaf/doctor

# Real subprocesses expose which fixture tool doctor selected; no compiler is
# needed to exercise version discovery. Copies keep this portable to Windows.
if commandLineParams() == @["--version"]:
  echo "tool fixture: " & getAppFilename().parentDir.extractFilename
  quit(0)

proc tool(directory, name: string) =
  createDir(directory)
  let path = directory / name.addFileExt(ExeExt)
  copyFile(getAppFilename(), path)
  when defined(posix):
    setFilePermissions(path, {fpUserRead, fpUserWrite, fpUserExec})

proc withTools(body: proc(root: string)) =
  let root = createTempDir("leaf doctor 中文 $ ", "")
  let oldPath = getEnv("PATH")
  let oldNim = getEnv("NIM")
  let hadNim = existsEnv("NIM")
  defer:
    putEnv("PATH", oldPath)
    if hadNim: putEnv("NIM", oldNim)
    else: delEnv("NIM")
    removeDir(root)
  tool(root / "compiler", "gcc")
  putEnv("NIM", getAppFilename())
  putEnv("PATH", root / "compiler" & PathSep & root / "resources")
  body(root)

suite "doctor resource compiler discovery":
  test "windres on PATH is reported when GCC has no sibling tool":
    withTools(proc(root: string) =
      tool(root / "resources", "windres")
      let report = doctorReport()
      check report["cc"].getStr == root / "compiler" / "gcc".addFileExt(ExeExt)
      check report["tools"]["windres"].getStr.strip == "tool fixture: resources"
    )

  test "a sibling windres takes precedence over another PATH tool":
    withTools(proc(root: string) =
      tool(root / "resources", "windres")
      tool(root / "compiler", "windres")
      # Put the unrelated tool first so a PATH-first lookup would fail here.
      putEnv("PATH", root / "resources" & PathSep & root / "compiler")
      let report = doctorReport()
      check report["tools"]["windres"].getStr.strip == "tool fixture: compiler"
    )

  test "missing windres stays explicitly absent":
    withTools(proc(root: string) =
      let report = doctorReport()
      check report["tools"]["windres"].kind == JNull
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

    test "only a successful first-line compatible Nim version identifies a usable compiler":
      withTools(proc(root: string) =
        let pc = root / "compiler/pkg-config"
        writeFile(pc, "#!/bin/sh\nexit 0\n")
        setFilePermissions(pc, {fpUserRead, fpUserExec})
        let nim = root / "compiler/nim"
        putEnv("NIM", nim)
        for (suffix, code, expected) in [
            ("2.2.6 [Linux: amd64]\nCompiled at 2025-10-31", 0, true),
            ("2.10.0 [Linux: amd64]", 0, true),
            ("unavailable", 0, false), ("", 0, false), ("\n2.2.6", 0, false),
            ("2.2", 0, false), ("2.2.6x", 0, false), ("2.2.6.1", 0, false),
            ("2.2.5 [Linux: amd64]", 0, false), ("2.2.6 [Linux: amd64]", 7, false)]:
          writeFile(nim, "#!/bin/sh\nprintf '%s\\n' " & quoteShell("Nim Compiler Version " & suffix) &
            "\nexit " & $code & "\n")
          setFilePermissions(nim, {fpUserRead, fpUserWrite, fpUserExec})
          checkpoint "version field=" & suffix & "; exit=" & $code
          check doctorReport()["host_available"].getBool == expected
      )
