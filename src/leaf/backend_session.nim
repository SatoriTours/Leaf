## Backend session: binds a synchronous Backend to a Runtime, owns the native
## event queue, viewport tracking and failure recovery.
##
## The session is the only place that coordinates the Runtime commit gate with
## a backend. It never renders business state, never runs a business callback
## before the backend confirms a batch, and never executes platform lifecycle.
import std/[tables, sets, math, json, options]
import ./[core, styles, backend, managed_runtime, host_session, native_host_adapter,
  native_navigation, navigation_protocol, canvas_input]

const
  MaxPendingRowRequests* = 256
    ## Bound on the total owned viewport facts per session: the next-turn queue
    ## plus the still-live in-flight facts of an active drain. Far above the
    ## number of lists a UI can show at once, while still bounding ownership.

type
  EventSource* = enum
    ## A genuine user input event, or a backend setter notification that must
    ## never be treated as user input.
    sourceUser, sourceSetter

  DeliveryGate* = proc(): bool {.closure, raises: [].}
    ## Optional host lifecycle guard, checked at each business delivery boundary.

  EventEnvelope* = object
    session*: uint64
    mountGeneration*: uint64
    handle*: NodeHandle
    sequence*: uint64
    observedRevision*: uint64
    source*: EventSource
    event*: Event
    bindingGeneration*: uint64

  RowViewportRequest* = object
    ## One owned viewport fact recorded on the UI thread. It carries identity,
    ## the list source token and the row ranges only: no Node, closure or
    ## platform pointer ever crosses this seam, so only the owning session on
    ## the current mount/source can execute it.
    sessionId*: uint64
    mountGeneration*: uint64
    listHandle*: NodeHandle
    sourceGeneration*: uint64
    first*, finish*: int
    protected*: seq[int]

  RowFact = object
    ## Internal recorded fact. `superseded` marks an in-flight fact that a newer
    ## fact for the same list replaced: it keeps its drain slot (so the active
    ## batch's indices stay valid) but is never executed.
    request: RowViewportRequest
    superseded: bool

  SnapshotViewport = object
    handle: NodeHandle
    nodeId: string
    keys: seq[string]

  BackendSession* = ref object
    runtime: Runtime
    backend: Backend
    preparerToken: uint64
    backendToken: uint64
    host: HostSession
    sessionId: uint64
    mountGeneration: uint64
    lastQueued: uint64
    lastProcessed: uint64
    queue: seq[EventEnvelope]
    canvasClaimed: int
    navigation: NativeNavigation
    when compileOption("threads"): uiThreadId: int
    viewports: seq[SnapshotViewport]
    issues: seq[CapabilityIssue]
    seenIssues: HashSet[string]
    pendingIssueKeys: seq[string]
    acceptedIssueCount: int
    disposed: bool
    faulted: bool
    frozen: bool
    closing: bool
    draining: bool
    pendingRows: seq[RowFact]
    claimedRows: seq[RowFact]
    drainingRows: bool

proc resetNavigation(session: BackendSession) =
  session.navigation.close()
  session.navigation = nil

proc runtime*(session: BackendSession): Runtime = session.runtime
proc sessionId*(session: BackendSession): uint64 = session.sessionId
proc mountGeneration*(session: BackendSession): uint64 = session.mountGeneration
proc queuedEvents*(session: BackendSession): int = session.queue.len
proc disposed*(session: BackendSession): bool = session.disposed
proc closing*(session: BackendSession): bool = session.closing
proc faulted*(session: BackendSession): bool = session.faulted
proc frozen*(session: BackendSession): bool = session.frozen
proc capabilityIssues*(session: BackendSession): seq[CapabilityIssue] =
  ## Public read view: only accepted diagnostics. Physical slots reserved by a
  ## pending prepare are hidden until accept advances acceptedIssueCount; a
  ## materialized prefix copy is an explicit read-only query cost.
  if session == nil: return @[]
  if session.acceptedIssueCount == session.issues.len: return session.issues
  result = newSeq[CapabilityIssue](session.acceptedIssueCount)
  for index in 0..<session.acceptedIssueCount:
    result[index] = session.issues[index]

proc prepareAcceptedIssues(session: BackendSession, issues: seq[CapabilityIssue]) =
  # Stage directly behind the accepted prefix. Only the dedup keys are needed
  # to undo an aborted attempt. Publication changes the visible length only.
  for issue in issues:
    let key = issue.nodeId & "\x1f" & issue.property
    if session.seenIssues.containsOrIncl(key): continue
    session.pendingIssueKeys.add(key)
    session.issues.add(issue)

proc publishAcceptedIssues(session: BackendSession) {.raises:[].} =
  session.acceptedIssueCount = session.issues.len
  session.pendingIssueKeys.setLen(0)

proc discardAcceptedIssues(session: BackendSession) {.raises:[].} =
  session.issues.setLen(session.acceptedIssueCount)
  for key in session.pendingIssueKeys: session.seenIssues.excl(key)
  session.pendingIssueKeys.setLen(0)

proc acceptedEntities*(session: BackendSession): Table[NodeHandle, MountedEntity] =
  ## During reservation the host has not published any entities yet.
  if session.host != nil: result = session.host.materializeAccepted()

proc hasAcceptedEntity(session: BackendSession, handle: NodeHandle): bool =
  session.host != nil and session.host.hasAcceptedEntity(handle)

proc acceptedEntity*(session: BackendSession, handle: NodeHandle): MountedEntity =
  ## Read a single published entity without materializing the accepted table.
  if session.host != nil: result = session.host.acceptedEntity(handle)

proc workspaceInputEligible*(session:BackendSession,handle:NodeHandle,
                             observedRevision=high(uint64)):bool =
  ## Use only the published logical parent chain: popup and row HWND parents
  ## may differ, and visible descendants can have their own WS_VISIBLE bit.
  if session==nil:return false
  if cfGalleryWorkspace notin session.backend.capabilities.controls:return true
  var id=handle
  var entity=session.acceptedEntity(id)
  for _ in 0..MaxDepth:
    if entity.handle!=id or id==NoHandle:return false
    let piece=entity.workspacePiece
    let parent=entity.parent
    if parent==NoHandle:return piece.isNone
    entity=session.acceptedEntity(parent)
    if piece.isSome and piece.get.part==WorkspacePart.body:
      let model=entity.workspaceMeta
      if model.isNone or not model.get.layout.workspaceVisible(piece.get.id):return false
      for i,panel in model.get.panels:
        if panel.id==piece.get.id:
          if i<entity.workspaceHides.len and entity.workspaceHides[i]>observedRevision:return false
          break
    id=parent
  false

proc handleFor*(session: BackendSession, nodeId: string): NodeHandle =
  if session.host != nil:
    result = session.host.acceptedHandle(nodeId)
    if result != NoHandle: return
  fail("session has no entity for node: " & nodeId)

proc acceptViewports(session: BackendSession, delta: HostAcceptedDelta) {.raises: [].} =
  # A replaced ancestor can give a surviving list a new handle. Retire a
  # missing list only after acceptance, without rebuilding any entity maps.
  if delta.removals.len == 0: return
  for i in countdown(session.viewports.high, 0):
    if session.viewports[i].handle notin delta.removals: continue
    var replacement = NoHandle
    for entity in delta.upserts:
      if entity.kind == virtualList and entity.nodeId == session.viewports[i].nodeId:
        replacement = entity.handle
        break
    if replacement == NoHandle: session.viewports.del(i)
    else: session.viewports[i].handle = replacement

proc restoreViewports(session: BackendSession, candidate: Runtime) =
  ## Preparer: after a list source changes, remount the tracked viewport by
  ## stable item key. Old row numbers are never rebound to new items. Only a
  ## list that is no longer mounted in this candidate is skipped; row-build,
  ## validation and materialize errors propagate so the candidate is rejected.
  for viewport in session.viewports:
    let nodeId = viewport.nodeId
    var target: MountedNode
    try:
      target = candidate.find(nodeId)
    except UiError:
      continue
    if target == nil: continue
    let source = target.node.listSource
    if source == nil or source.len == 0: continue
    var active: seq[int]
    for key in viewport.keys:
      let index = source.itemIndexInternal(key)
      if index >= 0: active.add(index)
    if active.len > 0:
      candidate.stageRowsInternal(nodeId, 0, 0, active)

proc attachBackendImpl(runtime: Runtime, backend: Backend, host: HostContext,
                       mode: CapabilityMode,
                       onReserved: proc(s: BackendSession) {.closure, raises: [].}): BackendSession =
  ## Validate hooks, host and capabilities before any visible backend apply,
  ## then claim resources and install the committer and viewport preparer.
  ## Cleanup only removes this call's hooks and disposes its own Backend;
  ## occupied instances are rejected without touching their resources. If a
  ## scope refuses hook cleanup, retain the Backend referenced by that hook
  ## and report the cleanup failure together with the primary install error.
  if runtime == nil: fail("attachBackend requires a runtime")
  if runtime.committerOwner != 0:
    fail("committer already installed; unload the existing session first")
  if runtime.installingUpdate: fail("cannot attach backend during update")
  if backend == nil or backend.prepare == nil or backend.apply == nil or
      backend.discardPrepared == nil or backend.restore == nil or
      backend.dispose == nil:
    fail("backend contract is incomplete")
  if host.sessionId == 0: fail("host session id must be non-zero")
  if classify(host.scale) in {fcNan, fcInf, fcNegInf} or host.scale <= 0:
    fail("host scale must be finite and positive")
  if classify(host.contentWidth) in {fcNan, fcInf, fcNegInf} or host.contentWidth <= 0 or
      classify(host.contentHeight) in {fcNan, fcInf, fcNegInf} or host.contentHeight <= 0:
    fail("host content size must be finite and positive")
  # Reject unsupported initial state before reserving the backend. Subsequent
  # snapshot commits normalize strictly and use the same typed capability gate.
  let session = BackendSession(runtime: runtime, backend: backend,
    sessionId: host.sessionId, mountGeneration: host.mountGeneration)
  when compileOption("threads"): session.uiThreadId = getThreadId()
  session.issues = if runtime.managed: runtime.useNativePolicy(backend.capabilities, mode)
                   else: checkCapabilities(runtime.snapshot.root, backend.capabilities, mode)
  for issue in session.issues: session.seenIssues.incl(issue.nodeId & "\x1f" & issue.property)
  session.acceptedIssueCount = session.issues.len
  session.backendToken = backend.reserveSession()
  var hostOwner: uint64
  try:
    # Metadata observer only: exact reservation is established and protected by
    # this same installation/cleanup path before any native rebind or prepare.
    if onReserved != nil: onReserved(session)
    # Tell the host its identity before the first prepare, inside this lease.
    if backend.rebind != nil:
      backend.rebind(session.sessionId, session.mountGeneration)
    let consumer = nativeHostConsumer(backend, session.sessionId, mode = mode,
      restoreInitial = runtime.managed,
      onAccepted = proc(delta: HostAcceptedDelta) {.raises: [].} =
        if session.viewports.len != 0: session.acceptViewports(delta),
      onRecover = proc() =
        session.frozen = true
        inc session.mountGeneration
        session.resetNavigation()
        session.queue.setLen(0)
        session.lastQueued = 0
        session.lastProcessed = 0
        session.pendingRows.setLen(0)
        session.claimedRows.setLen(0)
        if backend.rebind != nil: backend.rebind(session.sessionId, session.mountGeneration)
        session.frozen = false,
      onFault = proc(reason: string) {.raises: [].} =
        session.faulted = true
        session.frozen = true
        session.pendingRows.setLen(0)
        session.claimedRows.setLen(0)
        # A snapshot driver's first mount has no published host to freeze.
        if session.host != nil or (runtime.managed and runtime.installingUpdate):
          runtime.freezeEvents("native restore failed: " & reason))
    consumer.prepareAcceptedMetadata = proc(issues: seq[CapabilityIssue]) =
      session.prepareAcceptedIssues(issues)
    consumer.acceptAcceptedMetadata = proc() {.raises: [].} =
      session.publishAcceptedIssues()
    consumer.discardAcceptedMetadata = proc() {.raises: [].} =
      session.discardAcceptedIssues()
    session.host = attachHostSession(runtime, consumer, nativeStrict)
    hostOwner = runtime.committerOwner
    if not runtime.managed:
      session.preparerToken = runtime.installPreparer(
        proc(candidate: Runtime) = session.restoreViewports(candidate))
  except Exception as primary:
    # A snapshot driver's preparer may fail after the host is already live.
    # Scope exit can throw after clearing the hook. Retain the backend only
    # when the exact owner is still installed, for a later disposal retry.
    if session.host != nil:
      try: session.host.close()
      except Exception as secondary:
        primary.msg.add("; clearCommitter failed: " & secondary.msg)
    if hostOwner != 0 and runtime.committerOwner == hostOwner:
      primary.msg.add("; backend retained: session hook is still installed")
    elif backend.ownsSession(session.backendToken):
      try:
        backend.dispose()
        backend.releaseSession(session.backendToken)
      except Exception as secondary:
        primary.msg.add("; backend dispose failed: " & secondary.msg)
    raise primary
  session

proc ownsBackend*(session: BackendSession, backend: Backend): bool {.raises: [].} =
  session != nil and backend != nil and not session.disposed and
    session.backend == backend and backend.ownsSession(session.backendToken)

proc attachBackend*(runtime: Runtime, backend: Backend, host: HostContext,
                    mode = compatible): BackendSession =
  attachBackendImpl(runtime, backend, host, mode, nil)

proc attachBackendObserved*(runtime: Runtime, backend: Backend, host: HostContext,
                            mode: CapabilityMode,
                            onReserved: proc(s: BackendSession) {.closure, raises: [].}): BackendSession =
  attachBackendImpl(runtime, backend, host, mode, onReserved)

proc requestClose*(session: BackendSession) =
  ## Intent only: invalidate queued/captured event eligibility immediately.
  ## In-flight candidate acceptance/abort and actual lease disposal remain
  ## with their existing coordinators; no business or native callback runs.
  if session == nil or session.disposed: return
  session.closing = true
  session.resetNavigation()
  session.queue.setLen(0)
  session.lastQueued = 0
  session.lastProcessed = 0
  session.pendingRows.setLen(0)
  session.claimedRows.setLen(0)

proc dispose*(session: BackendSession) =
  ## Teardown. A request made while a Runtime update/commit is in progress is
  ## rejected with a catchable `UiError`, so the host can retry on a safe tick
  ## instead of losing the close request silently. Once teardown starts the
  ## session is event-ineligible: the queue is invalidated and
  ## enqueue/drain/requestRows stop touching business state. Only hooks this
  ## session installed are removed, and a throwing backend dispose leaves the
  ## session retryable (it is not marked disposed).
  if session == nil or session.disposed: return
  if session.runtime != nil and session.runtime.installingUpdate:
    fail("cannot dispose backend session during a runtime update; retry on a safe tick")
  session.requestClose()
  if session.host != nil: session.host.close()
  if session.preparerToken != 0:
    session.runtime.clearPreparer(session.preparerToken)
    session.preparerToken = 0
  if session.backend != nil and session.backend.dispose != nil and
      session.backend.ownsSession(session.backendToken):
    session.backend.dispose()
    session.backend.releaseSession(session.backendToken)
  session.viewports.setLen(0)
  session.disposed = true

proc canvasFacts(values: openArray[EventEnvelope]): int =
  for value in values:
    if value.event.kind == EventKind.canvasInput: inc result

proc enqueue*(session: BackendSession, envelope: EventEnvelope): bool =
  ## Queue a genuine user event. Backend setter notifications are suppressed at
  ## the source. Wrong session/generation, dead handles, future revisions and
  ## non-monotonic or already processed sequences are rejected; an old observed
  ## revision alone is not a reason to reject.
  if session == nil or session.disposed or session.faulted or session.closing:
    return false
  if envelope.source == sourceSetter or envelope.event.kind == EventKind.back: return false
  if envelope.session != session.sessionId: return false
  if envelope.mountGeneration != session.mountGeneration: return false
  if envelope.observedRevision > session.runtime.acceptedRevision: return false
  if envelope.sequence <= session.lastQueued: return false
  if not session.hasAcceptedEntity(envelope.handle): return false
  if not session.workspaceInputEligible(envelope.handle,envelope.observedRevision):return false
  if session.backend.bindingValid != nil and
      not session.backend.bindingValid(envelope.handle, envelope.bindingGeneration):
    return false
  if envelope.event.kind == EventKind.canvasInput and session.queue.len > 0:
    let previous = session.queue[^1]
    if previous.event.kind == EventKind.canvasInput and previous.handle == envelope.handle and
        previous.bindingGeneration == envelope.bindingGeneration:
      let merged = mergeCanvasMovesInternal(previous.event.canvas, envelope.event.canvas)
      if merged.isSome:
        var latest = envelope
        latest.event.canvas = merged.get
        session.queue[^1] = latest
        session.lastQueued = envelope.sequence
        return true
  if envelope.event.kind == EventKind.canvasInput and
      session.canvasClaimed + canvasFacts(session.queue) >= MaxCanvasPointerEvents:
    fail("Canvas native input queue capacity exceeded")
  session.lastQueued = envelope.sequence
  session.queue.add(envelope)
  true

proc faultBackendEffects*(session: BackendSession, backend: Backend, reason: string) =
  ## Ordinary Nim boundary for an owned backend's asynchronous native failure.
  if session == nil or not session.ownsBackend(backend): fail("foreign backend effect failure")
  session.faulted = true
  session.pendingRows.setLen(0)
  session.claimedRows.setLen(0)
  session.runtime.freezeEvents(reason)

proc eventEligible(session: BackendSession): bool =
  ## Single eligibility predicate, re-checked before every queued event. A
  ## teardown that starts mid-drain (even at a safe post-scope boundary) makes
  ## the remaining captured batch ineligible instead of leaking it to business.
  not session.disposed and not session.faulted and not session.frozen and
    not session.closing

proc navigationContext(session: BackendSession, handle: NodeHandle,
    binding: uint64,observedRevision:uint64): Option[NavigationContext] =
  if not session.hasAcceptedEntity(handle) or not session.workspaceInputEligible(handle,observedRevision): return
  let entity = session.acceptedEntity(handle)
  if entity.kind != NodeKind.navigation or entity.navigation.isNone: return
  # Navigation has no unbound legacy delivery mode. A backend that implements
  # it must attest the current native binding, including before each callback.
  if session.backend.bindingValid == nil or
      not session.backend.bindingValid(handle, binding): return
  result = some(NavigationContext(sessionId: session.sessionId,
    mountGeneration: session.mountGeneration, handle: uint64(handle),
    bindingGeneration: binding, acceptedRevision: session.runtime.acceptedRevision,
    navigation: entity.navigation.get))

proc dropNavigationEvents(session: BackendSession, handle: uint64,
    requestId = 0'u64) =
  var index = session.queue.len
  while index > 0:
    dec index
    let envelope = session.queue[index]
    if envelope.event.kind == EventKind.back and uint64(envelope.handle) == handle and
        (requestId == 0 or envelope.event.navigationRequestId == requestId):
      session.queue.delete(index)

proc pruneNavigation(session: BackendSession) =
  # Ordinary boundary only: no callbacks or allocations during publication.
  for fact in session.navigation.facts():
    let context = session.navigationContext(NodeHandle(fact.handle), fact.bindingGeneration,fact.observedRevision)
    if context.isNone or fact.backFactReason(context.get, MaxNodes).len != 0:
      session.navigation.retire(fact.handle)
      session.dropNavigationEvents(fact.handle)

proc pendingNavigation*(session: BackendSession): int =
  if session == nil: 0 else: session.navigation.pending

proc queueNavigation*(session: BackendSession, fact: NavigationBackFact): bool =
  ## Capture only; confirm is appended to the same ordered event stream as
  ## clicks/input. A successful capture is not accepted navigation or a pop.
  if session == nil or not session.eventEligible: return false
  when compileOption("threads"):
    if session.uiThreadId != getThreadId(): return false
  if executionRuntimeIdentity() != 0 and
      executionRuntimeIdentity() != session.runtime.runtimeIdentity: return false
  if session.runtime.eventsFrozen: return false
  if fact.sequence <= session.lastQueued: return false
  let context = session.navigationContext(NodeHandle(fact.handle), fact.bindingGeneration,fact.observedRevision)
  if context.isNone or fact.backFactReason(context.get, MaxNodes).len != 0: return false
  session.pruneNavigation()
  if session.navigation == nil:
    session.navigation = newNativeNavigation(session.sessionId, session.mountGeneration)
  if not session.navigation.record(context.get, fact): return false
  session.lastQueued = fact.sequence
  if fact.phase == NavigationBackPhase.cancel:
    # Cancelled ready requests must release their queued envelopes too. Without
    # this, repeated confirm/cancel bypasses the bounded pending-fact ledger.
    session.dropNavigationEvents(fact.handle, fact.requestId)
  if fact.phase == NavigationBackPhase.confirm:
    session.queue.add(EventEnvelope(session: fact.sessionId,
      mountGeneration: fact.mountGeneration, handle: NodeHandle(fact.handle),
      sequence: fact.sequence, observedRevision: fact.observedRevision,
      bindingGeneration: fact.bindingGeneration, source: sourceUser,
      event: Event(kind: EventKind.back, navigationRequestId: fact.requestId)))
  true

proc settleEvent(session: BackendSession, envelope: EventEnvelope,workspaceRejected=false) =
  ## UI metadata effect: settle the latest accepted props for a live entity
  ## after the Runtime scope has fully returned. Never reads business/DB,
  ## renders or installs hooks. A settlement failure faults and freezes.
  if session.backend.settle == nil: return
  if not session.eventEligible: return
  if envelope.mountGeneration != session.mountGeneration: return
  if not session.hasAcceptedEntity(envelope.handle): return
  if session.backend.bindingValid != nil and
      not session.backend.bindingValid(envelope.handle, envelope.bindingGeneration):
    return
  let settlement = EventSettlement(
    sessionId: session.sessionId,
    mountGeneration: session.mountGeneration,
    bindingGeneration: envelope.bindingGeneration,
    sequence: envelope.sequence,
    revision: session.runtime.acceptedRevision,
    handle: envelope.handle,workspaceRejected:workspaceRejected,
    props: session.acceptedEntity(envelope.handle).props)
  try:
    session.backend.settle(settlement)
  except CatchableError as error:
    session.faulted = true
    session.runtime.freezeEvents("backend settle failed: " & error.msg)
    session.runtime.diagnostic("settle", "error",
      %*{"handle": $envelope.handle, "message": error.msg})

proc process(session: BackendSession, envelope: EventEnvelope) =
  ## Revalidate against the live accepted state immediately before running the
  ## callback. A failed dispatch leaves the old accepted tree and never
  ## re-executes the business closure. The eligibility guard runs before any
  ## sequence or Runtime access. Every handled event on a live entity settles
  ## the latest accepted props, including disabled/no-handler/no-op cases.
  if not session.eventEligible: return
  if envelope.session != session.sessionId: return
  if envelope.mountGeneration != session.mountGeneration: return
  if envelope.sequence <= session.lastProcessed: return
  session.lastProcessed = envelope.sequence
  if not session.hasAcceptedEntity(envelope.handle): return
  let entity = session.acceptedEntity(envelope.handle)
  if session.backend.bindingValid != nil and
      not session.backend.bindingValid(envelope.handle, envelope.bindingGeneration):
    return
  if not session.workspaceInputEligible(envelope.handle,envelope.observedRevision):
    session.settleEvent(envelope,workspaceRejected=true)
    return
  if envelope.event.kind == EventKind.back:
    # Claim by exact request id preserves ordering with ordinary events. A
    # cancelled, stale or consumed fact cannot dispatch the business callback.
    let fact = session.navigation.claim(envelope.event.navigationRequestId)
    if fact.isNone: return
    let context = session.navigationContext(envelope.handle,envelope.bindingGeneration,envelope.observedRevision)
    if context.isNone or fact.get.backFactReason(context.get, MaxNodes).len != 0: return
  var node: Node
  try:
    node = session.runtime.acceptedNodeInternal(entity.nodeId)
  except UiError:
    return
  var event = envelope.event
  if event.kind == EventKind.canvasInput and event.canvas.needsProjectionInternal:
    if session.backend.projectCanvasInput == nil: fail("Canvas native input projector is unavailable")
    let projected = session.backend.projectCanvasInput(envelope.handle, event.canvas.sourceInternal)
    if projected.isNone:
      session.settleEvent(envelope)
      return
    event.canvas = projected.get
  if not node.disabled and node.handler(event.kind) != nil:
    try:
      discard session.runtime.dispatch(entity.nodeId, event)
    except CatchableError:
      discard
  session.settleEvent(envelope)

proc drainEvents*(session: BackendSession, canDeliver: DeliveryGate = nil) =
  ## Explicit host drain. A commit in progress (or a reentrant drain) returns
  ## without touching the queue or its sequence bookkeeping, so genuine user
  ## events queued during apply survive for a drain after publication. The
  ## committer never dispatches queued events before publication.
  if session == nil or not session.eventEligible: return
  if session.draining: return
  if session.runtime != nil and session.runtime.installingUpdate: return
  session.pruneNavigation()
  session.draining = true
  try:
    let pending = session.queue
    session.queue = @[]
    session.canvasClaimed = canvasFacts(pending)
    for index, envelope in pending:
      if not session.eventEligible: return
      if canDeliver != nil and not canDeliver():
        # Preserve order ahead of events captured during this drain. Closing
        # still invalidates the batch through eventEligible above.
        session.queue = pending[index .. ^1] & session.queue
        return
      try:
        session.process(envelope)
        session.pruneNavigation()
      finally:
        if envelope.event.kind == EventKind.canvasInput: dec session.canvasClaimed
  finally:
    session.canvasClaimed = 0
    session.draining = false

proc applyRowViewport(session: BackendSession, entity: MountedEntity,
                      source: ListSource, first, finish: int,
                      protected: seq[int], collectRows: bool): seq[MountedNode] =
  ## Single materialization seam: stage the viewport through the Runtime commit
  ## gate, then replace the tracked viewport only after the candidate published.
  if collectRows:
    result = session.runtime.materialize(entity.nodeId, first, finish, protected)
  else:
    session.runtime.stageRowsInternal(entity.nodeId, first, finish, protected)
  # Managed runtimes already own their row bindings and viewport keys.
  if session.preparerToken == 0 or session.runtime.preparerOwner != session.preparerToken: return
  var keys: seq[string]
  for index in first..<finish: keys.add(source.itemKey(index))
  for index in protected:
    if index >= 0 and index < source.len: keys.add(source.itemKey(index))
  for viewport in session.viewports.mitems:
    if viewport.handle == entity.handle:
      viewport.keys = move(keys)
      return
  session.viewports.add(SnapshotViewport(handle: entity.handle, nodeId: entity.nodeId, keys: move(keys)))

proc liveRowSource(session: BackendSession, listHandle: NodeHandle,
                   entity: var MountedEntity): ListSource =
  ## Accepted-only list lookup. Returns nil when the handle is gone, is no
  ## longer a virtual list, or its node has disappeared from the accepted tree.
  ## Never materializes rows and never consults a candidate.
  entity = session.acceptedEntity(listHandle)
  if entity.handle == NoHandle or entity.kind != virtualList: return nil
  try:
    result = session.runtime.acceptedNodeInternal(entity.nodeId).listSource
  except CatchableError:
    return nil

proc rangeValid(source: ListSource, first, finish: int,
                protected: seq[int]): bool =
  if source == nil: return false
  if first < 0 or finish < first or finish > source.len: return false
  for index in protected:
    if index < 0 or index >= source.len: return false
  true

proc liveRowFacts(session: BackendSession): int =
  ## Total owned facts: the next-turn queue plus the still-live in-flight facts
  ## of an active drain. This is the quantity `MaxPendingRowRequests` bounds.
  result = session.pendingRows.len
  for fact in session.claimedRows:
    if not fact.superseded: inc result

proc offerRowRequest(session: BackendSession, request: RowViewportRequest): bool =
  ## Bounded insertion with in-flight reservations. A newer fact for a list
  ## replaces its queued fact, or retires its in-flight fact: either way the
  ## total live fact count does not grow, so newest-wins never costs capacity.
  ## A new list is refused with `false` once the total would pass
  ## `MaxPendingRowRequests`; an already accepted fact is never evicted later
  ## for capacity reasons.
  let owned = RowViewportRequest(sessionId: request.sessionId,
    mountGeneration: request.mountGeneration, listHandle: request.listHandle,
    sourceGeneration: request.sourceGeneration, first: request.first,
    finish: request.finish, protected: @(request.protected))
  for index in 0 ..< session.pendingRows.len:
    if session.pendingRows[index].request.listHandle == request.listHandle:
      session.pendingRows[index] = RowFact(request: owned)
      return true
  for index in 0 ..< session.claimedRows.len:
    if not session.claimedRows[index].superseded and
        session.claimedRows[index].request.listHandle == request.listHandle:
      session.claimedRows[index].superseded = true
      session.pendingRows.add(RowFact(request: owned))
      return true
  if session.liveRowFacts() >= MaxPendingRowRequests: return false
  session.pendingRows.add(RowFact(request: owned))
  true

proc requestRows*(session: BackendSession, listHandle: NodeHandle,
                  sourceGeneration: uint64, first, finish: int,
                  protected: seq[int] = @[]): seq[MountedNode] =
  ## Explicit synchronous viewport request. Unchanged contract: it materializes
  ## immediately and the tracked viewport is replaced only after a successful
  ## commit, so a rejected request cannot corrupt visible tracking. New platform
  ## factories use `queueRows`/`drainRowRequests` instead.
  if session == nil or session.disposed: fail("session is disposed")
  if session.closing: fail("session is closing")
  if session.faulted: fail("session is faulted")
  var entity: MountedEntity
  let source = session.liveRowSource(listHandle, entity)
  if entity.handle == NoHandle:
    fail("unknown list handle: " & $listHandle)
  if entity.kind != virtualList:
    fail("handle is not a virtual list: " & entity.nodeId)
  if source == nil: fail("list has no source")
  if source.generation != sourceGeneration:
    fail("obsolete list source generation")
  result = session.applyRowViewport(entity, source, first, finish, protected, true)

proc queueRows*(session: BackendSession, request: RowViewportRequest): bool =
  ## UI-thread fact recording for the next safe turn. Never renders, materializes
  ## or commits. Wrong session/mount, dead or non-list handles, obsolete sources
  ## and out-of-range viewports are refused synchronously so nothing invalid is
  ## ever retained. The newest request per list replaces the older viewport.
  ## A `false` result is observable backpressure: the caller may re-queue the
  ## same fact on a later turn. A `true` result is never revoked while the
  ## session is usable: the fact is executed, replaced by a newer fact for that
  ## same list, or dropped together with the whole queue when an unrecoverable
  ## `Defect` escapes a row build and faults the session (see
  ## `drainRowRequests`).
  if session == nil or not session.eventEligible: return false
  if request.sessionId != session.sessionId: return false
  if request.mountGeneration != session.mountGeneration: return false
  var entity: MountedEntity
  let source = session.liveRowSource(request.listHandle, entity)
  if source == nil: return false
  if source.generation != request.sourceGeneration: return false
  if not rangeValid(source, request.first, request.finish, request.protected):
    return false
  session.offerRowRequest(request)

proc pendingRowRequests*(session: BackendSession): int =
  ## Recorded but not yet executed facts, including the in-flight facts of an
  ## active drain (so a reentrant read during a drain sees the reservations).
  if session == nil: 0 else: session.liveRowFacts()

proc rowRequestLive(session: BackendSession, request: RowViewportRequest,
                    entity: var MountedEntity, source: var ListSource): bool =
  ## Re-validate every temporal fact immediately before executing a recorded
  ## fact: eligibility, owning session, mount, accepted list survival, source
  ## token and ranges. A stale request is dropped, never executed.
  if not session.eventEligible: return false
  if request.sessionId != session.sessionId: return false
  if request.mountGeneration != session.mountGeneration: return false
  source = session.liveRowSource(request.listHandle, entity)
  if source == nil: return false
  if source.generation != request.sourceGeneration: return false
  rangeValid(source, request.first, request.finish, request.protected)

proc drainRowRequests*(session: BackendSession, canDeliver: DeliveryGate = nil): int =
  ## Execute recorded viewports on an ordinary safe UI turn and return how many
  ## were consumed. A commit/install in progress or a reentrant drain executes
  ## nothing and keeps every request for a later turn; requests queued while the
  ## batch is being processed are left to the next turn instead of spinning.
  ##
  ## The whole batch stays owned by the session while it runs (`claimedRows`),
  ## so it still counts against the `MaxPendingRowRequests` bound and a newer
  ## fact for a list can retire its in-flight fact instead of racing it. A
  ## rejected row build propagates as `UiError` (accepted state and tracked
  ## viewport stay as they were); the failed fact is dropped and never retried,
  ## and every unattempted fact returns to the queue for a later turn. Returning
  ## a fact therefore never loses it: no capacity is reclaimed during the drain,
  ## so re-queueing cannot overflow.
  ##
  ## A non-catchable `Defect` from a row build is different: it leaves the
  ## Runtime's attempt scope unusable, so no recorded fact could ever execute
  ## again. The session is then marked `faulted` and its recorded facts are
  ## dropped instead of being retained as dead reservations. That path is kept
  ## allocation-free on purpose: growing a queue while a Defect unwinds crashes
  ## the Windows debug build (D-W1, 0xC0000005 in `newSeqPayloadUninit`).
  if session == nil or not session.eventEligible: return 0
  if session.drainingRows: return 0
  if session.runtime != nil and session.runtime.installingUpdate: return 0
  if session.pendingRows.len == 0: return 0
  session.claimedRows = session.pendingRows
  session.pendingRows = @[]
  session.drainingRows = true
  var claimedIndex = 0
  try:
    while claimedIndex < session.claimedRows.len:
      if canDeliver != nil and not canDeliver():
        for remaining in claimedIndex ..< session.claimedRows.len:
          let kept = session.claimedRows[remaining]
          if not kept.superseded: session.pendingRows.add(kept)
        session.claimedRows.setLen(0)
        return
      let fact = session.claimedRows[claimedIndex]
      inc claimedIndex
      # A newer fact for this list arrived during the drain; its slot is retired
      # and the newer fact runs on the next turn.
      if fact.superseded: continue
      var entity: MountedEntity
      var source: ListSource
      if not session.rowRequestLive(fact.request, entity, source): continue
      try:
        discard session.applyRowViewport(entity, source, fact.request.first,
          fact.request.finish, fact.request.protected, false)
        inc result
      except CatchableError:
        # Keep every unattempted fact (superseded ones already have a newer
        # replacement queued) and surface the failure; the failed fact itself is
        # dropped so it is never retried in a loop.
        for remaining in claimedIndex ..< session.claimedRows.len:
          let kept = session.claimedRows[remaining]
          if not kept.superseded: session.pendingRows.add(kept)
        session.claimedRows.setLen(0)
        raise
    session.claimedRows.setLen(0)
  except Defect:
    # Unrecoverable attempt scope: drop the facts, do not allocate, and let the
    # Defect surface unchanged to the caller.
    session.faulted = true
    session.pendingRows.setLen(0)
    session.claimedRows.setLen(0)
    raise
  finally:
    session.drainingRows = false
