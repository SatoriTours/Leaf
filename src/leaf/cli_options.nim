## Pure command-line parsing for the Leaf developer CLI. Nothing here resolves a
## project or touches the filesystem: `parseCli` only classifies arguments and
## validates their shape, so callers can prove parsing never builds or opens a
## database. Project resolution and IO happen in the entry point afterwards.
import std/[options, strutils]
import ./core
import ./scaffold
import ./scaffold_types
import ./migrations/types
import ./targets

type
  CliCommandKind* = enum
    ccHelp, ccVersion, ccVerifySdk, ccInit, ccScaffoldApp, ccScaffoldResource,
    ccMigrationGenerate, ccBuild, ccPack, ccDoctor, ccRun, ccDeveloper, ccServe, ccDatabase
  CliCommand* = object
    kind*: CliCommandKind
    scaffold*: ScaffoldOptions
    request*: MigrationRequest
    dryRun*, jsonOutput*: bool
    output*, binary*, target*, backend*, initDirectory*, migrationName*: string
    device*: string
    port*: int
    runArgs*, sdkArgs*: seq[string]
    ## `db init` is not a migration direction, so it is tracked separately.
    databaseInit*: bool
    watching*, retryInitial*, noOpen*, headlessOnly*: bool

proc parseDecimal(raw, option: string): int64 =
  if raw.len == 0: fail("missing value for " & option)
  var value: int64
  for character in raw:
    if character notin {'0'..'9'}: fail("invalid value for " & option & ": " & raw)
    let digit = int64(ord(character) - ord('0'))
    if value > (high(int64) - digit) div 10: fail("value out of range for " & option & ": " & raw)
    value = value * 10 + digit
  value

proc parseSteps(raw: string): int =
  let value = parseDecimal(raw, "--steps")
  if value <= 0 or value > int64(high(int)): fail("--steps must be a positive integer")
  int(value)

proc parseBuildCommand(args: seq[string]): CliCommand

proc parseRunArgs(args: seq[string]): CliCommand =
  ## Validate event arity before interpreting flags, so event text that happens
  ## to look like an option is preserved in order instead of being parsed.
  let explicitRun = args[0] == "run"
  let forWatch = args[0] in ["--watch", "dev"]
  var selectors = @["run"]
  var runArgs: seq[string]
  var events = 0
  var headless = false
  var stats = false
  var seen: seq[string]
  var i = if explicitRun or forWatch: 1 else: 0
  while i < args.len:
    let flag = args[i]
    case flag
    of "--target", "--backend", "--device", "--no-open":
      if not explicitRun: fail("unknown option: " & flag)
      selectors.add(flag)
      if flag != "--no-open" and i + 1 < args.len:
        inc i
        selectors.add(args[i])
    of "--headless", "--check":
      if forWatch: fail(args[0] & " cannot be combined with headless or event commands")
      if flag in seen: fail("duplicated option: " & flag)
      if explicitRun and headless: fail("run cannot combine --headless and --check")
      seen.add(flag)
      headless = true
      runArgs.add(flag)
    of "--stats":
      if forWatch: fail("--stats requires --headless or --check")
      if flag in seen: fail("duplicated option: " & flag)
      seen.add(flag)
      stats = true
      runArgs.add(flag)
    of "--trace":
      if flag in seen: fail("duplicated option: " & flag)
      seen.add(flag)
      runArgs.add(flag)
    of "--log-file", "--dump-tree":
      if flag in seen: fail("duplicated option: " & flag)
      if i + 1 >= args.len: fail("missing argument for " & flag)
      if args[i + 1].len == 0: fail("empty argument for " & flag)
      seen.add(flag)
      runArgs.add(flag)
      runArgs.add(args[i + 1])
      inc i
    of "--click", "--change", "--submit", "--toggle", "--list":
      if forWatch: fail(args[0] & " cannot be combined with headless or event commands")
      let count = case flag
        of "--click": 1
        of "--change", "--submit", "--toggle": 2
        else: 3
      if i + count >= args.len: fail("missing argument for " & flag)
      runArgs.add(flag)
      for offset in 1 .. count: runArgs.add(args[i + offset])
      case flag
      of "--toggle":
        # KEY is arbitrary text; only the BOOL argument is typed.
        if args[i + 2] notin ["true", "false"]:
          fail("--toggle requires true or false")
      of "--list":
        # KEY is text; both bounds must be checked integers before any IO.
        discard parseDecimal(args[i + 2], "--list first")
        discard parseDecimal(args[i + 3], "--list finish")
      else: discard
      i += count
      inc events
    else:
      if flag.startsWith("--"): fail("unknown option: " & flag)
      fail("unexpected argument: " & flag & "; commands operate on the current directory")
    inc i
  if events > 0 and not headless:
    fail("event commands require --headless or --check")
  if stats and not headless:
    fail("--stats requires --headless or --check")
  if explicitRun:
    result = parseBuildCommand(selectors)
    if result.target in ["android", "web"] and runArgs.len > 0:
      fail("application options require a desktop target")
  else:
    result.kind = if forWatch: ccDeveloper else: ccRun
    result.watching = forWatch
    result.retryInitial = args[0] == "dev"
  result.runArgs = runArgs
  result.headlessOnly = headless

proc parsePack(args: seq[string]): CliCommand =
  result.kind = ccPack
  if args.len < 3: fail("usage: leaf pack --target TARGET [--binary EXE] [--output DIR]")
  var seen: seq[string]
  var i = 1
  while i < args.len:
    let flag = args[i]
    if flag notin ["--target", "--binary", "--output", "--backend"] or flag in seen:
      fail("unknown or duplicated pack option: " & flag)
    if i + 1 >= args.len or args[i + 1].len == 0 or args[i + 1].startsWith("--"):
      fail("missing value for " & flag)
    seen.add(flag)
    case flag
    of "--target": result.target = args[i + 1]
    of "--binary": result.binary = args[i + 1]
    of "--backend":
      discard parseBackend(args[i + 1])
      result.backend = args[i + 1]
    else: result.output = args[i + 1]
    i += 2
  if result.target == "web":
    if result.binary.len > 0: fail("--binary is not supported for web packages")
    if result.backend.len > 0: fail("web packages use the DOM backend; omit --backend")
    return
  if result.target notin ["linux", "macos", "windows", "android", "all"]:
    fail("--target must be linux, macos, windows, android, web or all")
  if result.target == "all" and result.binary.len > 0: fail("--binary requires a single target")

proc parseBuildCommand(args: seq[string]): CliCommand =
  let command = args[0]
  result.kind = case command
    of "build": ccBuild
    of "doctor": ccDoctor
    of "--watch": ccDeveloper
    else: ccRun
  result.watching = command == "--watch"
  var seen: seq[string]
  var i = 1
  while i < args.len:
    let flag = args[i]
    if flag in seen: fail("duplicated option: " & flag)
    seen.add(flag)
    if flag == "--no-open" and command in ["run", "--watch"]:
      result.noOpen = true
      inc i
      continue
    if flag == "--headless" and command in ["build", "doctor"]:
      result.headlessOnly = true
      inc i
      continue
    if flag == "--json" and command == "doctor":
      result.jsonOutput = true
      inc i
      continue
    if flag notin ["--target", "--backend", "--output", "--device"] or
        (result.watching and flag != "--target") or
        (flag == "--device" and command != "run") or
        (flag == "--output" and command != "build"):
      fail("unknown " & command & " option: " & flag)
    if i + 1 >= args.len or args[i + 1].len == 0 or args[i + 1].startsWith("--"):
      fail("missing value for " & flag)
    case flag
    of "--target":
      if not (command == "build" and args[i + 1] == "ios") and
          args[i + 1] notin ["windows", "linux", "macos", "android", "web"]:
        fail("unsupported build target: " & args[i + 1])
      result.target = args[i + 1]
    of "--backend":
      discard parseBackend(args[i + 1])
      result.backend = args[i + 1]
    of "--device":result.device = args[i + 1]
    else: result.output = args[i + 1]
    i += 2
  if result.headlessOnly and result.target in ["android", "web", "ios"]:
    fail("--headless requires a desktop target")
  if result.target == "ios" and (result.backend.len > 0 or result.output.len > 0):
    fail("iOS Simulator builds own their backend and output; omit --backend and --output")
  if result.noOpen and result.target != "web": fail("--no-open requires --target web")
  if result.watching and result.target != "web": fail("--watch only accepts an explicit --target web")
  if command == "run" and result.target == "web" and result.backend.len > 0:
    fail("web run uses the DOM backend; omit --backend")
  if command == "doctor" and result.target == "web" and result.backend.len > 0:
    fail("web doctor checks the DOM backend; omit --backend")
  if result.device.len > 0 and result.target != "android":fail("--device requires run --target android")


proc parseServe(args: seq[string]): CliCommand =
  result.kind = ccServe
  result.port = 0 # Let the OS choose a free local port unless the user pins one.
  var seen: seq[string]
  var i = 1
  while i < args.len:
    let flag = args[i]
    if flag in seen: fail("duplicated option: " & flag)
    seen.add(flag)
    case flag
    of "--no-open":
      result.noOpen = true
      inc i
      continue
    of "--target", "--port":
      if i + 1 >= args.len or args[i + 1].len == 0 or args[i + 1].startsWith("--"):
        fail("missing value for " & flag)
      case flag
      of "--target":
        if args[i + 1] != "web": fail("serve currently supports only --target web")
        result.target = args[i + 1]
      of "--port":
        let value = parseDecimal(args[i + 1], "--port")
        if value > 65535: fail("--port must be between 0 and 65535")
        result.port = int(value)
      else: discard
      i += 2
      continue
    else:
      fail("unknown serve option: " & flag)
    inc i
  if result.target != "web":
    fail("usage: leaf serve --target web [--port PORT] [--no-open]")

proc parseDatabase(args: seq[string]): CliCommand =
  result.kind = ccDatabase
  if args.len < 2:
    fail("usage: leaf db <init|migrate|rollback|forward|up|down|status> ...")
  let action = args[1]
  let rest = args[2 .. ^1]
  case action
  of "init":
    case rest.len
    of 0: result.databaseInit = true
    of 1:
      if rest[0] != "--dry-run": fail("usage: leaf db init [--dry-run]")
      result.databaseInit = true
      result.dryRun = true
    else: fail("usage: leaf db init [--dry-run]")
    return
  of "status":
    result.request = MigrationRequest(kind: mrStatus)
    case rest.len
    of 0: return
    of 1:
      if rest[0] != "--json": fail("usage: leaf db status [--json]")
      result.jsonOutput = true
      return
    else: fail("usage: leaf db status [--json]")
  of "migrate", "rollback", "forward", "up", "down": discard
  else: fail("unknown db command: " & action)
  var target: Option[int64]
  var steps = 1
  var positional = ""
  var hasPositional = false
  var seenTo, seenSteps, seenDry, seenJson = false
  var i = 0
  while i < rest.len:
    let flag = rest[i]
    case flag
    of "--dry-run":
      if seenDry: fail("duplicated option: --dry-run")
      seenDry = true
      result.dryRun = true
    of "--json":
      if seenJson: fail("duplicated option: --json")
      seenJson = true
      result.jsonOutput = true
    of "--to":
      if action != "migrate": fail("--to is only valid for leaf db migrate")
      if seenTo: fail("duplicated option: --to")
      if i + 1 >= rest.len: fail("missing value for --to")
      seenTo = true
      target = some(parseDecimal(rest[i + 1], "--to"))
      inc i
    of "--steps":
      if action notin ["rollback", "forward"]: fail("--steps is only valid for rollback and forward")
      if seenSteps: fail("duplicated option: --steps")
      if i + 1 >= rest.len: fail("missing value for --steps")
      seenSteps = true
      steps = parseSteps(rest[i + 1])
      inc i
    else:
      if flag.startsWith("--"): fail("unknown option for leaf db " & action & ": " & flag)
      if hasPositional: fail("unexpected argument for leaf db " & action & ": " & flag)
      if flag.len == 0: fail("empty argument for leaf db " & action)
      hasPositional = true
      positional = flag
    inc i
  case action
  of "migrate":
    if hasPositional: fail("leaf db migrate does not take a positional argument")
    result.request = MigrationRequest(kind: mrMigrate, target: target)
  of "rollback", "forward":
    if hasPositional: fail("leaf db " & action & " takes only --steps")
    result.request = MigrationRequest(kind: (if action == "rollback": mrRollback else: mrForward),
      steps: steps)
  of "up", "down":
    if target.isSome: fail("leaf db " & action & " takes a positional version")
    if not hasPositional: fail("usage: leaf db " & action & " VERSION")
    let version = parseDecimal(positional, action)
    if version <= 0: fail("version must be positive for leaf db " & action)
    result.request = MigrationRequest(kind: (if action == "up": mrUp else: mrDown),
      target: some(version))
  else: discard

proc parseCli*(args: seq[string]): CliCommand =
  ## Classify the whole command line without resolving any project.
  if args.len == 0: return CliCommand(kind: ccRun)
  case args[0]
  of "--help", "-h":
    if args.len != 1: fail("usage: leaf --help")
    result.kind = ccHelp
  of "--version", "-v":
    if args.len != 1: fail("usage: leaf --version")
    result.kind = ccVersion
  of "--verify-sdk":
    if args.len notin [3, 4]: fail("usage: leaf --verify-sdk CHANNEL TARGET [VERSION]")
    result.kind = ccVerifySdk
    result.sdkArgs = args[1 .. ^1]
  of "init":
    if args.len != 2 or args[1].len == 0: fail("usage: leaf init DIRECTORY")
    result.kind = ccInit
    result.initDirectory = args[1]
  of "g", "generate":
    if args.len < 2: fail("usage: leaf g scaffold|migration ...")
    case args[1]
    of "scaffold":
      let options = parseScaffoldOptions(args[2 .. ^1])
      result.scaffold = options
      result.dryRun = options.dryRun
      result.kind = if options.mode == smApplication: ccScaffoldApp else: ccScaffoldResource
    of "migration":
      if args.len notin [3, 4] or (args.len == 4 and args[3] != "--dry-run"):
        fail("usage: leaf g migration NAME [--dry-run]")
      if args[2].len == 0: fail("migration name must not be empty")
      result.kind = ccMigrationGenerate
      result.migrationName = args[2]
      result.dryRun = args.len == 4
    else: fail("usage: leaf g scaffold|migration ...")
  of "build", "doctor":
    result = parseBuildCommand(args)
  of "run", "dev":
    result = parseRunArgs(args)
  of "pack":
    result = parsePack(args)
  of "serve":
    result = parseServe(args)
  of "db":
    result = parseDatabase(args)
  of "--watch":
    if args.len > 1 and args[1] in ["--target", "--no-open"]:
      result = parseBuildCommand(args)
    else:
      result = parseRunArgs(args)
  else:
    if not args[0].startsWith("--"):
      fail("unknown command: " & args[0] & "; commands operate on the current directory")
    result = parseRunArgs(args)
