## Compile and stage whole release batches before a no-overwrite hardlink commit.
import std/[os, tempfiles, json, tables, strutils, algorithm, strtabs, monotimes, times, options]
import ./[targets, android_build, android_tools, android_job, android_apk, web_build]
import ./[core, project, native_binary, package_files, licenses, archives, checksum, build, process_io]

proc nativeTarget*(): string =
  hostTarget()

proc publishArtifacts*(files: seq[(string, string)]) =
  var published: seq[(string, string)]
  try:
    for pair in files:
      checkCancelled()
      createHardlink(pair[0], pair[1])
      published.add(pair)
  except CatchableError:
    for pair in published:
      # A concurrent replacement is not owned by this publication.
      if fileExists(pair[1]) and not symlinkExists(pair[1]) and sameFile(pair[0], pair[1]): removeFile(pair[1])
    raise

proc writeDesktopInstaller(bundle: string, project: Project, icon: string) =
  const installer = staticRead("templates/install_desktop.sh")
  let trimmed = project.name.strip(leading = true, trailing = false)
  let name = repeat("\\s", project.name.len - trimmed.len) & trimmed
  writeFile(bundle / "install-desktop.sh", installer.multiReplace(
    ("APP_SLUG", project.slug), ("APP_ID", project.identifier),
    ("APP_NAME", quoteShellPosix(name)), ("APP_ICON", quoteShellPosix(icon))))

proc xml(value: string): string =
  value.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;").replace("\"", "&quot;").replace("'", "&apos;")

proc plist(project: Project, hasIcon: bool): string =
  result = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n<plist version=\"1.0\"><dict>\n"
  for (key, value) in [("CFBundleName", project.name), ("CFBundleDisplayName", project.name),
      ("CFBundleIdentifier", project.identifier), ("CFBundleExecutable", project.slug),
      ("CFBundleVersion", project.version), ("CFBundleShortVersionString", project.version),
      ("CFBundlePackageType", "APPL"), ("LSMinimumSystemVersion", "15.0")]:
    result.add("<key>" & key & "</key><string>" & xml(value) & "</string>\n")
  if hasIcon: result.add("<key>CFBundleIconFile</key><string>AppIcon.icns</string>\n")
  result.add("<key>NSHighResolutionCapable</key><true/>\n</dict></plist>\n")

proc archiveFiles(root: string, executable: string): seq[ArchiveEntry] =
  var entries: seq[ArchiveEntry]
  proc visit(path, name: string, depth: int) =
    if depth > 64: fail("release archive exceeds depth 64")
    if entries.len >= 10_000: fail("release archive exceeds 10000 entries")
    if symlinkExists(path): fail("staged release contains a symlink")
    let directory = dirExists(path)
    entries.add(ArchiveEntry(source: path, name: name, directory: directory, executable: path == executable))
    if directory:
      var children: seq[string]
      for kind, child in walkDir(path):
        if children.len + entries.len >= 10_000: fail("release archive exceeds 10000 entries")
        children.add(child)
      children.sort()
      for child in children: visit(child, name & "/" & child.extractFilename, depth + 1)
  visit(root, root.extractFilename, 1)
  entries

proc checkApplication(binary, cwd: string) =
  var env = newStringTable(modeCaseSensitive)
  for key, value in envPairs():
    if key notin ["LEAF_PROJECT_ROOT", "LEAF_WATCH_TOKEN", "LEAF_WATCH_READY", "LEAF_WATCH_DUMP"]: env[key] = value
  let process = startManaged(binary, @["--check"], cwd, env)
  defer: process.close()
  let start = getMonoTime()
  while not process.poll():
    checkCancelled()
    if (getMonoTime() - start).inMilliseconds > 30_000: fail("packaged application validation timed out")
    sleep(10)
  if process.code != 0: fail("packaged application --check failed (exit " & $process.code & ")\n" & process.output.diagnosticText())

proc checkLinuxExecutable(path: string) =
  # nativeBinary checks ELF64/endianness/CPU. ET_DYN also describes shared libraries:
  # accept only x86_64 glibc executables with the runtime loader and a file-backed entry.
  let f = open(path, fmRead)
  defer: f.close()
  let size = uint64(f.getFileSize())
  proc readAt(offset: uint64, count: int): string =
    if offset > size or uint64(count) > size - offset: fail("truncated Linux ELF executable")
    f.setFilePos(int64(offset))
    result = newString(count)
    if f.readBuffer(addr result[0], count) != count: fail("truncated Linux ELF executable")
  proc le(bytes: string, offset, count: int): uint64 =
    for i in 0..<count: result = result or (uint64(ord(bytes[offset+i])) shl (8*i))
  let header = readAt(0, 64)
  let entry = le(header, 24, 8)
  let start = le(header, 32, 8)
  let count = le(header, 56, 2)
  if le(header, 54, 2) != 56 or count == 0 or count > 1024 or start > size or count*56 > size-start:
    fail("invalid Linux ELF program headers")
  var hasLoader, hasEntry: bool
  for i in 0..<int(count):
    let ph = readAt(start + uint64(i)*56, 56)
    let offset = le(ph, 8, 8)
    let length = le(ph, 32, 8)
    if offset > size or length > size-offset: fail("invalid Linux ELF segment")
    case le(ph, 0, 4)
    of 3: # PT_INTERP
      const loader = "/lib64/ld-linux-x86-64.so.2\0"
      hasLoader = length == uint64(loader.len) and readAt(offset, loader.len) == loader
    of 1: # PT_LOAD, PF_X
      let address = le(ph, 16, 8)
      if (le(ph, 4, 4) and 1) != 0 and entry != 0 and entry >= address and entry-address < length:
        hasEntry = true
    else: discard
  if not hasLoader or not hasEntry: fail("Linux package requires a glibc x86_64 executable, not a shared library")

proc packAndroid(project:Project,output,binaryOverride,backend:string):seq[string] =
  discard resolveBuild(project.backend,"android",backend)
  if not project.android.enabled:fail("leaf.json requires platforms.android.entry")
  beginInterruptHandling()
  defer:endInterruptHandling()
  validateOutput(project,output)
  let destination=absolutePath(output)
  createDir(destination)
  let stage=createTempDir(".leaf-pack-","",destination)
  defer:removeDir(stage)
  let name=project.slug & "-" & project.version & "-android.apk"
  let noticeName=project.slug & "-" & project.version & "-android-licenses.zip"
  var publications:seq[(string,string)]
  for artifact in [name,noticeName]:
    for suffix in ["",".sha256"]:
      let path=destination / (artifact & suffix)
      if fileExists(path) or dirExists(path) or symlinkExists(path):
        fail("refusing to overwrite release artifact: " & path)
      publications.add((stage / (artifact & suffix),path))
  var binary=binaryOverride
  if binary.len==0:
    let selected=resolveBuild(project.backend,"android",backend)
    binary=build(project,stage / "application.apk",some(selected))
  else:
    if not isAbsolute(binary):binary=project.root / binary
    binary=checkBinarySource(project,binary)
  # Inspect a private copy; publish exactly those verified bytes.
  let artifact=stage / name
  copyRegular(binary,artifact)
  let tools=discoverAndroidTools(project.android.targetSdk)
  let noticeDirectory=stage / "notices"
  var assets=androidInputs(project)
  assets.add(androidNotices(project,noticeDirectory))
  let job=startAndroidSteps(androidVerificationSteps(project,tools,artifact,stage,assets),directory=stage)
  try:
    while not job.pollAndroid():
      checkCancelled()
      sleep(10)
    if job.code!=0:fail("Android APK validation failed (exit " & $job.code & ")\n" & job.output)
  finally:job.close()
  writeZip(archiveFiles(noticeDirectory / "assets/leaf/licenses",""),stage / noticeName)
  for item in [name,noticeName]:
    writeFile(stage / (item & ".sha256"),sha256File(stage / item) & "  " & item & "\n")
  publishArtifacts(publications)
  @[destination / name,destination / noticeName]

proc packWeb(project: Project, output, binaryOverride, backend: string): seq[string] =
  discard resolveBuild(project.backend, "web", backend)
  if binaryOverride.len > 0: fail("--binary is not supported for web packages")
  if project.webEntry.len == 0: fail("web pack requires platforms.web.entry")
  validateOutput(project, output)
  let destination = absolutePath(output)
  let name = project.slug & "-" & project.version & "-web.zip"
  for suffix in ["", ".sha256"]:
    let path = destination / (name & suffix)
    if fileExists(path) or dirExists(path) or symlinkExists(path):
      fail("refusing to overwrite release artifact: " & path)

  beginInterruptHandling()
  defer: endInterruptHandling()
  # Share the build layout, but keep all intermediate outputs out of the source project.
  let work = createTempDir("leaf-web-pack-", "")
  defer: removeDir(work)
  let job = startWebBuild(project, libraryPath(), compiler(), work)
  defer: job.close()
  while not job.poll():
    checkCancelled()
    sleep(10)
  if job.process.code != 0: fail("Web package build failed\n" & job.process.output.diagnosticText())

  createDir(destination)
  let stage = createTempDir(".leaf-pack-", "", destination)
  defer: removeDir(stage)
  let bundle = stage / project.slug
  copyRegular(job.html, bundle / "index.html")
  copyRegular(job.html.parentDir / "app.js", bundle / "app.js")
  let notices = bundle / "licenses"
  collectLicenses(notices)
  for relative in implicitLicensePaths(project):
    copyLicenseTree(project, relative, notices / "application" / relative)
  writeFile(bundle / "README.txt", project.name & " " & project.version &
    "\nExtract the entire ZIP, then open index.html in a browser. Keep app.js beside it.\n" &
    "No server or compiler is needed. See licenses/ for notices.\n")
  let zip = stage / name
  writeZip(archiveFiles(bundle, ""), zip)
  writeFile(zip & ".sha256", sha256File(zip) & "  " & name & "\n")
  publishArtifacts(@[(zip, destination / name), (zip & ".sha256", destination / (name & ".sha256"))])
  @[destination / name]

proc linuxOutputPath(output: string): string =
  # A parent after a directory name can mean different things before and after
  # symlink resolution. Check the raw spelling; leading parents are unambiguous.
  var named = false
  for part in output.split({DirSep, AltSep}):
    if part == "..":
      if named: fail("ambiguous Linux release output: parent component after a directory name")
    elif part notin ["", "."]:
      named = true
  normalizedPath(absolutePath(output))

proc pack*(project: Project, target, output: string, binaryOverride = "", backend = ""): seq[string] =
  if target == "web": return packWeb(project, output, binaryOverride, backend)
  if target=="android":return packAndroid(project,output,binaryOverride,backend)
  if target notin ["windows", "macos", "linux"]:
    fail("native packaging not implemented for " & target & "; supported targets: windows, macos, linux, android, web")
  let selection = resolveBuild(project.backend, target, backend)
  if target == "macos": selection.validateHost()
  let targets = @[target]
  beginInterruptHandling()
  defer: endInterruptHandling()
  let files = collectFiles(project)
  let implicitLicenses = implicitLicensePaths(project)
  # Use the same absolute path for validation and all staging/publication writes.
  let destination = if target == "linux": linuxOutputPath(output) else: absolutePath(output)
  validateOutput(project, destination)
  createDir(destination)
  let stage = createTempDir(".leaf-pack-", "", destination)
  defer: removeDir(stage)
  var publications: seq[(string, string)]
  for item in targets:
    checkCancelled()
    let settings = project.platforms.getOrDefault(item)
    let bundle = stage / item / (if item == "macos": project.name & ".app" else: project.slug)
    let resources = if item == "macos": bundle / "Contents/Resources" else: bundle
    let appRoot = resources / "app"
    copyFiles(project, files, appRoot)
    writeFile(appRoot / "leaf.json", pretty(%*{"name": project.name, "identifier": project.identifier,
      "version": project.version, "entry": project.entryRelative, "backend": "native",
      "include": project.includedPaths}) & "\n")
    let licenseRoot = resources / "licenses"
    collectLicenses(licenseRoot)
    for relative in implicitLicenses: copyLicenseTree(project, relative, licenseRoot / "application" / relative)
    let executable = if item == "macos": bundle / "Contents/MacOS" / project.slug
      else: bundle / "bin" / (project.slug & (if item == "windows": ".exe" else: ""))
    var binary = if binaryOverride.len > 0: binaryOverride else: settings.binary
    let built = binary.len == 0
    if built:
      if item != nativeTarget(): fail("provide a native application binary for foreign target " & item)
      let staged = readProject(appRoot)
      let job = startBuild(staged, stage / ("application-" & item).addFileExt(ExeExt), stage / ("cache-" & item), isolatedConfig = true,
        selection = some(selection))
      try:
        while not job.pollBuild():
          checkCancelled()
          sleep(10)
        if job.code != 0: fail("Nim release build failed\n" & job.output)
        binary = job.binary
      finally: job.close()
    else:
      if not isAbsolute(binary): binary = absolutePath(project.root / binary)
      binary = checkBinarySource(project, binary)
    # Inspect the private Linux copy; keep the established Windows/macOS path unchanged.
    if item == "linux": copyRegular(binary, executable)
    let architecture = nativeBinary((if item == "linux": executable else: binary), item)
    if item == "linux":
      if architecture != "x86_64": fail("native Linux packaging requires an x86_64 application")
      checkLinuxExecutable(executable)
      # Compilation uses the complete include set. Keep declared data (even a .nim
      # served as an asset), not the compiler inputs, in the Linux runtime bundle.
      for file in files:
        if not file.directory and not file.relative.startsWith("assets/") and
            (file.relative.endsWith(".nim") or file.relative.endsWith(".nims") or
             file.relative.endsWith(".nim.cfg") or file.relative.extractFilename == "nim.cfg"):
          removeFile(appRoot / file.relative)
      writeFile(appRoot / "leaf.json", pretty(%*{"name": project.name, "identifier": project.identifier,
        "version": project.version, "backend": "native"}) & "\n")
      let inventory = licenseRoot / "inventory.json"
      var notices = parseFile(inventory)
      notices["system_dependencies"] = %*["Linux x86_64 glibc and GTK 4 (libgtk-4.so.1) with their system dependencies",
        "SQLite (libsqlite3.so.0) for applications using system SQLite; not bundled"]
      writeFile(inventory, notices.pretty() & "\n")
    if item == "windows" and architecture != "x86_64":
      fail("native Windows packaging requires an x86_64 application")
    if item != "linux": copyRegular(binary, executable)
    when defined(posix): setFilePermissions(executable, {fpUserRead, fpUserWrite, fpUserExec, fpGroupRead, fpGroupExec, fpOthersRead, fpOthersExec})
    var desktopIcon = ""
    if settings.icon.len > 0:
      let icon = checkSource(project.root, settings.icon)
      if not fileExists(icon): fail("application icon must be a regular file")
      if item == "macos" and not settings.icon.endsWith(".icns"): fail("macOS application icon must be .icns")
      let destination = if item == "macos": resources / "AppIcon.icns" else: resources / "resources" / icon.extractFilename
      copyRegular(icon, destination)
      if item == "linux" and icon.splitFile.ext.toLowerAscii in [".png", ".svg", ".xpm"]:
        desktopIcon = icon.extractFilename
    if item == "linux": writeDesktopInstaller(bundle, project, desktopIcon)
    if item == "macos":
      writeFile(bundle / "Contents/Info.plist", plist(project, settings.icon.len > 0))
      writeFile(bundle / "Contents/PkgInfo", "APPL????")
    writeFile(resources / "README.txt", "Native Nim application: " & project.name & " " & project.version & "\n" &
      "Executable: " & (if item == "macos": "../MacOS/" else: "bin/") & executable.extractFilename & "\n" &
      "Assets are resolved relative to the executable; working directory is unrestricted.\n" &
      (if item == "linux":
        "Linux x86_64: compatible glibc, GTK 4.14 or newer GTK 4 (libgtk-4.so.1), its runtime dependencies and a display.\n" &
        "Applications using system SQLite also require libsqlite3.so.0. No compiler or SDK is needed.\n" &
        "To add or refresh the application menu entry, run sh install-desktop.sh after extraction or relocation.\n"
       else: "Desktop uses " & (if item == "macos": "AppKit" else: "Windows") & " system-native controls.\n") &
      "Headless --check and --headless require no display. See licenses/inventory.json.\n" &
      "Application signing/notarization is a separate release step.\n")
    if built: checkApplication(executable, stage)
    let name = project.slug & "-" & project.version & "-" & item & "-" & architecture & (if item == "linux": ".tar.gz" else: ".zip")
    let artifact = stage / name
    let entries = archiveFiles(bundle, executable)
    if item == "linux": writeTarGzip(entries, artifact)
    else: writeZip(entries, artifact)
    writeFile(artifact & ".sha256", sha256File(artifact) & "  " & name & "\n")
    let published = destination / name
    publications.add((artifact, published)); publications.add((artifact & ".sha256", published & ".sha256"))
    result.add(published)
  for pair in publications:
    if symlinkExists(pair[1]) or fileExists(pair[1]) or dirExists(pair[1]): fail("refusing to overwrite release artifact: " & pair[1])
  publishArtifacts(publications)
