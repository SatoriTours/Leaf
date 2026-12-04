## Foreground development of a new immutable offline page per successful build.
import std/[os, options, tables, monotimes, times]
import ./[build, core, project, package_files, process_io, targets, web_build, web_open]

const
  ScanInterval = initDuration(milliseconds = 120)
  Debounce = initDuration(milliseconds = 180)
  CompileLimit = initDuration(seconds = 60)

proc reportPage(page: string) =
  stdout.writeLine(page)
  stdout.flushFile()

proc reportOpenError(reason: string) =
  stderr.writeLine("leaf: could not confirm browser open: " & reason &
    "; open the reported index.html path manually (or use --no-open)")
  stderr.flushFile()

proc tryOpen(browser: var BrowserRequest, page: string): bool =
  try:
    browser.requestBrowser(page)
    true
  except CatchableError as error:
    reportOpenError(error.msg)
    false

proc runWeb*(project: Project, noOpen: bool): int =
  let page = build(project, selection = some(resolveBuild(project.backend, "web")))
  reportPage(page)
  if noOpen: return 0
  beginInterruptHandling()
  defer: endInterruptHandling()
  var browser: BrowserRequest
  if not browser.tryOpen(page): return 1
  while browser.pending:
    checkCancelled()
    let reason = browser.poll()
    if reason.len != 0:
      reportOpenError(reason)
      return 1
    if browser.pending: sleep(10)

type
  InputStamp = tuple[id: tuple[device: DeviceId, file: FileId], size: BiggestInt,
                     modified, changed: Time]
  Inputs = object
    files: Table[string, InputStamp]
    problem: string
  WebWatch = ref object
    root: string
    project: Project
    inputs: Inputs
    nextScan, quietUntil, deadline: MonoTime
    dirty, openOnSuccess: bool
    job: WebBuild
    browser: BrowserRequest

proc stamp(path: string): InputStamp =
  let info = getFileInfo(path, followSymlink = false)
  if info.kind != pcFile or info.isSpecial: fail("Web input must be a regular file: " & path)
  (info.id, info.size, info.lastWriteTime, info.creationTime)

proc refresh(s: WebWatch) =
  var next: Inputs
  var project: Project
  try:
    let config = stamp(checkSource(s.root, "leaf.json"))
    next.files["leaf.json"] = config
    if config.size > MaxWebInputFile: fail("Web manifest exceeds byte budget")
    project = readProject(s.root)
    # Watch exactly the build's inputs, including assets outside src/ and
    # non-Nim files that can be read at compile time. Outputs are not inputs.
    for entry in collectFiles(project):
      checkCancelled()
      next.files[entry.relative] = if entry.directory: default(InputStamp) else: stamp(entry.source)
  except ProcessInterruptedError: raise
  except CatchableError as error: next.problem = error.msg
  let now = getMonoTime()
  s.nextScan = now + ScanInterval
  if next != s.inputs:
    s.inputs = move(next)
    s.project = move(project)
    s.dirty = true
    s.quietUntil = now + Debounce

proc closeCandidate(s: WebWatch) =
  if s.job != nil:
    let job = s.job
    s.job = nil
    job.close()

proc advance(s: WebWatch): bool =
  if s.dirty: return true
  if getMonoTime() >= s.deadline: fail("Nim JS build timed out after 60 seconds")
  if not s.job.poll(proc(): bool =
      s.refresh()
      if getMonoTime() >= s.deadline: fail("Nim JS build timed out after 60 seconds")
      not s.dirty):
    return false
  if not s.dirty:
    if s.job.process.code != 0:
      fail("Nim JS compile failed (exit " & $s.job.process.code & ")\n" &
        s.job.process.output.diagnosticText())
    reportPage(s.job.html)
    if s.openOnSuccess:
      checkCancelled()
      s.openOnSuccess = false
      discard s.browser.tryOpen(s.job.html)
  true

proc step(s: WebWatch) =
  checkCancelled()
  let now = getMonoTime()
  if now >= s.nextScan: s.refresh()
  let openError = s.browser.poll()
  if openError.len != 0: reportOpenError(openError)
  try:
    if s.job != nil and s.advance(): s.closeCandidate()
    if s.job == nil and s.dirty and getMonoTime() >= s.quietUntil:
      s.dirty = false
      if s.inputs.problem.len != 0: fail(s.inputs.problem)
      s.deadline = getMonoTime() + CompileLimit
      s.job = startWebBuild(s.project, libraryPath(), compiler())
  except ProcessInterruptedError: raise
  except CatchableError as error:
    s.closeCandidate()
    stderr.writeLine("leaf: Web watch build failed: " & error.msg)
    stderr.flushFile()

proc watchWeb*(directory: string, noOpen: bool): int =
  beginInterruptHandling()
  defer: endInterruptHandling()
  let state = WebWatch(root: realPath(directory), dirty: true, openOnSuccess: not noOpen)
  defer: state.closeCandidate()
  stderr.writeLine("Web watch: open each new reported index.html path; open tabs do not reload.")
  stderr.flushFile()
  while true:
    state.step()
    sleep(10)
