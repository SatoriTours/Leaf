## Transactional development supervisor. Build, launch, then replace on readiness.
import std/[os, tables, strtabs, monotimes, times, tempfiles, json, options]
import ./[project, build, process_io, diagnostics, watch_files, watch_ipc, targets]

type FileScanner* = proc(root: string): FileSnapshot {.closure.}
type WatchSupervisor* = ref object
  project: Project
  headlessOnly, retryInitial: bool
  diagnostics: Diagnostics
  sessionDir*, message*: string
  current*, candidate*: ManagedProcess
  buildJob*: BuildJob
  generation*, exitCode*: int
  finished*, disposed: bool
  snapshot: FileSnapshot
  dirty: bool
  lastScan, lastChange, buildStarted, startupDeadline: MonoTime
  scanInterval, debounce, startupTimeout: Duration
  revision: int
  candidateDir, activeDir, token: string
  outputLines: Table[int, string]
  dumpStamp: FileStamp
  scanner: FileScanner

proc scan(s: WatchSupervisor): FileSnapshot =
  if s.scanner == nil: scanFiles(s.project.root) else: s.scanner(s.project.root)

proc prefix(s: WatchSupervisor): string =
  if s.retryInitial: "leaf dev: " else: "leaf watch: "

proc progress(s: WatchSupervisor, message: string) =
  # --trace uses stderr for JSONL. Keep human progress out of this stream.
  if s.diagnostics != nil and s.diagnostics.trace: return
  stderr.writeLine(s.prefix & message)

proc status(s: WatchSupervisor, message: string) =
  if s.revision > 0 and s.message == message: return
  s.message = message
  inc s.revision
  writeStatus(s.sessionDir / "status.json", s.revision, message)
  if message.len > 0:
    stderr.writeLine(s.prefix & message)
    s.diagnostics.record("watch", "error", %*{"generation": s.generation, "message": message})

proc forward(s: WatchSupervisor, p: ManagedProcess, final = false) =
  if p == nil: return
  let chunk = p.drain()
  var buffered = s.outputLines.getOrDefault(p.pid) & chunk
  if final and buffered.len > 0 and buffered[^1] != '\n': buffered.add('\n')
  var start = 0
  for i, c in buffered:
    if c == '\n':
      let line = buffered[start..<i]
      var structured = false
      if s.diagnostics.recordsEnabled():
        try:
          let record = parseJson(line)
          if record.kind == JObject and "phase" in record and "status" in record and "details" in record:
            s.diagnostics.forwardRecord(record)
            structured = true
        except ValueError: discard
      if not structured and line.len > 0: stderr.writeLine(line.diagnosticText())
      start = i + 1
  buffered = buffered[start..^1]
  if buffered.len > MaxProcessOutput: buffered = buffered[^MaxProcessOutput..^1]
  s.outputLines[p.pid] = move(buffered)

proc publishDump(s: WatchSupervisor) =
  if s.diagnostics == nil or s.diagnostics.dumpFile.len == 0 or s.activeDir.len == 0: return
  let path = s.activeDir / "tree.json"
  if not fileExists(path): return
  let info = getFileInfo(path)
  let stamp = FileStamp(size: info.size, modified: info.lastWriteTime)
  if stamp == s.dumpStamp: return
  # Private dumps are written by the runtime with the existing 16 MiB tree bound.
  s.dumpStamp = stamp
  try:
    if info.size > 134_217_728: raise newException(ValueError, "watch tree dump exceeds 128 MiB")
    let tree = parseFile(path)
    s.diagnostics.snapshot(tree)
  except CatchableError as error:
    stderr.writeLine("leaf: watch tree dump failed: " & error.msg)
    s.diagnostics.record("diagnostic", "error", %*{"message": error.msg})

proc newWatchSupervisor*(project: Project, diagnostics: Diagnostics = nil,
                         scanIntervalMs = 250, debounceMs = 120,
                         startupTimeoutMs = 10_000, scanner: FileScanner = nil,
                         headlessOnly = false, retryInitial = false): WatchSupervisor =
  if scanIntervalMs < 0 or debounceMs < 0 or startupTimeoutMs <= 0:
    raise newException(ValueError, "invalid watch intervals")
  createDir(project.root / "target" / "nim")
  result = WatchSupervisor(project: project, diagnostics: diagnostics, headlessOnly: headlessOnly,
    scanInterval: initDuration(milliseconds = scanIntervalMs),
    debounce: initDuration(milliseconds = debounceMs),
    startupTimeout: initDuration(milliseconds = startupTimeoutMs), dirty: true,
    scanner: scanner, retryInitial: retryInitial, lastScan: getMonoTime())
  # Start immediately. Only edits observed after the initial snapshot need settling.
  result.lastChange = result.lastScan - result.debounce
  result.snapshot = result.scan()
  result.sessionDir = createTempDir("watch-", "", project.root / "target" / "nim")
  try: result.status("")
  except CatchableError:
    removeDir(result.sessionDir)
    raise

proc discardCandidate(s: WatchSupervisor) =
  if s.candidate != nil:
    s.outputLines.del(s.candidate.pid)
    s.candidate.close()
    s.candidate = nil
  if s.buildJob == nil and s.candidateDir.len > 0 and s.candidateDir != s.activeDir:
    removeDir(s.candidateDir)
    s.candidateDir = ""

proc reject(s: WatchSupervisor, message: string) =
  s.discardCandidate()
  let changed = s.message != message
  s.status(message)
  if s.current == nil and not s.retryInitial:
    s.finished = true
    s.exitCode = 1
  elif changed:
    s.progress((if s.current != nil: "Previous window still running. " else: "") &
      "Save changes to retry, or press Ctrl+C to stop.")

proc rejectExited(s: WatchSupervisor, reason: string) =
  s.forward(s.candidate, final = true)
  s.reject(reason & " (exit " & $s.candidate.code & ")\n" & s.candidate.output.diagnosticText())

proc stopIfRequested(s: WatchSupervisor): bool =
  if s.current != nil and s.current.checkExit():
    s.exitCode = s.current.code
    s.finished = true
    s.forward(s.current, final = true)
  elif wasInterrupted():
    s.exitCode = 130
    s.finished = true
  s.finished

proc candidateLive(s: WatchSupervisor, exitReason: string): bool =
  if s.stopIfRequested(): return false
  if s.candidate.checkExit():
    s.rejectExited(exitReason)
    return false
  if getMonoTime() >= s.startupDeadline:
    s.reject("candidate did not open a window before startup timeout")
    return false
  true

proc promoteReady(s: WatchSupervisor) =
  s.status("")
  # Commit boundary: after receipt, rescan and status I/O, sample the current
  # owner/interrupt, candidate and clock. No more blocking work before transfer.
  # OS processes can still exit *after* their last observable liveness check.
  if not s.candidateLive("candidate exited during readiness validation"): return
  let previous = s.current
  let previousDir = s.activeDir
  s.current = s.candidate
  s.candidate = nil
  let elapsed = (getMonoTime() - s.buildStarted).inMilliseconds
  defer:
    if previous != nil:
      s.outputLines.del(previous.pid)
      previous.close()
    if previousDir.len > 0 and dirExists(previousDir): removeDir(previousDir)
  s.activeDir = s.candidateDir
  s.dumpStamp = default(FileStamp)
  s.publishDump()
  s.diagnostics.record("watch", "ready", %*{"generation": s.generation,
    "pid": s.current.pid, "elapsed_ms": elapsed})
  s.progress("Window ready in " & $elapsed & " ms. Watching for changes (Ctrl+C to stop).")

proc stepImpl(s: WatchSupervisor) =
  if s.disposed or s.finished: return
  let now = getMonoTime()
  s.forward(s.current)
  if s.stopIfRequested(): return
  # A second save can fall between the ordinary scan and the end of the
  # debounce interval. Check once at that boundary, not on every tick.
  let canBuild = s.dirty and s.buildJob == nil and
    s.candidate == nil and now - s.lastChange >= s.debounce
  if (canBuild and s.generation > 0) or now - s.lastScan >= s.scanInterval:
    let next = s.scan()
    s.lastScan = getMonoTime()
    if next != s.snapshot:
      s.snapshot = next
      s.dirty = true
      s.lastChange = s.lastScan
  if s.buildJob != nil and s.buildJob.pollBuild():
    let job = s.buildJob
    s.buildJob = nil
    defer: job.close()
    if s.dirty:
      # This compile consumed a superseded file set; never launch its output.
      s.discardCandidate()
    elif job.code != 0: s.reject("Nim application build failed (exit " & $job.code & ")\n" & job.output)
    else:
      var env = newStringTable(when defined(windows): modeCaseInsensitive else: modeCaseSensitive)
      for key, value in envPairs(): env[key] = value
      env["LEAF_PROJECT_ROOT"] = s.project.root
      env["LEAF_WATCH_STATUS"] = s.sessionDir / "status.json"
      env["LEAF_WATCH_READY"] = s.candidateDir / "ready.json"
      env["LEAF_WATCH_TOKEN"] = s.token
      var args: seq[string]
      if s.diagnostics.recordsEnabled(): args.add("--trace")
      if s.diagnostics != nil and s.diagnostics.dumpFile.len > 0:
        args.add(@["--dump-tree", s.candidateDir / "tree.json"])
      s.startupDeadline = getMonoTime() + s.startupTimeout
      s.candidate = startManaged(job.binary, args, s.project.root, env)
  if s.candidate != nil:
    s.forward(s.candidate)
    if not s.candidateLive("candidate exited before readiness"): return
    if s.dirty:
      s.discardCandidate()
    elif isReady(s.candidateDir / "ready.json", s.token, s.candidate.pid):
      # Rescan immediately before retirement; periodic scans can miss a late edit.
      let next = s.scan()
      if next != s.snapshot:
        s.snapshot = next
        s.dirty = true
        s.lastChange = now
      else: s.promoteReady()
  if s.finished: return
  s.publishDump()
  if canBuild and now - s.lastChange >= s.debounce:
    s.dirty = false
    inc s.generation
    s.buildStarted = getMonoTime()
    s.progress("Building #" & $s.generation & "...")
    s.status("")
    s.project = readProject(if s.project.configFile.len == 0: s.project.entry
                            elif s.retryInitial: s.project.root
                            else: s.project.configFile)
    s.candidateDir = s.sessionDir / $s.generation
    createDir(s.candidateDir)
    s.token = s.sessionDir.extractFilename & "-" & $s.generation
    s.buildJob = startBuild(s.project, s.candidateDir / "app".addFileExt(ExeExt),
      cacheDirectory = (when defined(linux): s.sessionDir else: ""),
      selection = some(resolveBuild(s.project.backend, headlessOnly = s.headlessOnly)))
    s.diagnostics.record("build", "start", %*{"generation": s.generation})

proc step*(s: WatchSupervisor) =
  try: s.stepImpl()
  except ProcessInterruptedError:
    if not s.stopIfRequested(): raise
  except CatchableError as error:
    if s.stopIfRequested(): return
    s.lastScan = getMonoTime()
    if s.dirty: s.lastChange = s.lastScan
    s.reject(error.msg)

proc close*(s: WatchSupervisor) =
  if s == nil or s.disposed: return
  s.buildJob.close()
  s.candidate.close()
  s.current.close()
  s.disposed = true
  if dirExists(s.sessionDir): removeDir(s.sessionDir)

proc runWatch*(project: Project, diagnostics: Diagnostics, retryInitial = false): int =
  beginInterruptHandling()
  defer: endInterruptHandling()
  let supervisor = newWatchSupervisor(project, diagnostics, retryInitial = retryInitial)
  defer: supervisor.close()
  while not supervisor.finished:
    supervisor.step()
    if not supervisor.finished: sleep(10)
  supervisor.exitCode
