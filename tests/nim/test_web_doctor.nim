## Run the public CLI in a child so cwd and tool selection are isolated per case.
import std/[json, os, osproc, strtabs, strutils, tempfiles, unittest, streams]
import leaf/[build, project]
from leaf_cli import main, exitCli

let args = commandLineParams()
if args.len > 0 and args[0] == "doctor": exitCli(main(args))
if args == @["--version"]: (echo "version-only compiler"; quit(0))
if args.len > 0 and args[0] == "js":
  stderr.writeLine("private-test-diagnostic")
  case getEnv("DOCTOR_FIXTURE")
  of "no-output": quit(0)
  of "incomplete":
    for arg in args:
      if arg.startsWith("--out:"): writeFile(arg["--out:".len .. ^1], "// truncated")
    quit(0)
  of "timeout":
    writeFile(getEnv("DOCTOR_PID"), $getCurrentProcessId())
    sleep(60_000)
  else: quit(17)

suite "public Web doctor":
  test "probes only its template and reports readiness, independently of CLI success":
    let dir = createTempDir("Web doctor 中文 ", "")
    defer: removeDir(dir)
    let sdk = libraryPath()
    let nim = compiler()
    let project = dir / "untrusted"
    let cwd = project / "空 格"
    let tmp = project / "temp"
    initProject(project)
    createDir(cwd)
    createDir(tmp)
    writeFile(project / "src/web.nim", "{.error: \"must not compile the caller project\".}")
    writeFile(project / "config.nims", "writeFile(\"" &
      (project / "loaded").replace('\\', '/') & "\", \"untrusted config executed\")")
    let env = newStringTable(when defined(windows): modeCaseInsensitive else: modeCaseSensitive)
    for k, v in envPairs(): env[k] = v
    env["PATH"] = dir / "empty-path"
    env["NIM"] = nim
    env["LEAF_LIBRARY"] = sdk
    env["TMPDIR"] = tmp
    env["TEMP"] = tmp
    env["TMP"] = tmp
    env["DISPLAY"] = ""
    proc report(json = true): JsonNode =
      var flags = @["doctor", "--target", "web"]
      if json: flags.add("--json")
      let child = startProcess(getAppFilename(), workingDir = cwd, args = flags,
        env = env, options = {poStdErrToStdOut})
      defer: child.close()
      let code = child.waitForExit(40_000)
      if code == -1:
        child.kill()
        discard child.waitForExit()
      require code == 0
      let output = child.outputStream.readAll()
      check "private-test-diagnostic" notin output
      for kind, path in walkDir(tmp): check false # all private probe paths removed
      result = parseJson(output)
    let ready = report(false)
    check ready["host_available"].getBool
    check ready["library"].getStr == sdk and ready["nim"].getStr == nim
    check ready["platform"].getStr == hostTarget()
    check ready["target"].getStr == "web" and ready["backend"].getStr == "dom"
    check not fileExists(project / "loaded")
    for root in [project, cwd]:
      check not dirExists(root / "target") and not dirExists(root / "dist")

    proc unavailable(reason: string) =
      let r = report()
      check not r["host_available"].getBool
      check reason in r["host_error"].getStr
    env["NIM"] = dir / "missing"
    unavailable("Nim compiler not found")
    env["NIM"] = nim
    env["LEAF_LIBRARY"] = dir / "missing-src"
    unavailable("Leaf sources not found")
    let incomplete = dir / "partial-sdk"
    createDir(incomplete)
    writeFile(incomplete / "leaf.nim", "")
    env["LEAF_LIBRARY"] = incomplete
    unavailable("Web SDK input: leaf/")
    env["LEAF_LIBRARY"] = sdk
    env["NIM"] = getAppFilename()
    for mode in ["no-output", "incomplete", "failed"]:
      env["DOCTOR_FIXTURE"] = mode
      unavailable(if mode == "failed": "exit 17" else: "expected probe bundle")
    env["DOCTOR_FIXTURE"] = "timeout"
    env["DOCTOR_PID"] = dir / "child-pid"
    unavailable("timed out")
    when defined(linux):
      check not dirExists("/proc" / readFile(env["DOCTOR_PID"]))
