## Pure CLI parser contract: no project resolution, no filesystem IO.
import std/[options, strutils, unittest]
import leaf/[cli_options, core, migrations]

suite "CLI option parsing":
  test "backend selection retains current-directory command semantics":
    let build = parseCli(@["build", "--target", "windows", "--backend", "native", "--output", "out"])
    check build.kind == ccBuild
    check build.target == "windows"
    check build.backend == "native"
    check build.output == "out"
    check parseCli(@["run", "--backend", "native"]).kind == ccRun
    check parseCli(@["doctor", "--json", "--backend", "native"]).jsonOutput
    check parseCli(@["pack", "--target", "windows", "--backend", "native"]).backend == "native"
    for args in [@["build", "--backend", "unknown"], @["run", "app"],
        @["build", "--target", "unknown"], @["doctor", "--backend"],
        @["build", "--backend", "native", "--backend", "gpui"],
        @["run", "--output", "out"]]:
      expect UiError: discard parseCli(args)

  test "desktop doctor and build accept headless alongside their own options":
    let doctor = parseCli(@["doctor", "--headless", "--json", "--target", "linux"])
    check doctor.kind == ccDoctor and doctor.headlessOnly and doctor.jsonOutput and doctor.target == "linux"
    let build = parseCli(@["build", "--output", "my app", "--target", "macos", "--headless"])
    check build.kind == ccBuild and build.headlessOnly and build.output == "my app" and build.target == "macos"
    check not parseCli(@["doctor"]).headlessOnly
    check not parseCli(@["build"]).headlessOnly

  test "desktop run keeps ordered event operands separate from selectors":
    let command = parseCli(@["run", "--change", "query", "--target", "--target", "windows",
      "--headless", "--click", "--device", "--backend", "native", "--change", "query", "--backend",
      "--submit", "--target", "--no-open", "--toggle", "--device", "true",
      "--list", "--target", "0", "2", "--stats", "--dump-tree", "tree.json"])
    check command.kind == ccRun and command.target == "windows" and command.backend == "native"
    check command.device == "" and not command.noOpen
    check command.runArgs == @["--change", "query", "--target", "--headless", "--click", "--device",
      "--change", "query", "--backend", "--submit", "--target", "--no-open",
      "--toggle", "--device", "true", "--list", "--target", "0", "2", "--stats", "--dump-tree", "tree.json"]
    check parseCli(@["run", "--trace", "--log-file", "--target", "--dump-tree", "tree"]).runArgs ==
      @["--trace", "--log-file", "--target", "--dump-tree", "tree"]
    check parseCli(@["run", "--check", "--stats"]).runArgs == @["--check", "--stats"]

  test "only explicit run rejects mixing headless and check modes":
    for (mode, other) in [("--headless", "--check"), ("--check", "--headless")]:
      var message = ""
      try: discard parseCli(@["run", mode, other])
      except UiError as error: message = error.msg
      check "--headless" in message and "--check" in message
      expect UiError: discard parseCli(@["run", mode, mode])
      check parseCli(@[mode, other]).runArgs == @[mode, other]
      let event = @[mode, "--change", "search", other]
      check parseCli(@["run"] & event).runArgs == event

  test "desktop options reject incompatible targets, invalid arguments and duplicates":
    for target in ["android", "web", "ios"]:
      for verb in ["doctor", "build", "run"]:
        expect UiError: discard parseCli(@[verb, "--headless", "--target", target])
      for flags in [@["--check"], @["--trace"], @["--log-file", "log"], @["--dump-tree", "tree"]]:
        expect UiError: discard parseCli(@["run", "--target", target] & flags)
    for args in [@["doctor", "--headless", "--headless"], @["build", "--check"],
        @["build", "--headless", "--headless"], @["pack", "--target", "linux", "--headless"],
        @["run", "--stats"], @["run", "--click", "add"], @["run", "--headless", "--change", "key"],
        @["run", "--check", "--toggle", "key", "yes"], @["run", "--headless", "--list", "key", "x", "1"],
        @["run", "--trace", "--target", "linux", "--trace"], @["run", "--log-file", ""],
        @["run", "--target", "linux", "--check", "--target", "linux"],
        @["run", "--headless", "--device", "x"], @["--headless", "--target", "linux"]]:
      expect UiError: discard parseCli(args)

  test "current project commands reject selectors but preserve event values":
    check parseCli(@["build"]).kind == ccBuild
    check parseCli(@["g", "scaffold"]).kind == ccScaffoldApp
    check parseCli(@["--headless", "--change", "title", "--project"]).runArgs[^1] == "--project"
    expect UiError: discard parseCli(@["build", "."])
    expect UiError: discard parseCli(@["db", "migrate", "--project", "."])
    expect UiError: discard parseCli(@["build", "app"])
    expect UiError: discard parseCli(@["g", "scaffold", "Note", "title:string", "--project"])

  test "commands and defaults":
    check parseCli(@[]).kind == ccRun
    check parseCli(@["--help"]).kind == ccHelp
    check parseCli(@["-h"]).kind == ccHelp
    check parseCli(@["--version"]).kind == ccVersion
    check parseCli(@["-v"]).kind == ccVersion
    let verify = parseCli(@["--verify-sdk", "stable", "linux"])
    check verify.kind == ccVerifySdk
    check verify.sdkArgs == @["stable", "linux"]
    check parseCli(@["init", "app"]).initDirectory == "app"
    check parseCli(@["doctor"]).kind == ccDoctor
    check parseCli(@["doctor", "--json"]).jsonOutput
    check parseCli(@["g", "scaffold", "--dry-run"]).kind == ccScaffoldApp
    check parseCli(@["g", "scaffold", "--dry-run"]).dryRun
    let resource = parseCli(@["g", "scaffold", "Note", "title:string"])
    check resource.kind == ccScaffoldResource
    check resource.scaffold.target == "Note"
    let migration = parseCli(@["g", "migration", "add_users", "--dry-run"])
    check migration.kind == ccMigrationGenerate
    check migration.migrationName == "add_users"
    check migration.dryRun
    check parseCli(@["generate", "migration", "add_users"]).kind == ccMigrationGenerate
    check parseCli(@["build"]).kind == ccBuild
    check parseCli(@["build", "--output", "out"]).output == "out"
    let pack = parseCli(@["pack", "--target", "linux", "--binary", "bin", "--output", "dist"])
    check pack.kind == ccPack
    check pack.target == "linux"
    check pack.binary == "bin"
    check pack.output == "dist"
    check parseCli(@["--watch"]).watching
    check parseCli(@["--watch"]).kind == ccDeveloper

  test "dev shares native watch diagnostics and keeps listening on initial failure":
    let dev = parseCli(@["dev", "--trace", "--log-file", "dev.jsonl", "--dump-tree", "tree.json"])
    check dev.kind == ccDeveloper and dev.watching and dev.retryInitial
    check dev.runArgs == @["--trace", "--log-file", "dev.jsonl", "--dump-tree", "tree.json"]
    check not parseCli(@["--watch"]).retryInitial
    for args in [@["dev", "--target", "web"], @["dev", "--no-open"], @["dev", "--check"],
        @["dev", "--headless"], @["dev", "--click", "button"], @["dev", "--stats"],
        @["dev", "--trace", "--trace"], @["dev", "--log-file"], @["dev", "project"]]:
      expect UiError: discard parseCli(args)

  test "database commands and version semantics":
    check parseCli(@["db", "init"]).databaseInit
    check parseCli(@["db", "init", "--dry-run"]).dryRun
    let status = parseCli(@["db", "status", "--json"])
    check status.kind == ccDatabase
    check status.request.kind == mrStatus
    check status.jsonOutput
    let migrate = parseCli(@["db", "migrate", "--to", "0", "--json"])
    check migrate.request.kind == mrMigrate
    check migrate.request.target == some(0'i64)
    check migrate.jsonOutput
    check parseCli(@["db", "migrate"]).request.target.isNone
    let rollback = parseCli(@["db", "rollback"])
    check rollback.request.kind == mrRollback
    check rollback.request.steps == 1
    check parseCli(@["db", "rollback", "--steps", "3"]).request.steps == 3
    check parseCli(@["db", "forward", "--steps", "2"]).request.kind == mrForward
    let up = parseCli(@["db", "up", "12"])
    check up.request.kind == mrUp
    check up.request.target == some(12'i64)
    check parseCli(@["db", "down", "7"]).request.kind == mrDown

  test "rejections are explicit":
    for args in [@["--version", "extra"], @["init"], @["init", "a", "b"], @["g"],
        @["g", "unknown"], @["g", "migration"], @["g", "migration", "n", "--json"],
        @["build", "--output"], @["build", "--output", "a", "b"], @["doctor", "--nope"],
        @["pack", "--target"], @["pack", "--target", "all", "--binary", "b"],
        @["pack", "--target", "solaris"], @["db"], @["db", "unknown"],
        @["db", "init", "--json"], @["db", "status", "--dry-run"],
        @["db", "migrate", "--to"], @["db", "migrate", "--to", "-1"],
        @["db", "migrate", "--to", "1.5"], @["db", "migrate", "--steps", "2"],
        @["db", "rollback", "--steps", "0"], @["db", "rollback", "--steps", "x"],
        @["db", "up"], @["db", "up", "0"], @["db", "up", "--to", "3"],
        @["db", "migrate", "--to", "99999999999999999999999999"],
        @["--change", "title"], @["--change", "title", "value", "--nope"],
        @["--change", "title", "value"], @["--watch", "--change", "x", "y"],
        @["--watch", "--headless"], @["--headless", "--headless"],
        @["--log-file"], @["--log-file", "a", "--log-file", "b"], @["unknown"],
        @["build", "--project", "x"]]:
      expect UiError:
        discard parseCli(args)

  test "event arity consumes option-shaped values":
    let command = parseCli(@["--headless", "--change", "title", "--project", "--stats"])
    check command.kind == ccRun
    check command.runArgs == @["--headless", "--change", "title", "--project", "--stats"]
    check parseCli(@["--headless", "--list", "key", "1", "10"]).runArgs[^1] == "10"
    expect UiError: discard parseCli(@["--headless", "--toggle", "key", "maybe"])
    expect UiError: discard parseCli(@["--headless", "--list", "key", "a", "10"])
    let repeated = parseCli(@["--headless", "--change", "a", "1", "--change", "b", "2"])
    check repeated.runArgs == @["--headless", "--change", "a", "1", "--change", "b", "2"]

  test "strict option matrix rejects duplicates and positions before IO":
    for args in [@["db", "migrate", "42"], @["db", "migrate", "--dry-run", "--dry-run"],
        @["db", "migrate", "--json", "--json"], @["db", "up", "42", "--steps", "2"],
        @["db", "down", "1", "--steps", "1"], @["db", "rollback", "--to", "3"],
        @["db", "forward", "3"], @["db", "migrate", "--to", "1", "--to", "2"],
        @["db", "rollback", "--steps", "1", "--steps", "2"],
        @["db", "migrate", "--steps", "1"], @["db", "status", "--dry-run"],
        @["--watch", "--stats"], @["--stats"], @["db", "up", ""],
        @["db", "migrate", "--to", ""], @["db", "rollback", "--steps", ""],
        @["db", "up", "1", "--to", "2"]]:
      expect UiError: discard parseCli(args)
    check parseCli(@["db", "migrate", "--to", "0"]).request.target == some(0'i64)
    check parseCli(@["--headless", "--stats"]).kind == ccRun
    check parseCli(@["--watch", "--trace"]).kind == ccDeveloper

  test "typed event values validate the right argument":
    # KEY is arbitrary text; only the BOOL argument is typed.
    check parseCli(@["--headless", "--toggle", "done", "true"]).kind == ccRun
    check parseCli(@["--headless", "--toggle", "done", "false"]).kind == ccRun
    check parseCli(@["--headless", "--toggle", "--project", "true"]).kind == ccRun
    check parseCli(@["--headless", "--toggle", "true", "false"]).kind == ccRun
    expect UiError: discard parseCli(@["--headless", "--toggle", "true", "maybe"])
    expect UiError: discard parseCli(@["--headless", "--toggle", "done", "yes"])
    check parseCli(@["--headless", "--list", "key", "0", "10"]).runArgs.len == 5
    # A 100-digit bound must fail before IO instead of at runtime.
    expect UiError:
      discard parseCli(@["--headless", "--list", "key",
        "9999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999999", "10"])
