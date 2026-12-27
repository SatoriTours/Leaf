## Explicit build selection; unsupported GUI targets never fall back.
import ./core
when defined(linux) and defined(amd64):
  import std/[os, monotimes, times]
  import ./[linux_dependencies, process_io]
type
  BackendChoice* = enum backendNative, backendDom
  BuildSelection* = object
    target*: string
    backend*: BackendChoice
    headlessOnly*: bool
proc hostTarget*(): string =
  when defined(windows): "windows"
  elif defined(macosx) and not defined(ios): "macos"
  elif defined(linux): "linux"
  else: "unsupported"
proc parseBackend*(value: string): BackendChoice =
  case value
  of "native": backendNative
  else: fail("project backend must be native; select DOM with build --target web")
proc resolveBuild*(configured: BackendChoice, target = "", backend = "",
                   headlessOnly = false): BuildSelection =
  result = BuildSelection(target: (if target.len == 0: hostTarget() else: target),
    backend: (if backend.len == 0: configured else: parseBackend(backend)),
    headlessOnly: headlessOnly)
  if result.target == "web":
    if headlessOnly or backend.len != 0: fail("web build uses the browser DOM backend")
    result.backend = backendDom
    return
  if result.target == "ios":
    if headlessOnly or backend.len != 0 or configured != backendNative: fail("iOS requires the UIKit backend")
    return
  if result.target notin ["windows", "linux", "macos", "android"]: fail("unsupported build target: " & result.target)
  if result.target == "android":
    if headlessOnly: fail("Android does not support headless execution")
    if backend.len > 0 and result.backend != backendNative: fail("Android requires the native backend")
    result.backend = backendNative
proc validateHost*(selection: BuildSelection) =
  if selection.target == "web":
    if selection.backend != backendDom or selection.headlessOnly: fail("invalid web build selection")
    return
  if selection.backend != backendNative: fail("DOM backend requires target web")
  if selection.target == "ios":
    if selection.headlessOnly: fail("iOS requires UIKit")
    when not (defined(macosx) and not defined(ios) and defined(arm64)):
      fail("iOS Simulator builds require an Apple silicon Mac with Xcode and the iphonesimulator SDK")
    return
  if selection.target == "android":
    if selection.backend != backendNative or selection.headlessOnly: fail("invalid Android build selection")
    return
  if selection.target != hostTarget(): fail("cross compilation is not configured; build on target " & selection.target)
  if selection.headlessOnly: return
  case selection.target
  of "windows":
    when not (defined(windows) and defined(amd64)):
      fail("native Windows GUI requires a Windows x64 build host")
  of "linux":
    when defined(linux) and defined(amd64):
      const requirement = "Linux GUI build requires GTK4 development files (pkg-config: " &
        GtkRequirement & "; Ubuntu 24.04 package: libgtk-4-dev)"
      let pkg = findExe("pkg-config")
      if pkg.len == 0:
        fail(requirement & "; pkg-config not found. Install pkg-config and the development files, or use --headless/--check")
      let probe = startManaged(pkg, @["--print-errors", "--exists", GtkRequirement], getCurrentDir())
      defer: probe.close()
      let deadline = getMonoTime() + initDuration(seconds=10)
      while not probe.poll():
        if wasInterrupted(): raise newException(ProcessInterruptedError, "GTK4 probe interrupted")
        if getMonoTime() >= deadline: fail("GTK4 pkg-config probe timed out")
        sleep(10)
      if probe.code != 0:
        fail(requirement & "; install the development files, check PKG_CONFIG_PATH, or use --headless/--check\n" &
          probe.output.diagnosticText())
    else:
      fail("native Linux GTK4 requires a Linux x86_64 build host")
  of "macos":
    when not (defined(macosx) and not defined(ios) and (defined(amd64) or defined(arm64))):
      fail("native macOS GUI requires an Apple silicon or Intel Mac build host")
  else:
    fail("native GUI backend not implemented for " & selection.target & "; use --headless or --check")
