import std/[unittest, tables, options, os]
import leaf
import leaf/[core, styles, backend, backend_session, native_layout, native_edit, managed_runtime,
  components, widgets]
when defined(leafProtocolProbes) and defined(nimAllocStats):
  import leaf/native_host_adapter
import leaf/ui as standard
import leaf/backends/android/backend as android_backend
import leaf/backends/android/[wire, list_geometry]
import leaf/backends/android/ffi

type VisualNative = ref object
  platform: AndroidPlatform
  staged, restored, geometry: AndroidFrame
  stageCount, applyCount, discardCount, restoreCount, measureCount: int
  failApply: bool

proc newVisualNative(withVisualIncrement=true): VisualNative =
  let n = VisualNative()
  n.platform.withControls = true
  n.platform.withFontSize = true
  n.platform.withLists = true
  n.platform.withGallery = true
  n.platform.withP2 = true
  n.platform.withVisualIncrement = withVisualIncrement
  n.platform.measure = proc(entity: MountedEntity, available: DipSize): DipSize =
    inc n.measureCount
    DipSize(width: min(available.width, 80), height: 20)
  n.platform.stage = proc(frame: AndroidFrame) =
    n.staged = frame
    inc n.stageCount
  n.platform.apply = proc() =
    inc n.applyCount
    if n.failApply: fail("visual apply failed")
  n.platform.discardStage = proc() =
    inc n.discardCount
    n.staged = AndroidFrame()
  n.platform.restore = proc(frame: AndroidFrame) =
    n.restored = frame
    inc n.restoreCount
  n.platform.restoreGeometry = proc(frame: AndroidFrame) =
    n.geometry = frame
  n.platform.rebind = proc(session, mount: uint64) = discard
  n.platform.dispose = proc() = discard
  n.platform.editEffects = proc(write: AndroidEditorWrite) = discard
  n.platform.editorSelection = proc(handle: NodeHandle): Selection16 = Selection16()
  n

const RootH = NodeHandle(1)
const SpinH = NodeHandle(2)
const SkelH = NodeHandle(3)

proc spinnerNode(angle: int, label = "loading"): Node =
  core.ui(NodeKind.tag, text = label, key = "spin",
    styles = style({"width": "16", "height": "16"}),
    attributes = style({"ui_role": "spinner", "ui_angle": $angle}))

proc skeletonNode(opacity: int): Node =
  core.ui(NodeKind.tag, key = "skel",
    styles = style({"width": "160", "height": "24"}),
    attributes = style({"ui_role": "skeleton", "ui_opacity": $opacity}))

proc rootNode(): Node = core.ui(NodeKind.column, key = "root")

proc fullBatch(): UpdateBatch =
  UpdateBatch(revision: 1, isDelta: true, ops: @[
    UpdateOp(kind: opCreate, handle: RootH, nodeId: "root", nodeKind: NodeKind.column,
      props: normalizeProps(rootNode())),
    UpdateOp(kind: opCreate, handle: SpinH, parent: RootH, index: 0, nodeId: "spin",
      nodeKind: NodeKind.tag, props: normalizeProps(spinnerNode(0))),
    UpdateOp(kind: opCreate, handle: SkelH, parent: RootH, index: 1, nodeId: "skel",
      nodeKind: NodeKind.tag, props: normalizeProps(skeletonNode(1000)))])

proc updateOp(handle: NodeHandle, parent: NodeHandle, index: int, nodeId: string,
    node: Node): UpdateOp =
  UpdateOp(kind: opUpdate, handle: handle, parent: parent, index: index,
    nodeId: nodeId, nodeKind: node.kind, props: normalizeProps(node))

proc mountDirect(withVisualIncrement = true): tuple[n: VisualNative, b: Backend] =
  let n = newVisualNative(withVisualIncrement)
  let adapter = newAndroidAdapter(n.platform, DipSize(width: 400, height: 800))
  let b = adapter.protocol
  b.rebind(1, 1)
  let full = fullBatch()
  b.prepare(full)
  b.apply(full)
  var entities = initTable[NodeHandle, MountedEntity]()
  b.accepted(entities, 1)
  (n, b)

proc replayOp(frame: AndroidFrame, handle: NodeHandle): UpdateOp =
  for op in frame.ops:
    if op.handle == handle: return op
  raise newException(ValueError, "missing replay handle")

proc emptyEntities(): Table[NodeHandle, MountedEntity] =
  initTable[NodeHandle, MountedEntity]()

suite "Android visual increment backend":
  test "spinner and skeleton updates use tiny LAVJ frames and update replay":
    let (n, b) = mountDirect()
    let initialMeasures = n.measureCount
    let initialStage = n.stageCount
    let batch = UpdateBatch(revision: 2, isDelta: true, ops: @[
      updateOp(SpinH, RootH, 0, "spin", spinnerNode(36)),
      updateOp(SkelH, RootH, 1, "skel", skeletonNode(750))])
    b.prepare(batch)
    check n.stageCount == initialStage + 1
    check n.staged.visual
    check n.staged.ops.len == 2
    check n.staged.boxes.len == 0
    check n.measureCount == initialMeasures
    let bytes = encodeAndroidFrame(n.staged)
    check bytes.len == 56
    check bytes[0..3] == "LAVJ"
    b.apply(batch)
    b.accepted(emptyEntities(), 2)
    var entities = emptyEntities()
    b.restore(entities)
    check n.restored.revision == 2
    let spin = replayOp(n.restored, SpinH)
    check spin.props.standardUi.get.angleDegrees == some(36)
    let skel = replayOp(n.restored, SkelH)
    check skel.props.standardUi.get.opacityPermille == some(750)
    check n.restoreCount >= 1

  test "discard and apply failure roll back to the previous accepted visual frame":
    let (n, b) = mountDirect()
    let first = UpdateBatch(revision: 2, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(36))])
    b.prepare(first)
    b.apply(first)
    b.accepted(emptyEntities(), 2)
    var entities = emptyEntities()
    b.restore(entities)
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)

    let discarded = UpdateBatch(revision: 3, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(90))])
    b.prepare(discarded)
    check n.staged.visual
    let discards = n.discardCount
    b.discardPrepared()
    check n.discardCount == discards + 1
    b.restore(entities)
    check n.restored.revision == 2
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)

    n.failApply = true
    let failed = UpdateBatch(revision: 3, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(54))])
    b.prepare(failed)
    check n.staged.visual
    expect UiError: b.apply(failed)
    b.discardPrepared()
    b.restore(entities)
    check n.restored.revision == 2
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)
    n.failApply = false
    b.prepare(failed)
    b.apply(failed)
    b.accepted(emptyEntities(), 3)
    b.restore(entities)
    check n.restored.revision == 3
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(54)

  test "mixed, ordered and unknown updates take the full validated path":
    let (n, b) = mountDirect()
    var entities = emptyEntities()
    let mixed = UpdateBatch(revision: 2, isDelta: true, ops: @[
      updateOp(SpinH, RootH, 0, "spin", spinnerNode(72, label = "changed label"))])
    b.prepare(mixed)
    check not n.staged.visual
    check n.staged.boxes.len == 3
    check n.staged.ops.len == 1
    check encodeAndroidFrame(n.staged)[0..3] != "LAVJ"
    b.apply(mixed)
    b.accepted(emptyEntities(), 2)
    b.restore(entities)
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(72)

    let visual = UpdateBatch(revision: 3, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(80, label = "changed label"))])
    b.prepare(visual)
    check n.staged.visual and n.staged.boxes.len == 0
    b.apply(visual)
    b.accepted(emptyEntities(), 3)
    b.restore(entities)
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(80)

    let ordered = UpdateBatch(revision: 4, isDelta: true,
      finalOrders: @[HostChildOrder(parent: NoHandle, children: @[RootH])],
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(90, label = "changed label"))])
    b.prepare(ordered)
    check not n.staged.visual and n.staged.boxes.len == 3
    b.apply(ordered)
    b.accepted(emptyEntities(), 4)
    b.restore(entities)
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(90)

    let bad = UpdateBatch(revision: 5, isDelta: true, ops: @[
      UpdateOp(kind: opUpdate, handle: NodeHandle(999), parent: RootH, index: 0,
        nodeId: "missing", nodeKind: NodeKind.tag, props: normalizeProps(spinnerNode(10)))])
    expect UiError: b.prepare(bad)
    b.discardPrepared()
    b.restore(entities)
    check n.restored.revision == 4
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(90)

  test "geometry after a visual increment keeps the new revision and replay sample":
    let n = newVisualNative()
    let adapter = newAndroidAdapter(n.platform, DipSize(width: 400, height: 800))
    let b = adapter.protocol
    b.rebind(1, 1)
    let full = fullBatch()
    b.prepare(full); b.apply(full)
    var entities = emptyEntities()
    b.accepted(entities, 1)
    let visual = UpdateBatch(revision: 2, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(36))])
    b.prepare(visual); b.apply(visual); b.accepted(emptyEntities(), 2)
    check adapter.resizeViewport(DipSize(width: 300, height: 600))
    check n.staged.revision == 2
    check n.staged.ops.len == 0
    check n.staged.boxes.len == 3
    b.restore(entities)
    check n.restored.revision == 2
    check n.restored.boxes.len == 3
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)

  test "visual increment preserves input bindings and editor observations":
    let n = newVisualNative()
    let adapter = newAndroidAdapter(n.platform, DipSize(width: 400, height: 800))
    let b = adapter.protocol
    b.rebind(1, 1)
    let inputH = NodeHandle(4)
    let inputNode = core.ui(NodeKind.input, text = "draft", key = "edit",
      styles = style({"width": "120", "height": "36"}),
      attributes = style({"ui_role": "input"}))
    let full = UpdateBatch(revision: 1, isDelta: true, ops: @[
      UpdateOp(kind: opCreate, handle: RootH, nodeId: "root", nodeKind: NodeKind.column,
        props: normalizeProps(rootNode())),
      UpdateOp(kind: opCreate, handle: SpinH, parent: RootH, index: 0, nodeId: "spin",
        nodeKind: NodeKind.tag, props: normalizeProps(spinnerNode(0))),
      UpdateOp(kind: opCreate, handle: inputH, parent: RootH, index: 1, nodeId: "edit",
        nodeKind: NodeKind.input, props: normalizeProps(inputNode))])
    b.prepare(full); b.apply(full); b.accepted(emptyEntities(), 1)
    check b.bindingValid(inputH, 1)
    let visual = UpdateBatch(revision: 2, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(36))])
    b.prepare(visual)
    check n.staged.visual and n.staged.editorWrites.len == 0
    b.apply(visual); b.accepted(emptyEntities(), 2)
    check n.staged.editorWrites.len == 0
    check b.bindingValid(inputH, 1)
    let event = Event(kind: change, value: "changed")
    check adapter.canObserveInput(inputH, 1, event, Selection16(anchor: 7, caret: 7))
    check adapter.observeInput(inputH, 1, event, Selection16(anchor: 7, caret: 7))
    b.restore(emptyEntities())
    check n.restored.revision == 2
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)
    check replayOp(n.restored, inputH).props.control.value == some("draft")

  test "visual increment preserves list projections and pending scroll intent":
    let n = newVisualNative()
    let adapter = newAndroidAdapter(n.platform, DipSize(width: 400, height: 800))
    let b = adapter.protocol
    b.rebind(1, 1)
    let listH = NodeHandle(4)
    let listNode = core.ui(NodeKind.virtualList, key = "list",
      styles = style({"width": "full", "height": "96"}))
    var listOp = UpdateOp(kind: opCreate, handle: listH, parent: RootH, index: 1,
      nodeId: "list", nodeKind: NodeKind.virtualList, props: normalizeProps(listNode))
    listOp.list = some(HostListProps(sourceGeneration: 7, itemCount: 100,
      heightMode: HostHeightMode.uniform, rowHeight: 24, estimate: 24, overscan: 0))
    let full = UpdateBatch(revision: 1, isDelta: true, ops: @[
      UpdateOp(kind: opCreate, handle: RootH, nodeId: "root", nodeKind: NodeKind.column,
        props: normalizeProps(rootNode())),
      UpdateOp(kind: opCreate, handle: SpinH, parent: RootH, index: 0, nodeId: "spin",
        nodeKind: NodeKind.tag, props: normalizeProps(spinnerNode(0))),
      listOp])
    b.prepare(full); b.apply(full); b.accepted(emptyEntities(), 1)
    let before = adapter.acceptedListLayout
    check before != nil and before.projections.len == 1
    let token = before.projections[0].token
    let visual = UpdateBatch(revision: 2, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(36))])
    b.prepare(visual)
    check n.staged.visual and n.staged.boxes.len == 0
    b.apply(visual); b.accepted(emptyEntities(), 2)
    let after = adapter.acceptedListLayout
    check after != nil and after.projections.len == 1 and after.projections[0].token == token
    check adapter.recordListOffset(listH, 7, 1, 1, 48)
    check adapter.flushListGeometry()
    check n.staged.revision == 2 and n.staged.ops.len == 0 and n.staged.boxes.len >= 3
    check adapter.acceptedListLayout.projections[0].geometry.offset() == 48
    b.restore(emptyEntities())
    check n.restored.revision == 2
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)

  test "old capability keeps the complete frame path":
    let (n, b) = mountDirect(withVisualIncrement = false)
    let batch = UpdateBatch(revision: 2, isDelta: true,
      ops: @[updateOp(SpinH, RootH, 0, "spin", spinnerNode(36))])
    b.prepare(batch)
    check not n.staged.visual
    check n.staged.boxes.len == 3
    check n.staged.ops.len == 1
    let bytes = encodeAndroidFrame(n.staged)
    check bytes[0..3] != "LAVJ"
    b.apply(batch)
    b.accepted(emptyEntities(), 2)
    var entities = emptyEntities()
    b.restore(entities)
    check n.restored.revision == 2
    check replayOp(n.restored, SpinH).props.standardUi.get.angleDegrees == some(36)

proc emitVisualFixtures() =
  let dir = getEnv("LEAF_VISUAL_FRAMES")
  if dir.len == 0: return
  if not dirExists(dir): createDir(dir)
  proc emit(prefix: string, withActions, withFontWeight: bool) =
    var last = ""
    var stages = 0
    var p = AndroidPlatform(withControls: true, withLists: true, withNavigation: true,
      withMultiline: true, withFontSize: true, withFontWeight: withFontWeight,
      withGallery: true, withP2: true, withActions: withActions,
      withVisualIncrement: true)
    p.editEffects = proc(write: AndroidEditorWrite) = discard
    p.measure = proc(e: MountedEntity, s: DipSize): DipSize = DipSize(width: 80, height: 20)
    p.stage = proc(f: AndroidFrame) =
      inc stages
      last = encodeAndroidFrame(f)
    p.apply = proc() = discard
    p.discardStage = proc() = discard
    p.rebind = proc(session, mount: uint64) = discard
    p.restore = proc(f: AndroidFrame) = discard
    p.restoreGeometry = p.restore
    p.dispose = proc() = discard
    let children = @[standard.spinner(label = "loading", key = "spin"),
      standard.skeleton(160, 24, key = "skel"),
      host(standard.button("go", key = "go", onClick = proc(e: Event) = discard))]
    let root = hostShell(column(@[]), children)
    let rt = newRuntime(componentApplication(root, "Visual Fixtures"))
    var ses: BackendSession
    defer:
      if ses != nil: dispose(ses)
      rt.closeRuntime()
    let adapter = newAndroidAdapter(p, DipSize(width: 360, height: 640))
    ses = attachBackend(rt, adapter.protocol,
      HostContext(sessionId: 7, mountGeneration: 1, contentWidth: 360,
        contentHeight: 640, scale: 1), strict)
    writeFile(dir / (prefix & "-initial.lav"), last)
    discard rt.pumpAnimations(0.0)
    let firstStages = stages
    discard rt.pumpAnimations(100.0)
    doAssert stages == firstStages + 1
    doAssert last[0..3] == "LAVJ"
    writeFile(dir / (prefix & "-first.lav"), last)
    let secondStages = stages
    discard rt.pumpAnimations(500.0)
    doAssert stages == secondStages + 1
    doAssert last[0..3] == "LAVJ"
    writeFile(dir / (prefix & "-second.lav"), last)
  emit("visual", false, false)
  emit("visual-abi17", true, false)
  emit("visual-abi18", true, true)

var ffiStaged, ffiRestored, ffiGeometry: string

proc ffiCommand(context: pointer, tag: uint32, data: ptr uint8, length: csize_t,
    width, height: cdouble, measured: ptr cdouble): int32 {.cdecl, raises: [].} =
  if tag == 1:
    let dims = cast[ptr UncheckedArray[cdouble]](measured)
    dims[0] = 64; dims[1] = 24
  elif tag in [2'u32, 5, 12]:
    var bytes = newString(int(length))
    if length > 0: copyMem(addr bytes[0], data, int(length))
    case tag
    of 2: ffiStaged = bytes
    of 5: ffiRestored = bytes
    of 12: ffiGeometry = bytes
    else: discard
  0

proc visualApplication(): Application =
  let root = hostShell(column(@[]), @[standard.spinner(label = "loading", key = "spin"),
    standard.skeleton(160, 24, key = "skel"),
    host(standard.button("go", key = "go", onClick = proc(e: Event) = discard))])
  componentApplication(root, "Visual Increment", 360, 640)

registerAndroidApplication(visualApplication)

proc word(s: string, at: int): uint64 =
  for i in 0..7:
    result = result or uint64(ord(s[at + i])) shl (i * 8)

suite "Android visual increment negotiation":
  test "emit deterministic host replay frames":
    emitVisualFixtures()

  test "ABI15/16 keep complete frames while ABI17/18 negotiate LAVJ and pause stops frames":
    for abi in [15'u32, 16'u32, 17'u32, 18'u32]:
      var cb = AndroidCallbacks(abiVersion: abi,
        structSize: uint32(sizeof(AndroidCallbacks)), command: ffiCommand)
      var owner, mount: uint64
      require leaf_android_create(addr cb, addr owner) == 0
      defer: check leaf_android_close(owner) == 0
      ffiStaged = ""; ffiRestored = ""; ffiGeometry = ""
      require leaf_android_attach(owner, 360, 640, 1, addr mount) == 0
      let initial = ffiStaged
      check initial.len > 36 and initial[0..3] != "LAVJ"
      check initial[0..3] == (if abi in [16'u32, 18'u32]: "LAVG" else: "LAVF")
      let initialRevision = word(initial, 20)
      require leaf_android_phase(owner, mount, AndroidResume) == 0
      check leaf_android_pending(owner, mount) == 1
      var latest = ""
      for attempt in 0..<10:
        sleep(25)
        require leaf_android_phase(owner, mount, AndroidTurn) == 0
        if ffiStaged != initial:
          if abi >= 17:
            if ffiStaged[0..3] == "LAVJ":
              latest = ffiStaged
              break
          else:
            latest = ffiStaged
            break
      check latest.len > 36
      if abi >= 17:
        check latest.len == 56 and latest[0..3] == "LAVJ"
      else:
        check latest[0..3] == (if abi == 16'u32: "LAVG" else: "LAVF") and latest.len > 56
      check word(latest, 20) > initialRevision
      let beforePause = ffiStaged
      require leaf_android_phase(owner, mount, AndroidPause) == 0
      sleep(30)
      check ffiStaged == beforePause
      check leaf_android_phase(owner, mount, AndroidTurn) == AndroidRejected
      check ffiStaged == beforePause
      require leaf_android_phase(owner, mount, AndroidResume) == 0
      var resumed = ""
      for attempt in 0..<10:
        sleep(25)
        require leaf_android_phase(owner, mount, AndroidTurn) == 0
        if ffiStaged != beforePause:
          if abi >= 17:
            if ffiStaged[0..3] == "LAVJ":
              resumed = ffiStaged
              break
          else:
            resumed = ffiStaged
            break
      check resumed.len > 36
      check word(resumed, 20) > word(beforePause, 20)
      require leaf_android_phase(owner, mount, AndroidDetach) == 0

when defined(leafProtocolProbes) and defined(nimAllocStats):
  suite "Android visual accept allocation":
    test "visual accept mutates verified scalars with zero allocation":
      var lastFrame: AndroidFrame
      var stageCount = 0
      var p = AndroidPlatform(withControls: true, withFontSize: true,
        withGallery: true, withP2: true, withVisualIncrement: true)
      p.editEffects = proc(write: AndroidEditorWrite) = discard
      p.measure = proc(e: MountedEntity, s: DipSize): DipSize = DipSize(width: 80, height: 20)
      p.stage = proc(f: AndroidFrame) =
        lastFrame = f
        inc stageCount
      p.apply = proc() = discard
      p.discardStage = proc() = discard
      p.restore = proc(f: AndroidFrame) = discard
      p.restoreGeometry = p.restore
      p.rebind = proc(session, mount: uint64) = discard
      p.dispose = proc() = discard
      let root = hostShell(column(@[]), @[
        standard.spinner(label = "loading", key = "spin"),
        host(standard.input("draft", key = "edit"))])
      let rt = newRuntime(componentApplication(root, "Visual Alloc"))
      var ses: BackendSession
      defer:
        if ses != nil: dispose(ses)
        rt.closeRuntime()
      let adapter = newAndroidAdapter(p, DipSize(width: 360, height: 640))
      ses = attachBackend(rt, adapter.protocol,
        HostContext(sessionId: 8, mountGeneration: 1, contentWidth: 360,
          contentHeight: 640, scale: 1), strict)
      discard rt.pumpAnimations(0.0)
      let beforeStages = stageCount
      nativeAcceptAllocations = -1
      discard rt.pumpAnimations(100.0)
      check stageCount == beforeStages + 1
      check lastFrame.visual and lastFrame.ops.len == 1 and lastFrame.boxes.len == 0
      check nativeAcceptAllocations == 0
