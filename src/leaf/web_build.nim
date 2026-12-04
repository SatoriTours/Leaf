## Native CLI stage for an offline browser project. Every build gets its own
## directory; no previous output, user-supplied path or shared cache is replaced.
import std/[os, strutils, tempfiles, sets, monotimes, times]
import ./[app_resources, core, package_files, process_io, project, web_assets]
when defined(windows): from ./windows_paths import compilerPath
when defined(macosx):
  # Some Darwin SDK header modes hide this POSIX prototype. Use its exact
  # char *mkdtemp(char *) ABI; the libc call still creates the directory at 0700.
  proc systemMkdtemp(path: cstring): cstring {.importc: "mkdtemp", cdecl.}

  proc mkdtemp(prefix: string): string =
    result = prefix & "XXXXXX"
    if systemMkdtemp(cast[cstring](addr result[0])) == nil:
      raiseOSError(osLastError())
elif defined(posix):
  from std/posix_utils import mkdtemp

type WebBuild* = ref object
  process*: ManagedProcess
  directory, work: string
  finished, closed: bool

proc html*(w: WebBuild): string = w.directory / "index.html"

proc close*(w: WebBuild) =
  if w.closed: return
  if w.process != nil: w.process.close()
  if dirExists(w.work): removeDir(w.work)
  w.closed = true

const
  WebSdkSources = staticRead("web_sdk_sources.txt").strip.splitLines
  MaxWebInputFile* = 16 * 1024 * 1024
  MaxWebInputTree = 64 * 1024 * 1024

static:
  var names: HashSet[string]
  for name in WebSdkSources:
    doAssert name.len > 0 and name.toLowerAscii notin names
    names.incl(name.toLowerAscii)

proc stageInput(source, target: string, limit: int, remaining: var int): string =
  checkCancelled()
  let before = getFileInfo(source, followSymlink=false)
  if before.kind != pcFile or before.isSpecial: fail("Web input must be a regular file")
  if before.size > min(limit, remaining): fail("Web compilation input exceeds byte budget")
  result = readBoundedFileInternal(source, min(limit, remaining))
  let after = getFileInfo(source, followSymlink=false)
  if before.id != after.id or before.size != result.len or before.size != after.size or
      before.lastWriteTime != after.lastWriteTime or after.kind != pcFile:
    fail("Web compilation input changed while staging: " & source)
  remaining -= result.len
  createDir(target.parentDir)
  writeFile(target, result)

type WebSdkInputError = object of UiError
  input: string

proc prepareWebBuild(project: Project, sources, privateOutput: string,
                     args: var seq[string]): WebBuild =
  if project.webEntry == "": fail("web build requires platforms.web.entry (an included .nim entry)")
  let base = if privateOutput.len == 0: project.root / "target/web" else: privateOutput
  if privateOutput.len == 0:
    for dir in [project.root / "target",base]:
      if symlinkExists(dir) or (dirExists(dir) and not within(project.root,realPath(dir))):
        fail("web output may not follow a symbolic link")
  validateOutput(project,base)
  let files = collectFiles(project) # before creating any work below the project
  createDir(base)
  let work = createTempDir(".compile-","",base)
  let suffix = work.extractFilename[".compile-".len..^1]
  result = WebBuild(directory:base / ("build-" & suffix),work:work)
  try:
    # Nim's ordinary JS symbol names use paths relative to the entry module.
    # Keep both domains in a single stable layout; never link or walk arbitrary SDK files.
    let root = realPath(work) / "project"
    let library = realPath(work) / "sdk"
    let sdk = realPath(sources)
    if cmpPaths(sdk, project.root) == 0:
      fail("Web compilation requires distinct project and SDK roots")
    let nested = within(sdk, project.root) or within(project.root, sdk)
    var projectBytes, sdkBytes = MaxWebInputTree
    var budget: WebAssetBudget
    var data: string
    for f in files:
      let source = checkSource(project.root, f.relative)
      # A nested SDK is fine, but copying one physical module under both
      # logical domains would give its component definitions two identities.
      if nested and not f.directory and within(sdk, source):
        let local = relativePath(source, sdk)
        for name in WebSdkSources:
          if cmpPaths(local, name) == 0:
            fail("file declared as both project and SDK input: " & f.relative)
      let target = root / f.relative
      if f.directory:
        createDir(target)
      elif f.relative.startsWith("assets/"):
        if getFileSize(source) > MaxStringBytes: fail("web asset exceeds individual byte budget")
        let bytes = stageInput(source, target, MaxStringBytes, projectBytes)
        data.appendWebAsset(budget, f.relative["assets/".len..^1], bytes)
      else:
        discard stageInput(source, target, MaxWebInputFile, projectBytes)
    discard stageInput(checkSource(project.root, "leaf.json"), root / "leaf.json",
                       MaxWebInputFile, projectBytes)
    for name in WebSdkSources:
      try: discard stageInput(checkSource(sdk, name), library / name, MaxWebInputFile, sdkBytes)
      except ProcessInterruptedError: raise
      except CatchableError as error:
        var failure = newException(WebSdkInputError, error.msg)
        failure.input = name
        raise failure
    writeFile(result.work / "index.html", """<!doctype html>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>Leaf</title>
<div id="leaf-root"></div>
<script id="leaf-assets" type="application/octet-stream">""" & data &
      "</script>\n<script src=\"app.js\"></script>\n")
    proc path(s: string): string =
      when defined(windows): compilerPath(s).replace("$","$$")
      else: s.replace("$","$$")
    # The JS backend does not invoke GCC. Use the same canonical (long) roots
    # for module discovery and identity, not short/compilerPath aliases.
    args = @["js","-d:release","--jsbigint64:on","--skipParentCfg:on",
      "--skipProjCfg:on","--skipUserCfg:on","--noNimblePath","--path:" & library.replace("$","$$"),
      "-d:leafWebIdentifier=" & project.identifier,
      "-d:leafWebPortableIds", "-d:leafWebProjectRoot=" & root, "-d:leafWebLibraryRoot=" & library,
      "--nimcache:" & path(result.work / "cache"),"--out:" & path(result.work / "main.js")]
    when defined(windows): args.add("-d:leafWebWindowsPaths")
    args.add(root / relativePath(project.webEntry, project.root))
  except:
    result.close()
    raise

proc compilerCwd(w: WebBuild): string = realPath(w.work) / "project"

proc startWebBuild*(project: Project, sources, nim: string, privateOutput = ""): WebBuild =
  var args: seq[string]
  result = prepareWebBuild(project, sources, privateOutput, args)
  try: result.process = startManaged(nim, args, result.compilerCwd)
  except:
    result.close()
    raise

proc publish(w: WebBuild, current: proc(): bool = nil) =
  # Scope classic-script compiler globals without requiring module/CORS
  # or a server. Stream large bundles; never put asset bytes in this file.
  let source = open(w.work / "main.js",fmRead)
  defer: source.close()
  block:
    let output = open(w.work / "app.js",fmWrite)
    defer: output.close()
    output.write("(function () {\n")
    var buf = newString(64*1024)
    while true:
      checkCancelled()
      let n = source.readBuffer(addr buf[0],buf.len)
      if n == 0: break
      if output.writeBuffer(addr buf[0],n) != n: fail("short web bundle write")
    output.write("\n})();\n")
    output.flushFile()
  # The compiler consumed a staged snapshot; recheck live inputs at the commit point.
  checkCancelled()
  if current != nil and not current(): return
  checkCancelled()
  # Claim a fresh destination only after both files are complete. Never
  # recursively clean a public path. Publish the entry page last.
  if existsOrCreateDir(w.directory): fail("web output destination is occupied")
  moveFile(w.work / "app.js",w.directory / "app.js")
  moveFile(w.work / "index.html",w.html)

proc poll*(w: WebBuild, current: proc(): bool = nil): bool =
  ## True when the compiler is finished, even if the caller vetoed publication.
  if w.finished: return true
  if not w.process.poll(): return false
  if w.process.code == 0: w.publish(current)
  w.finished = true
  true

proc probeWebBuild*(sources, nim: string): string =
  ## Empty on success. Only report our own phase/exit status, not tool output
  ## (a compiler wrapper or config can print arbitrary environment values).
  const marker = "/* leaf-doctor:compiled-dom */"
  var phase = "Cannot create private Web probe project in the temporary directory"
  try:
    beginInterruptHandling()
    defer: endInterruptHandling()
    let dir = when defined(posix): mkdtemp(getTempDir() / "leaf-web-doctor-")
              else: createTempDir("leaf-web-doctor-", "")
    defer: removeDir(dir)
    let root = dir / "Probe"
    initProject(root)
    let project = readProject(root)
    writeFile(project.webEntry, readFile(project.webEntry) &
      "\n{.emit: \"" & marker & "\".}\n")

    phase = "Cannot stage Web probe inputs; check the selected SDK's Web source files and temporary directory"
    var args: seq[string]
    let job = prepareWebBuild(project, sources, dir / "output", args)
    defer: job.close()
    phase = "Cannot start the selected Nim JS compiler"
    let child = startSplitManaged(nim, args, job.compilerCwd)
    # Close the owned tree even if the compiler exits but a helper remains.
    var timedOut = false
    try:
      let deadline = getMonoTime() + initDuration(seconds = 15)
      while not child.pollSplit():
        checkCancelled()
        if getMonoTime() >= deadline:
          timedOut = true
          break
        sleep(10)
    finally: child.closeSplit()
    if child.cleanupUnconfirmed: return "Web probe compiler cleanup was not confirmed"
    if timedOut: return "Nim JS compile timed out after 15 seconds"
    if child.protocolError: return "Cannot read Nim JS compiler exit status"
    if child.code != 0: return "Nim JS compile failed (exit " & $child.code & ")"

    phase = "Nim JS did not produce the expected probe bundle"
    let js = job.work / "main.js"
    let info = getFileInfo(js, followSymlink = false)
    if info.kind != pcFile or info.isSpecial or
        marker notin readBoundedFileInternal(js, MaxWebInputFile): return phase
    phase = "Missing or incomplete offline Web probe page"
    let page = job.work / "index.html"
    let pageInfo = getFileInfo(page, followSymlink = false)
    if pageInfo.kind != pcFile or pageInfo.isSpecial: return phase
    let html = readBoundedFileInternal(page, 64 * 1024)
    for required in ["id=\"leaf-root\"", "id=\"leaf-assets\"", "src=\"app.js\""]:
      if required notin html: return phase
    phase = "Cannot publish the offline index.html and app.js probe outputs"
    job.publish()
    if not fileExists(job.html) or not fileExists(job.directory / "app.js"): return phase
  except ProcessInterruptedError: raise
  except WebSdkInputError as error: return "Cannot stage Web SDK input: " & error.input
  except CatchableError: return phase
