## Assemble a relocatable developer SDK with the bundled Nim archive writers.
import std/[os, strutils, json, tempfiles, algorithm, parseopt, tables, sets]
import ../src/leaf/[archives, checksum, licenses]

const RepositoryRoot* = currentSourcePath().parentDir.parentDir
const SdkTargets* = ["linux-x86_64", "macos-x86_64", "macos-aarch64", "windows-x86_64"]
type PackageOptions* = object
  nimRoot*, cli*, output*, target*, channel*, version*, commit*: string
  root*: string

proc releaseVersion(version: string): bool =
  if not version.startsWith('v'): return false
  let parts = version[1..^1].split('.')
  if parts.len != 3: return false
  for part in parts:
    if part.len == 0 or not part.allCharsInSet({'0'..'9'}): return false
  true

proc copyTree(source, destination: string, ancestors: HashSet[string] = initHashSet[string]()) =
  # Materialize linked inputs so
  # archives remain relocatable and contain regular files, even for Nim libraries.
  let resolved = expandFilename(source)
  if resolved in ancestors: raise newException(ValueError, "SDK input contains a directory link cycle: " & source)
  var visited = ancestors
  visited.incl(resolved)
  createDir(destination)
  for kind, path in walkDir(source):
    let target = destination / path.extractFilename
    case kind
    of pcDir, pcLinkToDir: copyTree(path, target, visited)
    of pcFile, pcLinkToFile: copyFileWithPermissions(path, target)

proc packageSdk*(options: PackageOptions): string =
  let root = if options.root.len > 0: options.root else: RepositoryRoot
  let windows = options.target.startsWith("windows")
  let executable = if windows: ".exe" else: ""
  if options.target notin SdkTargets:
    raise newException(ValueError, "unsupported SDK target: " & options.target)
  if options.channel notin ["release", "beta"]:
    raise newException(ValueError, "channel must be release or beta")
  for path in [options.cli, options.nimRoot / ("bin/nim" & executable),
               options.nimRoot / "lib/system.nim", options.nimRoot / "config/nim.cfg"]:
    if not fileExists(path): raise newException(ValueError, "SDK input is missing: " & path)
  if options.channel == "release" and not releaseVersion(options.version):
    raise newException(ValueError, "release version must be vX.Y.Z")
  if options.commit.len notin 6..40 or not options.commit.allCharsInSet({'0'..'9', 'a'..'f'}):
    raise newException(ValueError, "commit must be a Git SHA")
  verifyOrmSources(root / "src")
  verifySqliteSources(root / "src")
  createDir(options.output)
  let temporary = createTempDir("leaf-sdk-package-", "")
  defer: removeDir(temporary)
  let sdk = temporary / "leaf-sdk"
  for directory in ["bin", "toolchain/nim/bin", "licenses"]: createDir(sdk / directory)
  copyFileWithPermissions(options.cli, sdk / ("bin/leaf" & executable))
  copyTree(root / "src", sdk / "src")
  copyTree(root / "include", sdk / "include")
  copyTree(root / "native/android/src/main", sdk / "native/android/src/main")
  copyFileWithPermissions(root / "LICENSE", sdk / "LICENSE")
  copyFileWithPermissions(options.nimRoot / ("bin/nim" & executable), sdk / ("toolchain/nim/bin/nim" & executable))
  for directory in ["lib", "config"]: copyTree(options.nimRoot / directory, sdk / "toolchain/nim" / directory)
  collectLicenses(sdk / "licenses")
  let vendor = root / "src/leaf/vendor"
  for filename in ["Nim-LICENSE.txt", "provenance.json"]:
    copyFileWithPermissions(vendor / filename, sdk / "licenses" / filename)
  writeFile(sdk / "sdk.json", (%*{
    "schema": 2, "backend": "native", "version": options.version, "channel": options.channel,
    "commit": options.commit, "target": options.target, "nim_version": "2.2.6"
  }).pretty & "\n")
  if options.target == "linux-x86_64":
    writeFile(sdk / "README.txt",
      "Leaf developer SDK for Linux x86_64 (glibc). Extract the entire archive.\n" &
      "Run bin/leaf --version and bin/leaf doctor --target linux from any directory.\n" &
      "The SDK looks up Nim 2.2.6 and Leaf sources relative to bin/leaf.\n" &
      "Provide GCC, pkg-config and GTK >= 4.14 development files for the native GUI.\n" &
      "Running native windows also needs compatible GTK runtime libraries and a graphical session.\n" &
      "Use bin/leaf doctor --headless for builds without GTK. See licenses/ for dependencies and notices.\n")
  writeFile(sdk / "licenses/SDK-SOURCES.txt",
    "Leaf: https://github.com/SatoriTours/Leaf\n" &
    "Nim 2.2.6 (MIT): https://nim-lang.org/download/nim-2.2.6.tar.xz\n" &
    "ORM sources, MIT licenses and pinned commits: see orm/lock.json and inventory.json\n" &
    "Windows installer downloads MinGW directly from https://nim-lang.org/download/mingw64.7z\n" &
    (if options.target == "linux-x86_64":
      "Linux x86_64: GTK >= 4.14 development files, pkg-config and a C compiler are required to build GUI apps.\n" &
      "GTK 4 runtime libraries and a graphical session are required to open windows. SQLite apps use system libsqlite3.so.0.\n"
     else:
      "Windows GUI uses system-native controls. Other desktop GUI backends are not implemented.\n" &
      "Unix SDKs are headless developer tools only; a C compiler is a system prerequisite.\n"))
  var entries = @[ArchiveEntry(source: sdk, name: "leaf-sdk", directory: true)]
  var paths: seq[string]
  for path in walkDirRec(sdk, yieldFilter = {pcFile, pcDir}): paths.add(path)
  paths.sort()
  for path in paths:
    let directory = dirExists(path)
    entries.add(ArchiveEntry(source: path, name: "leaf-sdk/" & relativePath(path, sdk).replace('\\', '/'),
      directory: directory, executable: not directory and fpUserExec in getFilePermissions(path)))
  let extension = if windows: ".zip" else: ".tar.gz"
  result = options.output / ("leaf-sdk-" & options.target & extension)
  if windows: writeZip(entries, result)
  else: writeTarGzip(entries, result)
  writeFile(result & ".sha256", sha256File(result) & "  " & result.extractFilename & "\n")

proc parsePackageOptions*(arguments: seq[string]): PackageOptions =
  var values = initTable[string, string]()
  var parser = initOptParser(arguments)
  while true:
    parser.next()
    case parser.kind
    of cmdEnd: break
    of cmdLongOption:
      if parser.key notin ["nim-root", "cli", "output", "target", "channel", "version", "commit"]:
        raise newException(ValueError, "unknown option: --" & parser.key)
      let option = parser.key
      var value = parser.val
      if value.len == 0:
        parser.next()
        if parser.kind != cmdArgument: raise newException(ValueError, "missing value for --" & option)
        value = parser.key
      values[option] = value
    else: raise newException(ValueError, "unexpected argument: " & parser.key)
  for key in ["nim-root", "cli", "output", "target", "channel", "version", "commit"]:
    if key notin values: raise newException(ValueError, "required option: --" & key)
  PackageOptions(nimRoot: values["nim-root"], cli: values["cli"],
    output: values["output"], target: values["target"], channel: values["channel"],
    version: values["version"], commit: values["commit"])

when isMainModule:
  if "--help" in commandLineParams() or "-h" in commandLineParams():
    echo "Usage: package_sdk --nim-root PATH --cli PATH --output PATH --target TARGET --channel {release,beta} --version VERSION --commit SHA"
  else:
    try: echo packageSdk(parsePackageOptions(commandLineParams()))
    except CatchableError as error:
      stderr.writeLine("SDK packaging failed: " & error.msg)
      quit(1)
