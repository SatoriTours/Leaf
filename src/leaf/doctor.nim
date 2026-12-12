## Environment inspection never initializes a display or requires a project.
import std/[os, json, monotimes, times, options, strutils]
import ./android_tools
import ./[build, process_io, sdk, targets, web_build, windows_manifest]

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
    let bundled = sdkGcc()
    let gcc = if bundled.len > 0: bundled else: findExe("gcc")
    let windres = findWindres(gcc)
    result = %*{"implementation": "nim", "nim": nim, "cc": gcc,
      "platform": hostTarget(), "target": selected.target, "architecture": hostCPU,
      "desktop_backend": (if selected.headlessOnly: "headless" else: "native"),
      "tools": {"nim": nimVersion, "cc": version(gcc, @["--version"]),
        "windres": version(windres, @["--version"])}}
    if libraryError.len > 0: result["library_error"] = %libraryError
    else: result["library"] = %sources
    try:
      selected.validateHost()
      if selected.target == "linux" and not selected.headlessOnly:
        result["tools"]["gtk4"] = version(findExe("pkg-config"), @["--modversion", "gtk4"])
        if gcc.len == 0:
          result["host_available"] = %false
          result["host_error"] = %"Linux GTK4 build requires GCC"
          return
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
