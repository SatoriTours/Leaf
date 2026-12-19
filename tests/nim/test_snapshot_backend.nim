## A custom driver supplies immutable snapshots, without a managed reconciler.
import std/[unittest, tables, strutils]
import leaf/[core, widgets, backend, backend_session, host_session, native_host_adapter]
import leaf/backends/headless

type SnapshotDriver = ref object of RuntimeDriver
  build: proc(): MountedNode
  root: MountedNode

method stage(d: SnapshotDriver, forceRoot: bool): RuntimeDriver =
  SnapshotDriver(build: d.build, root: d.build())

method exportSnapshot(d: SnapshotDriver): Snapshot =
  Snapshot(root: d.root, title: "driver", width: 320, height: 240)

method find(d: SnapshotDriver, key: string): MountedNode =
  if d.root.id == key: return d.root
  for child in d.root.children:
    if child.id == key: return child
  fail("unknown node " & key)

method stageViewport(d: SnapshotDriver, key: string, first, finish: int,
                     protected: seq[int]): RuntimeDriver =
  let list = d.find(key).node
  let source = list.listSource
  var rows: seq[MountedNode]
  for i in 0..<source.len:
    if i in first..<finish or i in protected:
      rows.add(mountedDescription(source.buildRow(i), source.itemKey(i), itemIndex = i))
  SnapshotDriver(build: d.build, root: mountedDescription(d.root.node, d.root.id,
    @[mountedDescription(list, key, rows)]))

proc runtimeFor(build: proc(): MountedNode, scope: ExecutionScope = nil): Runtime =
  newRuntime(newDriverApplication("driver", 320, 240,
    proc(owner: Runtime): RuntimeDriver = SnapshotDriver(build: build), scope))

let context = HostContext(sessionId: 41, mountGeneration: 1,
  contentWidth: 320, contentHeight: 240, scale: 1.0)

suite "snapshot drivers on the native host":
  test "a second failure while aborting an unpublished mount keeps the original error and allows retry":
    for phase in ["prepare", "apply", "exit", "abort"]:
      checkpoint(phase)
      var rejectExit, refuseAbort: bool
      let scope: ExecutionScope = proc(body: proc() {.closure.}) =
        if refuseAbort:
          refuseAbort = false
          fail("refused abort entry")
        body()
        if rejectExit:
          rejectExit = false
          refuseAbort = phase == "abort"
          fail("reject exit")
      let rt = runtimeFor(proc(): MountedNode = mountedDescription(text("ok"), "root"), scope)
      defer: rt.closeRuntime()
      let initial = newRecordingBackend(fullCapabilities())
      initial.failPrepare = phase == "prepare"
      initial.failApply = phase == "apply"
      initial.failDiscard = phase != "abort"
      rejectExit = phase in ["exit", "abort"]
      var message: string
      try:
        discard attachBackend(rt, initial.backend, context)
      except UiError as error:
        message = error.msg
      let primary = if phase in ["prepare", "apply"]: "recording " & phase & " failure" else: "reject exit"
      check primary in message
      if phase == "abort":
        check "refused abort entry" in message and initial.discardCalls == 0
      else:
        check "discardPrepared failed: recording discard failure" in message
        check initial.discardCalls == 1
      check initial.disposed and initial.restoreCalls == 0
      check not rt.eventsFrozen and rt.committerOwner == 0 and rt.preparerOwner == 0
      let retry = newRecordingBackend(fullCapabilities())
      let session = attachBackend(rt, retry.backend, context)
      check session.acceptedEntities.len == 1
      session.dispose()

  test "first apply has no snapshot to restore and a failed mount is retryable":
    var value = "ok"
    let rt = runtimeFor(proc(): MountedNode = mountedDescription(text(value), "root"))
    defer: rt.closeRuntime()
    let initial = newRecordingBackend(fullCapabilities())
    initial.failApply = true
    initial.failRestore = true
    expect UiError: discard attachBackend(rt, initial.backend, context)
    check initial.discardCalls == 1 and initial.restoreCalls == 0 and initial.disposed
    check not rt.eventsFrozen and rt.committerOwner == 0 and rt.preparerOwner == 0
    let retry = newRecordingBackend(fullCapabilities())
    let session = attachBackend(rt, retry.backend, context)
    defer: session.dispose()
    check session.acceptedEntities.len == 1
    value = "changed"
    retry.failApply = true
    retry.failRestore = true
    expect UiError: discard rt.refresh()
    check retry.restoreCalls == 1 and session.faulted and rt.eventsFrozen

  test "reservation is empty, native deltas publish once and reject invalid updates":
    var node = text("one")
    let rt = runtimeFor(proc(): MountedNode = mountedDescription(node, "root"))
    defer: rt.closeRuntime()
    let recording = newRecordingBackend(fullCapabilities())
    var reserved: BackendSession
    var revision: uint64
    var legacyCalled = false
    recording.backend.rebind = proc(id, generation: uint64) =
      if generation == 1:
        check reserved.acceptedEntities.len == 0
        check reserved.acceptedEntity(NodeHandle(1)).handle == NoHandle
        expect UiError: discard reserved.handleFor("root")
    recording.backend.acceptedDelta = proc(delta: HostAcceptedDelta) {.raises: [].} =
      revision = delta.revision
    recording.backend.accepted = proc(all: Table[NodeHandle, MountedEntity], rev: uint64) {.raises: [].} =
      legacyCalled = true
    let session = attachBackendObserved(rt, recording.backend, context, compatible,
      proc(s: BackendSession) {.raises: [].} = reserved = s)
    defer: session.dispose()
    let handle = session.handleFor("root")
    check revision == rt.acceptedRevision
    node = ui(NodeKind.text, attributes = style({"unknown_legacy": "x"}))
    expect UiError: discard rt.refresh()
    check recording.prepareCalls == 1
    check session.handleFor("root") == handle
    node = text("two")
    recording.failApply = true
    expect UiError: discard rt.refresh()
    check session.mountGeneration == 2
    check recording.restoreCalls == 1
    check rt.find("root").node.text == "one"
    recording.failApply = false
    check rt.refresh()
    check rt.find("root").node.text == "two"
    check session.handleFor("root") == handle
    check revision == rt.acceptedRevision
    check not legacyCalled

  test "capability filtering is strict when requested and transactional otherwise":
    var node = text("plain")
    let rt = runtimeFor(proc(): MountedNode = mountedDescription(node, "root"))
    defer: rt.closeRuntime()
    var caps = fullCapabilities()
    caps.decorations.excl(dfColor)
    let strictBackend = newRecordingBackend(caps)
    let strictSession = attachBackend(rt, strictBackend.backend, context, strict)
    node = text("color", styles = style({"color": "#204060"}))
    expect UiError: discard rt.refresh()
    check strictBackend.prepareCalls == 1
    strictSession.dispose()
    let recording = newRecordingBackend(caps)
    let session = attachBackend(rt, recording.backend, context)
    defer: session.dispose()
    recording.failApply = true
    expect UiError: discard rt.refresh()
    check session.capabilityIssues.len == 0
    recording.failApply = false
    check rt.refresh()
    check session.capabilityIssues.len == 1
    check session.capabilityIssues[0].property == "color"

  test "generic hosts remain compatible while native attachment rejects invalid input":
    let rt = runtimeFor(proc(): MountedNode =
      mountedDescription(ui(NodeKind.text, attributes = style({"unknown_legacy": "x"})), "root"))
    defer: rt.closeRuntime()
    let recording = newRecordingBackend(fullCapabilities())
    expect UiError: discard attachBackend(rt, recording.backend, context)
    check recording.prepareCalls == 0
    let generic = attachHostSession(rt, nativeHostConsumer(recording.backend))
    check generic.acceptedEntityCount == 1
    generic.close()

  test "custom viewports follow stable keys across ancestor replacement and retire on removal":
    var keys = @["a", "b", "c"]
    var replace, hide: bool
    proc build(): MountedNode =
      let parent = if replace: row(@[]) else: column(@[])
      if hide: return mountedDescription(parent, "root")
      let list = virtualList("list", keys, proc(i: int): Node = text(keys[i]))
      mountedDescription(parent, "root", @[mountedDescription(list, "list")])
    let rt = runtimeFor(build)
    defer: rt.closeRuntime()
    let recording = newRecordingBackend(fullCapabilities())
    var acceptedCount: int
    recording.backend.accepted = proc(all: Table[NodeHandle, MountedEntity], rev: uint64) {.raises: [].} =
      acceptedCount = all.len
    let session = attachBackend(rt, recording.backend, context)
    let handle = session.handleFor("list")
    let generation = rt.find("list").node.listSource.generation
    discard session.requestRows(handle, generation, 0, 1, @[2])
    check acceptedCount == 4
    keys = @["c", "a", "b"]
    replace = true
    check rt.refresh()
    when defined(leafProtocolProbes) and defined(nimAllocStats):
      check nativeAcceptAllocations == 0
    check session.handleFor("list") != handle
    check rt.find("list").children[0].id == "c"
    check rt.find("list").children[1].id == "a"
    keys = @["b", "a"]
    check rt.refresh()
    check rt.find("list").children.len == 1
    check rt.find("list").children[0].listIndex == 1
    hide = true
    check rt.refresh()
    when defined(leafProtocolProbes) and defined(nimAllocStats):
      check nativeAcceptAllocations == 0
    hide = false
    check rt.refresh()
    check rt.find("list").children.len == 0
    session.dispose()
    check rt.committerOwner == 0 and rt.preparerOwner == 0

  test "preparer installation failure releases the host and permits a retry":
    var reject = false
    let scope: ExecutionScope = proc(body: proc() {.closure.}) =
      if reject:
        reject = false
        fail("reject preparer")
      body()
    let rt = runtimeFor(proc(): MountedNode = mountedDescription(text("ok"), "root"), scope)
    defer: rt.closeRuntime()
    let recording = newRecordingBackend(fullCapabilities())
    recording.backend.accepted = proc(all: Table[NodeHandle, MountedEntity], rev: uint64) {.raises: [].} =
      reject = true
    expect UiError: discard attachBackend(rt, recording.backend, context)
    check recording.disposed
    check rt.committerOwner == 0 and rt.preparerOwner == 0
    let second = newRecordingBackend(fullCapabilities())
    let session = attachBackend(rt, second.backend, context)
    let other = rt.installPreparer(proc(candidate: Runtime) = discard)
    rt.clearCommitter(rt.committerOwner)
    let successor = rt.installCommitter(proc(accepted, candidate: Runtime) = discard)
    second.failDispose = true
    expect UiError: session.dispose()
    check not session.disposed and rt.preparerOwner == other
    second.failDispose = false
    session.dispose()
    check session.disposed and rt.preparerOwner == other
    check rt.committerOwner == successor
    rt.clearCommitter(successor)
    rt.clearPreparer(other)

  test "refused cleanup retains the reserved backend until its own hook is removable":
    var refuse = false
    let scope: ExecutionScope = proc(body: proc() {.closure.}) =
      if refuse: fail("refuse preparer and cleanup")
      body()
    let rt = runtimeFor(proc(): MountedNode = mountedDescription(text("ok"), "root"), scope)
    defer: rt.closeRuntime()
    let recording = newRecordingBackend(fullCapabilities())
    recording.backend.acceptedDelta = proc(delta: HostAcceptedDelta) {.raises: [].} =
      refuse = true
    var reserved: BackendSession
    expect UiError:
      discard attachBackendObserved(rt, recording.backend, context, compatible,
        proc(s: BackendSession) {.raises: [].} = reserved = s)
    check rt.committerOwner != 0 and rt.preparerOwner == 0
    check reserved.ownsBackend(recording.backend) and not recording.disposed
    refuse = false
    reserved.dispose()
    check rt.committerOwner == 0 and recording.disposed
