## Developer CLI: native Nim applications are compiled before execution.
## Commands always operate on the current directory's nearest Leaf project;
## the old PROJECT position argument and `--project` selector are gone.
import std/[os, json, strtabs, options]
import leaf/android_run
import leaf/[cli_options, core, project, project_context, build, doctor,
  developer_options, diagnostics, process_io, pack, scaffold, sdk, db_cli,
  migrations, targets, web_dev, web_server]
when defined(amd64) and (defined(windows) or defined(linux)): import leaf/watch
export build

const HelpText = """Leaf Nim developer tools
  leaf init DIRECTORY              Create a native Nim application
  leaf g scaffold [--dry-run]       Create a full page-group application in the cwd
  leaf g scaffold MODEL FIELD:TYPE... [--dry-run]
                                   Add a resource with CRUD pages, routes and migrations
  leaf g migration NAME [--dry-run] Create a Nim migration in the current project
  leaf generate ...                Alias for leaf g ...
  leaf build [--headless] [--output EXE] [--target TARGET] [--backend native]
                                   Compile only; desktop --headless writes app-headless
  leaf run [--target DESKTOP] [--backend native] [DIAGNOSTICS]
           [--headless | --check] [EVENTS] [--stats]
                                   Compile and open a window or run without a display
  leaf run --target android [--backend native] [--device SERIAL]
  leaf run --target web [--no-open]  Build an offline page and request the default browser
  leaf pack --target TARGET [--binary EXE] [--output DIR] [--backend native]
  leaf serve --target web [--port PORT] [--no-open]
                                   Serve a Web build over local HTTP
  leaf doctor [--headless] [--json] [--target TARGET] [--backend native]
                                   Inspect build prerequisites; --headless skips GUI checks
  leaf --version                   Show SDK version and channel
  leaf --check [EVENTS] [DIAGNOSTICS] [--stats]
                                   Validate without printing the final tree
  leaf --headless [EVENTS] [DIAGNOSTICS] [--stats]
                                   Compile and run ordered events
  leaf                             Compile and open the native desktop window
  leaf dev [DIAGNOSTICS]           Watch Windows x64 or Linux x86_64 GTK4; retry on save after failure
  leaf --watch [DIAGNOSTICS]       Like dev, but exit on initial build or startup failure
  leaf --watch --target web [--no-open]
                                   Rebuild offline pages; request the browser only once
  leaf db init [--dry-run]         Install database configuration and catalog
  leaf db migrate [--to VERSION] [--dry-run] [--json]
  leaf db rollback [--steps N] [--dry-run] [--json]
  leaf db forward [--steps N] [--dry-run] [--json]
  leaf db up VERSION [--dry-run] [--json]
  leaf db down VERSION [--dry-run] [--json]
  leaf db status [--json]
  DESKTOP: local linux, macos or windows. --headless and --check are desktop only.
  EVENTS and --stats require --headless or --check. Events run in order:
    --click KEY, --change KEY VALUE, --submit KEY VALUE, --toggle KEY true|false,
    --list KEY FIRST FINISH
  DIAGNOSTICS: --trace, --log-file FILE, --dump-tree FILE

Project commands operate on the nearest project containing leaf.json; run them from the
project directory or one of its subdirectories. TARGET: linux, macos, windows, android, web.
Web pages are offline. Open each new watch path manually; open tabs do not refresh.
Build only: ios (arm64 iOS Simulator on an Apple silicon Mac with Xcode).
Packaging: windows, linux, local macos, android or web.
  leaf doctor --target web [--json]        Probe DOM compilation without a project or browser.
  leaf pack --target web [--output DIR]    Build a ZIP (no --binary or --backend).
Linux x86_64 GTK4 supports plain containers, labels, buttons, separators,
single/multiline editors, and uniform or measured lists.
macOS supports plain AppKit containers, labels and buttons.
"""

proc execute(exe: string, args: seq[string], workingDir: string): int =
  var env = newStringTable(modeCaseSensitive)
  for key, value in envPairs(): env[key] = value
  env["LEAF_PROJECT_ROOT"] = workingDir
  beginInterruptHandling()
  defer: endInterruptHandling()
  let process = startManaged(exe, args, workingDir, env, parentStreams = true)
  defer: process.close()
  while not process.poll():
    if wasInterrupted(): raise newException(ProcessInterruptedError, "application interrupted")
    sleep(10)
  process.code

proc launch(project: Project, command: CliCommand): int =
  let options = parseDeveloperOptions(command.runArgs, project.root)
  let binary = build(project, selection = some(resolveBuild(project.backend,
    command.target, command.backend, command.headlessOnly)))
  if command.target == "android": return runAndroid(project, binary, command.device)
  result = execute(binary, options.launchArgs(), project.root)

proc main*(args: seq[string]): int =
  try:
    let command = parseCli(args)
    case command.kind
    of ccHelp:
      stdout.write(HelpText)
      return 0
    of ccVersion:
      stdout.writeLine(sdkVersion())
      return 0
    of ccVerifySdk:
      verifySdk(command.sdkArgs[0], command.sdkArgs[1],
        if command.sdkArgs.len == 3: command.sdkArgs[2] else: "")
      return 0
    of ccInit:
      initProject(command.initDirectory)
      return 0
    of ccScaffoldApp:
      for action in generateScaffold(command.scaffold, getCurrentDir()):
        stdout.writeLine(action)
      return 0
    of ccScaffoldResource:
      for action in generateScaffold(command.scaffold, requireCurrentProject().root):
        stdout.writeLine(action)
      return 0
    of ccMigrationGenerate:
      for action in generateMigration(requireCurrentProject().root,
          command.migrationName, command.dryRun):
        stdout.writeLine(action)
      return 0
    of ccBuild:
      let project = requireCurrentProject()
      stdout.writeLine(build(project, command.output,
        some(resolveBuild(project.backend, command.target, command.backend, command.headlessOnly))))
      return 0
    of ccServe:
      return serveWeb(requireCurrentProject(), command.port, command.noOpen)
    of ccPack:
      let project = requireCurrentProject()
      let binary = if command.binary.len > 0: absolutePath(command.binary) else: ""
      let output = if command.output.len > 0: command.output else: "dist"
      for artifact in pack.pack(project, command.target, output, binary, command.backend):
        stdout.writeLine(artifact)
      return 0
    of ccDoctor:
      stdout.writeLine(doctorReport(some(resolveBuild(backendNative,
        command.target, command.backend, command.headlessOnly))).pretty())
      return 0
    of ccDatabase:
      let project = requireCurrentProject()
      if command.databaseInit: return executeDatabaseInit(project, command.dryRun)
      return executeDatabaseCommand(project, command.request, command.dryRun,
        command.jsonOutput)
    of ccDeveloper:
      if command.target == "web":
        return watchWeb(requireProjectDirectory(), command.noOpen)
      when defined(amd64) and (defined(windows) or defined(linux)):
        # dev can wait for the nearest manifest to be fixed. Resolve its
        # directory first so diagnostics are still checked against that root.
        let project = if command.retryInitial:
            let root = realPath(requireProjectDirectory())
            Project(root: root, configFile: root / "leaf.json")
          else: requireCurrentProject()
        let options = parseDeveloperOptions(@["--watch"] & command.runArgs, project.root)
        let diagnostics = options.diagnostics()
        defer: diagnostics.close()
        return runWatch(project, diagnostics, command.retryInitial)
      else:
        fail(args[0] & " requires a Windows x64 or Linux x86_64 host and the native desktop backend")
    of ccRun:
      if command.target == "web":
        return runWeb(requireCurrentProject(), command.noOpen)
      if command.runArgs.len == 0:
        let found = findCurrentProject()
        if found.isNone:
          stdout.write(HelpText)
          return 0
        return launch(found.get(), command)
      return launch(requireCurrentProject(), command)
  except ProcessInterruptedError:
    result = 130
  except CatchableError as error:
    # A requested database JSON report must stay machine readable even when the
    # parser, project resolution or the compiler is what failed.
    if wantsDatabaseJson(args):
      stdout.writeLine(errorJson(databaseCommandName(args), "invalid_arguments", error.msg))
    else:
      stderr.writeLine("leaf: " & error.msg)
    result = 1

proc exitCli*(code: int) {.noreturn.} =
  # Nim quit saturates POSIX integers to int8; preserve conventional 130 and
  # the full 8-bit exit status returned by a supervised application.
  when defined(posix): quit(if code in 128..255: code - 256 else: code)
  else: quit(code)

when isMainModule: exitCli(main(commandLineParams()))
