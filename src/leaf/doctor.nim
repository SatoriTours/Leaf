## Environment inspection never initializes a display or requires a project.
import std/[os, json, monotimes, times, options, strutils]
import ./android_tools
import ./[build, process_io, sdk, targets, web_build, windows_manifest]
when defined(linux) and defined(amd64): import ./linux_dependencies

proc version(exe: string, args: seq[string], succeeded: var bool): JsonNode =
  succeeded = false
  if exe.len == 0 or not fileExists(exe): return newJNull()
  try:
    beginInterruptHandling()
    defer: endInterruptHandling()
    let process = startManaged(exe, args, getCurrentDir())
    defer: process.close()
    let deadline = getMonoTime() + initDuration(seconds = 10)
    while not process.poll():
      if wasInterrupted(): raise newException(ProcessInterruptedError, "doctor interrupted")
      if getMonoTime() > deadline: return %"version command timed out"
      sleep(10)
    succeeded = process.code == 0
    result = %process.output.diagnosticText()
  except ProcessInterruptedError: raise
  except CatchableError as error: result = %error.msg

proc version(exe: string, args: seq[string]): JsonNode =
  var succeeded: bool
  version(exe, args, succeeded)

proc supportedNimBanner(output: string): bool =
  const prefix = "Nim Compiler Version "
  if not output.startsWith(prefix): return false
  let stop = output.find(Whitespace, prefix.len)
  let field = output[prefix.len ..< (if stop < 0: output.len else: stop)]
  let parts = field.split('.', maxsplit = 2)
  if parts.len != 3: return false
  var numbers: array[3, int]
  for i, part in parts:
    if part.len == 0 or not part.allCharsInSet(Digits): return false
    try: numbers[i] = parseInt(part)
    except ValueError: return false
  (numbers[0], numbers[1], numbers[2]) >= (2, 2, 6) # leaf.nimble minimum, not an SDK pin

proc desktopCompilerReport*(target: string): JsonNode =
  ## Probe the local tools independently of the host/target compatibility check.
  let bundled = sdkGcc()
  let gcc = if bundled.len > 0: bundled else: findExe("gcc")
  let windres = findWindres(gcc)
  var gccRan, windresRan: bool
  result = %*{"cc": gcc, "tools": {"cc": version(gcc, @["--version"], gccRan),
    "windres": version(windres, @["--version"], windresRan)}}
  if target == "linux" and defined(linux) and not gccRan:
    let problem = if gcc.len == 0: "GCC not found" else: "gcc --version failed (" & gcc & ")"
    result["host_error"] = %(problem & "; install the system C toolchain (build-essential on Ubuntu) or check PATH")
  if target != "windows": return
  result["windres"] = %windres
  # startBuild embeds the manifest for headless Windows applications too.
  if not gccRan or not windresRan:
    let tool = if not gccRan: "gcc" else: "windres"
    let path = if not gccRan: gcc else: windres
    let problem = if path.len == 0: tool & ".exe not found"
      else: tool & " --version failed (" & path & ")"
    result["host_error"] = %(problem &
      "; add the MinGW-w64 bin directory containing gcc.exe and windres.exe to PATH or reinstall the Leaf SDK")

proc doctorReport*(selection: Option[BuildSelection] = none(BuildSelection)): JsonNode =
  var nim, nimError: string
  try: nim = compiler()
  except CatchableError as error: nimError = error.msg
  let selected = selection.get(resolveBuild(backendNative))
  if selected.target == "web":
    result = %*{"implementation": "nim", "platform": hostTarget(), "architecture": hostCPU,
      "target": "web", "backend": "dom", "nim": nim, "library": newJNull(),
      "host_available": false}
    var sources: string
    try:
      sources = libraryPath()
      result["library"] = %sources
    except CatchableError:
      result["library_error"] = %"Leaf sources not found; check LEAF_LIBRARY or reinstall the SDK"
    let reason = if nim.len == 0: "Nim compiler not found; install Nim or set NIM"
      elif sources.len == 0: result["library_error"].getStr
      else: probeWebBuild(sources, nim)
    result["host_available"] = %(reason.len == 0)
    if reason.len > 0: result["host_error"] = %reason
    return

  var nimRan: bool
  let nimVersion = version(nim, @["--version"], nimRan)
  var sources, libraryError: string
  try: sources = libraryPath()
  except CatchableError as error: libraryError = error.msg

  if selected.target == "android":
    result = androidDoctorReport()
    result["nim"] = %nim
    result["nim_version"] = nimVersion
    if not result["host_available"].getBool: return
  else:
    result = desktopCompilerReport(selected.target)
    result["implementation"] = %"nim"
    result["nim"] = %nim
    result["tools"]["nim"] = nimVersion
    result["platform"] = %hostTarget()
    result["target"] = %selected.target
    result["architecture"] = %hostCPU
    result["desktop_backend"] = %(if selected.headlessOnly: "headless" else: "native")
    if libraryError.len > 0: result["library_error"] = %libraryError
    else: result["library"] = %sources
    when defined(linux) and defined(amd64):
      if selected.target == "linux" and not selected.headlessOnly:
        let runtimeError = gtkRuntimeError()
        result["gtk_runtime_available"] = %(runtimeError.len == 0)
        if runtimeError.len > 0: result["gtk_runtime_error"] = %runtimeError
    try:
      selected.validateHost()
      if result.hasKey("host_error"):
        result["host_available"] = %false
        return
      if selected.target == "linux" and not selected.headlessOnly:
        result["tools"]["gtk4"] = version(findExe("pkg-config"), @["--modversion", "gtk4"])
    except ProcessInterruptedError: raise
    except CatchableError as error:
      result["host_available"] = %false
      result["host_error"] = %error.msg
      return

  let reason = if nimError.len > 0: nimError
    elif not nimRan or not supportedNimBanner(nimVersion.getStr):
      "Nim compiler --version failed or did not report a compatible version (requires Nim >= 2.2.6); check NIM"
    else: libraryError
  result["host_available"] = %(reason.len == 0)
  if reason.len > 0: result["host_error"] = %reason
