## Build a local, unsigned-by-Leaf arm64 Simulator app. Xcode supplies both
## SDK and clang. Nothing here selects, boots or communicates with a simulator.
import std/[monotimes, os, strutils, tempfiles, times, xmltree]
when defined(posix): from std/posix import rmdir
import ./[core, package_files, process_io, project]

const
  MinimumIos* = "15.0"
  SimulatorTriple* = "arm64-apple-ios" & MinimumIos & "-simulator"
  Xcrun = "/usr/bin/xcrun"
  Executable = "LeafApplication"

type IosBuild* = ref object
  binary*: string
  process*: SplitProcess
  directory, work, staged: string
  deadline: MonoTime
  published: bool

proc plist(project: Project): string =
  result = """<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
"""
  for (key, value) in [("CFBundleIdentifier", project.identifier), ("CFBundleName", project.name),
      ("CFBundleDisplayName", project.name), ("CFBundleExecutable", Executable),
      ("CFBundlePackageType", "APPL"), ("CFBundleInfoDictionaryVersion", "6.0"),
      ("CFBundleShortVersionString", project.version), ("CFBundleVersion", "1"),
      ("MinimumOSVersion", MinimumIos), ("DTPlatformName", "iphonesimulator")]:
    result.add("<key>" & key & "</key><string>" & xmltree.escape(value) & "</string>\n")
  result.add("""<key>CFBundleSupportedPlatforms</key><array><string>iPhoneSimulator</string></array>
<key>LSRequiresIPhoneOS</key><true/>
<key>UIDeviceFamily</key><array><integer>1</integer></array>
<key>UILaunchScreen</key><dict/>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string></array>
<key>UIApplicationSceneManifest</key><dict>
  <key>UIApplicationSupportsMultipleScenes</key><false/>
  <key>UISceneConfigurations</key><dict><key>UIWindowSceneSessionRoleApplication</key><array><dict>
    <key>UISceneConfigurationName</key><string>Leaf</string>
    <key>UISceneClassName</key><string>UIWindowScene</string>
    <key>UISceneDelegateClassName</key><string>LeafSceneDelegate</string>
  </dict></array></dict>
</dict></dict></plist>
""")

proc stageIosContents*(project: Project, privateDir: string) =
  if project.iosEntry.len == 0: fail("iOS build requires platforms.ios.entry (an included .nim entry)")
  let files = collectFiles(project)
  createDir(privateDir)
  for file in files:
    if file.relative == "assets" or file.relative.startsWith("assets/"):
      let source = checkSource(project.root, file.relative)
      if file.directory: createDir(privateDir / file.relative)
      else: copyRegular(source, privateDir / file.relative)
  writeFile(privateDir / "Info.plist", plist(project))

proc iosNimArgs*(project: Project, library, clang, sdk, cache, output: string): seq[string] =
  let target = "-target " & SimulatorTriple & " -isysroot " & quoteShell(sdk)
  proc path(s: string): string = s.replace("$", "$$")
  @["c", "-d:release", "--mm:orc", "--threads:on", "--deepcopy:on", "--os:ios",
    "--cpu:arm64", "--cc:clang", "--skipUserCfg:on", "--skipProjCfg:on", "--skipParentCfg:on",
    "--noNimblePath", "--clang.exe:" & path(clang), "--clang.linkerexe:" & path(clang),
    "--passC:" & target, "--passL:" & target, "--path:" & path(library),
    "--nimcache:" & path(cache), "--out:" & path(output), project.iosEntry]

proc checkedTool(exe: string, args: seq[string], cwd: string): string =
  let child = startSplitManaged(exe, args, cwd)
  let deadline = getMonoTime() + initDuration(seconds = 15)
  try:
    while not child.pollSplit():
      checkCancelled()
      if getMonoTime() >= deadline: fail("Apple tool timed out: " & args.join(" "))
      sleep(10)
  finally: child.closeSplit()
  if child.cleanupUnconfirmed or child.protocolError or child.code != 0:
    fail("Apple tool failed: " & args.join(" ") & "\n" & child.stderrText.diagnosticText())
  child.stdoutText.strip()

proc xcodePath(option: seq[string], cwd: string): string =
  result = checkedTool(Xcrun, @["--sdk", "iphonesimulator"] & option, cwd)
  if not result.isAbsolute or '\n' in result or '\0' in result:
    fail("xcrun did not return an absolute toolchain path")

proc close*(job: IosBuild) =
  if job.process != nil:
    job.process.closeSplit()
    if job.process.cleanupUnconfirmed: fail("iOS compiler process cleanup unconfirmed")
  if dirExists(job.work): removeDir(job.work)
  if not job.published and dirExists(job.directory):
    # Only our uniquely allocated, now empty reservation. Never recursively
    # delete anything another writer may have put in it.
    when defined(posix): discard rmdir(job.directory.cstring)

proc startIosBuild*(project: Project, library, nim: string): IosBuild =
  resolveBuild(backendNative, "ios").validateHost()
  if project.iosEntry.len == 0: fail("iOS build requires platforms.ios.entry")
  if not fileExists(Xcrun): fail("Xcode xcrun and the iphonesimulator SDK are required")
  let sdk = xcodePath(@["--show-sdk-path"], project.root)
  let clang = xcodePath(@["--find", "clang"], project.root)
  if not dirExists(sdk) or not fileExists(clang): fail("missing iOS Simulator SDK or clang")
  let base = project.root / "target/ios"
  for dir in [base.parentDir, base]:
    if symlinkExists(dir): fail("iOS output may not follow a symbolic link")
  validateOutput(project, base)
  createDir(base)
  let directory = createTempDir("build-", "", base)
  result = IosBuild(directory: directory, work: directory / ".compile",
    binary: directory / (project.name & ".app"))
  try:
    result.staged = result.work / "bundle"
    stageIosContents(project, result.staged)
    let args = iosNimArgs(project, library, clang, sdk, result.work / "cache", result.staged / Executable)
    result.process = startSplitManaged(nim, args, project.root)
    result.deadline = getMonoTime() + initDuration(minutes = 5)
  except:
    result.close()
    raise

proc poll*(job: IosBuild): bool =
  if job.published: return true
  if not job.process.pollSplit():
    if getMonoTime() >= job.deadline: fail("iOS Simulator compilation timed out after 5 minutes")
    return false
  job.process.closeSplit()
  if job.process.cleanupUnconfirmed or job.process.protocolError: fail("iOS compiler status unconfirmed")
  if job.process.code != 0: return true
  let exe = job.staged / Executable
  if symlinkExists(exe) or not fileExists(exe) or fpUserExec notin getFilePermissions(exe):
    fail("Nim did not produce the iOS executable")
  if checkedTool(Xcrun, @["lipo", "-archs", exe], job.work) != "arm64":
    fail("linked executable is not a thin arm64 Mach-O")
  let buildVersion = checkedTool(Xcrun, @["vtool", "-show-build", exe], job.work)
  var simulator = false
  for line in buildVersion.splitLines:
    if line.splitWhitespace == @["platform", "IOSSIMULATOR"]: simulator = true
  if not simulator: fail("linked executable is not an iOS Simulator Mach-O")
  checkCancelled()
  if symlinkExists(job.binary) or fileExists(job.binary) or dirExists(job.binary):
    fail("iOS output destination is occupied")
  moveDir(job.staged, job.binary)
  job.published = true
  true
