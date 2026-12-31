import std/[json, os, strutils, tempfiles, options, unittest, monotimes, times]
import leaf/[cli_options, core, project, scaffold, build, web_build]

suite "web project contract":
  test "Web build, pack and doctor select the DOM host":
    check parseCli(@["build","--target","web"]).target == "web"
    check resolveBuild(backendNative,"web").backend == backendDom
    check resolveBuild(backendNative).target == hostTarget()
    expect UiError: discard resolveBuild(backendNative,"web","native")
    let package = parseCli(@["pack","--output","offline","--target","web"])
    check package.kind == ccPack and package.target == "web" and package.output == "offline"
    for flag in ["--binary","--backend","--device"]:
      expect UiError: discard parseCli(@["pack","--target","web",flag,"native"])
    let doctor = parseCli(@["doctor","--target","web","--json"])
    check doctor.kind == ccDoctor and doctor.target == "web" and doctor.jsonOutput
    let serve = parseCli(@["serve", "--target", "web", "--port", "4173", "--no-open"])
    check serve.kind == ccServe and serve.target == "web" and serve.port == 4173 and serve.noOpen
    check parseCli(@["serve", "--target", "web"]).port == 0
    for args in [@["serve"], @["serve", "--target", "linux"],
                 @["serve", "--target", "web", "--port", "65536"],
                 @["serve", "--target", "web", "--port", "-1"],
                 @["serve", "--target", "web", "--backend", "native"]]:
      expect UiError: discard parseCli(args)
    for flag in ["--unknown","--backend","--output","--device"]:
      expect UiError: discard parseCli(@["doctor",flag,"native","--target","web"])
  test "Web run and watch are explicit; native commands keep their own options":
    let run = parseCli(@["run", "--no-open", "--target", "web"])
    check run.kind == ccRun and run.target == "web"
    let watch = parseCli(@["--watch", "--target", "web", "--no-open"])
    check watch.kind == ccDeveloper and watch.watching and watch.target == "web"
    check parseCli(@["--watch", "--no-open", "--target", "web"]).target == "web"
    check parseCli(@["--watch", "--log-file", "--no-open"]).runArgs == @["--log-file", "--no-open"]
    check parseCli(@["--headless", "--click", "--no-open"]).runArgs[^1] == "--no-open"
    check parseCli(@["run", "--device", "serial", "--target", "android"]).device == "serial"
    for verb in ["run", "--watch"]:
      for flags in [@["--backend", "native"], @["--device", "serial"], @["--headless"],
                    @["--click", "Add"], @["--check"], @["--trace"],
                    @["--dump-tree", "tree"], @["--log-file", "log"], @["--stats"],
                    @["--output", "page"], @["--no-open", "--no-open"], @["--target", "web"]]:
        expect UiError: discard parseCli(@[verb, "--target", "web"] & flags)
      expect UiError: discard parseCli(@[verb, "--no-open"])
    for args in [@["run", "--target", "windows", "--no-open"],
                 @["--watch", "--target", "windows"], @["--no-open"],
                 @["build", "--target", "web", "--no-open"],
                 @["pack", "--target", "web", "--no-open"],
                 @["doctor", "--target", "web", "--no-open"]]:
      expect UiError: discard parseCli(args)

  test "official Web builds publish logical component ids, independent of project location":
    let dir = createTempDir("private-web-id-", "")
    defer: removeDir(dir)
    for parent in ["root-A", "root-B"]:
      let root = dir / parent / "Example"
      initProject(root)
      let page = build(readProject(root), selection = some(resolveBuild(backendNative,"web")))
      let js = readFile(page.parentDir / "app.js")
      for id in ["web:project:11:src/app.nim:ProjectDemo",
                 "web:leaf:20:leaf/date_picker.nim:leafImpl_Datepicker_shared"]:
        # Nim JS emits short strings as inline byte arrays, long ones as literals.
        var bytes: seq[string]
        for c in id: bytes.add($ord(c))
        check js.contains("[" & bytes.join(",") & "]") or js.contains("\"" & id & "\"")
      # Ordinary functions, not just Leaf typeIds, must name the staged SDK.
      check js.contains("function fail__OOZOOZsdkZleafZcore_")
      check not js.contains(dir)
      check not js.contains(libraryPath())

  test "Web component module boundaries keep names distinct and reject outside roots":
    let dir = createTempDir("web-id-boundaries-", "")
    defer: removeDir(dir)
    let root = dir / "Example"
    initProject(root)
    const definition = """import leaf/[core,widgets,components]
let widget* = defineComponent[int,int]("Shared:name",
  proc(ctx: MountContext, props: int): int = props,
  proc(ctx: ComponentContext, props, model: int): UiDescription = host(text($model)))
"""
    for child in ["left", "right"]:
      createDir(root / "src" / child)
      writeFile(root / "src" / child / "same.nim", definition)
    let entry = root / "src/web.nim"
    let selected = some(resolveBuild(backendNative, "web"))
    writeFile(entry, """import leaf/components
import ./left/same as left
import ./right/same as right
doAssert left.widget.typeId != right.widget.typeId
""")
    discard build(readProject(root), selection = selected)
    # Two distinct declarations with the same name in one module must fail.
    writeFile(root / "src/left/same.nim", definition & definition.replace("let widget*", "let other*"))
    proc rejected(message: string): bool =
      try: discard build(readProject(root), selection = selected)
      except UiError as e: return message in e.msg
    check rejected("duplicate component definition name in the same module")
    let sibling = dir / "Example2"
    createDir(sibling)
    writeFile(sibling / "same.nim", definition)
    writeFile(entry, "import ../../Example2/same")
    check rejected("cannot open file") # undeclared sibling does not exist in the view
    writeFile(entry, "import \"" & (sibling / "same.nim").replace('\\','/') & "\"")
    check rejected("Web component definition outside project and Leaf source roots")

  test "Web SDK stages the shared visual change module and its Win32 consumer":
    let dir = createTempDir("web-visual-change-", "")
    defer: removeDir(dir)
    let root = dir / "Example"
    initProject(root)
    writeFile(root / "src/web.nim", """import std/options
import leaf/[backend, styles, visual_change]
import leaf/backends/win32/layout_state
var old: MountedEntity
var next = old
old.props.standardUi = some(StandardUiProps(role: UiRole.spinner, angleDegrees: some(10)))
next.props.standardUi = some(StandardUiProps(role: UiRole.spinner, angleDegrees: some(50)))
doAssert pureVisualChange(old, next)
doAssert not layoutAffected(old, next)
doAssert next.props.standardUi.get.angleDegrees.get == 50
""")
    let page = build(readProject(root), selection = some(resolveBuild(backendNative, "web")))
    check fileExists(page)

  test "a manifest file cannot be staged under two logical identities":
    let dir = createTempDir("web-id-overlap-", "")
    defer: removeDir(dir)
    let root = dir / "Example"
    initProject(root)
    let sdk = root / "sdk"
    let module = "leaf/date_picker.nim"
    createDir(sdk / "leaf")
    copyFile(libraryPath() / module, sdk / module)
    var config = parseFile(root / "leaf.json")
    config["include"].add(%("sdk/" & module))
    writeFile(root / "leaf.json", $config)
    # Fail at project collection, before reading the remaining SDK or invoking Nim.
    var reason = ""
    try:
      let job = startWebBuild(readProject(root), sdk, compiler())
      job.close()
    except UiError as e: reason = e.msg
    check "both project and SDK" in reason

  test "optional entry must be an included project Nim file; unknown fields stay errors":
    let dir = createTempDir("web-contract-","")
    defer: removeDir(dir)
    let root = dir / "Example"
    initProject(root)
    let config = root / "leaf.json"
    let initial = parseFile(config)
    check readProject(root).webEntry == realPath(root / "src/web.nim")
    var edited = initial.copy()
    edited["platforms"].delete("web")
    writeFile(config,$edited)
    check readProject(root).webEntry == ""
    check readProject(root).android.enabled
    writeFile(root / "extra.nim","discard")
    for bad in [ %*{}, %*{"entry":false}, %*{"entry":"src/web.nim","extra":1},
        %*{"entry":"../escape.nim"}, %*{"entry":"src/missing.nim"},
        %*{"entry":"assets/message.txt"}, %*{"entry":"extra.nim"} ]:
      edited["platforms"]["web"] = bad
      writeFile(config,$edited)
      expect UiError: discard readProject(root)

  test "only untouched new init upgrades; editing web launcher never overwrites user files":
    let dir = createTempDir("web-upgrade-","")
    defer: removeDir(dir)
    let root = dir / "Demo"
    initProject(root)
    check matchesMinimalTemplate(root)
    let manifest = readFile(root / "leaf.json")
    writeFile(root / "src/web.nim","# user modifications\n")
    check not matchesMinimalTemplate(root)
    expect UiError: discard generateScaffold(ScaffoldOptions(mode:smApplication),root)
    check readFile(root / "leaf.json") == manifest
    check readFile(root / "src/web.nim") == "# user modifications\n"

  test "publish refuses an occupied destination and cleanup leaves its files alone":
    let dir = createTempDir("web-publish-","")
    defer: removeDir(dir)
    let root = dir / "Demo"
    initProject(root)
    let job = startWebBuild(readProject(root),libraryPath(),compiler())
    defer: job.close()
    createDir(job.html.parentDir)
    writeFile(job.html,"user-owned")
    let deadline = getMonoTime() + initDuration(seconds=30)
    var refused = false
    try:
      while not job.poll():
        if getMonoTime() >= deadline: fail("web test timed out")
        sleep(10)
    except UiError as e: refused = "occupied" in e.msg
    job.close()
    check refused
    check readFile(job.html) == "user-owned"

  test "a superseded successful compile never publishes, even if polled again":
    let dir = createTempDir("web-superseded-", "")
    defer: removeDir(dir)
    let root = dir / "Demo"
    initProject(root)
    let job = startWebBuild(readProject(root), libraryPath(), compiler())
    defer: job.close()
    let deadline = getMonoTime() + initDuration(seconds = 30)
    var vetoed = false
    while not job.poll(proc(): bool =
        vetoed = true
        false):
      if getMonoTime() >= deadline: fail("web test timed out")
      sleep(10)
    check vetoed
    check job.process.code == 0
    check not dirExists(job.html.parentDir)
    check job.poll()
    check not dirExists(job.html.parentDir)
