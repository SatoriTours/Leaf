import std/[unittest, tables, options, os, tempfiles, strutils]
import leaf
import leaf/[app_resources, backend, backend_session, native_layout, project, styles]
import leaf/backends/appkit/host
import ../../src/leaf/templates/app as demo

type
  View = object
    handle: NodeHandle
    binding: uint64
    kind: NodeKind
    caption: string
    font: float64
    variant: ControlVariant
    frame: DipRect

  Native = ref object
    next, writes, drops: int
    failAfterWrite: bool
    views: Table[pointer, View]

proc ports(native: Native): AppKitPorts =
  AppKitPorts(
    create: proc(handle: NodeHandle, kind: NodeKind, binding: uint64): pointer =
      inc native.next
      result = cast[pointer](native.next)
      native.views[result] = View(handle: handle, binding: binding, kind: kind),
    write: proc(view: pointer, entity: MountedEntity) =
      check native.views[view].kind == entity.kind
      native.views[view].caption = entity.props.accessibility.label.get
      native.views[view].font = entity.props.decoration.fontSize.get(0.0)
      native.views[view].variant = entity.props.control.variant.get(variantDefault)
      inc native.writes
      if native.failAfterWrite and native.views[view].caption == "Count: 1":
        native.failAfterWrite = false
        fail("native write failed after setting Count: 1"),
    measure: proc(view: pointer, available: DipSize): DipSize =
      doAssert view in native.views
      DipSize(width: 84, height: 24),
    place: proc(view: pointer, frame, clip: DipRect, index: int) =
      check clip.width > 0
      native.views[view].frame = frame,
    drop: proc(view: pointer) {.raises: [].} =
      doAssert view in native.views
      native.views.del(view)
      inc native.drops)

proc viewOf(native: Native, caption: string): pointer =
  for view, value in native.views:
    if value.caption == caption: return view

const InitApp = staticRead("../../src/leaf/templates/app.nim")
const content = DipSize(width: 400, height: 300)
const message = "多文件应用 · 资源随发布包迁移"

proc demoRuntime(scope: ExecutionScope = nil): Runtime =
  let root = createTempDir("leaf-appkit-init-", "")
  defer: removeDir(root)
  let projectRoot = root / "AppKitCounter"
  initProject(projectRoot)
  # The compiled factory is the actual init template, and the bytes are the
  # actual asset created by init. No second counter or substitute caption.
  check readFile(projectRoot / "src/app.nim") == InitApp
  let resources = readOnlyResources(proc(relative: string, maxBytes: int): string =
    readFile(resolve(projectRoot / "assets", relative)))
  defer: resources.close()
  var application = demo.projectDemoApp(resources)
  application.executionScope = scope
  result = newRuntime(application)

suite "AppKit typed desktop host (no AppKit SDK required)":
  test "formal init delivers Add twice on safe turns without replacing native views":
    let runtime = demoRuntime()
    defer: runtime.closeRuntime()
    let native = Native()
    let mount = mountAppKit(runtime, native.ports, content, 2)
    defer: mount.close()
    let button = native.viewOf("Add")
    let counter = native.viewOf("Count: 0")
    let title = native.viewOf("Leaf Project")
    require button != nil and counter != nil and title != nil
    check native.views[title].font == 26.0
    check native.views[title].frame.x == 24.0
    check native.views[counter].frame.y - native.views[title].frame.y == 36.0
    check native.views[button].variant == variantPrimary
    check native.viewOf(message & "\n") != nil
    check mount.session.acceptedEntities.len == 5
    check native.views.len == 4
    check mount.session.capabilityIssues.len == 0
    let add = native.views[button]
    let revision = runtime.acceptedRevision
    for count in 1..2:
      require mount.queueClick(add.handle, add.binding)
      check native.viewOf("Count: " & $(count - 1)) == counter
      check runtime.acceptedRevision == revision + uint64(count - 1)
      mount.safeTurn()
      check native.viewOf("Count: " & $count) == counter
      check native.viewOf("Add") == button
      check runtime.acceptedRevision == revision + uint64(count)
    check native.next == 4
    check native.drops == 0

  test "window close invalidates queued input, frees views and allows a clean remount":
    let runtime = demoRuntime()
    defer: runtime.closeRuntime()
    let native = Native()
    let first = mountAppKit(runtime, native.ports, content, 1)
    defer: first.close()
    let oldButton = native.viewOf("Add")
    require oldButton != nil
    let add = native.views[oldButton]
    let oldSession = first.session
    let revision = runtime.acceptedRevision
    require first.queueClick(add.handle, add.binding)
    let stale = EventEnvelope(session: oldSession.sessionId,
      mountGeneration: oldSession.mountGeneration, observedRevision: revision,
      handle: add.handle, bindingGeneration: add.binding, sequence: 2, event: Event(kind: click))
    first.close()
    check native.views.len == 0 and native.drops == 4
    check oldSession.disposed and runtime.committerOwner == 0
    first.safeTurn()
    check not first.queueClick(add.handle, add.binding)
    check not oldSession.enqueue(stale)
    let second = mountAppKit(runtime, native.ports, content, 1)
    defer: second.close()
    check second.session.sessionId != oldSession.sessionId
    check not second.session.enqueue(stale)
    check not second.queueClick(add.handle, add.binding)
    check native.viewOf("Count: 0") != nil and runtime.acceptedRevision == revision
    let freshButton = native.viewOf("Add")
    require freshButton != nil
    let fresh = native.views[freshButton]
    require second.queueClick(fresh.handle, fresh.binding)
    second.safeTurn()
    check native.viewOf("Count: 1") != nil
    second.close()
    check native.views.len == 0 and native.drops == native.next
    runtime.closeRuntime()
    check runtime.runtimeClosedInternal

  test "apply failure after a native write restores the accepted tree and invalidates the old binding":
    let runtime = demoRuntime()
    defer: runtime.closeRuntime()
    let native = Native(failAfterWrite: true)
    let mount = mountAppKit(runtime, native.ports, content, 1)
    defer: mount.close()
    let button = native.viewOf("Add")
    require button != nil
    let add = native.views[button]
    let revision = runtime.acceptedRevision
    let generation = mount.session.mountGeneration
    require mount.queueClick(add.handle, add.binding)
    require mount.queueClick(add.handle, add.binding)
    mount.safeTurn()
    check not native.failAfterWrite
    check not mount.session.faulted
    check mount.session.mountGeneration == generation + 1
    check runtime.acceptedRevision == revision
    check native.viewOf("Count: 1") == nil and native.viewOf("Count: 0") != nil
    check mount.session.acceptedEntities.len == 5
    check native.drops == 4 and native.views.len == 4
    check not mount.queueClick(add.handle, add.binding)
    let newButton = native.viewOf("Add")
    require newButton != nil and newButton != button
    let fresh = native.views[newButton]
    require mount.queueClick(fresh.handle, fresh.binding)
    mount.safeTurn()
    check runtime.acceptedRevision == revision + 1
    check native.viewOf("Count: 1") != nil
    mount.close()
    check native.drops == native.next and native.views.len == 0

  test "terminal retirement cannot clear a replacement installed before scope exit":
    var runtime: Runtime
    var replaceOnClear = false
    var replacement: uint64
    let scope: ExecutionScope = proc(body: proc() {.closure.}) =
      body()
      if replaceOnClear:
        replaceOnClear = false
        replacement = runtime.installCommitter(proc(accepted, candidate: Runtime) = discard)
        fail("probe mount scope failed after replacing the committer")
    runtime = demoRuntime(scope)
    defer:
      runtime.clearCommitter(replacement)
      runtime.closeRuntime()
    let native = Native()
    let mount = mountAppKit(runtime, native.ports, content, 1)
    let session = mount.session
    let original = runtime.committerOwner
    replaceOnClear = true
    expect UiError:
      mount.close()
    check session.disposed
    check native.views.len == 0 and native.drops == native.next
    check replacement != 0 and replacement != original
    check runtime.committerOwner == replacement
    mount.close()
    check runtime.committerOwner == replacement

component RowValidation:
  state:
    invalid = false
  view:
    row:
      gap: 8
      button "Add", key = "add":
        invalid = true
      if invalid:
        text "this sibling would be valid"
        button "unsupported icon", icon = ButtonIcon.plus

suite "AppKit transactional prepare":
  test "illegal candidate does not apply any earlier valid create or native write":
    let runtime = newRuntime(app(RowValidation, (), title = "Row"))
    defer: runtime.closeRuntime()
    let native = Native()
    let mount = mountAppKit(runtime, native.ports, content, 1)
    defer: mount.close()
    let button = native.viewOf("Add")
    require button != nil
    let revision = runtime.acceptedRevision
    let writes = native.writes
    var reason = ""
    try: discard runtime.dispatch("add", Event(kind: click))
    except UiError as error: reason = error.msg
    check "AppKit requires an ordinary container, label or button" in reason
    check runtime.acceptedRevision == revision
    check mount.session.mountGeneration == 1
    check mount.session.acceptedEntities.len == 2
    check native.next == 1 and native.drops == 0 and native.writes == writes
    check native.viewOf("Add") == button
