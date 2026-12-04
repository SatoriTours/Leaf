## Shared typed host for plain Apple controls. Toolkit adapters own all native operations.
import std/[tables, options]
import ../[core, styles, backend, backend_session, managed_runtime, native_layout]

type
  ApplePorts* = object
    create*: proc(handle: NodeHandle, kind: NodeKind, binding: uint64): pointer
    write*: proc(view: pointer, entity: MountedEntity)
    measure*: proc(view: pointer, available: DipSize): DipSize
    place*: proc(view: pointer, frame, clip: DipRect, index: int)
    drop*: proc(view: pointer) {.raises: [].}

  LiveView = object
    view: pointer
    binding: uint64
    kind: NodeKind

  AppleState = ref object
    toolkit: string
    ports: ApplePorts
    content: DipSize
    live: Table[NodeHandle, LiveView]
    accepted, pending: Table[NodeHandle, MountedEntity]
    sequence: uint64
    closed: bool

  AppleMount* = ref object
    backendSession: BackendSession
    committerToken: uint64
    state: AppleState
    when compileOption("threads"): owner: int

var nextSession, nextBinding: uint64

proc nextIdentity(counter: var uint64, toolkit: string): uint64 =
  if counter == high(uint64): fail(toolkit & " identity exhausted")
  inc counter
  counter

proc plainCapabilities(): BackendCapabilities =
  result = BackendCapabilities(kinds: {column, row, NodeKind.text, NodeKind.button},
    layouts: {lfGap, lfPadding, lfWidth, lfHeight, lfMinMax, lfFlexGrow, lfFlexShrink,
              lfAlign, lfJustify, lfOverflow}, alignments: {low(Align)..high(Align)},
    justifications: {low(Justify)..high(Justify)}, overflows: {overflowHidden},
    untitledContainersOnly: true, plainNativeFontSize: true, variants: {variantDefault})
  result.kindVariants[NodeKind.button] = {variantPrimary}

proc leafView(kind: NodeKind): bool = kind in {NodeKind.text, NodeKind.button}

proc prepare(state: AppleState, batch: UpdateBatch) =
  if state.closed or not batch.isDelta: fail(state.toolkit & " requires a live typed host delta")
  var candidate = state.accepted
  for op in batch.ops:
    case op.kind
    of opCreate, opUpdate:
      let control = op.props.control
      if op.row.isSome or op.list.isSome or op.navigation.isSome or op.canvas.isSome or
          op.overlay.isSome or op.select.isSome or op.popover.isSome or
          op.props.standardUi.isSome or control.buttonIcon != ButtonIcon.none or
          control.buttonLeading or control.readingRole != ReadingRole.none or
          control.radioValue.isSome or control.hasChange or control.hasSubmit or
          control.hasBack or (control.hasClick and op.nodeKind != NodeKind.button):
        fail(state.toolkit & " requires an ordinary container, label or button: " & op.nodeId)
      candidate[op.handle] = MountedEntity(handle: op.handle, parent: op.parent,
        index: op.index, nodeId: op.nodeId, kind: op.nodeKind, props: op.props)
    of opMove:
      candidate[op.handle].parent = op.parent
      candidate[op.handle].index = op.index
    of opRemove:
      candidate.del(op.handle)
  state.pending = move(candidate)

proc writeView(state: AppleState, entity: MountedEntity) =
  if not entity.kind.leafView: return
  if entity.handle notin state.live:
    let binding = nextIdentity(nextBinding, state.toolkit)
    let view = state.ports.create(entity.handle, entity.kind, binding)
    if view == nil: fail("could not create " & state.toolkit & " view: " & entity.nodeId)
    # Record the owned retain before setters can fail.
    state.live[entity.handle] = LiveView(view: view, binding: binding, kind: entity.kind)
  state.ports.write(state.live[entity.handle].view, entity)

proc layout(state: AppleState, entities: Table[NodeHandle, MountedEntity]) =
  if entities.len == 0: return
  let boxes = layoutTree(entities, state.content,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      state.ports.measure(state.live[entity.handle].view, available))
  var index = 0
  for box in boxes:
    let view = state.live.getOrDefault(box.handle).view
    if view != nil:
      state.ports.place(view, box.rect, box.clip, index)
      inc index

proc clearViews(state: AppleState) {.raises: [].} =
  for view in state.live.values: state.ports.drop(view.view)
  state.live.clear()

proc retire(state: AppleState) {.raises: [].} =
  state.closed = true
  state.clearViews()
  state.accepted.clear()
  state.pending.clear()
  state.ports = default(ApplePorts)

proc mountApple*(runtime: Runtime, ports: ApplePorts, content: DipSize,
                  scale: float64, toolkit: string): AppleMount =
  if runtime == nil or not runtime.managed: fail(toolkit & " requires a managed component Runtime")
  if ports.create == nil or ports.write == nil or ports.measure == nil or
      ports.place == nil or ports.drop == nil:
    fail(toolkit & " view operations are incomplete")
  let state = AppleState(toolkit: toolkit, ports: ports, content: content)
  let backend = Backend(capabilities: plainCapabilities(),
    prepare: proc(batch: UpdateBatch) = state.prepare(batch),
    apply: proc(batch: UpdateBatch) =
      for op in batch.ops:
        case op.kind
        of opCreate, opUpdate: state.writeView(state.pending[op.handle])
        of opRemove:
          let view = state.live.getOrDefault(op.handle).view
          if view != nil:
            state.ports.drop(view)
            state.live.del(op.handle)
        of opMove: discard
      state.layout(state.pending),
    discardPrepared: proc() = state.pending.clear(),
    restore: proc(entities: Table[NodeHandle, MountedEntity]) =
      if state.closed: fail(toolkit & " mount is closed")
      state.clearViews()
      for entity in entities.values: state.writeView(entity)
      state.layout(entities),
    dispose: proc() = state.retire(),
    acceptedDelta: proc(delta: HostAcceptedDelta) {.raises: [].} =
      state.accepted = move(state.pending),
    rebind: proc(sessionId, generation: uint64) = state.sequence = 0,
    bindingValid: proc(handle: NodeHandle, binding: uint64): bool =
      let live = state.live.getOrDefault(handle)
      not state.closed and live.view != nil and live.kind == NodeKind.button and
        live.binding == binding)
  result = AppleMount(state: state)
  when compileOption("threads"): result.owner = getThreadId()
  try:
    result.backendSession = attachBackend(runtime, backend,
      HostContext(sessionId: nextIdentity(nextSession, toolkit), mountGeneration: 1,
        contentWidth: content.width, contentHeight: content.height, scale: scale), strict)
    result.committerToken = runtime.committerOwner
  except CatchableError:
    state.retire()
    raise

proc session*(mount: AppleMount): BackendSession = mount.backendSession

proc requireOwner(mount: AppleMount) =
  when compileOption("threads"):
    if getThreadId() != mount.owner: fail(mount.state.toolkit & " mount requires the owning UI thread")

proc queueClickAt*(mount: AppleMount, handle: NodeHandle, binding, observedRevision: uint64): bool =
  ## Only called after the native callback and event-pump stack have returned.
  mount.requireOwner()
  let session = mount.session
  if mount.state.closed or session.faulted or session.closing: return false
  session.enqueue(EventEnvelope(session: session.sessionId, mountGeneration: session.mountGeneration,
    handle: handle, bindingGeneration: binding, observedRevision: observedRevision,
    sequence: nextIdentity(mount.state.sequence, mount.state.toolkit), source: sourceUser, event: Event(kind: click)))

proc queueClick*(mount: AppleMount, handle: NodeHandle, binding: uint64): bool =
  mount.requireOwner()
  mount.queueClickAt(handle, binding, mount.session.runtime.acceptedRevision)

proc safeTurnWithGate*(mount: AppleMount, canDeliver: DeliveryGate) =
  mount.requireOwner()
  mount.session.drainEvents(canDeliver)

proc safeTurn*(mount: AppleMount) = mount.safeTurnWithGate(nil)

proc close*(mount: AppleMount) =
  if mount == nil: return
  mount.requireOwner()
  let session = mount.session
  if session.disposed: return
  let runtime = session.runtime
  if runtime.installingUpdate:
    fail("cannot close " & mount.state.toolkit & " during a Runtime update")
  # Disable input before dropping native ownership, even if hook cleanup fails.
  session.requestClose()
  try:
    session.dispose()
  except CatchableError as error:
    # The native mount is terminal. Retire only its hook; the managed
    # session's retry then skips the scope and releases its own leases.
    runtime.retireCommitterOwner(mount.committerToken)
    try: session.dispose()
    except CatchableError as cleanup:
      error.msg.add("; " & mount.state.toolkit & " terminal session cleanup failed: " & cleanup.msg)
    raise error
  finally: mount.state.retire()

proc resize*(mount: AppleMount, content: DipSize) =
  ## Native safe-area coordinates, outside any prepare/apply transaction.
  mount.requireOwner()
  if not mount.state.closed and mount.state.content != content:
    mount.state.content = content
    mount.state.layout(mount.state.accepted)
