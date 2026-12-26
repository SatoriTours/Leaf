import ./cleanup_support
when defined(posix): from std/posix import kill, Pid, SIGINT
import std/[unittest, os, osproc, tempfiles, tables, json, times, strutils, monotimes]
import leaf/[watch_files, watch_ipc, watch, project, process_io, diagnostics]

# This is a real compiler wrapper. Windows discovery is synchronous, so only
# the later, asynchronous compile waits at the test-owned barrier.
let arguments = commandLineParams()
if arguments.len > 0 and arguments[0] == "c" and
    getEnv("LEAF_TEST_WATCH_COMPILER").len > 0:
  if getEnv("LEAF_TEST_WATCH_COMPILER") == "silent failure": quit(37)
  let barrier = getEnv("LEAF_TEST_WATCH_BARRIER")
  if barrier.len > 0 and "--compileOnly" notin arguments:
    writeFile(barrier & ".entered", "entered")
    let deadline = getMonoTime() + initDuration(seconds = 5)
    while not fileExists(barrier & ".release"):
      if getMonoTime() > deadline: quit(98)
      sleep(5)
  let compiler = startProcess(getEnv("LEAF_TEST_WATCH_COMPILER"),
    args = arguments, options = {poParentStreams})
  let code = compiler.waitForExit()
  compiler.close()
  quit(code)

let root = createTempDir("leaf-watch-", "")
removeDirectoryOnExit(root)

proc waitFor(supervisor: WatchSupervisor, condition: proc(): bool) =
  let deadline = epochTime() + 40
  while not condition():
    supervisor.step()
    if epochTime() > deadline: raise newException(IOError, "watch timed out: " & supervisor.message)
    sleep(10)

proc readyProgram(version: string, beforeReady = ""): string =
  """import std/[os, json]
BEFORE_READY
writeFile(getEnv("LEAF_WATCH_READY"), $(%*{"version": 1, "token": getEnv("LEAF_WATCH_TOKEN"), "pid": getCurrentProcessId()}))
echo "VERSION"
while true: sleep(25)
""".replace("VERSION", version).replace("BEFORE_READY", beforeReady)

proc dumpProgram(title: string, gated: bool, afterReady = "sleep(45_000)"): string =
  var before = ""
  if gated:
    before = """import std/[monotimes, times]
let until = getMonoTime() + initDuration(seconds = 8)
while not fileExists("release"):
  if getMonoTime() >= until: quit(90)
  sleep(5)
"""
  before.add("writeFile(getEnv(\"LEAF_WATCH_READY\").parentDir / \"tree.json\", $(%*{\"title\": \"" & title & "\"}))")
  readyProgram(title, before).replace("while true: sleep(25)", afterReady)

proc releaseCandidate(s: WatchSupervisor, directory: string) =
  let receipt = s.sessionDir / $s.generation / "ready.json"
  writeFile(directory / "release", "go")
  let until = getMonoTime() + initDuration(seconds = 3)
  while not isReady(receipt, s.sessionDir.extractFilename & "-" & $s.generation, s.candidate.pid):
    if getMonoTime() >= until: raise newException(IOError, "gated candidate did not acknowledge")
    sleep(5)

proc watchRecords(log: string): seq[string] =
  for line in lines(log):
    let record = parseJson(line)
    if record["phase"].getStr == "watch":
      if record["status"].getStr == "ready":
        check record["details"]{"elapsed_ms"}.getInt(-1) > 0
      result.add(record["status"].getStr & ":" & $record["details"]["generation"].getInt)

suite "Nim development watch":
  test "source and asset changes are detected, build directories and links are excluded":
    let directory = root / "files"
    createDir(directory / "assets")
    createDir(directory / "target")
    writeFile(directory / "main.nim", "discard")
    writeFile(directory / "assets" / "image.dat", "one")
    writeFile(directory / "target" / "ignored.nim", "discard")
    let initial = scanFiles(directory)
    check initial.len == 2
    writeFile(directory / "target" / "ignored.nim", "changed")
    check scanFiles(directory) == initial
    writeFile(directory / "assets" / "image.dat", "longer")
    check scanFiles(directory) != initial
    when defined(posix):
      createSymlink(root, directory / "cycle")
      check scanFiles(directory).len == 2
    removeFile(directory / "main.nim")
    check scanFiles(directory).len == 1
    expect ValueError: discard scanFiles(directory, maxEntries = 1)
  test "ready files require matching protocol token and live process identity":
    let path = root / "ready.json"
    writeFile(path, "{invalid}")
    check not isReady(path, "token", 20)
    writeReady(path, "token", 20)
    check isReady(path, "token", 20)
    check not isReady(path, "another", 20)
    check not isReady(path, "token", 21)
    writeFile(path, $(%*{"version": 2, "token": "token", "pid": 20}))
    check not isReady(path, "token", 20)
  test "dev retries the first broken build only after a save; watch still fails fast":
    let directory = root / "dev"
    createDir(directory)
    let entry = directory / "main.nim"
    writeFile(entry, "this is invalid Nim !!!")
    for retry in [false, true]:
      let s = newWatchSupervisor(readProject(entry), scanIntervalMs = 0, debounceMs = 0,
        headlessOnly = true, retryInitial = retry)
      defer: s.close()
      s.waitFor(proc(): bool = s.message.len > 0)
      check "Error:" in s.message
      check s.current == nil and s.candidate == nil
      if retry:
        check not s.finished
        for i in 0..<5: s.step()
        check s.generation == 1 and s.buildJob == nil
        writeFile(entry, readyProgram("recovered"))
        s.waitFor(proc(): bool = s.current != nil)
        check s.generation == 2 and s.message.len == 0
        check not s.current.poll()
      else:
        check s.finished and s.exitCode == 1

  test "dev can recover the nearest broken manifest":
    let directory = root / "manifest"
    initProject(directory)
    let config = directory / "leaf.json"
    let saved = readFile(config)
    writeFile(config, "{}")
    writeFile(directory / "src/main.nim", readyProgram("repaired"))
    let s = newWatchSupervisor(Project(root: directory, configFile: config),
      scanIntervalMs = 0, debounceMs = 0, headlessOnly = true, retryInitial = true)
    defer: s.close()
    s.step()
    check "missing or invalid project field" in s.message
    check not s.finished and s.buildJob == nil
    writeFile(config, saved)
    s.waitFor(proc(): bool = s.current != nil)
    check s.generation == 2 and s.message.len == 0

  test "debounce rechecks for a second save before starting a build":
    let directory = root / "debounce"
    createDir(directory)
    let entry = directory / "main.nim"
    writeFile(entry, "invalid !!!")
    var scans = 0
    let scanner: FileScanner = proc(path: string): FileSnapshot =
      inc scans
      scanFiles(path)
    let s = newWatchSupervisor(readProject(entry), scanIntervalMs = 1000,
      debounceMs = 100, scanner = scanner, headlessOnly = true, retryInitial = true)
    defer: s.close()
    s.step()
    require s.generation == 1
    s.waitFor(proc(): bool = s.message.len > 0)
    let before = scans
    writeFile(entry, "more invalid !!!")
    s.waitFor(proc(): bool = scans > before)
    writeFile(entry, readyProgram("settled"))
    sleep(120)
    s.step()
    check scans >= before + 2
    check s.generation == 1 and s.buildJob == nil
    s.waitFor(proc(): bool = s.current != nil)
    check s.generation == 2

  test "real compiled candidates preserve old process across compile and startup failures":
    let environmentKeys = ["NIM", "LEAF_TEST_WATCH_COMPILER", "LEAF_TEST_WATCH_BARRIER"]
    var previousEnvironment: seq[tuple[key: string, present: bool, value: string]]
    for key in environmentKeys:
      previousEnvironment.add((key, existsEnv(key), getEnv(key)))
    defer:
      for entry in previousEnvironment:
        if entry.present: putEnv(entry.key, entry.value)
        else: delEnv(entry.key)
    let directory = root / "app"
    createDir(directory)
    let entry = directory / "main.nim"
    writeFile(entry, readyProgram("first"))
    let supervisor = newWatchSupervisor(readProject(entry), scanIntervalMs = 0, debounceMs = 0, startupTimeoutMs = 500, headlessOnly = true)
    defer: supervisor.close()
    supervisor.waitFor(proc(): bool = supervisor.current != nil)
    let oldPid = supervisor.current.pid
    writeFile(entry, "this is invalid Nim !!!")
    supervisor.waitFor(proc(): bool = supervisor.message.len > 0)
    check supervisor.current.pid == oldPid
    check not supervisor.current.poll()
    writeFile(entry, "quit(9)")
    supervisor.waitFor(proc(): bool = supervisor.message.len == 0)
    supervisor.waitFor(proc(): bool = supervisor.message.len > 0)
    check supervisor.current.pid == oldPid
    check not supervisor.current.poll()
    writeFile(entry, readyProgram("repaired"))
    supervisor.waitFor(proc(): bool = supervisor.current.pid != oldPid)
    check supervisor.message.len == 0
    check supervisor.generation >= 4
    let compiler = getEnv("NIM", findExe("nim"))
    let beforeFailure = supervisor.generation
    putEnv("LEAF_TEST_WATCH_COMPILER", "silent failure")
    putEnv("NIM", getAppFilename())
    writeFile(entry, readyProgram("not built"))
    supervisor.waitFor(proc(): bool = supervisor.generation > beforeFailure and supervisor.buildJob == nil)
    check "exit 37" in supervisor.message
    check not supervisor.current.poll()
    let repairedPid = supervisor.current.pid
    let oldGeneration = supervisor.generation
    let barrier = root / "compile-barrier"
    putEnv("LEAF_TEST_WATCH_COMPILER", compiler)
    putEnv("LEAF_TEST_WATCH_BARRIER", barrier)
    writeFile(entry, readyProgram("stale"))
    supervisor.waitFor(proc(): bool = supervisor.buildJob != nil and fileExists(barrier & ".entered"))
    check supervisor.current.pid == repairedPid
    check not supervisor.current.poll()
    writeFile(entry, readyProgram("latest source"))
    delEnv("LEAF_TEST_WATCH_BARRIER")
    writeFile(barrier & ".release", "release")
    supervisor.waitFor(proc(): bool = supervisor.current.pid != repairedPid)
    check supervisor.generation >= oldGeneration + 2
    let latestPid = supervisor.current.pid
    supervisor.waitFor(proc(): bool = "latest source" in supervisor.current.output)
    check supervisor.current.pid == latestPid
    check "stale" notin supervisor.current.output
    writeFile(entry, "import std/os\nwhile true: sleep(25)\n")
    supervisor.waitFor(proc(): bool = supervisor.message.len > 0)
    check supervisor.current.pid == latestPid
    check "timeout" in supervisor.message
    writeFile(entry, readyProgram("will be cancelled"))
    supervisor.waitFor(proc(): bool = supervisor.buildJob != nil)
    let newProcess = supervisor.current
    supervisor.close()
    check newProcess.poll()
    check not dirExists(supervisor.sessionDir)

  test "diagnostic dump failures retain output and still retire the old process":
    let directory = root / "dump-error"
    createDir(directory)
    let entry = directory / "main.nim"
    writeFile(entry, readyProgram("old", """writeFile("args.json", $(%commandLineParams()))"""))
    let dump = directory / "tree.json"
    writeFile(dump, "{\"known\":\"good\"}")
    let d = newDiagnostics(dumpFile = dump)
    defer: d.close()
    let s = newWatchSupervisor(readProject(entry), d, scanIntervalMs = 0, debounceMs = 0, headlessOnly = true)
    defer: s.close()
    s.waitFor(proc(): bool = s.current != nil)
    check "--trace" notin readFile(directory / "args.json")
    let old = s.current
    defer: old.close()
    writeFile(entry, readyProgram("new").replace("echo", "writeFile(getEnv(\"LEAF_WATCH_READY\").parentDir / \"tree.json\", \"bad json\")\necho"))
    s.waitFor(proc(): bool = s.current.pid != old.pid)
    check old.poll()
    check readFile(dump) == "{\"known\":\"good\"}"
    check not s.current.poll()

  test "a ready candidate exiting during the final scan cannot retire the old process":
    let directory = root / "exit-during-scan"
    createDir(directory)
    let entry = directory / "main.nim"
    writeFile(entry, readyProgram("old"))
    var slowScan = false
    let scanner: FileScanner = proc(path: string): FileSnapshot =
      if slowScan: sleep(200)
      scanFiles(path)
    let s = newWatchSupervisor(readProject(entry), scanIntervalMs = 1000, debounceMs = 0, scanner = scanner, headlessOnly = true)
    defer: s.close()
    s.waitFor(proc(): bool = s.current != nil)
    let oldPid = s.current.pid
    slowScan = true
    writeFile(entry, readyProgram("ready then exit").replace("while true: sleep(25)", "sleep(100)\nstderr.write(\"late startup failure\")\nquit(7)"))
    s.waitFor(proc(): bool = s.message.len > 0 or s.finished)
    check "late startup failure" in s.message
    check not s.finished
    check s.current.pid == oldPid
    check not s.current.poll()

  test "the ready receipt and final rescan must both finish within the launch budget":
    const budgetMs = 700
    for slowFinalScan in [false, true]:
      let directory = root / ("deadline-" & $slowFinalScan)
      createDir(directory)
      let entry = directory / "main.nim"
      let tree = directory / "public.json"
      let log = directory / "watch.jsonl"
      let d = newDiagnostics(logFile = log, dumpFile = tree)
      defer: d.close()
      writeFile(entry, dumpProgram("old", false))
      var delayBeforeLaunch = false
      var armed = false
      var scans = 0
      let scanner: FileScanner = proc(path: string): FileSnapshot =
        if delayBeforeLaunch:
          delayBeforeLaunch = false
          sleep(budgetMs + 150)
        if armed:
          inc scans
          # scanIntervalMs=0: one ordinary scan, then the pre-commit scan.
          if scans == 2 and slowFinalScan: sleep(budgetMs + 150)
        scanFiles(path)
      let s = newWatchSupervisor(readProject(entry), d, scanIntervalMs = 0, debounceMs = 0,
        startupTimeoutMs = budgetMs, scanner = scanner, headlessOnly = true)
      defer: s.close()
      if slowFinalScan:
        # Complete the build without stepping, then delay the ordinary scan in
        # the very step that launches it. Pre-launch work is not startup time.
        s.step()
        let until = getMonoTime() + initDuration(seconds = 40)
        while not s.buildJob.process.poll():
          if getMonoTime() >= until: raise newException(IOError, "initial compile stalled")
          sleep(5)
        delayBeforeLaunch = true
      s.waitFor(proc(): bool = s.current != nil or s.finished)
      if s.current == nil: raise newException(IOError, "timely first launch rejected: " & s.message)
      let old = s.current
      let published = readFile(tree)
      check parseJson(published)["title"].getStr == "old"
      writeFile(entry, dumpProgram("new", true))
      s.waitFor(proc(): bool = s.candidate != nil)
      let candidate = s.candidate
      if not slowFinalScan: sleep(budgetMs + 150)
      s.releaseCandidate(directory)
      armed = true
      s.step()
      if slowFinalScan: check scans == 2
      check "startup timeout" in s.message
      check s.current == old and not old.poll()
      check s.candidate == nil and candidate.poll()
      check readFile(tree) == published
      check watchRecords(log) == @["ready:1", "error:2"]
      s.close()
      check old.poll() and not dirExists(s.sessionDir)

  test "observable shutdown during final validation prevents replacement":
    let cases = when defined(posix): @[0, 23, 130] else: @[0, 23]
    for code in cases:
      let directory = root / ("stop-at-commit-" & $code)
      createDir(directory)
      let entry = directory / "main.nim"
      let tree = directory / "public.json"
      let log = directory / "watch.jsonl"
      let d = newDiagnostics(logFile = log, dumpFile = tree)
      defer: d.close()
      let exitOnClose = """let until = getTime().toUnix() + 45
while not fileExists("close-current"):
  if getTime().toUnix() >= until: quit(90)
  sleep(5)
quit(""" & $code & ")"
      writeFile(entry, dumpProgram("old", false, exitOnClose).replace("import std/[os, json]", "import std/[os, json, times]"))
      var old: ManagedProcess
      var armed = false
      var scans = 0
      when defined(posix):
        beginInterruptHandling()
        defer:
          # The process_io latch lasts until the next begin; leave it clear.
          beginInterruptHandling()
          endInterruptHandling()
      let scanner: FileScanner = proc(path: string): FileSnapshot =
        if armed:
          inc scans
          if scans == 2:
            if code != 130:
              writeFile(path / "close-current", "close")
              let until = getMonoTime() + initDuration(seconds = 3)
              while not old.checkExit():
                if getMonoTime() >= until: raise newException(IOError, "current process did not close")
                sleep(5)
            when defined(posix):
              if code != 0:
                # 23: both exit and interrupt visible; 130: interrupt alone.
                if kill(Pid(getCurrentProcessId()), SIGINT) != 0 or not wasInterrupted():
                  raise newException(IOError, "test process did not receive SIGINT")
        scanFiles(path)
      let s = newWatchSupervisor(readProject(entry), d, scanIntervalMs = 0, debounceMs = 0,
        scanner = scanner, headlessOnly = true)
      defer: s.close()
      s.waitFor(proc(): bool = s.current != nil)
      old = s.current
      writeFile(entry, dumpProgram("new", true))
      s.waitFor(proc(): bool = s.candidate != nil)
      let next = s.candidate
      s.releaseCandidate(directory)
      armed = true
      s.step()
      check scans == 2
      check s.finished and s.exitCode == code
      check s.current == old
      check parseFile(tree)["title"].getStr == "old"
      check watchRecords(log) == @["ready:1"]
      s.close()
      check old.checkExit() and next.checkExit() and not dirExists(s.sessionDir)
