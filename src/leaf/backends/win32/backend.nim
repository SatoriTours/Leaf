## Owned Unicode controls, incremental updates and native event capture.
import std/[tables, options, algorithm, widestrs, sets, sequtils, strutils, math]
import ../../[core, styles, backend, backend_session, native_layout, native_edit, native_measure_cache,
  height_index, native_list_layout, native_theme, graphics, canvas_input, overlay_protocol,
  select_protocol, popover_protocol, scroll_area_protocol, radio_group_protocol]
import ./[api, calls, host, capabilities, measure, control_ids, list_host, row_pool,
  resource_owner, navigation_input, skin, canvas, layout_state, visible_layout, container_bars, focus_ring, accessibility,
  live_provider, overlay_host, select_host, select_provider, popover_host, scroll_area_host, gallery_media, gallery_actions, gallery_tabs, gallery_data, gallery_richedit, gallery_carousel, gallery_speech]
import ../../ui/[fields, theme, gallery_tokens, tokens, avatar, icons]
import ../../overlay_geometry


proc carouselPointerWindow(pt:POINT):HWND {.stdcall,dynlib:"user32.dll",importc:"WindowFromPoint",raises:[].}
proc speechNameChanged(event:DWORD,window:HWND,idObject,idChild:int32) {.stdcall,dynlib:"user32.dll",importc:"NotifyWinEvent",raises:[].}
proc chartSystemColor(i:int32):DWORD {.stdcall,dynlib:"user32.dll",importc:"GetSysColor",raises:[].}

type
  ContainerScrollError* = object of UiError
    retryable*: bool # No native write, or a verified successful geometry replay.
    axis*: string # "horizontal" or "vertical"
    failure*: BarFailure # which post-condition could not be claimed
    written*: tuple[nMin, nMax: int32, nPage: uint32, nPos: int32]
    detail*: string # human-readable observation, never the base message
  ContainerViewport = tuple[size: DipSize, dpi: int]
  Win32Diagnostics* = object
    creates*, destroys*, setTexts*, measures*, layouts*, callbackErrors*: uint64
    when defined(leafProtocolProbes):
      navigationPreflights*, standardUiPreflights*, overlayPreflights*: uint64
      revisionOnlyBatches*, turnOrderVisits*, turnWorkVisits*, commandEditorVisits*: uint64
    liveWindows*, liveFonts*, liveSubclasses*, liveRoots*: int
    liveOverlays*, overlayShows*, overlayDismissRequests*: int
    liveCarouselHosts*,liveSpeechTimers*,liveSpeechSessions*:int
    liveSelects*, selectShows*, selectRepositions*, selectRequests*: int
    selectCommits*, selectCloses*, selectGateDrops*: int
    livePopovers*, popoverShows*, popoverRepositions*, popoverRequests*: int
    popoverCloses*, popoverGateDrops*, popoverRejects*: int
    listViewports*, liveRows*, parkedRows*, reusedRows*, scrollTicks*: int
  OverlayPlan* = object
    ## Fully prepared per-level geometry. `width`/`height` are the validated
    ## client size in DIP; the pixel placement is filled in during apply so the
    ## publish step performs no arithmetic that could fail.
    open*: bool
    width*, height*: float64
      ## width is the final client width (work area already applied) and height
      ## is the content measured AT that width; nothing downstream re-clamps.
    x*, y*, widthPx*, heightPx*: int32
    scrimRect*: tuple[left, top, right, bottom: int32]
    placed*: bool
    scrollX*, rangeX*, contentW*: float64
      ## Horizontal twin of the vertical scroll fields; both come from the one
      ## pure geometry candidate (`overlay_geometry`).
    barFault*: bool
      ## A bar step failed: the level keeps its accepted plan, the bar keeps its
      ## previous receipts, and the next tick retries instead of pretending the
      ## bar is published.
    geom*: OverlayGeometry
      ## The accepted candidate: viewport, ranges, offsets and bar rectangles.
    contentRects*: Table[NodeHandle, DipRect]
      ## Content-space rect per control, used for focus-into-view math.
    scrollY*, rangeY*, contentH*: float64
      ## Vertical content scroll of this level: natural content height, the
      ## clamped offset and the maximum offset. Zero range means no scrolling.

  ControlWork = enum
    canvasOwner, canvasService, capturedPointer, workspaceEditor, editorReset,
    livePublish, carouselOwner, radioOwner, radioOption, canvasPresent
  NativeControl = ref object
    window: HWND
    cookie: uint
    commandId: uint16
    parentWindow: HWND
    entity: MountedEntity
    editor: EditorState
    armed, subclassed, viewport, fresh: bool
    staged: bool
      ## prepared view still owned by a borrow group (non-owning stage)
    handle: NodeHandle
    entry: ResEntry
      ## stable per-window authority shared with the owning resource group
    bindingToken: uint64
      ## stable key into the backend's typed binding store
    owner: Win32Backend
      ## owner back-pointer for the irreversible NCDESTROY completion
    setterDepth: int
    binding: uint64
    canvas: CanvasSurface
    live: LiveProvider
    pointerMachine: CanvasPointerMachine
    pointerOwner: Option[CanvasBindingId]
    lastPointer: PointerSample
    trackingMouse: bool
    acceptedNavigation: Option[HostNavigationProps]
    backEnabled: bool
    tip: NativeTip
    tipTracking,tipHover,tipFocus,tipDismissed:bool
    toastTimer:UINT_PTR
    toastGeneration:uint64
    toastGate:ToastCloseGate
    commandScrollQuery:string
    carouselHost:CarouselTimerHost
    speechTimer:CarouselTimerHost
    speech:OwnedSpeech
    carouselFailed:bool
    carouselGate:CarouselGate
    dataView:DataView
    appliedDocument:Option[DocumentSnapshot]
    richFormat:RichFormat
    documentTheme:NativeTheme
    documentContrast:bool
    documentSelectionSequence:uint64
    pendingDocumentSelection:bool
    turnOrder: int
    canvasRepaint: bool
    workspaceEditRevision,workspaceRejectedThrough,workspacePointerRevision:uint64
    dataJumpSerial:uint64
    dividerDragging:bool
    sliderObserved: uint64
    sliderProposed: int
    radioFocusGuard: bool
      ## Set only while USER32's own radio focus handling runs: its automatic
      ## check must never become a selection request.
    mediaSize: tuple[width,height:int]
    mediaPixels: Option[GalleryImagePixels]
    appliedPosition: Option[tuple[x, y, width, height: int]]
    pendingReflowPaint: bool
    refreshingEditPaint: bool
    appliedContainer: ContainerFrame
    uncertainBars: set[bool] ## A write may have succeeded even when its readback failed.
    appliedClip: Option[PixelBox]
    appliedParts: seq[PixelBox]
    appliedVisible: Option[bool]
    capture: proc(control: NativeControl, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.closure.}
  OwnedSpeech = ref object
    session:SpeechSession
    port:ptr NativeSpeech
    pending:Option[SpeechAction]
    requestedRevision,originRevision,permissionSerial:uint64
    nonce:uint
    ready,expired,forced,faulty,dirty,statusDue,opening,closing:bool
    painted:string
  CarouselTimerHost = ref object
    speech:bool
    entry:ResEntry
    root:NativeControl
    wake:HWND
    alarm:CarouselAlarm

  WorkspaceDrag = ref object
    root,grip:NativeControl
    previousFocus,top:HWND
    previousControl,status:NativeControl
    labels:Table[string,string]
    binding,geometry:uint64
    dpi:UINT
    start:POINT
    size:tuple[w,h:int32]
    plan:WorkspacePlan
    moved:bool
    caption:string

  PreparedWork = enum fullWork, revisionWork, visualWork
  Win32Backend* = ref object
    host: Win32Host
    theme, initialTheme, preparedTheme: NativeTheme
    renderer: CanvasRenderer
    focusAdornment: FocusRing
    annotations: NativeAnnotations
    liveContext: LiveContext
    selectContext: SelectContext
      ## Dedicated select provider context; owns no window of its own.
    preparedFields: Table[NodeHandle,FieldAssociation]
    scrollableClass: string
    preparedPassiveScrolls: HashSet[NodeHandle]
    deferredScrollableTabs: HashSet[NodeHandle]
    calls: Win32Calls
    owner: DWORD
    lease: HostBackendLease
    protocol: Backend
    session: BackendSession
    closed, rebound, bound, dirty, fontDirty: bool
    preparedWork: PreparedWork
    preparedCanvas: bool
    canvasesNeedAllPresent: bool
    retiredMeasures: seq[NativeMeasure]
    depth: int
    measurement: NativeMeasure
    richModule:pointer
    when defined(leafProtocolProbes):
      holdTextViewSync:bool
      beforeTextViewFormat:proc(window:HWND,published:bool) {.closure.}
    fontEpoch: uint64
      ## Advances only after the fresh font is installed on native controls.
    controls: Table[NodeHandle, NativeControl]
    windowControls: Table[HWND, NativeControl]
    commandEditors: HashSet[NodeHandle]
    turnWork: array[ControlWork, HashSet[NodeHandle]]
    turnOrderDirty: bool
    prepared: Table[NodeHandle, NativeControl]
    preparedModels: Table[NodeHandle, PreparedModelAccept]
    # current/candidate are lazy native layout/apply state; there is no
    # MaxNodes preallocation. The old `accepted` copy was never read and was
    # removed: accepted metadata lives in the native consumer's prepared map.
    current, candidate: Table[NodeHandle, MountedEntity]
    cache: MeasureCache
    visibleBranch, preparedVisibleBranch: HashSet[NodeHandle]
    containerFrames: Table[NodeHandle, ContainerFrame]
    rollbackContainers: tuple[viewport: ContainerViewport, frames: Table[NodeHandle, ContainerFrame]]
    containerIntents, stagedContainers: Table[NodeHandle, ContainerFrame]
    containerViewport, stagedViewport: ContainerViewport
    hasStagedContainers, layingOutContainers: bool
    overflowFocus: NodeHandle
    appliedOrders: Table[NodeHandle, seq[HWND]]
    controlIds: ControlIdPool
    pendingRegions: seq[HRGN]
    pendingContexts: seq[tuple[window: HWND, context: HIMC]]
    scrolls: Table[NodeHandle, Win32ScrollArea]
    scrollFocus: HWND
    messageRollback: Table[NodeHandle,MessageScrollReceipt]
    questionFocus: tuple[root:NodeHandle,afterRemoval:HWND]
    carouselFocus: tuple[root:NodeHandle,afterRemoval:HWND]
    carouselTracked:HWND
    workspaceDrag:WorkspaceDrag
    hasWorkspace,workspaceSweep:bool
    workspaceGeometry:uint64
    carouselRequested:bool
    carouselHosts:Table[uint,CarouselTimerHost]
    speeches:Table[NodeHandle,NativeControl]
    speechHolder:NativeControl
    menuPending: NodeHandle
    menuPendingRevision:uint64
    menuRunning:bool
    when defined(leafProtocolProbes):
      speechDriverForTest:Option[SpeechDriver]
      menuCancelledSelectionForTest:string
    commandFallbackFocus:NodeHandle
    commandFocusAfterRemoval:HWND
    galleryReturnFocus:NodeHandle
    galleryFocusAfterHide:HWND
    notificationFocus: string
    notificationSource, notificationFocusAfterRemoval:HWND
    notificationRelayout:bool
    tipOwner:NativeControl
    calendarFocus: NodeHandle
    calendarFocusSource: HWND
    commandEnterReturn: HWND
    lists: Table[NodeHandle, Win32ListHost]
    resources: ResRegistry
      ## Pure native resource state. Every live window has exactly one
      ## `ResEntry` (here or in a group); `gpParked` is the reusable set.
    bindings: Table[uint64, NativeControl]
      ## The only Nim strong root of a native binding: stable resource token ->
      ## typed control. Cookie/control tables above are views/indexes only.
    nextBindingToken: uint64
    borrowGroup: ResGroup
      ## The parked group currently re-keyed for a candidate row.
    reusedBorrows: int
      ## Successful parked-group hand-overs (counted only on the commit).
    retiring: Table[NodeHandle, NativeControl]
    rollbackFrames: seq[tuple[handle: NodeHandle, sourceGeneration: uint64,
      frame: ListFrame, desiredOffset: float64, intentGeneration: uint64]]
      ## Persistent rollback pins: established in prepare, survive teardown and
      ## the recovery prepare/apply, cleared by accept/discard or after restore.
    pendingFrames: seq[NodeHandle]
      ## Lists whose candidate geometry succeeded and waits for the real accept.
    applying, restoring, replaying: bool
    lastFailedFrame: ListFrame
    lastFailedPhase: string
    lastFailedValid: bool
    restoreReplayCount, restoreAppliedCount: int
      ## Recovery receipts, counted separately: how often a pinned accepted plan
      ## was selected, and how often one whole plan apply actually succeeded.
    rowMeasureCount, measureCacheHits: int
      ## Real entry counters: one per row that entered the measurement path, one
      ## per measurement cache hit. Named separately so "row plan not re-measured"
      ## is observed at its own entry instead of a structurally dead branch.
    restoreMeasureBase, restoreCacheBase: int
      ## Counter values captured when the recovery starts.
    nextPlanToken: uint64
      ## Backend-wide frame/plan token, independent of a recreated list host.
    listDirty: bool
    listScope: LayoutScope
    sessionId, generation, sequence, revision, nextBinding: uint64
    stats: Win32Diagnostics
    overlays: Table[NodeHandle, Win32Overlay]
      ## One owned modal level (surface + scrim) per accepted overlay root.
    preparedOverlays: seq[NodeHandle]
      ## Levels whose native windows were created by the current prepare only.
    overlayStack: OverlayStack
      ## Published nesting, bottom to top; the topmost level owns the modality.
    overlayPlans: Table[NodeHandle, OverlayPlan]
      ## Candidate geometry prepared for the revision being installed.
    overlayAcceptedPlans: Table[NodeHandle, OverlayPlan]
      ## Accepted geometry, including the pixel placement used at publish time.
    overlayPublishPending: bool
      ## A revision changed the visible modal set; the OS publish step runs in
      ## the next ordinary turn, never inside apply/accept.
    overlayUnexpectedCompositions, overlayUnsupportedShrinks: int
      ## A shrink that could not be handled as a known header/content/footer
      ## shape, and a shrink below the supported minimum (previous geometry is
      ## kept in both cases).
    overlayShrinkFallbacks: int
      ## Geometry ticks where the accepted size no longer fit and the safe
      ## actions were pinned instead of silently clipped away.
    overlayGateDrops: uint64
      ## Input refused because it came from outside the topmost modal level.
    overlayFocusBefore: Table[NodeHandle, HWND]
    overlayPendingFocus: HashSet[NodeHandle]
      ## Levels whose initial focus is planned after their first real layout;
      ## before that, their controls are not yet placed or visible.
      ## Real previously focused control per level, validated on restore.
    overlayDirty: bool
      ## A level became visible/hidden, so one geometry pass is required even
      ## though no layout property changed.
    selects: Table[NodeHandle, Win32Select]
      ## One owned anchored popup per accepted select root.
    popovers: Table[NodeHandle, Win32Popover]
      ## One owned non-modal panel per accepted popover root.
    popoverRects: Table[NodeHandle, tuple[x, y, width, height: int32]]
    selectRects: Table[NodeHandle, tuple[x, y, width, height: int32]]
      ## Delivered popup rectangle, so a moved or scrolled anchor is republished
      ## only when the accepted geometry really changed.
    pendingError: ref CatchableError
    pendingInputFailure: bool

var controlsByCookie {.threadvar.}: Table[uint, NativeControl]
var listsByCookie {.threadvar.}: Table[uint, Win32ListHost]
var carouselHostsByCookie {.threadvar.}: Table[uint,CarouselTimerHost]
# This is a lease, not a poller/service. It also prevents another Host on the
# same UI owner from bypassing a quarantined device.
var speechThreadHolder {.threadvar.}: NativeControl
var speechAuthority {.threadvar.}:uint64
var nextCookie {.threadvar.}: uint
var nextToastTimer {.threadvar.}: uint
var nextBackRequest {.threadvar.}: uint64
  ## UI-owner lifetime, not backend/session lifetime: retained routers reject
  ## reused request identities after a remount or a replay rebind.

proc checkOwner(win: Win32Backend) =
  if win == nil or win.owner != GetCurrentThreadId(): fail("Win32 backend owner thread required")
when defined(leafProtocolProbes):
  proc recordFailedFrame(win: Win32Backend, frame: ListFrame, phase: string) =
    ## Failure path only. It keeps a metadata reference to the one bounded failed
    ## frame (no native handle, no owner, no seq): this runs inside a defer that
    ## may unwind a Defect, so it must not allocate. The probe materialises the
    ## per-index heights later, outside any fence or exception chain.
    win.lastFailedFrame = frame
    win.lastFailedPhase = phase
    win.lastFailedValid = true

proc checkLive(win: Win32Backend) =
  win.checkOwner()
  if win.closed: fail("native backend is closed")
proc nativeError(operation: string) {.noreturn.} =
  fail(operation & " failed: " & $lastError())
proc markError(win: Win32Backend, error: ref CatchableError) {.raises: [].} =
  inc win.stats.callbackErrors
  if win.pendingError == nil: win.pendingError = error
proc reportError(win: Win32Backend) =
  if win.pendingError != nil:
    let error = win.pendingError
    win.pendingError = nil
    if win.pendingInputFailure and win.session != nil:
      win.pendingInputFailure = false
      win.session.faultBackendEffects(win.protocol, "Canvas input failed: " & error.msg)
    raise error

proc finalizeControl(control: NativeControl) {.raises: [].} =
  ## The only success completion for one control: ran on a real successful
  ## DestroyWindow BOOL or an irreversible NCDESTROY. It clears exactly this
  ## control's global identity (never the whole cookie table, never another
  ## host) so no thread-global table keeps a closed graph alive.
  if control == nil: return
  controlsByCookie.del(control.cookie)
  listsByCookie.del(control.cookie)
  if control.owner != nil and control.window != nil:
    if control.owner.windowControls.getOrDefault(control.window) == control:
      control.owner.windowControls.del(control.window)
  control.window = nil
  control.appliedDocument=none(DocumentSnapshot)
  control.carouselGate=CarouselGate()
  control.subclassed = false
  control.armed = false
  control.capture = nil

proc removeLiveControl(win: Win32Backend, handle: NodeHandle) {.raises: [].} =
  let control = win.controls.getOrDefault(handle)
  if control != nil:
    if control.window != nil and win.windowControls.getOrDefault(control.window) == control:
      win.windowControls.del(control.window)
    win.controls.del(handle)
    win.turnOrderDirty = true
  win.commandEditors.excl(handle)
  # A rejected prepared Canvas may own work before it enters the live table.
  for kind in ControlWork: win.turnWork[kind].excl(handle)

proc controlByWindow(win: Win32Backend, window: HWND): NativeControl {.raises:[].} =
  if window == nil: return nil
  result = win.windowControls.getOrDefault(window)
  if result != nil and (result.window != window or
      win.controls.getOrDefault(result.handle) != result):
    win.windowControls.del(window)
    result = nil
proc noteActiveEditor(win: Win32Backend, control: NativeControl) {.raises:[].} =
  if control == nil: return
  let ui = control.entity.props.standardUi
  if ui.isSome and ui.get.editKeys == StructuredKeys.command:
    win.commandEditors.incl(control.handle)
  else:
    win.commandEditors.excl(control.handle)
proc markCanvasPresent(win: Win32Backend, handle: NodeHandle) =
  win.turnWork[canvasPresent].incl(handle)

func roleWork(entity: MountedEntity): set[ControlWork] =
  if entity.props.standardUi.isSome:
    let ui = entity.props.standardUi.get
    if ui.carousel.isSome: result.incl(carouselOwner)
    case ui.role
    of UiRole.radioGroup: result.incl(radioOwner)
    of UiRole.radioGroupItem: result.incl(radioOption)
    else: discard

proc installLiveControl(win: Win32Backend, control: NativeControl) =
  win.controls[control.handle] = control
  if control.window != nil: win.windowControls[control.window] = control
  win.turnOrderDirty = true
  win.noteActiveEditor(control)
  if control.canvas != nil:
    win.turnWork[canvasOwner].incl(control.handle)
    win.markCanvasPresent(control.handle)
  if control.entity.kind in {NodeKind.input, NodeKind.checkbox, NodeKind.toggle}:
    win.turnWork[workspaceEditor].incl(control.handle)
  for kind in roleWork(control.entity): win.turnWork[kind].incl(control.handle)

iterator workControls(win: Win32Backend, kind: ControlWork): NativeControl =
  # Match control-table order only when it matters. Rebuild the ranks after
  # structural edits, then snapshot only the owners this pass can act on.
  let count = win.turnWork[kind].len
  if count > 0:
    if count > 1 and win.turnOrderDirty:
      var order = 0
      for control in win.controls.values:
        control.turnOrder = order
        inc order
      when defined(leafProtocolProbes): win.stats.turnOrderVisits += uint64(order)
      win.turnOrderDirty = false
    var owners = newSeqOfCap[NativeControl](count)
    for handle in win.turnWork[kind]:
      let control = win.controls.getOrDefault(handle)
      if control != nil: owners.add(control)
    if count > 1: owners.sort(proc(a,b: NativeControl): int = cmp(a.turnOrder,b.turnOrder))
    for control in owners:
      if control.window != nil and win.controls.getOrDefault(control.handle) == control:
        when defined(leafProtocolProbes): inc win.stats.turnWorkVisits
        yield control

proc trackReset(win: Win32Backend, control: NativeControl, entity: MountedEntity) =
  # Reserve membership before accept, where editor publication may only move
  # values and update scalars. Remove the entry after settlement or teardown.
  if entity.props.control.resetToken.get(0) > control.editor.consumedResetToken:
    win.turnWork[editorReset].incl(control.handle)

proc forgetControl(win: Win32Backend, control: NativeControl) {.raises: [].} =
  ## Drop the exact owner entry of this control/viewport (idempotent).
  if control == nil: return
  win.speeches.del(control.handle)
  win.removeLiveControl(control.handle)
  win.containerIntents.del(control.handle)
  # During model apply the old frame is still accepted until the accept callback.
  if win.depth == 0: win.containerFrames.del(control.handle)
  win.retiring.del(control.handle)
  win.prepared.del(control.handle)
  if control.viewport: win.lists.del(control.handle)
  if control.handle in win.scrolls:
    win.scrolls.getOrDefault(control.handle).close()
    win.scrolls.del(control.handle)

proc isScrollRole(entity: MountedEntity, role: UiRole): bool =
  entity.props.standardUi.isSome and entity.props.standardUi.get.role == role

proc withoutScrollBodies(entities: Table[NodeHandle, MountedEntity]):
    Table[NodeHandle, MountedEntity] =
  ## Only the layout view changes: native/accepted parentage remains intact.
  result = entities
  for handle, entity in entities:
    var node = entity
    var depth = 0
    while node.handle != NoHandle and depth <= MaxDepth:
      if node.isScrollRole(UiRole.scrollAreaContent):
        result.del(handle)
        break
      node = entities.getOrDefault(node.parent)
      inc depth

proc isGalleryScrollable(entity: MountedEntity): bool =
  entity.props.standardUi.isSome and entity.props.standardUi.get.galleryScrollable

proc scrollOwner(win: Win32Backend, control: NativeControl): Win32ScrollArea =
  var handle = control.handle
  var depth = 0
  while handle != NoHandle and depth <= MaxDepth:
    if handle in win.scrolls: return win.scrolls[handle]
    handle = win.current.getOrDefault(handle).parent
    inc depth

proc captureNative(operation: string): ref CatchableError {.raises: [].} =
  try: nativeError(operation)
  except CatchableError as error: return error

proc nextBindingToken(win: Win32Backend): uint64 =
  inc win.nextBindingToken
  if win.nextBindingToken == 0: fail("native binding token space exhausted")
  win.nextBindingToken

proc nextPlanToken(win: Win32Backend): uint64 =
  ## Stable plan identity for frames/plans. It never resets with a recreated
  ## list host, so a recovery receipt can be tied to the accepted frame.
  inc win.nextPlanToken
  win.nextPlanToken

proc bindControl(win: Win32Backend, control: NativeControl): uint64 =
  ## Strong typed root. Fail-able preparation: always runs before the native
  ## call that can install a callback or before a handover, never after.
  let token = win.nextBindingToken()
  control.bindingToken = token
  win.bindings[token] = control
  token

proc controlFor(win: Win32Backend, token: uint64): NativeControl =
  ## Strong typed lease from the store; nil when the binding was retired.
  if token == 0: return nil
  win.bindings.getOrDefault(token)

proc unbindControl(win: Win32Backend, token: uint64) =
  ## Last step, after every access to the control: non-failing table delete.
  if token == 0: return
  let control = win.bindings.getOrDefault(token)
  if control != nil and control.canvas != nil:
    control.canvas.releaseCanvasInternal()
    control.canvas = nil
  if control != nil and control.live != nil:
    try:
      control.live.detach()
      control.live = nil
    except CatchableError as error:
      win.markError(error)
      return # retain the binding/receipt for a later safe cleanup attempt
  win.bindings.del(token)

proc retireOrphanBinding(win: Win32Backend, token: uint64) =
  ## A store entry whose resource entry is already gone and whose window never
  ## appeared (a failed creation): only the Nim graph is dropped, no native
  ## credential is claimed.
  let control = win.controlFor(token)
  if control == nil: return
  if control.window != nil: return
  # Record the scalar phase of the never-created entry *before* any identity is
  # dropped; a window that is alive is never marked ended here.
  let entry = control.entry
  if entry != nil and entry.window == nil: noteWindowEnded(entry)
  controlsByCookie.del(control.cookie)
  listsByCookie.del(control.cookie)
  control.subclassed = false
  control.capture = nil
  control.entry = nil
  win.unbindControl(token)
  if entry != nil and entry.token == token: entry.token = 0

proc retireBinding(win: Win32Backend, entry: ResEntry) =
  ## Non-native retirement of a binding under its store root: callback identity
  ## is already gone, so only capture/cookie/reverse-binding and the store entry
  ## are removed. Used for park unlink, abandon and an interrupted Nim cleanup
  ## after the window already ended.
  if entry == nil or entry.token == 0: return
  let control = win.controlFor(entry.token)
  if control != nil:
    controlsByCookie.del(control.cookie)
    listsByCookie.del(control.cookie)
    control.subclassed = false
    control.capture = nil
    control.entry = nil
  win.unbindControl(entry.token)
  entry.token = 0

proc newMeasurement(win: Win32Backend): NativeMeasure =
  newNativeMeasure(win.host.windowHandle,win.calls,win.theme != systemTheme,
    standardFonts=win.theme.hasRuntimeUiTheme,
    galleryFonts=win.theme.isGallery or win.theme.isUnifiedTheme)

proc fontRole(win: Win32Backend, entity: MountedEntity): NativeFontRole =
  if entity.props.standardUi.isSome:
    let props = entity.props.standardUi.get
    case props.role
    of UiRole.button,UiRole.galleryMenuTrigger,UiRole.galleryTooltip,UiRole.galleryCommandItem,UiRole.galleryToastClose:
      return if props.size in {UiSize.xs, UiSize.iconXs}: smallControlFont else: controlFont
    of UiRole.emptyTitle: return emptyTitleFont
    of UiRole.badge,UiRole.kbd,UiRole.galleryTag: return smallControlFont
    of UiRole.cardTitle: return cardTitleFont
    of UiRole.alertTitle,UiRole.label,UiRole.checkbox,UiRole.switch,
        UiRole.radioGroupItem: return labelFont
    of UiRole.alertDescription,UiRole.fieldDescription, UiRole.fieldError, UiRole.inputGroupText: return hintFont
    else: return defaultFont
  case entity.props.control.readingRole
  of ReadingRole.title: return readingTitleFont
  of ReadingRole.heading: return readingHeadingFont
  of ReadingRole.messageBody: return defaultFont
  of ReadingRole.messageCaption: return captionFont
  of ReadingRole.paragraph, ReadingRole.listItem, ReadingRole.quote: return readingFont
  of ReadingRole.none: discard
  if (win.theme.modernGeometry or win.theme.isWorkbench) and entity.kind == NodeKind.input and
      entity.props.control.multiline.get(false):
    return readingFont
  if win.theme.isWorkbench:
    if entity.kind == NodeKind.button: return defaultFont
    if entity.kind == NodeKind.text and entity.props.control.variant.get(variantDefault) == variantPrimary:
      return cardTitleFont
  if win.theme.modernGeometry and entity.kind == NodeKind.button: return controlFont
  if win.theme.isShadcn and entity.kind in {NodeKind.checkbox, NodeKind.toggle}: return labelFont
  if win.theme != systemTheme and entity.kind == NodeKind.button: return captionFont
  if win.theme != systemTheme and entity.kind in {NodeKind.text, NodeKind.input}:
    case entity.props.control.variant.get(variantDefault)
    of variantPrimary: return headingFont
    of variantSecondary: return if win.theme.modernGeometry: hintFont else: captionFont
    else: discard
  defaultFont

proc installFont(win: Win32Backend, c: NativeControl, e: MountedEntity, redraw: LPARAM) =
  let key = win.measurement.fontKey(win.fontRole(e), e.props.decoration)
  let font = win.measurement.ensureFont(key)
  try:
    discard win.calls.send(c.window, WM_SETFONT, cast[WPARAM](font), redraw)
    if (key.height != 0 or key.weight != 0 or
        c.entity.props.decoration.fontSize.isSome or c.entity.props.decoration.weight.isSome) and
        cast[HFONT](win.calls.send(c.window, WM_GETFONT, 0, 0)) != font:
      fail("control did not install requested native font")
  except CatchableError:
    # A seam can raise after delivery. Keep the actual selection pinned.
    c.entry.font = cast[pointer](SendMessageW(c.window, WM_GETFONT, 0, 0))
    raise
  c.entry.font = cast[pointer](font)

proc finishCarouselHost(lease:CarouselTimerHost) {.raises:[].}
proc cancelWorkspace(win:Win32Backend,restoreFocus:bool) {.raises:[CatchableError].}
proc retireSpeech(win:Win32Backend,root:NativeControl,strict=false)

proc controlProc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM,
                 id: UINT_PTR, data: DWORD_PTR): LRESULT {.stdcall, raises: [].} =
  let control = controlsByCookie.getOrDefault(data)
  if control == nil or control.window != window:
    return DefSubclassProc(window, message, wp, lp)
  if message == WM_NCDESTROY:
    try:
      if control.owner.workspaceDrag!=nil and
          (control==control.owner.workspaceDrag.grip or control==control.owner.workspaceDrag.root):
        try:control.owner.cancelWorkspace(false)
        except CatchableError as error:control.owner.markError(error)
      if control.speech!=nil:
        try:
          {.cast(raises:[CatchableError]).}:control.owner.retireSpeech(control)
        except CatchableError as error:control.owner.markError(error)
      if control.entry != nil and control.entry.plainColorProps: clearPlainColors(window)
      # External owner destruction still clears annotations while the exact
      # HWND identity is alive. A callback failure is surfaced at a safe turn.
      try:
        if control.owner.tipOwner==control:control.owner.tipOwner=nil
        if not control.tip.closeTip():nativeError("DestroyWindow Tooltip")
        control.live.detach()
        control.owner.annotations.clear(window)
      except CatchableError as error: control.owner.markError(error)
      discard RemoveWindowSubclass(window, controlProc, id)
      return DefSubclassProc(window, message, wp, lp)
    finally:
      # Irreversible notification: the entry is ended *first*, then the
      # (unfailable) bookkeeping runs.
      noteWindowEnded(control.entry)
      # A parent's NCDESTROY follows destruction of its children. Normally the
      # timer's subclass already retired it; this also covers a failed install.
      if control.carouselHost!=nil:control.carouselHost.finishCarouselHost()
      if control.speechTimer!=nil:control.speechTimer.finishCarouselHost()
      finalizeControl(control)
      if control.owner != nil: control.owner.forgetControl(control)
      control.entry = nil
      if control.owner != nil:
        control.owner.unbindControl(control.bindingToken)
      control.bindingToken = 0
  # capture owns the exception boundary and invokes DefSubclassProc exactly once.
  {.cast(raises: []).}:
    return control.capture(control, message, wp, lp)

proc listProc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM,
             id: UINT_PTR, data: DWORD_PTR): LRESULT {.stdcall, raises: [].} =
  ## Viewport callback: record scroll intent and forward child commands. It never
  ## lays out, materializes or commits; the owner wakes an ordinary safe turn.
  let list = listsByCookie.getOrDefault(data)
  if list == nil or list.window != window:
    return DefSubclassProc(window, message, wp, lp)
  if message == WM_NCDESTROY:
    try:
      discard RemoveWindowSubclass(window, listProc, id)
      return DefSubclassProc(window, message, wp, lp)
    finally:
      list.window = nil
      listsByCookie.del(data)
  {.cast(raises: []).}:
    try:
      let paintControl = controlsByCookie.getOrDefault(data)
      if paintControl != nil:
        var paintReply: LRESULT
        if skinMessage(paintControl.owner.theme, window, message, wp, lp, paintReply):
          return paintReply
      if message == BackSysKeyDown or message == BackAppCommand:
        let control = controlsByCookie.getOrDefault(data)
        if control != nil: return control.capture(control, message, wp, lp)
      case message
      of WM_COMMAND:
        if list.commands != nil and list.commands(window, wp, lp): return 0
        return DefSubclassProc(window, message, wp, lp)
      of 0x0084'u32, 0x00A1'u32: # WM_NCHITTEST, WM_NCLBUTTONDOWN
        # STATIC neither identifies its scrollbar nor starts native tracking.
        # Delegate both non-client entry messages to USER32; it emits the same
        # WM_VSCROLL intents handled below, without adding another authority.
        return DefWindowProcW(window, message, wp, lp)
      of WM_VSCROLL:
        if list.handleScrollCode(int(wp and 0xFFFF)): return 0
        return DefSubclassProc(window, message, wp, lp)
      of WM_MOUSEWHEEL:
        let delta = int32(cast[int16](wp shr 16))
        list.handleWheel(delta, int(GetDpiForWindow(window)))
        return 0
      of WM_GETDLGCODE:
        # Claim arrows/Home/End/PageUp/PageDown so the dialog manager and the host
        # pump route them here instead of treating them as dialog navigation.
        # DLGC_WANTALLKEYS is deliberately NOT claimed: Tab must keep moving focus
        # and Enter must keep submitting, which the row editors already handle.
        return DefSubclassProc(window, message, wp, lp) or DLGC_WANTARROWS
      of WM_KEYDOWN:
        # Translate a key to the *same* scroll codes the scrollbar produces, so the
        # viewport keeps exactly one scroll authority (list.handleScrollCode). This
        # only records intent and wakes an ordinary turn; it never lays out, drains
        # or commits here.
        var code = -1
        case wp
        of VK_UP: code = SB_LINEUP
        of VK_DOWN: code = SB_LINEDOWN
        of VK_PRIOR: code = SB_PAGEUP
        of VK_NEXT: code = SB_PAGEDOWN
        of VK_HOME: code = SB_TOP
        of VK_END: code = SB_BOTTOM
        else: discard
        if code >= 0 and list.handleScrollCode(code): return 0
        return DefSubclassProc(window, message, wp, lp)
      of WM_SIZE:
        list.want = true
        list.requestWake()
        return 0
      else: discard
    except CatchableError:
      return 0
  DefSubclassProc(window, message, wp, lp)

proc document(entity:MountedEntity):Option[DocumentProps] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.document
  else:none(DocumentProps)

proc inputText(entity: MountedEntity): string =
  let text = entity.props.control.value.get("")
  if entity.document.isSome:text
  elif entity.props.control.multiline.get(false): nativeMultilineText(text) else: text

proc label(entity: MountedEntity): string =
  if entity.kind == NodeKind.input: entity.inputText
  else: entity.props.control.label.get(entity.props.accessibility.label.get(""))
proc value(entity: MountedEntity): ControlValue =
  ControlValue(text: (if entity.kind == NodeKind.input: entity.inputText else: entity.props.control.value.get("")),
    checked: entity.props.control.checked.get(false) or entity.props.control.checkState == some(CheckState.on),
    checkState: entity.props.control.checkState,
    isCheck: entity.kind in {NodeKind.checkbox, NodeKind.toggle})
proc nativeCheck(value: ControlValue): WPARAM =
  if value.checkState.isSome: WPARAM(ord(value.checkState.get)) else: WPARAM(ord(value.checked))

proc readText(control: NativeControl): string =
  if control.entity.document.isSome:return richText(control.window)
  let length = GetWindowTextLengthW(control.window)
  if length < 0 or length > MaxStringBytes: fail("native editor string budget exceeded")
  let wide = newWideCString(int(length) + 1)
  let read = GetWindowTextW(control.window, cast[WidePtr](unsafeAddr wide[0]), length + 1)
  if read < 0: nativeError("GetWindowTextW")
  result = $wide
  if result.len > MaxStringBytes: fail("native UTF8 editor budget exceeded")
proc selection(control: NativeControl): Selection16 =
  if control.entity.document.isSome:
    let range=richSelection(control.window)
    return Selection16(anchor:range.first,caret:range.last)
  var first, last: DWORD
  discard SendMessageW(control.window, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
  Selection16(anchor: int(first), caret: int(last))
proc renewBinding(win:Win32Backend,control:NativeControl) =
  inc win.nextBinding
  control.binding=win.nextBinding

proc invalidateDocument(win:Win32Backend,control:NativeControl) =
  # TextView clicks carry the existing binding in the ordered session queue.
  # Renew it before changing the displayed document (including target-only
  # updates); the same HWND must not deliver old-view clicks after A -> B -> A.
  if control.appliedDocument.isSome and control.appliedDocument.get.props.mode==DocumentMode.text:
    win.renewBinding(control)
  control.appliedDocument=none(DocumentSnapshot)

proc arm(win: Win32Backend, control: NativeControl) =
  win.renewBinding(control)
  # Old binding events cannot settle against the new binding. Keep an expired
  # timer expired, but permit a fresh manual request under the new identity.
  control.toastGate.queueToast(0)
  control.armed = win.bound and control.window != nil
proc standardRoleOf(control: NativeControl): Option[UiRole] =
  if control.entity.props.standardUi.isSome:
    some(control.entity.props.standardUi.get.role)
  else:
    none(UiRole)

proc isRadioGroupRole(entity: MountedEntity): bool =
  entity.props.standardUi.isSome and
    entity.props.standardUi.get.role == UiRole.radioGroup

proc isRadioItemRole(entity: MountedEntity): bool =
  entity.props.standardUi.isSome and
    entity.props.standardUi.get.role == UiRole.radioGroupItem

proc radioState(entity: MountedEntity): RadioItem =
  RadioItem(value: entity.props.control.radioValue.get(""),
    enabled: entity.props.control.enabled.get(true),
    checked: entity.props.control.checked.get(false))

proc radioItems(win: Win32Backend, group: NodeHandle): seq[NativeControl] =
  ## Direct radio options of one group in accepted sibling order.
  for control in win.workControls(radioOption):
    if control.entity.parent == group:
      result.add(control)
  result.sort(proc(a, b: NativeControl): int = cmp(a.entity.index, b.entity.index))

proc radioGroupWindow(win: Win32Backend, item: NativeControl): HWND =
  ## The one native group window that owns this option, if any.
  let parent = item.entity.parent
  if parent == NoHandle: return nil
  let group = win.controls.getOrDefault(parent)
  if group == nil or not isRadioGroupRole(group.entity): return nil
  group.window

proc applyRadioTabStop(win: Win32Backend, window: HWND, tabStop: bool) =
  ## One Tab entry per group is a native style fact, not a second focus model.
  let current = GetWindowLongW(window, GWL_STYLE)
  let desired = if tabStop: current or int32(WS_TABSTOP)
    else: current and not int32(WS_TABSTOP)
  if current == desired: return
  setLastError(0)
  if win.calls.setWindowData(window, GWL_STYLE, int(desired)) == 0 and lastError() != 0:
    nativeError("SetWindowLongPtrW radio tab stop")

proc applyRadioGroupStart(win: Win32Backend, window: HWND, start: bool) =
  ## WS_GROUP marks where the OS's own radio scan begins; it is a group
  ## boundary, never an accepted selection.
  let current = GetWindowLongW(window, GWL_STYLE)
  let desired = if start: current or int32(WS_GROUP)
    else: current and not int32(WS_GROUP)
  if current == desired: return
  setLastError(0)
  if win.calls.setWindowData(window, GWL_STYLE, int(desired)) == 0 and lastError() != 0:
    nativeError("SetWindowLongPtrW radio group boundary")

proc maintainRadioGroups(win: Win32Backend) =
  ## Re-derive the single Tab entry of every accepted radio group. Runs after
  ## all controls of the revision were set, so it reads the accepted state only.
  for group in win.workControls(radioOwner):
    let items = win.radioItems(group.handle)
    if items.len == 0: continue
    var states: seq[RadioItem]
    for item in items: states.add(radioState(item.entity))
    let stop = radioTabStop(states)
    for index, item in items:
      win.applyRadioTabStop(item.window, index == stop)
      # WS_GROUP bounds USER32's own radio group scan so a focus change can
      # never clear an accepted option of a sibling group.
      win.applyRadioGroupStart(item.window, index == 0)

proc controlWindowOf(win: Win32Backend, handle: NodeHandle): HWND =
  if handle == NoHandle: return nil
  if win.prepared.hasKey(handle): return win.prepared[handle].window
  if win.controls.hasKey(handle): return win.controls[handle].window
  nil

proc entityOf(win: Win32Backend, handle: NodeHandle): MountedEntity =
  if win.candidate.hasKey(handle): return win.candidate.getOrDefault(handle)
  win.current.getOrDefault(handle)

proc overlayRootOf(win: Win32Backend, handle: NodeHandle): NodeHandle =
  ## The nearest enclosing overlay root, including the node itself.
  var current = handle
  var depth = 0
  while current != NoHandle:
    let entity = win.entityOf(current)
    if entity.handle == NoHandle: return NoHandle
    if entity.overlay.isSome: return current
    current = entity.parent
    inc depth
    if depth > MaxDepth: return NoHandle
  NoHandle

proc ensureOverlayHost(win: Win32Backend, entity: MountedEntity): Win32Overlay =
  ## Creates a hidden level when the candidate first needs it. Nothing is shown,
  ## focused or disabled here. The object is published into the backend table
  ## *before* the first native step, so a failure anywhere leaves a retryable
  ## owner in this exact table instead of an unreachable half-created level.
  if win.overlays.hasKey(entity.handle): return win.overlays[entity.handle]
  if entity.overlay.isNone: fail("overlay host requires an overlay description")
  var owner = win.host.windowHandle
  if entity.parent != NoHandle:
    let parent = win.controlWindowOf(entity.parent)
    if parent != nil: owner = parent
  let props = entity.overlay.get
  let overlay = newOverlay(win.calls, owner, win.host.windowHandle,
    entity.props.control.label.get(""), win.theme, props.kind == overlayDialog)
  win.overlays[entity.handle] = overlay
  if entity.handle notin win.preparedOverlays: win.preparedOverlays.add(entity.handle)
  inc win.stats.liveOverlays
  try:
    overlay.openWindows()
  except CatchableError as error:
    # Keep the receipt: discardPrepared/closeWindows will retry and report the
    # remaining owned steps instead of pretending the level does not exist.
    error.msg.add("; overlay level kept for retry")
    raise error
  overlay

proc childrenOf(win: Win32Backend, parent: NodeHandle): seq[MountedEntity] =
  for handle, entity in win.current:
    if entity.parent == parent: result.add(entity)
  result.sort(proc(a, b: MountedEntity): int = cmp(a.index, b.index))

proc subtreeControls(win: Win32Backend, root: NodeHandle,
                     includeRoot: bool): seq[NativeControl] =
  ## Depth-first tab order: parent before children, siblings by index. Only
  ## accepted, live controls are returned.
  var found: seq[NativeControl]
  proc visit(handle: NodeHandle) =
    if win.controls.hasKey(handle):
      found.add(win.controls[handle])
    let entity = win.current.getOrDefault(handle)
    if entity.handle == NoHandle: return
    for child in win.childrenOf(handle):
      visit(child.handle)
  if root == NoHandle: return
  if includeRoot: visit(root)
  else:
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle: return
    for child in win.childrenOf(root):
      visit(child.handle)
  result = found

proc focusableControl(entity: MountedEntity): bool =
  if entity.kind notin {NodeKind.button, NodeKind.input, NodeKind.checkbox,
      NodeKind.toggle, NodeKind.virtualList} and
      not (entity.props.standardUi.isSome and entity.props.standardUi.get.role in
        {UiRole.galleryTabStrip,UiRole.galleryDivider,UiRole.galleryWorkspaceDivider}):return false
  if entity.props.control.enabled.isSome and not entity.props.control.enabled.get:
    return false
  true

proc usableFocus(control: NativeControl): bool =
  control != nil and control.window != nil and focusableControl(control.entity) and
    IsWindowVisible(control.window) != 0 and IsWindowEnabled(control.window) != 0

proc firstFocusable(win: Win32Backend, root: NodeHandle,
                    includeRoot: bool): HWND =
  for control in win.subtreeControls(root, includeRoot):
    if usableFocus(control): return control.window
  nil

proc contentRootOf(win: Win32Backend, root: NodeHandle): NodeHandle =
  for control in win.subtreeControls(root, false):
    let role = standardRoleOf(control)
    if role.isSome and role.get == UiRole.dialogContent: return control.handle
  NoHandle

proc cancelControlOf(win: Win32Backend, root: NodeHandle): HWND =
  for control in win.subtreeControls(root, false):
    let role = standardRoleOf(control)
    if role.isSome and role.get == UiRole.alertDialogCancel and usableFocus(control):
      return control.window
  nil

proc planInitialFocus(win: Win32Backend, root: NodeHandle): HWND =
  ## Role-driven policy from the shared contract: the AlertDialog cancel
  ## control, else the first focusable control of the content region, else the
  ## modal surface itself (a legal target even for an empty dialog).
  let entity = win.current.getOrDefault(root)
  if entity.handle == NoHandle or entity.overlay.isNone: return nil
  let props = entity.overlay.get
  let cancel = win.cancelControlOf(root)
  let content = win.contentRootOf(root)
  var first: HWND
  if content != NoHandle: first = win.firstFocusable(content, false)
  if first == nil: first = win.firstFocusable(root, false)
  case chooseInitialFocus(props, cancel != nil, first != nil)
  of "cancel": cancel
  of "first": first
  else:
    let control = win.controls.getOrDefault(root)
    if control != nil: control.window else: nil

proc overlayOpenOrder(win: Win32Backend, source: Table[NodeHandle, MountedEntity]):
    seq[NodeHandle] =
  ## Page order (depth first, siblings by index) of every overlay root.
  var root = NoHandle
  for handle, entity in source:
    if entity.parent == NoHandle: root = handle
  if root == NoHandle: return

  var found: seq[NodeHandle]
  proc visit(handle: NodeHandle) =
    let entity = source.getOrDefault(handle)
    if entity.handle == NoHandle: return
    let piece=entity.workspacePiece
    if piece.isSome and piece.get.part==WorkspacePart.body:
      let parent=source.getOrDefault(entity.parent).workspaceMeta
      if parent.isSome and not parent.get.layout.workspaceVisible(piece.get.id):return
    if entity.overlay.isSome: found.add(handle)
    var children: seq[MountedEntity]
    for candidate in source.values:
      if candidate.parent == handle: children.add(candidate)
    children.sort(proc(a, b: MountedEntity): int = cmp(a.index, b.index))
    for child in children: visit(child.handle)
  visit(root)
  result = found

proc acceptedOverlayTop(win: Win32Backend): NodeHandle =
  ## Topmost *accepted* level, independent of whether the OS publish step has
  ## run yet, so input gating is already correct in the same turn.
  for handle in win.overlayOpenOrder(win.current):
    let entity = win.current.getOrDefault(handle)
    if entity.overlay.isSome and entity.overlay.get.open: result = handle

proc modalAllows(win: Win32Backend, handle: NodeHandle): bool =
  ## Input gate for every source (native messages and UIA patterns alike):
  ## while a modal level is accepted-open, only controls inside the topmost
  ## level may produce events. Background controls never reach the business
  ## layer, even before the publish step has disabled their owner.
  let top = win.acceptedOverlayTop()
  if top == NoHandle: return true
  win.overlayRootOf(handle) == top

proc overlayWorkArea(win: Win32Backend): tuple[width, height: float64, known: bool] =
  ## Work area of the monitor owning the host window, in DIP.
  monitorWorkArea(win.calls, win.host.windowHandle)

proc queueDismiss(win: Win32Backend, root: NodeHandle, source: OverlayDismiss) =
  ## One typed close request for an accepted overlay level. The native callback
  ## only records it here; the business handler runs in the ordinary turn.
  let control = win.controls.getOrDefault(root)
  if control == nil or control.window == nil or not control.armed: return
  if win.session == nil or win.session.closing or win.session.disposed or
      win.session.faulted: return
  let entity = control.entity
  if entity.overlay.isNone: return
  if not win.modalAllows(root): return
  if not dismissAllowed(entity.overlay.get, source): return
  if win.sequence >= high(uint64) - 1: fail("native event sequence exhausted")
  inc win.sequence
  inc win.stats.overlayDismissRequests
  discard win.session.enqueue(EventEnvelope(session: win.sessionId,
    mountGeneration: win.generation, bindingGeneration: control.binding,
    handle: entity.handle, sequence: win.sequence, observedRevision: win.revision,
    event: Event(kind: dismiss), source: sourceUser))
  discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

# --- anchored single-select popups -----------------------------------------
# The popup is created, positioned, shown and destroyed only in an ordinary
# turn. Window callbacks record one typed request; the accepted props decide
# what is really shown, so a rejected or ignored request never drifts.

proc selectRootOf(win: Win32Backend, handle: NodeHandle): NodeHandle =
  ## The nearest enclosing select root, including the node itself.
  var current = handle
  var depth = 0
  while current != NoHandle:
    let entity = win.entityOf(current)
    if entity.handle == NoHandle: return NoHandle
    if entity.select.isSome: return current
    current = entity.parent
    inc depth
    if depth > MaxDepth: return NoHandle
  NoHandle

proc selectTriggerControl(win: Win32Backend, root: NodeHandle): NativeControl =
  let parent=win.entityOf(root)
  if parent.select.isNone:return nil
  let editable=parent.select.get.editable
  for child in win.childrenOf(root):
    let control = win.controls.getOrDefault(child.handle)
    if control == nil: continue
    let ui=child.props.standardUi
    if ui.isSome and (if editable:ui.get.editKeys==StructuredKeys.search else:ui.get.role==UiRole.selectTrigger):
      return control
  nil

proc selectPopupOwner(win: Win32Backend, trigger: NativeControl): HWND =
  ## Strict non-topmost ownership: the popup is owned by the trigger's top-level
  ## window, so a select inside a dialog stays above that dialog and a page-level
  ## select stays above the page. No WS_EX_TOPMOST anywhere.
  if trigger == nil or trigger.window == nil: return nil
  let top = GetAncestor(trigger.window, 2'u32) # GA_ROOT
  if top != nil: top else: win.host.windowHandle

proc queueSelectEvent(win: Win32Backend, root: NodeHandle, event: Event): uint64 {.discardable.} =
  ## One typed request for an accepted select root. The native callback only
  ## records it; the business handler runs in the ordinary turn.
  let control = win.controls.getOrDefault(root)
  if control == nil or control.window == nil or not control.armed: return
  if win.session == nil or win.session.closing or win.session.disposed or
      win.session.faulted: return
  if not win.modalAllows(root):
    inc win.stats.selectGateDrops
    return
  if win.sequence >= high(uint64) - 1: fail("native event sequence exhausted")
  inc win.sequence
  inc win.stats.selectRequests
  if win.session.enqueue(EventEnvelope(session: win.sessionId,
      mountGeneration: win.generation, bindingGeneration: control.binding,
      handle: root, sequence: win.sequence, observedRevision: win.revision,
      event: event, source: sourceUser)):
    result = win.sequence
  discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

proc requestSelectState(win: Win32Backend, root: NodeHandle, want: bool) =
  ## One typed open/close request for exactly this wanted state. A disabled or
  ## hidden trigger cannot ask for anything, and an empty/all-disabled list
  ## cannot ask to open; such a request is dropped, never coerced.
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.select.isNone: return
  let props = entity.select.get
  let trigger = win.selectTriggerControl(root)
  if trigger == nil or trigger.window == nil: return
  if IsWindowEnabled(trigger.window) == 0 or IsWindowVisible(trigger.window) == 0:
    return
  if want and not openRequestAllowed(props): return
  win.queueSelectEvent(root, Event(kind: openChange, open: want))

proc requestSelectOpen(win: Win32Backend, root: NodeHandle) =
  ## Trigger activation asks for the opposite of the accepted state.
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.select.isNone: return
  win.requestSelectState(root, not entity.select.get.open)

proc moveSelectFocus(win: Win32Backend, trigger: NativeControl, direction: int) =
  ## Tab after closing moves inside the accepted focus domain only: the enclosing
  ## modal level when the select lives in a dialog, else the whole page. The
  ## order is the backend's own depth-first control order, so a select never
  ## invents a second focus loop and never leaves the dialog scope.
  if trigger == nil or trigger.window == nil: return
  if direction == 0:
    if IsWindowVisible(trigger.window) != 0 and
        IsWindowEnabled(trigger.window) != 0:
      discard SetFocus(trigger.window)
    return
  let domain = win.overlayRootOf(trigger.entity.handle)
  var pageRoot = NoHandle
  for handle, entity in win.current:
    if entity.parent == NoHandle:
      pageRoot = handle
      break
  let orderRoot = if domain != NoHandle: domain else: pageRoot
  if orderRoot == NoHandle: return
  var candidates: seq[NativeControl]
  for control in win.subtreeControls(orderRoot, true):
    if usableFocus(control): candidates.add(control)
  if candidates.len == 0:
    discard SetFocus(trigger.window)
    return
  var index = -1
  for position, control in candidates:
    if control.window == trigger.window:
      index = position
      break
  let target = if index < 0:
      (if direction > 0: candidates[0] else: candidates[^1])
    else:
      candidates[(index + direction + candidates.len) mod candidates.len]
  if target.window != nil: discard SetFocus(target.window)

proc ensureSelectHost(win: Win32Backend, root: NodeHandle): Win32Select =
  ## Creates a hidden popup the first time an accepted select needs it. Nothing is
  ## shown, positioned or focused here; the caller publishes in this same turn.
  if win.selects.hasKey(root): return win.selects[root]
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.select.isNone: return nil
  let trigger = win.selectTriggerControl(root)
  if trigger == nil: return nil
  let owner = win.selectPopupOwner(trigger)
  if owner == nil: return nil
  let host = newSelect(win.calls, owner, win.host.windowHandle, trigger.window,
    win.theme, entity.select.get, win.selectContext)
  win.selects[root] = host
  inc win.stats.liveSelects
  try:
    host.openWindows()
  except CatchableError as error:
    error.msg.add("; select popup kept for retry")
    raise error
  host

proc dropSelectHost(win: Win32Backend, root: NodeHandle) =
  ## Resource-safe teardown: the table entry and the live counter are released
  ## only after the native window and class really went away.
  let host = win.selects.getOrDefault(root)
  if host == nil: return
  try:
    if host.isVisible: host.hidePopup()
  except CatchableError: discard
  let failure = host.closeWindows()
  if failure != nil: raise failure
  win.selects.del(root)
  win.selectRects.del(root)
  dec win.stats.liveSelects

proc selectPixels(win: Win32Backend, host: Win32Select, props: SelectProps):
    tuple[x, y, width, height: int32] =
  ## Pure anchoring from the trigger's real rectangle and the monitor work area:
  ## below when it fits, flipped above when it does not, clamped on both axes.
  var frame: RECT
  if win.calls.windowRect(host.triggerWindow, addr frame) == 0:
    nativeError("GetWindowRect select trigger")
  let dpi = win.calls.dpi(host.triggerWindow)
  if dpi == 0: nativeError("GetDpiForWindow select trigger")
  let scale = float64(dpi) / 96.0
  host.setScale(scale)
  var work = workArea(win.calls, host.triggerWindow)
  if not work.known: work = workArea(win.calls, win.host.windowHandle)
  if not work.known:
    fail("select popup requires a known monitor work area")
  let placement = planSelectPlacement(float64(frame.left) / scale,
    float64(frame.top) / scale, float64(frame.right - frame.left) / scale,
    float64(frame.bottom - frame.top) / scale,
    max(MinSelectItemHeight, host.rowHeightOf), props.options.len,
    work.x, work.y, work.width, work.height)
  host.planPlacement(placement)
  (int32(round(placement.x * scale)), int32(round(placement.y * scale)),
   max(1'i32, int32(round(placement.width * scale))),
   max(1'i32, int32(round(placement.height * scale))))

proc selectMouseActivation(win: Win32Backend, owner: HWND) =
  let popup = GetFocus()
  if popup == nil or GetForegroundWindow() != popup: return
  for host in win.selects.values:
    if host.popupHandle == popup and host.ownerWindow == owner and
        host.isVisible and not host.props.editable:
      host.pointerClose = SelectPointerClose.activatingOwner
      break

proc isSelectBackground(target, owner: HWND): bool =
  if target == owner: return true
  if target == nil or GetAncestor(target, 2'u32) != owner or
      (cast[uint32](GetWindowLongW(target, GWL_STYLE)) and (WS_TABSTOP or 0x100)) != 0: # SS_NOTIFY
    return false
  var name = newWideCString(8)
  GetClassNameW(target, cast[WidePtr](unsafeAddr name[0]), 8) == 6 and
    cmpIgnoreCase($name, "Static") == 0

proc selectPointerButton(win: Win32Backend, target: HWND) =
  for host in win.selects.values:
    if host.pointerClose != SelectPointerClose.ownerFocusLost: continue
    let owner = host.ownerWindow
    # This dispatch identifies the native hit; the earlier focus loss alone
    # also occurs when the user clicks a button or EDIT in the owner.
    host.pointerClose = SelectPointerClose.none
    if GetFocus() == owner and GetForegroundWindow() == owner and
        isSelectBackground(target, owner):
      host.pointerClose = SelectPointerClose.backgroundDown

proc hideSelect(win: Win32Backend, root: NodeHandle, host: Win32Select,
                restore: bool) =
  let trigger = win.selectTriggerControl(root)
  let hadFocus = host.focusInside()
  let owner = host.ownerWindow
  let returnOutside = host.returnOutsideFocus and usableFocus(trigger) and
    win.modalAllows(root) and owner != nil and IsWindowVisible(owner) != 0 and
    IsWindowEnabled(owner) != 0 and IsIconic(GetAncestor(owner, 3'u32)) == 0 and
    GetFocus() == owner and GetForegroundWindow() == owner
  host.hidePopup()
  let tab = host.takeTab()
  if tab != 0:
    # Tab always moves in the owner focus domain, independent of whether the
    # popup still held focus when it was hidden.
    win.moveSelectFocus(trigger, tab)
  elif restore and (hadFocus or (returnOutside and
      GetFocus() == owner and GetForegroundWindow() == owner)):
    win.moveSelectFocus(trigger, 0)

proc selectTurn(win: Win32Backend) =
  ## Ordinary-turn select work: drop retired hosts, create what the accepted
  ## state needs, publish open state and geometry, then consume at most one
  ## recorded request per root. Never called from a window callback.
  if win.session == nil: return
  var stale: seq[NodeHandle]
  for root in win.selects.keys:
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.select.isNone: stale.add(root)
  for root in stale: win.dropSelectHost(root)
  var roots: seq[NodeHandle]
  # Borrow only during discovery: copying every MountedEntity per paint is costly.
  for handle, entity in win.current.mpairs:
    if entity.select.isSome: roots.add(handle)
  roots.sort(proc(a, b: NodeHandle): int = cmp(uint64(a), uint64(b)))
  var index = 0
  while index < roots.len:
    let root = roots[index]
    inc index
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.select.isNone: continue
    let props = entity.select.get
    # The trigger element provider exists while the accepted select root does;
    # the popup window and its List element exist only while it is open.
    let host = win.ensureSelectHost(root)
    when defined(leafProtocolProbes):
      if win.popovers.len != 0:
        let probeTrigger = win.selectTriggerControl(root)
        echo "SELTURN root=", uint64(root), " open=", props.open,
          " host=", host != nil,
          " trigger=", (if probeTrigger == nil: 0'u64 else: uint64(cast[uint](probeTrigger.window))),
          " trigVis=", (if probeTrigger == nil: 0 else: IsWindowVisible(probeTrigger.window)),
          " trigEnabled=", (if probeTrigger == nil: 0 else: IsWindowEnabled(probeTrigger.window)),
          " panel=", (if win.popovers.hasKey(root): uint64(cast[uint](win.popovers[root].panelHandle)) else: 0'u64),
          " panelVis=", (if win.popovers.hasKey(root): IsWindowVisible(win.popovers[root].panelHandle) else: 0)
    if host == nil: continue
    if host.popupWindowDead:
      # A destroyed owner leaves a dead popup handle: retire the receipts so the
      # next accepted open recreates a real window instead of failing.
      let failure = host.closePopupWindow()
      if failure != nil: raise failure
      win.selectRects.del(root)
    let trigger = win.selectTriggerControl(root)
    if trigger == nil or trigger.window == nil: continue
    host.setTheme(win.theme)
    # Ordinary-turn reclamation: snapshots for both provider elements and the
    # retired provider objects of this context (the last reader only wakes us).
    host.reclaimSnapshots()
    win.selectContext.drainRetired()
    if host.triggerWindow != trigger.window:
      # The trigger was recreated; the popup follows the accepted window.
      host.clearOutsideFocus()
      host.triggerWindow = trigger.window
      win.selectRects.del(root)
    if host.props.options != props.options or host.props.value != props.value or
        host.props.label != props.label or
        host.props.placeholder != props.placeholder:
      host.applyProps(props, win.theme)
    if props.open and IsWindowVisible(trigger.window) == 0 and host.isVisible:
      # Owner minimized or hidden: drop the popup without moving focus.
      host.hidePopup()
      discard host.closePopupWindow()
      win.selectRects.del(root)
    if props.open and IsWindowVisible(trigger.window) != 0:
      if not host.isVisible:
        when defined(leafProtocolProbes):
          if win.popovers.len != 0: echo "SELSHOW root=", uint64(root), " reason=first"
        host.resetCandidate()
        let px = win.selectPixels(host, props)
        host.showPopup(px.x, px.y, px.width, px.height, not props.editable)
        if props.editable:
          let focused=GetFocus()
          if focused==trigger.window or GetParent(focused)==trigger.parentWindow:
            discard SetFocus(trigger.window)
        win.selectRects[root] = px
        inc win.stats.selectShows
      else:
        let before = win.selectRects.getOrDefault(root)
        let px = win.selectPixels(host, props)
        if px != before:
          host.placePopup(px.x, px.y, px.width, px.height)
          win.selectRects[root] = px
          inc win.stats.selectRepositions
    elif host.isVisible:
      when defined(leafProtocolProbes):
        if win.popovers.len != 0:
          echo "SELHIDE root=", uint64(root), " open=", props.open,
            " trigVis=", IsWindowVisible(trigger.window)
      win.hideSelect(root, host, true)
    if not props.open and host.popupProvider != nil:
      # Publish the final accepted snapshot (now invisible, with the newly
      # accepted selection) before the popup element retires, so an accepted
      # selection still raises its Selection/SelectionItem events.
      var finalItems: seq[SelectItemState]
      for option in props.options:
        finalItems.add(SelectItemState(label: option.label, disabled: option.disabled))
      host.publishState(props.open,
        IsWindowEnabled(trigger.window) != 0 and win.modalAllows(root),
        accessibleName(props),
        (if props.value.len != 0: displayLabel(props) else: ""),
        (if props.label.len == 0: props.placeholder else: props.label),
        finalItems, props.selectedIndex, host.firstRow, max(1, host.rows),
        int(round(host.rowHeightOf)))
    when defined(leafProtocolProbes):
      if win.popovers.len != 0:
        echo "SELPOST root=", uint64(root), " open=", props.open,
          " hostVis=", host.isVisible,
          " popup=", (if host.popupHandle == nil: 0'u64 else: uint64(cast[uint](host.popupHandle))),
          " popupVis=", (if host.popupHandle == nil: 0 else: IsWindowVisible(host.popupHandle)),
          " shows=", win.stats.selectShows, " closes=", win.stats.selectCloses
    if not props.open:
      # A closed select releases its popup window and List element instead of
      # keeping a hidden window; its trigger element stays live.
      let failure = host.closePopupWindow()
      if failure != nil: raise failure
      win.selectRects.del(root)
    # A request belongs to the element the user operated; another select must
    # never consume it just because it shares this turn's context.
    let request = win.selectContext.takeRequest(trigger.window,
      (if host.popupProvider != nil: host.popupHandle else: nil))
    if request.kind != 0:
      # A request recorded against an older published generation is dropped
      # instead of selecting whatever now occupies that slot.
      var fresh = request.generation == host.provider.generation
      if host.popupProvider != nil and
          request.generation == host.popupProvider.generation:
        fresh = true
      if fresh:
        case request.kind
        of 1: win.requestSelectState(root, true)   # Expand
        of 2: win.requestSelectState(root, false)  # Collapse
        of 3:                                      # SelectionItem.Select
          let chosen = candidateValue(props, request.index)
          if chosen.len != 0:
            inc win.stats.selectCommits
            win.queueSelectEvent(root, Event(kind: change, value: chosen))
            win.queueSelectEvent(root, Event(kind: openChange, open: false))
        of 4: host.focusCandidate(request.index)   # legal focus request
        else: discard
    # Publish after the request: the request was recorded against the
    # generation the user saw, and this publish may advance it.
    # Publish the accepted semantics for the trigger and popup elements, then
    # consume at most one bounded UIA request (expand/collapse/select/focus).
    var items: seq[SelectItemState]
    for option in props.options:
      items.add(SelectItemState(label: option.label, disabled: option.disabled))
    # The modal gate is part of the exposed enabled state: a page control under
    # an accepted modal level reports IsEnabled=false even though USER32 keeps
    # the child window's own WS_DISABLED bit clear.
    host.publishState(props.open,
      IsWindowEnabled(trigger.window) != 0 and win.modalAllows(root),
      accessibleName(props),
      (if props.value.len != 0: displayLabel(props) else: ""),
      (if props.label.len == 0: props.placeholder else: props.label),
      items, props.selectedIndex, host.firstRow, max(1, host.rows),
      int(round(host.rowHeightOf)))
    var notice: SelectNotice
    if host.takeNotice(notice):
      case notice.kind
      of snCommit:
        let value = noticeValue(props, notice)
        if value.len != 0:
          inc win.stats.selectCommits
          # Two distinct typed requests: the accepted value and the accepted open
          # state. Each one is individually rejectable by the caller.
          win.queueSelectEvent(root, Event(kind: change, value: value))
          win.queueSelectEvent(root, Event(kind: openChange, open: false))
      of snClose:
        inc win.stats.selectCloses
        let sequence = win.queueSelectEvent(root, Event(kind: openChange, open: false))
        if host.pointerClose == SelectPointerClose.backgroundDown and not props.editable and
            GetFocus() == host.ownerWindow and GetForegroundWindow() == host.ownerWindow:
          host.outsideCloseSequence = sequence
      of snOpen:
        win.queueSelectEvent(root, Event(kind: openChange, open: true))
      else: discard
    host.pointerClose = SelectPointerClose.none
  # A request that no accepted select root claimed is stale (its element was
  # retired); dropping it keeps the single slot available for real input.
  win.selectContext.clearRequest()

proc disposeSelects(win: Win32Backend) =
  var roots: seq[NodeHandle]
  for root in win.selects.keys: roots.add(root)
  var first: ref CatchableError
  for root in roots:
    try: win.dropSelectHost(root)
    except CatchableError as error:
      if first == nil: first = error
      else: first.msg.add("; select cleanup: " & error.msg)
  win.selectRects.clear()
  if first != nil: raise first

# Geometry helpers that are implemented after this section.
proc measureControl*(win: Win32Backend, entity: MountedEntity,
                     available: DipSize): DipSize
proc placeOverlayBoxes(win: Win32Backend, root: NodeHandle,
                       boxes: seq[LayoutBox], dpi: int,
                       source = "placeLevel")

proc popoverBody(win: Win32Backend, handle: NodeHandle): bool

# --- non-modal popovers -----------------------------------------------------
# The panel is a real owned window of the trigger's top-level window: the owner
# stays enabled, nothing is globally topmost, and only an ordinary turn shows,
# places, focuses or hides it. Every dismissal is one recorded typed request.

proc popoverRootOf(win: Win32Backend, handle: NodeHandle): NodeHandle =
  ## The nearest enclosing popover root, including the node itself.
  var current = handle
  var depth = 0
  while current != NoHandle:
    let entity = win.entityOf(current)
    if entity.handle == NoHandle: return NoHandle
    if entity.popover.isSome: return current
    current = entity.parent
    inc depth
    if depth > MaxDepth: return NoHandle
  NoHandle

proc popoverChildControl(win: Win32Backend, root: NodeHandle,
                         role: UiRole): NativeControl =
  ## Works in prepare as well as in a published turn: children come from the
  ## merged candidate view and their windows from prepared or controls.
  template scan(entities: untyped) =
    for handle, entity in entities:
      if entity.parent != root: continue
      let control = if win.controls.hasKey(handle):
          win.controls[handle] else: win.prepared.getOrDefault(handle)
      if control == nil: continue
      let found = standardRoleOf(control)
      if found.isSome and found.get == role: return control
  scan(win.candidate)
  scan(win.current)
  nil

proc popoverTriggerControl(win: Win32Backend, root: NodeHandle): NativeControl =
  win.popoverChildControl(root, UiRole.popoverTrigger)

proc popoverContentControl(win: Win32Backend, root: NodeHandle): NativeControl =
  win.popoverChildControl(root, UiRole.popoverContent)

proc popoverPanelOwner(win: Win32Backend, trigger: NativeControl): HWND =
  ## Strict non-topmost ownership: the panel is owned by the trigger's top-level
  ## window, so a popover inside a dialog stays above that dialog only.
  if trigger == nil or trigger.window == nil: return nil
  let top = GetAncestor(trigger.window, 2'u32) # GA_ROOT
  if top != nil: top else: win.host.windowHandle

proc queuePopoverEvent(win: Win32Backend, root: NodeHandle, event: Event): uint64 =
  let control = win.controls.getOrDefault(root)
  if control == nil or control.window == nil or not control.armed: return
  if win.session == nil or win.session.closing or win.session.disposed or
      win.session.faulted: return
  if not win.modalAllows(root):
    inc win.stats.popoverGateDrops
    return
  if win.sequence >= high(uint64) - 1: fail("native event sequence exhausted")
  inc win.sequence
  inc win.stats.popoverRequests
  if win.session.enqueue(EventEnvelope(session: win.sessionId,
      mountGeneration: win.generation, bindingGeneration: control.binding,
      handle: root, sequence: win.sequence, observedRevision: win.revision,
      event: event, source: sourceUser)):
    result = win.sequence
  discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

proc requestPopoverState(win: Win32Backend, root: NodeHandle, want: bool,
                          source = "unspecified"): uint64 {.discardable.} =
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.popover.isNone:
    when defined(leafProtocolProbes):
      echo "POPREQSKIP root=", uint64(root), " want=", want, " reason=no-entity"
    return
  let props = entity.popover.get
  if want:
    let trigger = win.popoverTriggerControl(root)
    if trigger == nil or trigger.window == nil:
      when defined(leafProtocolProbes):
        echo "POPREQSKIP root=", uint64(root), " want=", want, " reason=no-trigger"
      return
    if IsWindowEnabled(trigger.window) == 0 or IsWindowVisible(trigger.window) == 0:
      when defined(leafProtocolProbes):
        echo "POPREQSKIP root=", uint64(root), " want=", want, " reason=trigger-unusable"
      return
    let content = win.popoverContentControl(root)
    if content == nil:
      when defined(leafProtocolProbes):
        echo "POPREQSKIP root=", uint64(root), " want=", want, " reason=no-content"
      return
  if props.open == want:
    when defined(leafProtocolProbes):
      echo "POPREQSKIP root=", uint64(root), " want=", want,
        " reason=already-want source=", source
    return
  when defined(leafProtocolProbes):
    echo "POPREQ root=", uint64(root), " want=", want, " source=", source
  win.queuePopoverEvent(root, Event(kind: openChange, open: want))

proc popoverOwnerClick(win: Win32Backend, owner, previous: HWND) =
  # WA_CLICKACTIVE reaches USER32's owner before it takes focus from the panel.
  for host in win.popovers.values:
    host.ownerClickActivation = host.ownerWindow == owner and previous != nil and
      host.isVisible and host.panelHandle == previous and host.focusInside()

proc popoverPointerButton(win: Win32Backend, target: HWND) =
  ## A real button press outside every visible panel's owned scope asks once for
  ## that panel to close. Clicks inside the panel, its children or an owned popup
  ## (an inner select) are internal and never produce a request.
  if win.popovers.len == 0 or target == nil: return
  for root in win.popovers.keys:
    let host = win.popovers[root]
    let fromPanel = host.ownerClickActivation
    host.ownerClickActivation = false
    if not host.isVisible or host.isWithinPanel(target): continue
    let owner = host.ownerWindow
    let background = fromPanel and GetFocus() == owner and
      GetAncestor(target, 2'u32) == owner and
      (target == owner or (cast[uint32](GetWindowLongW(target, GWL_STYLE)) and WS_TABSTOP) == 0)
    let sequence = win.requestPopoverState(root, false, "pointer-outside")
    if background and sequence != 0: host.outsideCloseSequence = sequence

proc requestPopoverToggle(win: Win32Backend, root: NodeHandle) =
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.popover.isNone: return
  win.requestPopoverState(root, not entity.popover.get.open)

proc popoverOwnerOfRoot(win: Win32Backend, root: NodeHandle): HWND =
  ## The owning window for a panel whose trigger window is not available yet
  ## (a panel body inside a modal surface is prepared as part of that group).
  var current: NodeHandle = win.entityOf(root).parent
  var depth = 0
  while current != NoHandle and depth <= MaxDepth:
    let entity = win.entityOf(current)
    if entity.handle == NoHandle: break
    if entity.overlay.isSome and win.overlays.hasKey(current):
      return win.overlays[current].surfaceHandle
    current = entity.parent
    inc depth
  win.host.windowHandle

proc ensurePopoverHost(win: Win32Backend, root: NodeHandle): Win32Popover =
  ## Creates a hidden panel the first time an accepted popover needs one.
  if win.popovers.hasKey(root): return win.popovers[root]
  let entity = win.entityOf(root)
  if entity.handle == NoHandle or entity.popover.isNone: return nil
  let trigger = win.popoverTriggerControl(root)
  var owner: HWND
  if trigger != nil and trigger.window != nil:
    owner = win.popoverPanelOwner(trigger)
  else:
    # Prepare may create the body before the trigger control is reachable; the
    # owner then comes from the enclosing modal surface or the page window.
    owner = win.popoverOwnerOfRoot(root)
  if owner == nil: return nil
  let host = newPopover(win.calls, owner, win.host.windowHandle,
    (if trigger != nil: trigger.window else: nil), win.theme, entity.popover.get)
  win.popovers[root] = host
  inc win.stats.livePopovers
  try:
    host.openWindows()
  except CatchableError as error:
    # A panel that never finished construction is rolled back completely: its
    # class registration and cookie receipt are released and no host stays
    # tracked, so the next accepted revision builds a new instance instead of
    # patching a half-open one. A rollback that itself fails keeps the receipt
    # and reports both failures rather than pretending the state is clean.
    let rollback = host.closeWindows()
    if rollback == nil:
      win.popovers.del(root)
      win.popoverRects.del(root)
      dec win.stats.livePopovers
      error.msg.add("; popover panel construction rolled back")
    else:
      error.msg.add("; popover panel rollback failed: " & rollback.msg)
    raise error
  host

proc dropPopoverHost(win: Win32Backend, root: NodeHandle) =
  when defined(leafProtocolProbes):
    echo "DROPHOST root=", uint64(root)
  let host = win.popovers.getOrDefault(root)
  if host == nil: return
  try:
    if host.isVisible: host.hide()
  except CatchableError: discard
  let failure = host.closeWindows()
  if failure != nil: raise failure
  win.popovers.del(root)
  win.popoverRects.del(root)
  dec win.stats.livePopovers

proc popoverContentParent(win: Win32Backend, entity: MountedEntity): HWND =
  ## A panel body must have a real panel window: a structural miss fails the
  ## prepare instead of silently falling back to the page.
  let root = win.popoverRootOf(entity.handle)
  if root == NoHandle:
    fail("popover content has no enclosing popover root: " & entity.nodeId)
  let host = win.ensurePopoverHost(root)
  if host == nil:
    fail("popover panel window is unavailable: " & entity.nodeId)
  host.panelHandle

proc popoverFocusables(win: Win32Backend, content: NativeControl): seq[NativeControl] =
  ## The panel's own focus order: depth-first over the accepted content subtree
  ## only, so Tab never leaves the panel except at a boundary request.
  if content == nil: return
  for control in win.subtreeControls(content.entity.handle, true):
    if usableFocus(control): result.add(control)

proc popoverPixels(win: Win32Backend, host: Win32Popover, content: NativeControl,
                   props: PopoverProps): tuple[x, y, width, height: int32,
    widthDip, heightDip: float64] =
  ## Measure the panel body, then anchor it from the trigger's real rectangle and
  ## the monitor work area. A body that cannot fit raises before any publish.
  var frame: RECT
  if win.calls.windowRect(host.triggerWindow, addr frame) == 0:
    nativeError("GetWindowRect popover trigger")
  let dpi = win.calls.dpi(host.triggerWindow)
  if dpi == 0: nativeError("GetDpiForWindow popover trigger")
  let scale = float64(dpi) / 96.0
  host.scale = scale
  var work = workArea(win.calls, host.triggerWindow)
  if not work.known: work = workArea(win.calls, win.host.windowHandle)
  if not work.known: fail("popover panel requires a known monitor work area")
  let widthDip = props.popoverWidth
  let available = DipSize(width: widthDip,
    height: max(1.0, work.height - 2.0 * PopoverMargin))
  let natural = measureSubtree(withoutScrollBodies(win.current), content.entity.handle, available,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      win.measureControl(entity, available))
  if natural.height < 1.0: fail("popover panel measured an empty body")
  let placement = planPopoverPlacement(
    float64(frame.left) / scale, float64(frame.top) / scale,
    float64(frame.right - frame.left) / scale,
    float64(frame.bottom - frame.top) / scale,
    widthDip, natural.height, work.x, work.y, work.width, work.height,
    props.side, props.align, props.popoverOffset)
  (int32(round(placement.x * scale)), int32(round(placement.y * scale)),
   max(1'i32, int32(round(placement.width * scale))),
   max(1'i32, int32(round(placement.height * scale))),
   placement.width, placement.height)

proc layoutScrollAreas(win: Win32Backend)

proc layoutPopoverContent(win: Win32Backend, content: NativeControl,
                          widthDip, heightDip: float64, dpi: int) =
  ## Lay out only the panel body inside the panel's client area. Parent-relative
  ## placement makes the content root start at the client origin.
  let rect = DipRect(x: 0, y: 0, width: widthDip, height: heightDip)
  let boxes = layoutSubtree(withoutScrollBodies(win.current), content.entity.handle, rect, rect,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      win.measureControl(entity, available))
  win.placeOverlayBoxes(content.entity.handle, boxes, dpi, "popoverBody")
  win.layoutScrollAreas()

proc popoverTabFrom(win: Win32Backend, root: NodeHandle): bool =
  ## Tab pressed on a real control inside the panel body: walk the panel's own
  ## order. At a boundary the direction is kept pending and only a typed close
  ## request is sent: focus moves after the caller accepts, never before.
  let content = win.popoverContentControl(root)
  if content == nil: return false
  let candidates = win.popoverFocusables(content)
  if candidates.len == 0: return false
  let current = GetFocus()
  let shift = (GetKeyState(0x10) and 0x8000) != 0
  var index = -1
  for position, control in candidates:
    if control.window == current: index = position
  if index < 0: return false
  let next = index + (if shift: -1 else: 1)
  if next >= 0 and next < candidates.len:
    discard SetFocus(candidates[next].window)
    return true
  let host = win.popovers.getOrDefault(root)
  if host != nil:
    host.pendingTab = (if shift: -1 else: 1)
    # The request below is this input's one request: mark it so the next turn
    # does not send a duplicate for the same pending boundary.
    host.requestPending = true
  win.requestPopoverState(root, false, "body-tab-boundary")
  true

proc popoverContentOwner(win: Win32Backend, handle: NodeHandle): NodeHandle =
  ## The nearest enclosing panel body of a control.
  var current = handle
  var depth = 0
  while current != NoHandle and depth <= MaxDepth:
    let entity = win.entityOf(current)
    if entity.handle == NoHandle: return NoHandle
    if entity.props.standardUi.isSome and
        entity.props.standardUi.get.role == UiRole.popoverContent:
      return current
    current = entity.parent
    inc depth
  NoHandle

proc openSelectPopupIn(win: Win32Backend, body: NodeHandle): HWND =
  ## Innermost real select scope that is accepted open and published. Keyboard
  ## cancel belongs to it first, whatever window happens to hold focus.
  if body == NoHandle: return nil
  for handle, entity in win.current:
    if entity.select.isNone: continue
    if win.popoverContentOwner(handle) != body: continue
    if not win.modalAllows(handle): continue
    let host = win.selects.getOrDefault(handle)
    if host != nil and host.isVisible and host.popupHandle != nil:
      return host.popupHandle
  nil

proc popoverKeyFrom(win: Win32Backend, control: NativeControl, key: int32): bool =
  ## Esc/Tab from a child of a panel body belong to that popover: the panel
  ## window itself only sees keys when it holds focus, so a focused EDIT/BUTTON
  ## inside the body must forward the same typed requests.
  if control == nil or control.entity.handle == NoHandle: return false
  if not win.popoverBody(control.entity.handle): return false
  let root = win.popoverRootOf(control.entity.handle)
  if root == NoHandle: return false
  # Innermost real scope first: a published select popup inside this body owns
  # the cancel. If the caller ignores that request the key must not bubble up and
  # close the panel, so this path always consumes it.
  let body = win.popoverContentOwner(control.entity.handle)
  let inner = win.openSelectPopupIn(body)
  case key
  of 0x1B: # VK_ESCAPE
    if inner != nil:
      # Same channel the popup already handles: its own Esc records one typed
      # close request; nothing here rewrites accepted state.
      discard PostMessageW(inner, 0x0100'u32, WPARAM(0x1B), 0)
      return true
    win.requestPopoverState(root, false)
    true
  of 0x09: # VK_TAB
    # While an inner select is open it owns Tab traversal and its own boundary.
    if inner != nil: return false
    win.popoverTabFrom(root)
  else: false

proc movePopoverFocus(win: Win32Backend, root: NodeHandle, content: NativeControl,
                      trigger: NativeControl, direction: int, fromContent: bool) =
  ## Tab inside the panel walks the panel's own controls; at the boundary it
  ## requests close and moves in the owner's focus domain (never a second loop).
  if direction == 0:
    if trigger != nil and trigger.window != nil and
        IsWindowVisible(trigger.window) != 0 and IsWindowEnabled(trigger.window) != 0:
      discard SetFocus(trigger.window)
    return
  if fromContent:
    let candidates = win.popoverFocusables(content)
    if candidates.len > 0:
      let current = GetFocus()
      var index = -1
      for position, control in candidates:
        if control.window == current: index = position
      if index >= 0:
        let target = index + direction
        if target >= 0 and target < candidates.len:
          discard SetFocus(candidates[target].window)
          return
  if trigger != nil and trigger.window != nil:
    win.moveSelectFocus(trigger, direction)

proc popoverTurn(win: Win32Backend) =
  ## Ordinary-turn panel work. Recorded user intent is delivered first (one
  ## request per input, regardless of temporary owner visibility), then the
  ## accepted state decides show/hide, then pending tab direction is consumed.
  if win.session == nil: return
  var stale: seq[NodeHandle]
  for root in win.popovers.keys:
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.popover.isNone: stale.add(root)
  for root in stale: win.dropPopoverHost(root)
  var roots: seq[NodeHandle]
  # Borrow only during discovery: copying every MountedEntity per paint is costly.
  for handle, entity in win.current.mpairs:
    if entity.popover.isSome: roots.add(handle)
  roots.sort(proc(a, b: NodeHandle): int = cmp(uint64(a), uint64(b)))
  for root in roots:
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.popover.isNone: continue
    let props = entity.popover.get
    let trigger = win.popoverTriggerControl(root)
    let content = win.popoverContentControl(root)
    if trigger == nil or trigger.window == nil or content == nil: continue
    let host = win.ensurePopoverHost(root)
    if host == nil: continue
    host.ownerClickActivation = false # expired if not consumed by this message dispatch
    if host.panelDead:
      let failure = host.closePanelWindow()
      if failure != nil: raise failure
      win.popoverRects.del(root)
    host.setTheme(win.theme)
    if host.triggerWindow != trigger.window:
      # The trigger is only the anchor: with the same owning top-level the panel
      # and its live body children are kept and only geometry is invalidated.
      # A cross-owner move is rejected in prepare, never patched here.
      host.triggerWindow = trigger.window
      win.popoverRects.del(root)
    if host.props.name != props.name or host.props.side != props.side or
        host.props.align != props.align or host.props.sideOffset != props.sideOffset or
        host.props.width != props.width:
      host.applyProps(props, win.theme)
    # 1) Deliver recorded user intent exactly once, whatever the current
    #    temporary visibility is (a lifecycle hide must not swallow it).
    if host.hasTab():
      host.pendingTab = host.takeTab()
      host.requestPending = false
    var dismissal: PopoverDismiss
    let hadDismissal = host.takeDismiss(dismissal)
    if hadDismissal:
      host.requestPending = false
    if (host.pendingTab != 0 or hadDismissal) and not host.requestPending:
      host.requestPending = true
      win.requestPopoverState(root, false,
        if hadDismissal: "panel-dismiss:" & $dismissal else: "panel-tab")
    # 2) Accepted state decides publication.
    let allowed = win.modalAllows(root)
    var ownerVisible = true
    if host.ownerWindow != nil:
      let rootOwner = GetAncestor(host.ownerWindow, 3'u32) # GA_ROOTOWNER
      if (rootOwner != nil and IsIconic(rootOwner) != 0) or
          IsWindowVisible(host.ownerWindow) == 0:
        ownerVisible = false
    let publish = props.open and allowed and ownerVisible and
      IsWindowVisible(trigger.window) != 0 and IsWindowEnabled(trigger.window) != 0
    when defined(leafProtocolProbes):
      if win.popovers.len != 0:
        echo "POPSTATE root=", uint64(root), " publish=", publish,
          " acceptedOpen=", props.open, " ownerVisible=", ownerVisible,
          " shown=", host.shown, " visible=", (if host.isVisible: 1 else: 0)
    if not publish:
      if not host.isVisible and host.shown:
        host.noteTemporaryHidden()
      if host.isVisible:
        let hadFocus = host.focusInside()
        let owner = host.ownerWindow
        let returnOutside = host.returnOutsideFocus and not props.open and allowed and ownerVisible and
          IsWindowEnabled(owner) != 0 and GetForegroundWindow() == owner and GetFocus() == owner
        host.hide()
        inc win.stats.popoverCloses
        let tabDirection = host.pendingTab
        host.pendingTab = 0
        host.requestPending = false
        if tabDirection != 0:
          win.movePopoverFocus(root, content, trigger, tabDirection, hadFocus)
        elif hadFocus or (returnOutside and usableFocus(trigger) and
            GetForegroundWindow() == owner and GetFocus() == owner):
          win.movePopoverFocus(root, content, trigger, 0, true)
      continue
    # 3) Publish geometry only after the accepted state allows it.
    var px: tuple[x, y, width, height: int32, widthDip, heightDip: float64]
    try:
      px = win.popoverPixels(host, content, props)
    except ValueError:
      inc win.stats.popoverRejects
      if win.theme.hasRuntimeUiTheme and host.isVisible:
        let hadFocus=host.focusInside()
        host.hide()
        win.popoverRects.del(root)
        if hadFocus and usableFocus(trigger):win.movePopoverFocus(root,content,trigger,0,true)
      continue
    if not host.isVisible:
      host.place(px.x, px.y, px.width, px.height)
      host.show()
      host.requestPending = false
      win.layoutPopoverContent(content, px.widthDip, px.heightDip,
        int(win.calls.dpi(host.triggerWindow)))
      let candidates = win.popoverFocusables(content)
      if candidates.len > 0:
        discard SetFocus(candidates[0].window)
      elif host.panelHandle != nil:
        discard SetFocus(host.panelHandle)
      win.popoverRects[root] = (px.x, px.y, px.width, px.height)
      inc win.stats.popoverShows
    else:
      # The panel stayed visible, but a refused turn can rebuild the body
      # subtree: the new controls carry no recorded visibility and the old
      # windows are gone. Re-assert the accepted body instead of trusting
      # isVisible alone, which would leave a rebuilt close control invisible
      # and unclickable while the panel around it looks open.
      if content != nil and (content.appliedVisible != some(true) or
          IsWindowVisible(content.window) == 0):
        win.layoutPopoverContent(content, px.widthDip, px.heightDip,
          int(win.calls.dpi(host.triggerWindow)))
        host.clearNeedsLayout()
      let before = win.popoverRects.getOrDefault(root)
      if (px.x, px.y, px.width, px.height) != before:
        host.place(px.x, px.y, px.width, px.height)
        win.popoverRects[root] = (px.x, px.y, px.width, px.height)
        inc win.stats.popoverRepositions
      if host.needsLayoutNow:
        win.layoutPopoverContent(content, px.widthDip, px.heightDip,
          int(win.calls.dpi(host.triggerWindow)))
        host.clearNeedsLayout()

proc disposePopovers(win: Win32Backend) =
  var roots: seq[NodeHandle]
  for root in win.popovers.keys: roots.add(root)
  var first: ref CatchableError
  for root in roots:
    try: win.dropPopoverHost(root)
    except CatchableError as error:
      if first == nil: first = error
      else: first.msg.add("; popover cleanup: " & error.msg)
  win.popoverRects.clear()
  if first != nil: raise first

proc enqueueControlEvent(win: Win32Backend, control: NativeControl, kind: EventKind,
               phase = compositionNone,key=none(StructuredKey),value="",data=none(DataGesture),
               unread=none(int),history=none(uint64),selectionOnly=false,carousel=none(CarouselIntent),
               workspace=none(WorkspaceAction),speech=none(SpeechNotice)):uint64 =
  if not control.armed or control.setterDepth != 0 or win.session == nil or
      win.session.closing or win.session.disposed or win.session.faulted: return
  if kind in {change,submit} and control.entity.props.standardUi.isSome and
      control.entity.props.standardUi.get.readOnly:return
  let hidden=win.hasWorkspace and not win.session.workspaceInputEligible(control.handle)
  if hidden and (kind!=change or control.entity.kind notin {NodeKind.input,NodeKind.checkbox,NodeKind.toggle}):
    return
  if not hidden and not win.modalAllows(control.entity.handle):
    # A background or outer-level control can still be reached through UIA
    # Invoke/Value or a stale message; its event never leaves the backend.
    inc win.overlayGateDrops
    return
  inc win.sequence
  var event = Event(kind: kind, composition: phase, structuredKey:key,value:value,dataGesture:data,unreadMessages:unread,historyGeneration:history,carouselIntent:carousel,workspaceAction:workspace,speechNotice:speech)
  if control.entity.kind == NodeKind.input:
    if kind!=click:event.value=control.readText()
    if kind==change:
      let selected=control.selection()
      if control.entity.document.isSome:
        event.documentSelection=some(TextRange(first:selected.anchor,last:selected.caret))
        event.documentSelectionOnly=selectionOnly
      if not selectionOnly:
        control.editor.observeEditor(ControlValue(text:event.value),phase,selected,win.sequence)
        if win.hasWorkspace:control.workspaceEditRevision=win.revision
  elif control.entity.kind in {NodeKind.checkbox, NodeKind.toggle}:
    let raw = win.calls.send(control.window, BM_GETCHECK, 0, 0)
    if control.entity.props.control.checkState.isSome:
      event.checkState = some(case raw
        of 1: CheckState.on
        of 2: CheckState.mixed
        else: CheckState.off)
      event.checked = raw == 1
    else:
      event.checked = raw != 0
    control.editor.observeEditor(ControlValue(isCheck: true, checked: event.checked,
      checkState: event.checkState),
      compositionNone, Selection16(), win.sequence)
  if hidden:
    # Genuine native completion/notification still owns its edit observation.
    # Defer only native reconciliation, never a business envelope.
    control.workspaceRejectedThrough=win.sequence
    if event.documentSelection.isSome:control.documentSelectionSequence=win.sequence
    win.workspaceSweep=true
    if win.calls.postMessage(win.host.windowHandle,WM_HOST_TICK,0,0)==0:
      nativeError("PostMessageW hidden workspace edit")
    return
  if win.session.enqueue(EventEnvelope(session: win.sessionId,
    mountGeneration: win.generation, bindingGeneration: control.binding,
    handle: control.entity.handle, sequence: win.sequence,
    observedRevision: win.revision, event: event, source: sourceUser)):
    result=win.sequence
    if event.documentSelection.isSome:control.documentSelectionSequence=result
    discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

proc sendEvent(win:Win32Backend,control:NativeControl,kind:EventKind,
    phase=compositionNone,key=none(StructuredKey),value="") =
  discard win.enqueueControlEvent(control,kind,phase,key,value)

proc captureNavigation(win: Win32Backend, message: UINT, wp: WPARAM, lp: LPARAM): bool =
  let input = navigationInput(message, wp, lp)
  if input == noNavigationInput or win.session == nil or not win.bound or
      win.session.closing or win.session.disposed or win.session.faulted: return false
  var target: NativeControl
  for control in win.controls.values:
    if control.acceptedNavigation.isSome:
      if target != nil: return false # No implicit choice between stacks.
      target = control
    if control.entity.kind == NodeKind.input and
        control.editor.phase in {compositionStart, compositionUpdate, compositionResult}:
      return false
  if target == nil or not target.armed or not target.backEnabled or
      target.window == nil or target.acceptedNavigation.get.depth <= 1: return false
  if input == repeatedBackKey: return true
  if win.sequence >= high(uint64) - 1: fail("native event sequence exhausted")
  let request = advanceBackRequest(nextBackRequest)
  inc win.sequence
  var fact = NavigationBackFact(sessionId: win.sessionId, mountGeneration: win.generation,
    handle: target.entity.handle.raw, bindingGeneration: target.binding,
    observedRevision: win.revision, sequence: win.sequence, requestId: request,
    navigation: target.acceptedNavigation.get, phase: NavigationBackPhase.begin)
  if not win.session.queueNavigation(fact): return false
  inc win.sequence
  fact.sequence = win.sequence
  fact.phase = NavigationBackPhase.confirm
  result = win.session.queueNavigation(fact)
  if result: discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

const
  wmSliderRangeValue = WM_APP + 39
  wmDisclosureState = WM_APP + 40
  tbGetPos = 0x0400'u32
  tbGetRangeMax = 0x0402'u32
  tbSetPos = 0x0405'u32
  tbSetRangeMin = 0x0407'u32
  tbSetRangeMax = 0x0408'u32
  tbSetPageSize = 0x0415'u32
  tbSetLineSize = 0x0417'u32

proc sliderProps(entity:MountedEntity):Option[tuple[range:DecimalRange,value:int]] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.slider
  else:none(tuple[range:DecimalRange,value:int])

proc uiRoleIs(entity:MountedEntity,role:UiRole):bool =
  entity.props.standardUi.isSome and entity.props.standardUi.get.role==role

proc rangeProps(entity:MountedEntity):Option[tuple[range:DecimalRange,value:int]] =
  if entity.uiRoleIs(UiRole.galleryDivider):
    let spec=entity.props.standardUi.get.split.get
    return some((DecimalRange(minimum:spec.minimum,maximum:spec.maximum,step:1),spec.ratio))
  if entity.uiRoleIs(UiRole.galleryWorkspaceDivider):
    return some((DecimalRange(minimum:MinDockRatio,maximum:MaxDockRatio,step:1),
                 entity.props.standardUi.get.workspaceRatio))
  entity.sliderProps

proc sliderReadOnly(entity:MountedEntity):bool =
  entity.props.standardUi.isSome and entity.props.standardUi.get.readOnly

proc setSliderPosition(win:Win32Backend,control:NativeControl,value:int) =
  inc control.setterDepth
  defer:dec control.setterDepth
  discard win.calls.send(control.window,tbSetPos,1,LPARAM(value))

proc sliderCanRequest(win:Win32Backend,control:NativeControl):bool =
  control.armed and control.setterDepth==0 and win.session!=nil and not win.session.closing and
    not win.session.disposed and not win.session.faulted and win.modalAllows(control.handle) and
    control.entity.props.control.enabled.get(true) and not control.entity.sliderReadOnly

proc requestSlider(win:Win32Backend,control:NativeControl,value:int):bool =
  if not win.sliderCanRequest(control):return false
  let s=control.entity.rangeProps.get
  if not s.range.acceptsNumber(value):return false
  let previous=if control.sliderObserved==0:s.value else:control.sliderProposed
  if previous==value:return true
  inc win.sequence
  result=win.session.enqueue(EventEnvelope(session:win.sessionId,mountGeneration:win.generation,
    bindingGeneration:control.binding,handle:control.handle,sequence:win.sequence,
    observedRevision:win.revision,event:Event(kind:change,value: $value),source:sourceUser))
  if result:
    control.sliderObserved=win.sequence
    control.sliderProposed=value
    discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)

proc sendSlider(win:Win32Backend,receiver:HWND,wp:WPARAM,lp:LPARAM):bool =
  if lp==0:return false
  let window=cast[HWND](lp)
  for control in win.controls.values:
    if control.window!=window or control.entity.sliderProps.isNone:continue
    if receiver!=control.parentWindow or GetParent(window)!=receiver or
        controlsByCookie.getOrDefault(control.cookie)!=control:return false
    if not control.armed or control.setterDepth!=0:return true
    let s=control.entity.sliderProps.get
    let raw=int(win.calls.send(window,tbGetPos,0,0))
    let snapped=s.range.rangePosition(raw)
    let queued=(wp and 0xffff)<=8 and win.requestSlider(control,snapped)
    let shown=if queued:snapped
      elif control.sliderObserved!=0 and not control.entity.sliderReadOnly:control.sliderProposed
      else:s.value
    if shown!=raw:win.setSliderPosition(control,shown)
    return true

proc structuredEditKey(control:NativeControl,key:WPARAM):Option[StructuredKey] =
  let props=control.entity.props.standardUi
  if props.isNone or props.get.editKeys==StructuredKeys.none:return
  let keys=props.get.editKeys
  let ctrl=(GetKeyState(0x11) and 0x8000'i16)!=0
  let route=case key
    of 38: (if keys in {StructuredKeys.number,StructuredKeys.time}:
      some(StructuredKey.up) else:none(StructuredKey))
    of 40: (if keys in {StructuredKeys.number,StructuredKeys.time}:
      some(StructuredKey.down) else:none(StructuredKey))
    of 36,35:
      if ctrl and keys in {StructuredKeys.number,StructuredKeys.time}:
        some(if key==36:StructuredKey.first else:StructuredKey.last)
      else:none(StructuredKey)
    of 27:
      if keys==StructuredKeys.calendar:some(StructuredKey.escape)
      else:none(StructuredKey)
    else:none(StructuredKey)
  route

proc stopToast(control:NativeControl) =
  if control.toastTimer==0:return
  if KillTimer(control.window,control.toastTimer)==0:nativeError("KillTimer notification")
  control.toastTimer=0

proc rememberToastFocus(win:Win32Backend,control:NativeControl) =
  let ui=control.entity.props.standardUi
  if ui.isSome and ui.get.toast.isSome and control.window==GetFocus():
    win.notificationFocus=ui.get.toast.get.fallback
    win.notificationSource=control.window

proc updateToastTimer(control:NativeControl) =
  let ui=control.entity.props.standardUi
  if ui.isNone or ui.get.toast.isNone:
    control.stopToast()
    control.toastGeneration=0
    control.toastGate.resetToast(0)
    return
  let toast=ui.get.toast.get
  if toast.generation==control.toastGeneration:return
  control.stopToast()
  if toast.milliseconds>0:
    inc nextToastTimer
    if nextToastTimer==0:fail("notification timer identities exhausted")
    let token=SetTimer(control.window,nextToastTimer,UINT(toast.milliseconds),nil)
    if token==0:nativeError("SetTimer notification")
    control.toastTimer=token
  control.toastGeneration=toast.generation
  control.toastGate.resetToast(toast.generation)

proc requestToast(win:Win32Backend,control:NativeControl,reason:ToastDismissal) =
  if not control.armed or not win.modalAllows(control.handle) or
      IsWindowEnabled(control.window)==0:return
  if not control.toastGate.claimToast(control.toastGeneration,reason):return
  var sequence:uint64
  try:
    control.stopToast()
    sequence=win.enqueueControlEvent(control,click,value=(if reason==ToastDismissal.timeout:"timeout" else:""))
  finally:
    control.toastGate.queueToast(sequence)

proc menuReceipt(win:Win32Backend,control:NativeControl):MenuReceipt =
  if control==nil or control.window==nil or not control.armed or
      win.controls.getOrDefault(control.handle)!=control or
      controlsByCookie.getOrDefault(control.cookie)!=control or IsWindow(control.window)==0 or
      IsWindowEnabled(control.window)==0 or IsWindowVisible(control.window)==0 or
      not win.modalAllows(control.handle) or win.closed or win.session==nil or
      win.session.closing or win.session.disposed or win.session.faulted:return
  if win.hasWorkspace and not win.session.workspaceInputEligible(control.handle):return
  let ui=control.entity.props.standardUi
  if ui.isNone or ui.get.role!=UiRole.galleryMenuTrigger:return
  let owner=GetAncestor(control.window,2) # GA_ROOT
  if owner==nil or IsWindow(owner)==0 or IsWindowVisible(owner)==0 or IsWindowEnabled(owner)==0:return
  MenuReceipt(trigger:cast[uint](control.window),owner:cast[uint](owner),
    binding:control.binding,cookie:control.cookie,revision:win.revision,usable:true)

proc menuTurn(win:Win32Backend) =
  if win.menuPending==NoHandle or win.menuRunning:return
  let handle=win.menuPending
  win.menuPending=NoHandle
  if win.hasWorkspace and not win.session.workspaceInputEligible(handle,win.menuPendingRevision):return
  let control=win.controls.getOrDefault(handle)
  let before=win.menuReceipt(control)
  if not before.usable:return
  let choices=control.entity.props.standardUi.get.actions
  win.menuRunning=true
  inc win.depth
  try:
    var selected=nativeMenu(cast[HWND](before.owner),cast[HWND](before.trigger),choices)
    when defined(leafProtocolProbes):
      if selected.len==0:selected=win.menuCancelledSelectionForTest
    if selected.len==0:return
    let live=win.controls.getOrDefault(handle)
    let after=win.menuReceipt(live)
    if after.usable and canCommitMenu(before,after,choices,live.entity.props.standardUi.get.actions,selected):
      win.sendEvent(live,click,value=selected)
  finally:
    when defined(leafProtocolProbes):win.menuCancelledSelectionForTest=""
    dec win.depth
    win.menuRunning=false

proc dismissTip(win:Win32Backend,control:NativeControl) =
  control.tip.hideTip()
  if win.tipOwner==control:win.tipOwner=nil

proc dismissTipOnEscape(win:Win32Backend) =
  let tip=win.tipOwner
  if tip!=nil:
    tip.tipDismissed=true
    win.dismissTip(tip)

proc publishTip(win:Win32Backend,control:NativeControl,help:string) =
  if not win.modalAllows(control.handle) or not usableFocus(control):return
  let owner=GetAncestor(control.window,2)
  if owner==nil:return
  if win.tipOwner!=nil and win.tipOwner!=control:
    win.dismissTip(win.tipOwner)
  control.tip.showTip(control.window,owner,help)
  win.tipOwner=control

proc setupMenu(win:Win32Backend,control:NativeControl) =
  if not win.menuRunning and win.menuPending==NoHandle and win.menuReceipt(control).usable:
    win.menuPending=control.handle
    win.menuPendingRevision=win.revision
    discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)

proc galleryAncestor(win:Win32Backend,handle:NodeHandle,role:UiRole):NodeHandle =
  var e=win.entityOf(handle)
  for i in 0..<MaxDepth:
    if e.handle==NoHandle:break
    if e.uiRoleIs(role):return e.handle
    e=win.entityOf(e.parent)
  NoHandle

func carouselInfo(entity:MountedEntity):Option[CarouselInfo] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.carousel
  else:none(CarouselInfo)

func carouselButton(entity:MountedEntity):Option[CarouselButton] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.carouselButton
  else:none(CarouselButton)

proc windowWithin(root,target:HWND):bool =
  target!=nil and (target==root or IsChild(root,target)!=0)

proc workspaceFeedback(win:Win32Backend,status:NativeControl,text:string) =
  if status==nil or status.window==nil:return
  let caption=checkedWide(text)
  if win.calls.send(status.window,WM_SETTEXT,0,cast[LPARAM](unsafeAddr caption[0]))==0:
    nativeError("WM_SETTEXT workspace preview")

proc cancelWorkspace(win:Win32Backend,restoreFocus:bool) {.raises:[CatchableError].} =
  let drag=win.workspaceDrag
  if drag==nil:return
  win.workspaceDrag=nil # ReleaseCapture can issue a synchronous CAPTURECHANGED.
  var first:ref CatchableError
  if drag.grip.window!=nil and GetCapture()==drag.grip.window and ReleaseCapture()==0:
    first=captureNative("ReleaseCapture workspace")
  let previous=drag.previousControl
  let validFocus=drag.previousFocus==drag.top or (previous!=nil and
    previous.window==drag.previousFocus and controlsByCookie.getOrDefault(previous.cookie)==previous)
  if restoreFocus and validFocus and GetFocus()==drag.grip.window and
      windowWithin(drag.top,drag.previousFocus) and IsWindowVisible(drag.previousFocus)!=0 and
      IsWindowEnabled(drag.previousFocus)!=0 and GetForegroundWindow()==drag.top:
    discard SetFocus(drag.previousFocus)
  try:win.workspaceFeedback(drag.status,"拖动标题，或打开布局操作菜单。")
  except CatchableError as error:
    if first==nil:first=error
    else:first.msg.add("; workspace preview cleanup: " & error.msg)
  if first!=nil:raise first

proc workspaceCanRequest(win:Win32Backend,root:NativeControl):bool =
  root!=nil and root.entity.workspaceMeta.isSome and not root.entity.workspaceMeta.get.disabled and
    root.armed and root.setterDepth==0 and root.window!=nil and win.bound and not win.closed and
    win.session!=nil and not win.session.faulted and not win.session.closing and not win.session.disposed and
    win.modalAllows(root.handle) and IsWindowVisible(root.window)!=0 and IsWindowEnabled(root.window)!=0

proc workspaceRequest(win:Win32Backend,root:NativeControl,action:WorkspaceAction) =
  if not win.workspaceCanRequest(root) or win.depth!=0:return
  let accepted=win.session.acceptedEntity(root.handle).workspaceMeta
  if accepted.isNone or accepted!=root.entity.workspaceMeta:return
  let meta=accepted.get
  if proposeWorkspace(meta.layout,meta.panels,action).isSome:
    discard win.enqueueControlEvent(root,change,workspace=some(action))

proc workspaceGripEnabled(meta:WorkspaceMeta,piece:WorkspacePiece):bool =
  if piece.part==WorkspacePart.divider:return not splitLocked(meta.layout,meta.panels,piece.split)
  for panel in meta.panels:
    if panel.id==piece.id:return not panel.locked
  false

proc workspaceSize(win:Win32Backend,root:NativeControl):tuple[w,h:int32] =
  var client:RECT
  if win.calls.clientRect(root.window,addr client)==0:nativeError("GetClientRect workspace")
  (client.right,client.bottom)

proc workspaceStillDragging(win:Win32Backend,drag:WorkspaceDrag):bool =
  win.workspaceCanRequest(drag.root) and win.controls.getOrDefault(drag.grip.handle)==drag.grip and
    drag.grip.window!=nil and IsWindowVisible(drag.grip.window)!=0 and
    drag.binding==drag.root.binding and drag.geometry==win.workspaceGeometry and GetCapture()==drag.grip.window and GetForegroundWindow()==drag.top and
    IsIconic(drag.top)==0 and win.calls.dpi(drag.root.window)==drag.dpi and win.workspaceSize(drag.root)==drag.size

proc maintainWorkspaceDrag(win:Win32Backend) =
  let drag=win.workspaceDrag
  if drag!=nil and not win.workspaceStillDragging(drag):win.cancelWorkspace(true)

proc workspacePoint(control,root:NativeControl,lp:LPARAM):tuple[client,screen:POINT] =
  result.screen=POINT(x:int32(cast[int16](lp and 0xffff)),y:int32(cast[int16]((lp shr 16) and 0xffff)))
  if ClientToScreen(control.window,addr result.screen)==0:nativeError("ClientToScreen workspace")
  result.client=result.screen
  if ScreenToClient(root.window,addr result.client)==0:nativeError("ScreenToClient workspace")

proc workspaceCaption(action:WorkspaceAction,drag:WorkspaceDrag):string =
  case action.op
  of WorkspaceOp.moveCell:"落点：第 " & $(action.row+1) & " 行 · 第 " & $(action.col+1) & " 列"
  of WorkspaceOp.resizeCell:"目标跨度：" & $action.rowSpan & " 行 × " & $action.colSpan & " 列"
  of WorkspaceOp.splitRatio:"分隔：" & $(float(action.ratio)/10) & "%"
  else:
    let side=case action.op
      of WorkspaceOp.dockLeft:"左缘"
      of WorkspaceOp.dockRight:"右缘"
      of WorkspaceOp.dockTop:"上缘"
      of WorkspaceOp.dockBottom:"下缘"
      else:"标签组"
    "落点：" & drag.labels.getOrDefault(action.target,action.target) & " · " & side

proc workspaceInput(win:Win32Backend,control:NativeControl,message:UINT,wp:WPARAM,lp:LPARAM):bool =
  let receipt=control.entity.workspacePiece
  if receipt.isNone or receipt.get.part notin {WorkspacePart.tab,WorkspacePart.stretch,WorkspacePart.divider}:return
  let piece=receipt.get
  let root=win.controls.getOrDefault(control.entity.parent)
  let key=if message==WM_GETDLGCODE and lp!=0:cast[ptr MSG](lp).wParam else:wp
  let drag=win.workspaceDrag
  let ours=drag!=nil and drag.grip==control
  let grid=root!=nil and root.entity.workspaceMeta.isSome and
    root.entity.workspaceMeta.get.layout.kind==WorkspaceKind.grid
  if message==WM_GETDLGCODE and lp!=0:
    return (ours and key==27) or (piece.part==WorkspacePart.divider and key in [35'u,36'u,37'u,38'u,39'u,40'u]) or
      (grid and key in [37'u,38'u,39'u,40'u])
  if ours and (message in [0x0215'u32,0x001f'u32] or (message in [0x000a'u32,0x0018'u32] and wp==0) or
      (message==WM_KEYDOWN and wp==27)):
    win.cancelWorkspace(true)
    return true
  if ours and message in [WM_KEYDOWN,wmSliderRangeValue]:return true
  if not win.workspaceCanRequest(root) or IsWindowEnabled(control.window)==0 or IsWindowVisible(control.window)==0:
    if ours:win.cancelWorkspace(true)
    return false
  let meta=root.entity.workspaceMeta.get
  if piece.part==WorkspacePart.divider:
    if message==wmSliderRangeValue:
      if uint(wp)==control.cookie:
        win.workspaceRequest(root,WorkspaceAction(op:WorkspaceOp.splitRatio,split:piece.split,
          ratio:clamp(int(lp),MinDockRatio,MaxDockRatio)))
      return true
    if message==WM_KEYDOWN:
      let ratio=control.entity.props.standardUi.get.workspaceRatio
      let next=case wp
        of 37,38:ratio-25
        of 39,40:ratio+25
        of 36:MinDockRatio
        of 35:MaxDockRatio
        else:return false
      win.workspaceRequest(root,WorkspaceAction(op:WorkspaceOp.splitRatio,split:piece.split,
        ratio:clamp(next,MinDockRatio,MaxDockRatio)))
      return true
  elif grid and message==WM_KEYDOWN and wp in [37'u,38'u,39'u,40'u]:
    if not workspaceGripEnabled(meta,piece):return true
    let dr=ord(wp==40)-ord(wp==38)
    let dc=ord(wp==39)-ord(wp==37)
    for slot in meta.layout.cells:
      if slot.id!=piece.id:continue
      let action=if piece.part==WorkspacePart.stretch:
        WorkspaceAction(op:WorkspaceOp.resizeCell,panel:piece.id,rowSpan:slot.rowSpan+dr,colSpan:slot.colSpan+dc)
      else:WorkspaceAction(op:WorkspaceOp.moveCell,panel:piece.id,row:slot.row+dr,col:slot.col+dc)
      win.workspaceRequest(root,action)
      break
    return true
  case message
  of 0x0201: # left button down
    if not workspaceGripEnabled(meta,piece):return false
    if drag!=nil or GetCapture()!=nil or win.depth!=0:return true
    let top=GetAncestor(root.window,2)
    if top==nil or top!=GetForegroundWindow():return true
    let size=win.workspaceSize(root)
    let dpi=win.calls.dpi(root.window)
    if dpi==0:nativeError("GetDpiForWindow workspace")
    let scale=float64(dpi)/96
    let start=workspacePoint(control,root,lp).client
    let held=WorkspaceDrag(root:root,grip:control,previousFocus:GetFocus(),top:top,
      binding:root.binding,geometry:win.workspaceGeometry,dpi:dpi,start:start,size:size,
      plan:planWorkspace(meta,float64(size.w)/scale,float64(size.h)/scale))
    for candidate in win.controls.values:
      if candidate.window==held.previousFocus:held.previousControl=candidate
      if candidate.entity.parent!=root.handle:continue
      let part=candidate.entity.workspacePiece
      if part.isNone:continue
      case part.get.part
      of WorkspacePart.status:held.status=candidate
      of WorkspacePart.body:held.labels[part.get.id]=candidate.entity.label
      else:discard
    discard SetCapture(control.window)
    if GetCapture()!=control.window:nativeError("SetCapture workspace")
    win.workspaceDrag=held
    discard SetFocus(control.window)
    return true
  of 0x0200,0x0202:
    if not ours:return false
    if not win.workspaceStillDragging(drag):
      win.cancelWorkspace(true)
      return true
    let point=workspacePoint(control,root,lp)
    let scale=float64(drag.dpi)/96
    if float64(abs(int64(point.client.x)-int64(drag.start.x)))>=4*scale or
       float64(abs(int64(point.client.y)-int64(drag.start.y)))>=4*scale:drag.moved=true
    var action=none(WorkspaceAction)
    # USER32 intentionally skips STATIC text at a point; an empty grid
    # cell may be reported as the top-level. Require actual same-top hit
    # plus the applied local clipping region before consulting slots.
    let hit=carouselPointerWindow(point.screen)
    let clip=root.appliedClip.get((0,0,0,0))
    if hit!=nil and GetAncestor(hit,2)==drag.top and
        int(point.client.x) in clip.left..<clip.right and int(point.client.y) in clip.top..<clip.bottom:
      if drag.moved:
        action=workspaceDrop(meta,drag.plan,piece,float64(point.client.x)/scale,float64(point.client.y)/scale)
      elif piece.part==WorkspacePart.tab and meta.layout.kind==WorkspaceKind.dock:
        action=some(WorkspaceAction(op:WorkspaceOp.activate,panel:piece.id))
    let eligible=action.isSome and proposeWorkspace(meta.layout,meta.panels,action.get).isSome
    if message==0x0202:
      win.cancelWorkspace(drag.moved)
      if eligible:win.workspaceRequest(root,action.get)
    elif drag.moved:
      let caption=if eligible:workspaceCaption(action.get,drag) else:"此处不能放置（冲突或超出工作区）"
      if caption!=drag.caption:
        win.workspaceFeedback(drag.status,caption)
        drag.caption=caption
    return true
  else:discard

proc carouselAlive(win:Win32Backend,control:NativeControl):bool =
  control!=nil and control.window!=nil and control.armed and control.setterDepth==0 and
    control.owner==win and win.bound and not win.closed and win.session!=nil and
    not win.session.closing and not win.session.disposed and not win.session.faulted and
    win.controls.getOrDefault(control.handle)==control and win.controlFor(control.bindingToken)==control and
    controlsByCookie.getOrDefault(control.cookie)==control and control.entity.carouselInfo.isSome and
    win.modalAllows(control.handle) and IsWindowEnabled(control.window)!=0 and IsWindowVisible(control.window)!=0

proc carouselHit():HWND =
  var xy:POINT
  if GetCursorPos(addr xy)==0:fail("GetCursorPos carousel failed")
  carouselPointerWindow(xy)

proc canTickCarousel(win:Win32Backend,control:NativeControl,hit:HWND):bool =
  if not win.carouselAlive(control) or control.carouselFailed:return false
  let owner=win.host.windowHandle
  let foreground=GetForegroundWindow()
  canPlayCarousel(control.entity.carouselInfo.get,true,windowWithin(control.window,GetFocus()),
    windowWithin(control.window,hit),IsWindowVisible(owner)!=0 and IsIconic(owner)==0 and
      (foreground==owner or foreground==GetAncestor(control.window,2)))

proc finishCarouselHost(lease:CarouselTimerHost) {.raises:[].} =
  let entry=lease.entry
  if entry.phase==epEnded:return
  noteWindowEnded(entry)
  let root=lease.root
  let win=root.owner
  carouselHostsByCookie.del(entry.cookie)
  win.carouselHosts.del(entry.cookie)
  entry.window=nil
  lease.alarm=CarouselAlarm()
  if lease.speech:
    root.speechTimer=nil
    if root.speech!=nil and root.speech.nonce!=0:
      # An unexpected end of this independent deadline lease is not permission
      # to go on listening. Normal close already invalidated the nonce.
      root.speech.forced=true
      if lease.wake!=nil:discard PostMessageW(lease.wake,WM_HOST_TICK,0,0)
  else:root.carouselHost=nil
  lease.root=nil
  lease.wake=nil
  inc win.stats.destroys

proc destroyCarouselHost(win:Win32Backend,lease:CarouselTimerHost) =
  if lease.entry.phase==epEnded:return
  let ok=win.calls.destroyWindow(cast[HWND](lease.entry.window))
  if lease.entry.phase==epEnded:return # WM_NCDESTROY was authoritative.
  if ok==0:nativeError(if lease.speech:"DestroyWindow speech timer host" else:"DestroyWindow carousel timer host")
  lease.finishCarouselHost()

proc revokeCarousel(win:Win32Backend,root:NativeControl) =
  root.carouselFailed=true
  root.carouselGate=CarouselGate()
  win.renewBinding(root)

proc stopCarousel(win:Win32Backend,root:NativeControl,retire=false,teardown=false) =
  let lease=root.carouselHost
  if lease==nil:return
  if root.carouselFailed:
    # A previous double fault is still owned. No periodic/maintenance retries;
    # only an explicit lifetime transition may attempt destruction again.
    if teardown:win.destroyCarouselHost(lease)
    return
  stopCarouselAlarm(retire,
    proc()=lease.alarm.stop(cast[HWND](lease.entry.window),win.calls),
    proc()=win.destroyCarouselHost(lease),
    proc()=win.revokeCarousel(root))

proc createCarouselHost(win:Win32Backend,root:NativeControl,speech=false):CarouselTimerHost
proc startCarousel(win:Win32Backend,root:NativeControl,interval:int,now:uint64)

proc requestCarousel(win:Win32Backend,root:NativeControl,action:CarouselAction,target="") =
  if not win.carouselAlive(root) or root.carouselFailed or win.depth!=0:return
  let current=win.session.acceptedEntity(root.handle).carouselInfo
  if current.isNone or current!=root.entity.carouselInfo:return
  let automatic=action==CarouselAction.tick
  if automatic and not win.canTickCarousel(root,carouselHit()):return
  let intent=carouselIntent(current.get,action,target)
  if intent.fromId=="":return
  let claim=root.carouselGate.claim(automatic)
  if claim==CarouselClaim.refused:return
  if claim==CarouselClaim.supersedesAuto:win.renewBinding(root)
  var sequence:uint64
  try:
    win.stopCarousel(root)
    sequence=win.enqueueControlEvent(root,change,carousel=some(intent))
  finally:root.carouselGate.record(sequence)

proc carouselTimerProc(window:HWND,message:UINT,wp:WPARAM,lp:LPARAM,
                       id:UINT_PTR,data:DWORD_PTR):LRESULT {.stdcall,raises:[].} =
  let lease=carouselHostsByCookie.getOrDefault(data)
  if lease==nil or lease.entry.cookie!=id or lease.entry.window!=cast[pointer](window):
    return DefSubclassProc(window,message,wp,lp)
  if message==WM_NCDESTROY:
    # Keep the callback until irreversible destruction, including owner close.
    discard RemoveWindowSubclass(window,carouselTimerProc,id)
    result=DefSubclassProc(window,message,wp,lp)
    lease.finishCarouselHost()
    return
  if message!=WM_TIMER:return DefSubclassProc(window,message,wp,lp)
  let root=lease.root
  let win=root.owner
  if lease.speech:
    if root.speechTimer==lease and root.speech!=nil and not root.speech.expired and
        not root.speech.faulty and wp!=0 and wp==lease.alarm.timer and monotonicMillis()>=lease.alarm.deadline:
      root.speech.expired=true
      if lease.wake!=nil:discard PostMessageW(lease.wake,WM_HOST_TICK,0,0)
    return 0
  if root.carouselHost!=lease or root.carouselFailed or wp==0 or wp!=lease.alarm.timer:return 0
  let wake=lease.wake
  try:
    let now=monotonicMillis()
    let due=lease.alarm.deadline
    win.stopCarousel(root)
    if now>=due:win.requestCarousel(root,CarouselAction.tick)
    elif win.canTickCarousel(root,carouselHit()):
      win.startCarousel(root,int(due-now),now)
  except CatchableError as error:
    win.markError(error)
    if wake!=nil:discard PostMessageW(wake,WM_HOST_TICK,0,0)
  except Exception as error:
    win.revokeCarousel(root)
    win.markError(newException(UiError,"carousel callback failed: " & error.msg,error))
    if wake!=nil:discard PostMessageW(wake,WM_HOST_TICK,0,0)
  0

proc createCarouselHost(win:Win32Backend,root:NativeControl,speech=false):CarouselTimerHost =
  inc nextCookie
  if nextCookie==0:fail("carousel timer host cookie space exhausted")
  let entry=newEntry(nil,cast[pointer](root.window),root.handle,nextCookie,0,false)
  let lease=CarouselTimerHost(speech:speech,entry:entry,root:root,wake:win.host.windowHandle)
  let cls=checkedWide("STATIC")
  let title=checkedWide("")
  let window=win.calls.createWindow(0,unsafeAddr cls[0],unsafeAddr title[0],WS_CHILD,
    0,0,0,0,root.window,nil,GetModuleHandleW(nil),nil)
  if window==nil:nativeError("CreateWindowExW carousel timer host")
  entry.setEntryWindow(cast[pointer](window),cast[pointer](root.window))
  if speech:root.speechTimer=lease
  else:root.carouselHost=lease
  win.carouselHosts[entry.cookie]=lease
  carouselHostsByCookie[entry.cookie]=lease
  inc win.stats.creates
  try:
    if win.calls.setSubclass(window,carouselTimerProc,entry.cookie,entry.cookie)==0:
      nativeError("SetWindowSubclass carousel timer host")
    noteSubclassInstalled(entry,entry.cookie,uint64(cast[uint](carouselTimerProc)))
  except CatchableError as primary:
    proc revoke() =
      if speech:root.speech.faulty=true
      else:win.revokeCarousel(root)
    stopCarouselAlarm(true,proc()=raise primary,
      proc()=win.destroyCarouselHost(lease),revoke)
  lease

proc startCarousel(win:Win32Backend,root:NativeControl,interval:int,now:uint64) =
  if root.carouselFailed:return
  let lease=if root.carouselHost==nil:win.createCarouselHost(root) else:root.carouselHost
  try:
    lease.alarm.start(cast[HWND](lease.entry.window),win.calls,interval,now)
  except CatchableError as primary:
    stopCarouselAlarm(true,proc()=raise primary,
      proc()=win.destroyCarouselHost(lease),proc()=win.revokeCarousel(root))

func speechConfig(entity:MountedEntity):Option[SpeechConfig] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.speech
  else:none(SpeechConfig)

func speechAction(entity:MountedEntity):Option[SpeechAction] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.speechAction
  else:none(SpeechAction)

proc speechVisible(win:Win32Backend,root:NativeControl,revision=high(uint64)):bool =
  if root==nil or root.speech==nil or root.window==nil or not root.armed or
      root.setterDepth!=0 or win.closed or not win.bound or win.session==nil or
      win.session.closing or win.session.disposed or win.session.faulted or
      win.controls.getOrDefault(root.handle)!=root or controlsByCookie.getOrDefault(root.cookie)!=root or
      win.controlFor(root.bindingToken)!=root or not win.session.workspaceInputEligible(root.handle,revision) or
      not win.modalAllows(root.handle) or IsWindowVisible(root.window)==0 or IsWindowEnabled(root.window)==0:
    return false
  let cfg=win.session.acceptedEntity(root.handle).speechConfig
  if cfg.isNone or cfg!=root.entity.speechConfig:return false
  let top=GetAncestor(root.window,2)
  let page=win.host.windowHandle
  top!=nil and top==GetForegroundWindow() and IsWindowVisible(top)!=0 and IsIconic(top)==0 and
    IsWindowVisible(page)!=0 and IsIconic(page)==0 and IsWindowEnabled(top)!=0

proc speechEligible(win:Win32Backend,root:NativeControl,revision=high(uint64)):bool =
  if not win.speechVisible(root,revision):return false
  let cfg=root.entity.speechConfig.get
  cfg.enabled and cfg.pin.isSome

proc speechPermissionGate(cookie,nonce:uint):cint {.cdecl,raises:[].} =
  let root=controlsByCookie.getOrDefault(cookie)
  if root==nil or root.speech==nil:return 0
  let owned=root.speech
  if nonce==0 or nonce!=owned.nonce or owned.forced or owned.expired or owned.faulty or
      speechThreadHolder!=root or root.owner.speechHolder!=root or owned.permissionSerial!=speechAuthority or
      root.speechTimer==nil or root.speechTimer.alarm.timer==0 or
      monotonicMillis()>=root.speechTimer.alarm.deadline or
      not owned.session.state.permitted or owned.session.state.phase!=SpeechPhase.starting:
    return 0
  if owned.pending.isSome and owned.pending.get in {SpeechAction.stop,SpeechAction.cancel,SpeechAction.revoke}:return 0
  try:
    if root.owner.speechEligible(root,owned.originRevision):return 1
  except Exception:
    return 0 # Fail closed at the C ABI, no pending permission.
  0

func platformFailure():SpeechFailure =
  SpeechFailure(problem:SpeechProblem.nativeFailure,code:cast[int32](0x80004005'u32))

proc stopSpeechTimer(win:Win32Backend,root:NativeControl,teardown=false) =
  let lease=root.speechTimer
  if lease==nil:return
  if root.speech.faulty:
    if teardown:win.destroyCarouselHost(lease)
    return
  stopCarouselAlarm(true,
    proc()=lease.alarm.stop(cast[HWND](lease.entry.window),win.calls,"speech"),
    proc()=win.destroyCarouselHost(lease),proc()=root.speech.faulty=true)

proc recordSpeechCleanup(result:var SpeechFailure,error:SpeechFailure) =
  if error.problem==SpeechProblem.none:return
  if result.problem==SpeechProblem.none:result=error
  elif result.cleanupCode==0:result.cleanupCode=error.code

proc clearSpeechHolder(win:Win32Backend,root:NativeControl) =
  if win.speechHolder==root:win.speechHolder=nil
  if speechThreadHolder==root:speechThreadHolder=nil

proc invalidateSpeechDelivery(root:NativeControl) =
  root.speech.nonce=0
  root.speech.ready=false
  root.speech.expired=false

proc quarantineSpeech(root:NativeControl) =
  if not root.speech.session.state.failure.retained:
    inc speechAuthority
  root.invalidateSpeechDelivery()

proc speechCloseOwned(win:Win32Backend,root:NativeControl,graceful:bool,teardown=false):SpeechBatch =
  let owned=root.speech
  root.invalidateSpeechDelivery()
  if owned.opening or owned.closing:
    return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.busy,retained:win.speechHolder==root))
  owned.closing=true
  inc win.depth
  defer:
    dec win.depth
    owned.closing=false
  try:
    when defined(leafProtocolProbes):
      if win.speechDriverForTest.isSome:
        if win.speechHolder==root:result=win.speechDriverForTest.get.close(graceful)
      else:result=speechClose(owned.port,graceful)
    else:result=speechClose(owned.port,graceful)
  finally:
    # The C out pointer independently attests the retained ownership. The
    # injected boundary may instead attest it through the typed receipt.
    result.failure.retained=result.failure.retained or owned.port!=nil
    if result.failure.retained:root.quarantineSpeech()
    else:win.clearSpeechHolder(root)
    try:win.stopSpeechTimer(root,teardown)
    except CatchableError:
      owned.faulty=true
      result.failure.recordSpeechCleanup(platformFailure())
    if result.failure.problem!=SpeechProblem.none and not result.failure.retained:owned.faulty=true

proc speechDriver(win:Win32Backend,root:NativeControl):SpeechDriver =
  let owned=root.speech
  result.probe=proc(pin:SpeechPin):SpeechFailure =
    if owned.faulty:return platformFailure()
    inc win.depth
    defer:dec win.depth
    when defined(leafProtocolProbes):
      if win.speechDriverForTest.isSome:return win.speechDriverForTest.get.probe(pin)
    speechProbe(pin)
  result.open=proc(pin:SpeechPin,generation:uint64):SpeechFailure =
    if owned.faulty:return platformFailure()
    if speechThreadHolder!=nil:return SpeechFailure(problem:SpeechProblem.busy)
    if owned.permissionSerial!=speechAuthority or not win.speechEligible(root,owned.originRevision):
      return SpeechFailure(problem:SpeechProblem.permissionDenied)
    inc win.depth
    defer:dec win.depth
    owned.forced=false
    owned.ready=false
    owned.expired=false
    inc nextCookie
    if nextCookie==0:return SpeechFailure(problem:SpeechProblem.budget)
    owned.nonce=nextCookie
    win.speechHolder=root
    speechThreadHolder=root
    owned.opening=true
    try:
      let lease=win.createCarouselHost(root,speech=true)
      lease.alarm.start(cast[HWND](lease.entry.window),win.calls,SpeechTimeLimitMs,monotonicMillis(),"speech")
    except CatchableError:
      owned.opening=false
      result=platformFailure()
      # No audio acquisition has been attempted. Do not call an injected
      # device close or use timer destruction as audio evidence.
      win.clearSpeechHolder(root)
      let cleanup=win.speechCloseOwned(root,false)
      result.recordSpeechCleanup(cleanup.failure)
      return
    try:
      when defined(leafProtocolProbes):
        if win.speechDriverForTest.isSome:
          result=win.speechDriverForTest.get.open(pin,generation)
        else:result=speechOpen(owned.port,pin,root.window,root.cookie,owned.nonce,speechPermissionGate)
      else:result=speechOpen(owned.port,pin,root.window,root.cookie,owned.nonce,speechPermissionGate)
    finally:owned.opening=false
    if result.problem!=SpeechProblem.none or result.retained:
      # Open already made one bounded rollback attempt. A non-nil C owner is
      # NOT a start success and must not trigger a second attempt here.
      result.retained=result.retained or owned.port!=nil
      root.invalidateSpeechDelivery()
      if result.retained:root.quarantineSpeech()
      else:win.clearSpeechHolder(root)
      try:win.stopSpeechTimer(root)
      except CatchableError:
        owned.faulty=true
        result.recordSpeechCleanup(platformFailure())
      if result.cleanupCode!=0 and not result.retained:owned.faulty=true
    elif not win.speechEligible(root,owned.originRevision) or owned.forced or owned.expired:
      result=SpeechFailure(problem:SpeechProblem.permissionDenied)
      let cleanup=win.speechCloseOwned(root,false).failure
      result.recordSpeechCleanup(cleanup)
      result.retained=cleanup.retained
  result.read=proc():SpeechBatch =
    inc win.depth
    defer:dec win.depth
    when defined(leafProtocolProbes):
      if win.speechDriverForTest.isSome:return win.speechDriverForTest.get.read()
    speechRead(owned.port)
  result.close=proc(graceful:bool):SpeechBatch =
    win.speechCloseOwned(root,graceful,teardown=owned.session.state.failure.retained)

proc silenceSpeech(win:Win32Backend,root:NativeControl) =
  # Called on the ordinary apply path before hiding/config changes. No event
  # or callback runs here; an abandoned generation stays retired on rollback.
  let owned=root.speech
  owned.pending=none(SpeechAction)
  let generation=owned.session.state.generation
  if owned.session.live or owned.session.state.permitted:
    discard owned.session.loseSpeechEligibility(win.speechDriver(root))
  if owned.session.state.generation!=generation:
    win.renewBinding(root)
    owned.dirty=true
    owned.statusDue=true

proc retrySpeechRelease(win:Win32Backend,root:NativeControl):seq[SpeechNotice] =
  let owned=root.speech
  result=owned.session.speechCommand(SpeechAction.cleanup,true,win.speechDriver(root))
  if not owned.session.state.failure.retained and root.speechTimer==nil:
    owned.faulty=false
  owned.dirty=true
  owned.statusDue=true

proc retireSpeech(win:Win32Backend,root:NativeControl,strict=false) =
  let owned=root.speech
  if owned==nil:return
  owned.forced=true
  owned.pending=none(SpeechAction)
  if owned.opening or owned.closing:
    root.invalidateSpeechDelivery()
    if strict:fail("Speech ownership operation is busy; retry after the owner scope")
    return
  let attempted=owned.session.state.failure.retained or owned.session.live or
    owned.port!=nil or root.speechTimer!=nil or win.speechHolder==root
  if owned.session.state.failure.retained:
    discard win.retrySpeechRelease(root)
  elif owned.session.live:
    discard owned.session.loseSpeechEligibility(win.speechDriver(root))
    win.renewBinding(root)
  elif owned.port!=nil or root.speechTimer!=nil or win.speechHolder==root:
    owned.session.state.failure=win.speechCloseOwned(root,false,true).failure
  let failure=owned.session.state.failure
  # A node can retire without abandoning its input lease. The Host (and
  # thread reservation) keep the former NativeControl strongly reachable.
  # Final Host close must not declare success while that lease survives.
  if root.speechTimer!=nil or (strict and (failure.retained or owned.port!=nil or
      (attempted and failure.problem!=SpeechProblem.none))):
    let summary=if failure.retained or owned.port!=nil:"Speech release unconfirmed: "
      else:"Speech release diagnostics: "
    let message=summary & $failure.problem & " HRESULT " &
      toHex(cast[uint32](failure.code)) & " cleanup " & toHex(cast[uint32](failure.cleanupCode))
    if strict and (failure.retained or owned.port!=nil):
      raise newException(ExplicitHostCleanup,message)
    fail(message)

proc requestSpeech(win:Win32Backend,root:NativeControl,action:SpeechAction) =
  if action==SpeechAction.cleanup:
    if win.depth!=0 or not win.speechVisible(root) or win.speechHolder==nil or
        not win.speechHolder.speech.session.state.failure.retained:return
  elif not win.speechEligible(root):return
  let owned=root.speech
  if action in {SpeechAction.allow,SpeechAction.start} and speechThreadHolder!=nil and
      speechThreadHolder.speech.session.state.failure.retained:return
  if win.depth!=0 and action in {SpeechAction.allow,SpeechAction.start}:return
  if owned.faulty and action in {SpeechAction.allow,SpeechAction.start}:return
  if action==SpeechAction.start and (owned.permissionSerial!=speechAuthority or
      not owned.session.state.permitted or owned.session.live):return
  if owned.pending.isSome and (action in {SpeechAction.allow,SpeechAction.start} or
      owned.pending.get==SpeechAction.revoke):return
  owned.pending=some(action)
  owned.requestedRevision=win.revision
  # WndProc only records intent. SAPI is driven on the owner at a safe turn.
  if win.calls.postMessage(win.host.windowHandle,WM_HOST_TICK,0,0)==0:
    nativeError("PostMessageW Speech action")

proc speechCaption(state:SpeechState):string =
  result=case state.phase
    of SpeechPhase.unavailable:"不可用"
    of SpeechPhase.unauthorized:"尚未授权"
    of SpeechPhase.ready:"已允许 · 等待开始"
    of SpeechPhase.starting:"正在启动 · 尚未确认采集"
    of SpeechPhase.listening:"正在监听 · 已启动麦克风输入"
    of SpeechPhase.stopping:"正在停止"
    of SpeechPhase.stopped:"已停止"
    of SpeechPhase.cancelled:"已取消"
    of SpeechPhase.error:"识别错误"
    of SpeechPhase.closeUnconfirmed:"设备关闭未确认 · 已撤销许可，禁止重新打开"
  let reason=case state.failure.problem
    of SpeechProblem.none:""
    of SpeechProblem.noPin:"未启用或未配置本地引擎"
    of SpeechProblem.engineMissing:"Desktop SAPI 引擎缺失"
    of SpeechProblem.pinMismatch:"引擎身份不符合部署配置"
    of SpeechProblem.languageMissing:"所选语言资源不可用"
    of SpeechProblem.noDevice:"系统默认录音设备不可用"
    of SpeechProblem.permissionDenied:"许可或 Windows 隐私权限拒绝"
    of SpeechProblem.busy:"设备或识别器忙"
    of SpeechProblem.apartment:"当前线程的 COM apartment 不可用"
    of SpeechProblem.nativeFailure:"SAPI 或原生资源失败"
    of SpeechProblem.streamEnded:"输入流已结束"
    of SpeechProblem.budget:"达到时长或事件/文本限制"
  if reason.len!=0:result.add(" · " & reason)
  if state.failure.code!=0:result.add(" · 0x" & toHex(cast[uint32](state.failure.code)))
  if state.failure.cleanupCode!=0:result.add(" · 清理 0x" & toHex(cast[uint32](state.failure.cleanupCode)))

proc paintSpeech(win:Win32Backend,root:NativeControl) =
  let owned=root.speech
  let state=owned.session.state
  let held=speechThreadHolder
  let unconfirmed=held!=nil and held.speech.session.state.failure.retained
  let caption=if unconfirmed:speechCaption(held.speech.session.state) else:speechCaption(state)
  if not owned.dirty and caption==owned.painted:return
  for child in win.controls.values:
    if child.entity.parent!=root.handle and
        win.entityOf(child.entity.parent).parent!=root.handle:continue
    if child.entity.uiRoleIs(UiRole.gallerySpeechStatus):
      let wide=checkedWide(caption)
      if win.calls.setText(child.window,unsafeAddr wide[0])==0:nativeError("SetWindowTextW Speech status")
      if win.calls.invalidate(child.window,nil,1)==0:nativeError("InvalidateRect Speech status")
      if caption!=owned.painted:speechNameChanged(0x800c,child.window,-4,0)
    let action=child.entity.speechAction
    if action.isNone:continue
    let config=owned.session.config
    let permitted=state.permitted
    let enabled=case action.get
      of SpeechAction.allow:config.enabled and config.pin.isSome and not permitted and not owned.faulty and not unconfirmed
      of SpeechAction.revoke:permitted
      of SpeechAction.start:permitted and not owned.session.live and not owned.faulty and not unconfirmed and owned.permissionSerial==speechAuthority
      of SpeechAction.stop,SpeechAction.cancel:owned.session.live
      of SpeechAction.cleanup:unconfirmed and win.speechHolder==held
    discard win.calls.enable(child.window,BOOL(ord(enabled)))
  owned.painted=caption
  owned.dirty=false

proc maintainSpeech(win:Win32Backend) =
  var live:seq[NativeControl]
  for root in win.speeches.values:live.add(root)
  for root in live:
    let owned=root.speech
    if owned==nil or win.speeches.getOrDefault(root.handle)!=root:continue
    let config=win.session.acceptedEntity(root.handle).speechConfig
    if config.isNone:continue
    var notices:seq[SpeechNotice]
    let driver=win.speechDriver(root)
    let previous=owned.session.state.generation
    if owned.pending==some(SpeechAction.cleanup):
      owned.pending=none(SpeechAction)
      let holder=win.speechHolder
      if holder!=nil and win.speechVisible(root,owned.requestedRevision):
        let cleanup=win.retrySpeechRelease(holder)
        if holder==root:notices=cleanup
      owned.dirty=true
    elif previous==0 or config.get!=owned.session.config:
      owned.pending=none(SpeechAction)
      notices=owned.session.configureSpeech(config.get,driver)
    elif owned.forced or not win.speechEligible(root) or
        ((owned.session.live or owned.session.state.permitted) and
          (owned.permissionSerial!=speechAuthority or not win.speechEligible(root,owned.originRevision))):
      owned.pending=none(SpeechAction)
      owned.forced=false
      notices=owned.session.loseSpeechEligibility(driver)
    elif owned.expired or (owned.session.live and root.speechTimer!=nil and
        monotonicMillis()>=root.speechTimer.alarm.deadline):
      owned.pending=none(SpeechAction)
      notices=owned.session.limitSpeech(driver)
    elif owned.pending.isSome:
      let action=owned.pending.get
      owned.pending=none(SpeechAction)
      let permitted=win.speechEligible(root,owned.requestedRevision)
      if action in {SpeechAction.allow,SpeechAction.start}:owned.originRevision=owned.requestedRevision
      if action==SpeechAction.allow:owned.permissionSerial=speechAuthority
      notices=owned.session.speechCommand(action,permitted,driver)
    elif owned.ready or owned.session.more:
      owned.ready=false
      notices=owned.session.consumeSpeech(owned.session.state.generation,true,driver)
    if owned.session.live and (owned.forced or not win.speechEligible(root,owned.originRevision)):
      owned.forced=false
      owned.pending=none(SpeechAction)
      notices=owned.session.loseSpeechEligibility(driver)
    if owned.session.state.generation!=previous:win.renewBinding(root)
    if root.window==nil or win.speeches.getOrDefault(root.handle)!=root:continue
    if owned.session.more or owned.pending.isSome:
      if win.calls.postMessage(win.host.windowHandle,WM_HOST_TICK,0,0)==0:
        nativeError("PostMessageW Speech continuation")
    win.paintSpeech(root)
    # Do not deliver a hidden result or replay old transcript data. A visible
    # owner can get a fresh status-only receipt after a privacy cancellation.
    if (owned.statusDue or notices.len>0) and not owned.session.live and
        not owned.session.state.permitted and win.speechVisible(root):
      owned.originRevision=win.revision
    if notices.len==0 and owned.statusDue and win.speechVisible(root):
      let cfg=owned.session.config
      notices.add(SpeechNotice(state:owned.session.state,
        locale:(if cfg.pin.isSome:cfg.pin.get.locale else:SpeechLocale.enUS)))
    for notice in notices:
      if notice.state.generation!=owned.session.state.generation:continue
      let accepted=win.enqueueControlEvent(root,change,speech=some(notice))!=0
      if notice.result.isNone:owned.statusDue=not accepted

proc carouselRoot(win:Win32Backend,control:NativeControl):NativeControl =
  win.controls.getOrDefault(win.galleryAncestor(control.handle,UiRole.galleryCarousel))

proc carouselKey(wp:WPARAM):Option[CarouselAction] =
  case wp
  of 37:some(CarouselAction.previous)
  of 39:some(CarouselAction.next)
  of 36:some(CarouselAction.first)
  of 35:some(CarouselAction.last)
  else:none(CarouselAction)

proc carouselWake(win:Win32Backend) =
  if win.calls.postMessage(win.host.windowHandle,WM_HOST_TICK,0,0)==0:
    nativeError("PostMessageW carousel")

proc observeCarouselPointer(win:Win32Backend,window:HWND,message:UINT) =
  if not win.carouselRequested:return
  if message in [0x02a3'u32,0x02a2'u32]:
    if win.carouselTracked==window:
      win.carouselTracked=nil
      win.carouselWake()
    return
  if win.carouselTracked==window:return
  for root in win.workControls(carouselOwner):
    if root.entity.carouselInfo.isSome and root.entity.carouselInfo.get.playing and windowWithin(root.window,window):
      win.carouselWake()
      return
  if win.carouselTracked!=nil:
    win.carouselTracked=nil
    win.carouselWake()

proc maintainCarousels(win:Win32Backend) =
  win.carouselRequested=false
  var hit:HWND
  var sampled=false
  var hovered:HWND
  for root in win.workControls(carouselOwner):
    let info=root.entity.carouselInfo
    if info.isNone or root.carouselFailed:continue
    if carouselIntent(info.get,CarouselAction.tick).fromId=="":
      win.stopCarousel(root,retire=true)
      continue
    win.carouselRequested=true
    if not sampled:hit=carouselHit();sampled=true
    if windowWithin(root.window,hit):hovered=hit
    if not root.carouselGate.held and win.canTickCarousel(root,hit):
      win.startCarousel(root,info.get.interval,monotonicMillis())
    else:win.stopCarousel(root,retire=true)
  if hovered!=win.carouselTracked:
    if hovered!=nil:
      var point:POINT
      var client:RECT
      if GetCursorPos(addr point)==0 or ScreenToClient(hovered,addr point)==0 or
          GetClientRect(hovered,addr client)==0:nativeError("read carousel hover target")
      let nonclient=point.x<0 or point.y<0 or point.x>=client.right or point.y>=client.bottom
      var track=MouseTracking(cbSize:DWORD(sizeof(MouseTracking)),
        dwFlags:(if nonclient:0x12'u32 else:2'u32),hwndTrack:hovered)
      if TrackMouseEvent(addr track)==0:nativeError("TrackMouseEvent carousel")
    win.carouselTracked=hovered

proc tabRequest(win:Win32Backend,control:NativeControl,index:int) =
  let ui=control.entity.props.standardUi.get
  if index in 0..<ui.navItems.len and not ui.navItems[index].disabled:
    win.sendEvent(control,change,value=ui.navItems[index].id)

proc tabNotification(win:Win32Backend,receiver:HWND,lp:LPARAM):bool =
  if lp==0:return false
  let notice=cast[ptr TabNotice](lp)
  if notice.code!=cast[UINT](-551'i32):return false # TCN_SELCHANGE
  let control = win.controlByWindow(notice.hwndFrom)
  if control == nil or not control.entity.uiRoleIs(UiRole.galleryTabStrip): return false
  if receiver!=control.parentWindow or notice.idFrom!=uint(control.commandId) or
      controlsByCookie.getOrDefault(control.cookie)!=control:return false
  if control.setterDepth!=0:return true
  let requested=int(win.calls.send(control.window,tabSelected,0,0))
  let ui=control.entity.props.standardUi.get
  inc control.setterDepth
  try:discard win.calls.send(control.window,tabSelect,WPARAM(cast[uint](choiceIndex(ui.navItems,ui.selectedId))),0)
  finally:dec control.setterDepth
  win.tabRequest(control,requested)
  return true

proc emitData(win:Win32Backend,control:NativeControl,gesture:DataNotice) =
  if gesture.id!="":
    discard win.enqueueControlEvent(control,change,value=gesture.id,data=some(gesture.action))

proc galleryDataNotice(win:Win32Backend,receiver:HWND,lp:LPARAM):Option[LRESULT] =
  if lp==0:return
  let notice=cast[ptr TabNotice](lp)
  let control = win.controlByWindow(notice.hwndFrom)
  if control == nil or control.dataView==nil or control.parentWindow!=receiver or
      notice.idFrom!=uint(control.commandId) or controlsByCookie.getOrDefault(control.cookie)!=control:return
  if control.setterDepth!=0:return
  let gesture=receiveData(control.window,control.dataView,lp)
  if not gesture.consumed:return
  if control.armed and win.modalAllows(control.handle) and IsWindowEnabled(control.window)!=0:
    win.emitData(control,gesture)
  return some(LRESULT(ord(gesture.veto)))

proc liveLinkSnapshot(win:Win32Backend,control:NativeControl):Option[DocumentSnapshot] =
  if control==nil or win.session==nil or not win.bound or win.closed or win.depth!=0 or
      win.session.closing or win.session.disposed or win.session.faulted or
      control.window==nil or not control.armed or control.setterDepth!=0 or
      control.binding==0 or control.owner!=win or
      GetCurrentThreadId()!=win.owner or
      win.controls.getOrDefault(control.handle)!=control or
      win.controlFor(control.bindingToken)!=control or
      controlsByCookie.getOrDefault(control.cookie)!=control or
      IsWindow(control.window)==0 or IsWindowVisible(control.window)==0 or
      GetParent(control.window)!=control.parentWindow or
      GetDlgCtrlID(control.window)!=int32(control.commandId) or IsWindowEnabled(control.window)==0:
    return
  let accepted=win.session.acceptedEntity(control.handle)
  let props=accepted.document
  if accepted.handle!=control.handle or accepted.nodeId!=control.entity.nodeId or
      props.isNone or props.get.mode!=DocumentMode.text or not accepted.props.control.enabled.get(true) or
      not win.modalAllows(control.handle):
    return
  some(DocumentSnapshot(text:accepted.inputText,props:props.get))

proc readyLinkSnapshot(win:Win32Backend,control:NativeControl,actual:var string):Option[DocumentSnapshot] =
  let accepted=win.liveLinkSnapshot(control)
  if accepted.isNone or control.appliedDocument.isNone or control.appliedDocument.get!=accepted.get:return
  let binding=control.binding
  let window=control.window
  try:
    actual=control.readText()
    if control.binding!=binding or control.window!=window:return
    if documentDisplayMatches(accepted.get,control.appliedDocument,actual):return accepted
  except CatchableError:
    if control.binding!=binding or control.window!=window:return
  win.invalidateDocument(control)

proc documentLink(win:Win32Backend,control:NativeControl,range:TextRange) =
  var actual:string
  let accepted=win.readyLinkSnapshot(control,actual)
  if accepted.isNone:return
  let target=documentLinkTarget(accepted.get,control.appliedDocument,actual,range)
  if target!="":win.sendEvent(control,click,value=target)

proc documentNotification(win:Win32Backend,receiver:HWND,lp:LPARAM):bool =
  if lp==0:return false
  let notice=cast[ptr TabNotice](lp)
  if notice.code notin [richSelectionNotice,richLinkNotice]:return false
  let control = win.controlByWindow(notice.hwndFrom)
  if control == nil or control.entity.document.isNone or
      control.parentWindow!=receiver or notice.idFrom!=uint(control.commandId) or
      controlsByCookie.getOrDefault(control.cookie)!=control:return false
  if control.setterDepth!=0:return true
  if notice.code==richLinkNotice:
    let link=linkNoticeRange(lp)
    if link.click:win.documentLink(control,link.range)
  elif control.entity.document.get.mode==DocumentMode.editor and
      control.entity.props.control.enabled.get(true) and
      not control.entity.props.standardUi.get.readOnly and
      control.editor.phase==compositionNone and control.readText()==control.entity.inputText:
    discard win.enqueueControlEvent(control,change,selectionOnly=true)
  return true

proc tabInput(win:Win32Backend,control:NativeControl,message:UINT,wp:WPARAM,lp:LPARAM):bool =
  let ui=control.entity.props.standardUi.get
  if not control.armed or not win.modalAllows(control.handle):return false
  if message==0x0201:
    let next=tabHitIndex(control.window,lp)
    return next in 0..<ui.navItems.len and ui.navItems[next].disabled
  if message==tabSelect and control.setterDepth==0:
    let candidate=cast[int](wp)
    if candidate in 0..<ui.navItems.len and not ui.navItems[candidate].disabled:
      discard win.calls.send(control.window,tabSetFocus,WPARAM(candidate),0)
      win.tabRequest(control,candidate)
    return true
  if message==0x0101 and wp in [13'u,32'u]:return true
  if message!=WM_KEYDOWN:return false
  let current=int(win.calls.send(control.window,tabFocusIndex,0,0))
  var target= -1
  case wp
  of 37,38:target=moveChoice(ui.navItems,current,-1)
  of 39,40:target=moveChoice(ui.navItems,current,1)
  of 36:target=moveChoice(ui.navItems,-1,1)
  of 35:target=moveChoice(ui.navItems,-1,-1)
  of 13,32:
    win.tabRequest(control,current)
    return true
  else:return false
  if target>=0:discard win.calls.send(control.window,tabSetFocus,WPARAM(target),0)
  true

proc dividerInput(win:Win32Backend,control:NativeControl,message:UINT,wp:WPARAM,lp:LPARAM):bool =
  let s=control.entity.props.standardUi.get.split.get
  if message in [0x0215'u32,0x001f'u32] or (message==0x000a and wp==0):
    control.dividerDragging=false
    if GetCapture()==control.window:discard ReleaseCapture()
    discard InvalidateRect(control.window,nil,0)
    return false
  if not win.sliderCanRequest(control):
    if control.dividerDragging:
      control.dividerDragging=false
      if GetCapture()==control.window:discard ReleaseCapture()
      discard InvalidateRect(control.window,nil,0)
      return message in [0x0200'u32,0x0202'u32]
    return false
  case message
  of 0x0020: # WM_SETCURSOR
    let cursor=LoadCursorW(nil,cast[WidePtr](32644)) # IDC_SIZEWE, shared system cursor
    if cursor!=nil:
      discard SetCursor(cursor)
      return true
  of 0x0201:
    discard SetFocus(control.window)
    discard SetCapture(control.window)
    control.dividerDragging=GetCapture()==control.window
    discard InvalidateRect(control.window,nil,0)
    return true
  of 0x0200:
    # Thumb is captured; the accepted layout stays in place until pointer-up.
    return control.dividerDragging
  of 0x0202:
    if not control.dividerDragging or GetCapture()!=control.window:return false
    control.dividerDragging=false
    discard ReleaseCapture()
    var p=POINT(x:int32(cast[int16](lp and 0xffff)),y:0)
    var parent:RECT
    let widthOk=GetClientRect(control.parentWindow,addr parent)!=0
    let grip=int32(round(SplitGripDip*float64(GetDpiForWindow(control.window))/96))
    if widthOk and parent.right>grip and ClientToScreen(control.window,addr p)!=0 and
        ScreenToClient(control.parentWindow,addr p)!=0:
      let share=(float64(p.x)-float64(grip)/2.0)/float64(parent.right-grip)
      discard win.requestSlider(control,clamp(int(round(share*1000)),s.minimum,s.maximum))
    return true
  of WM_KEYDOWN:
    if wp==27 and control.dividerDragging:
      control.dividerDragging=false
      if GetCapture()==control.window:discard ReleaseCapture()
      return true
    let next=case wp
      of 37,40:s.ratio-25
      of 38,39:s.ratio+25
      of 36:s.minimum
      of 35:s.maximum
      else:return false
    discard win.requestSlider(control,clamp(next,s.minimum,s.maximum))
    return true
  else:discard

proc commandGroup(win:Win32Backend,handle:NodeHandle):NodeHandle =
  var e=win.entityOf(handle)
  for i in 0..<MaxDepth:
    if e.handle==NoHandle:break
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.galleryCommand:return e.handle
    e=win.entityOf(e.parent)
  NoHandle

proc commandKeys(win:Win32Backend,control:NativeControl,key:WPARAM):bool =
  if key notin [27'u,35'u,36'u,38'u,40'u]:return false
  let root=win.commandGroup(control.handle)
  if root==NoHandle or not win.modalAllows(root):return false
  var choices:seq[NativeControl]
  var focus = -1
  for item in win.subtreeControls(root,true):
    let ui=item.entity.props.standardUi
    if not usableFocus(item) or ui.isNone:continue
    if ui.get.editKeys==StructuredKeys.command or ui.get.role==UiRole.galleryCommandItem:
      if item==control:focus=choices.len
      choices.add(item)
  if choices.len<=1 or focus<0:return key==27
  let target=case key
    of 27:0
    of 35:choices.high
    of 36:1
    of 38:(focus+choices.len-1) mod choices.len
    else:(focus+1) mod choices.len
  let next=choices[target]
  discard SetFocus(next.window)
  if GetFocus()==next.window and win.scrollOwner(next)!=nil:
    win.scrollFocus=next.window
    discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)
  true

proc command(win: Win32Backend, receiver: HWND, wp: WPARAM, lp: LPARAM): bool =
  if lp == 0: return false
  let window = cast[HWND](lp)
  let code = UINT((wp shr 16) and 0xffff)
  when defined(leafProtocolProbes):
    var bound = false
  let control = win.controlByWindow(window)
  if control != nil:
    when defined(leafProtocolProbes):
      bound = true
    if receiver != control.parentWindow or GetParent(window) != control.parentWindow:
      when defined(leafProtocolProbes):
        echo "CMDREJECT reason=parent handle=", uint64(cast[uint](window)),
          " receiver=", uint64(cast[uint](receiver)),
          " recorded=", uint64(cast[uint](control.parentWindow)),
          " actual=", uint64(cast[uint](GetParent(window))),
          " code=", uint64(code), " role=", standardRoleOf(control)
      return false
    if UINT(wp and 0xffff) != UINT(control.commandId) or
        GetDlgCtrlID(window) != int32(control.commandId):
      when defined(leafProtocolProbes):
        echo "CMDREJECT reason=id handle=", uint64(cast[uint](window)),
          " word=", uint64(wp and 0xffff), " recorded=", uint64(control.commandId),
          " actual=", int64(GetDlgCtrlID(window)),
          " code=", uint64(code), " role=", standardRoleOf(control)
      return false
    if controlsByCookie.getOrDefault(control.cookie) != control:
      when defined(leafProtocolProbes):
        echo "CMDREJECT reason=cookie handle=", uint64(cast[uint](window)),
          " cookie=", uint64(control.cookie), " code=", uint64(code),
          " role=", standardRoleOf(control)
      return false
    case control.entity.kind
    of NodeKind.button:
      if code == 0:
        let speech=control.entity.speechAction
        if speech.isSome:
          if control.armed and control.setterDepth==0 and IsWindowEnabled(window)!=0 and IsWindowVisible(window)!=0:
            win.requestSpeech(win.controls.getOrDefault(win.galleryAncestor(control.handle,UiRole.gallerySpeech)),speech.get)
          return true
        let carousel=control.entity.carouselButton
        if carousel.isSome:
          if control.armed and control.setterDepth==0 and IsWindowEnabled(window)!=0 and
              control.entity.props.control.enabled.get(true):
            let command=carousel.get
            win.requestCarousel(win.carouselRoot(control),command.action,command.target)
          return true
        let role = standardRoleOf(control)
        if role==some(UiRole.galleryMenuTrigger):
          win.setupMenu(control)
          return true
        if role==some(UiRole.galleryTooltip):return true
        if role==some(UiRole.galleryToastClose):
          win.requestToast(control,ToastDismissal.manual)
          return true
        if role==some(UiRole.galleryCommandItem):
          discard win.commandKeys(control,27)
        if role.isSome and role.get == UiRole.popoverTrigger:
          let root = win.popoverRootOf(control.entity.handle)
          if root != NoHandle:
            when defined(leafProtocolProbes): echo "POPSRC toggle key=", control.entity.nodeId
            win.requestPopoverToggle(root)
          return true
        if role.isSome and role.get == UiRole.popoverClose:
          let root = win.popoverRootOf(control.entity.handle)
          when defined(leafProtocolProbes):
            echo "POPCLOSE handle=", uint64(cast[uint](control.window)),
              " receiver=", uint64(cast[uint](receiver)), " root=", uint64(root),
              " code=", uint64(code)
          if root != NoHandle: win.requestPopoverState(root, false, "close-control")
          return true
        if role.isSome and role.get == UiRole.selectTrigger:
          # A select trigger carries no business click: activation is one typed
          # open/close request on the select root.
          let root = win.selectRootOf(control.entity.handle)
          if root != NoHandle: win.requestSelectOpen(root)
          return true
        if role.isSome and role.get in {UiRole.dialogClose, UiRole.alertDialogCancel}:
          let root = win.overlayRootOf(control.entity.handle)
          if root != NoHandle:
            # The caller's own cancel handler still runs; the typed dismiss
            # request is what actually asks for open=false.
            win.sendEvent(control, click)
            win.queueDismiss(root, if role.get == UiRole.dialogClose:
              closeControl else: cancelControl)
            return true
        let ui=control.entity.props.standardUi
        if ui.isSome and ui.get.historyGeneration.isSome:
          if control.entity.props.control.enabled.get(true):
            discard win.enqueueControlEvent(control,click,history=ui.get.historyGeneration)
        else:win.sendEvent(control, click)
    of NodeKind.checkbox, NodeKind.toggle:
      if code == 0:
        if standardRole(control.window) == some(UiRole.radioGroupItem) and
            (control.entity.props.control.checked.get(false) or
              control.radioFocusGuard):
          # The accepted option is already this one: activating it again is not
          # a new selection request. A focus self-check never becomes one either.
          return true
        win.sendEvent(control, change)
    of NodeKind.input:
      if code == 0x300: win.sendEvent(control, change, control.editor.phase)
    else: discard
    return true
  when defined(leafProtocolProbes):
    if not bound:
      echo "CMDREJECT reason=unbound handle=", uint64(cast[uint](window)),
        " receiver=", uint64(cast[uint](receiver)), " code=", uint64(code)
  false

proc releaseRegions(win: Win32Backend) =
  for region in win.pendingRegions.mitems:
    if region == nil: continue
    if win.calls.deleteObject(cast[HGDIOBJ](region)) == 0: nativeError("DeleteObject region")
    region = nil
  win.pendingRegions.setLen(0)
proc releaseContexts(win: Win32Backend) =
  for item in win.pendingContexts.mitems:
    if item.context == nil: continue
    if win.calls.immRelease(item.window, item.context) == 0: nativeError("ImmReleaseContext")
    item.context = nil
  win.pendingContexts.setLen(0)

proc putSelection(win:Win32Backend,control:NativeControl,selected:Selection16) =
  if control.entity.document.isSome:
    setRichSelection(control.window,TextRange(first:selected.anchor,last:selected.caret))
  else:discard win.calls.send(control.window, EM_SETSEL, WPARAM(selected.anchor), LPARAM(selected.caret))

proc applyEffects(win: Win32Backend, control: NativeControl, effects: seq[EditEffect],recordUndo=false,allowMissingContext=false) =
  inc control.setterDepth
  defer: dec control.setterDepth
  for effect in effects:
    case effect.kind
    of forceCancelComposition:
      if control.editor.phase in {compositionStart, compositionUpdate, compositionResult}:
        win.releaseContexts()
        let context = win.calls.immContext(control.window)
        if context == nil:
          if not allowMissingContext:fail("active composition has no native input context")
        else:
          win.pendingContexts.add((control.window, context))
          var primary: ref CatchableError
          try:
            if win.calls.immNotify(context, 0x15, 4, 0) == 0: nativeError("ImmNotifyIME cancel")
          except CatchableError as error: primary = error
          try: win.releaseContexts()
          except CatchableError as secondary:
            if primary != nil: primary.msg.add("; IMM cleanup secondary: " & secondary.msg)
            else: raise secondary
          if primary != nil: raise primary
      control.editor.phase = compositionNone
    of setText:
      when defined(leafProtocolProbes):
        if win.popovers.len != 0:
          echo "APPLY setText hwnd=", uint64(cast[uint](control.window)),
            " handle=", uint64(control.entity.handle),
            " newLen=", effect.value.text.len,
            " oldLen=", control.readText().len,
            " force=", effect.force, " setterDepth=", control.setterDepth,
            " seq=", control.editor.latestObserved
      if control.entity.document.isSome:
        let mode=if effect.force or control.fresh or control.entity.document.get.mode!=DocumentMode.editor:2
          elif recordUndo:1 else:0
        win.invalidateDocument(control)
        replaceRichText(control.window,effect.value.text,control.entity.props.standardUi.get.readOnly,mode)
      else:
        let wide = checkedWide(effect.value.text)
        if win.calls.setText(control.window, unsafeAddr wide[0]) == 0: nativeError("SetWindowTextW")
      inc win.stats.setTexts
      control.editor.native = effect.value
      control.editor.selection = effect.selection
      win.putSelection(control,effect.selection)
    of setChecked:
      discard win.calls.send(control.window, BM_SETCHECK, nativeCheck(effect.value), 0)
      control.editor.native = effect.value
    of setSelection:
      win.putSelection(control,effect.selection)
      control.editor.selection = effect.selection




proc invalidateDocumentGutter(win:Win32Backend,control:NativeControl) =
  for peer in win.controls.values:
    if peer.parentWindow==control.parentWindow and peer.entity.uiRoleIs(UiRole.galleryDocumentGutter):
      if InvalidateRect(peer.window,nil,0)==0:nativeError("InvalidateRect document gutter")

proc syncDocument(win:Win32Backend,control:NativeControl,entity:MountedEntity) =
  let doc=entity.document
  if doc.isNone or control.editor.phase in {compositionStart,compositionUpdate,compositionResult}:return
  when defined(leafProtocolProbes):
    if doc.get.mode==DocumentMode.text and win.holdTextViewSync:return
  let value=entity.inputText
  let window=control.window
  let native=
    try:control.readText()
    except CatchableError:
      win.invalidateDocument(control)
      raise
  if native!=value:
    win.invalidateDocument(control)
    return
  inc control.setterDepth
  defer:dec control.setterDepth
  let contrast=highContrastActive()
  let snapshot=DocumentSnapshot(text:value,props:doc.get)
  let old=control.appliedDocument
  let format=old.isNone or old.get.text!=value or control.documentTheme!=win.theme or
    control.documentContrast!=contrast or old.get.props.spans!=doc.get.spans
  if format or old.get!=snapshot or control.pendingDocumentSelection:
    win.invalidateDocument(control)
  if format:
    when defined(leafProtocolProbes):
      if doc.get.mode==DocumentMode.text and win.beforeTextViewFormat!=nil:
        let probe=win.beforeTextViewFormat
        win.beforeTextViewFormat=nil
        probe(control.window,control.appliedDocument.isSome)
    control.richFormat=applyRichFormat(control.window,value,doc.get,win.theme)
    control.documentTheme=win.theme
    control.documentContrast=contrast
    win.invalidateDocumentGutter(control)
  if control.pendingDocumentSelection and doc.get.selection.isSome:
    let selected=doc.get.selection.get
    if richSelection(control.window)!=selected:setRichSelection(control.window,selected,reveal=true)
  if control.window!=window or controlsByCookie.getOrDefault(control.cookie)!=control:
    win.invalidateDocument(control)
    return
  control.pendingDocumentSelection=false
  control.appliedDocument=some(snapshot)

proc ancestorRoot(window: HWND, flags: UINT): HWND {.stdcall, dynlib: "user32.dll",
    importc: "GetAncestor", raises: [].}

proc focusableInWindow(win: Win32Backend, window: HWND): HWND =
  ## First focusable accepted control whose top-level ancestor is this window,
  ## in the same tab order the layout and native sibling pass establish.
  var root = NoHandle
  for handle, entity in win.current:
    if entity.parent == NoHandle: root = handle
  if root == NoHandle: return nil
  for control in win.subtreeControls(root, true):
    if control.window == nil: continue
    if ancestorRoot(control.window, 2) != window: continue
    if usableFocus(control): return control.window
  nil

proc restoreOverlayFocus(win: Win32Backend, owner: HWND, previous: HWND) =
  ## The remembered trigger is reused only while it still exists, is visible and
  ## enabled; otherwise a deterministic fallback inside the level below wins.
  ## The owner is the level that is enabled again after this close.
  if owner == nil: return
  let usable = previous != nil and IsWindow(previous) != 0 and
    IsWindowVisible(previous) != 0 and IsWindowEnabled(previous) != 0 and
    ancestorRoot(previous, 2) == owner
  let first = if usable: nil else: win.focusableInWindow(owner)
  case chooseRestoreFocus(usable, first != nil)
  of "trigger": discard SetFocus(previous)
  of "first": discard SetFocus(first)
  else:
    if IsWindowEnabled(owner) != 0: discard SetFocus(owner)

proc overlayOwnerWindow(win: Win32Backend, handle: NodeHandle): HWND =
  ## Window this level is owned by: the level directly below it in the published
  ## stack, else the Host window. A level that is being opened is not in the
  ## stack yet, so its owner is the current top of the stack.
  let index = win.overlayStack.order.find(handle.raw)
  if index > 0:
    let below = NodeHandle(win.overlayStack.order[index - 1])
    if win.overlays.hasKey(below): return win.overlays[below].surfaceHandle
  elif index < 0 and win.overlayStack.order.len > 0:
    let below = NodeHandle(win.overlayStack.topOverlay)
    if win.overlays.hasKey(below): return win.overlays[below].surfaceHandle
  win.host.windowHandle

proc showControl(win: Win32Backend, control: NativeControl, visible: bool,
                 source = "")
proc placeControl(win: Win32Backend, control: NativeControl,
                  position: tuple[x, y, width, height: int],
                  clip: PixelBox, rowSubtree = false, extra: seq[PixelBox] = @[])

proc mergedEntities(win: Win32Backend): Table[NodeHandle, MountedEntity] =
  ## Candidate view of the whole tree. A delta batch only carries the changed
  ## entities, so measurements and ordering must run on this merge instead of
  ## the sparse batch table.
  result = win.current
  for handle, entity in win.candidate: result[handle] = entity

proc dropPlannedRemovals(merged: var Table[NodeHandle, MountedEntity],
    removed: HashSet[NodeHandle]) =
  ## The candidate merge also carries nodes this transaction plans to remove, so
  ## the preflight would still measure a level that is going away. Only the
  ## explicit removal set and its descendants are excluded: a node that merely
  ## does not appear in a sparse batch is unchanged and stays.
  if removed.len == 0: return
  var doomed: HashSet[NodeHandle]
  var stack: seq[NodeHandle]
  for handle in removed: stack.add(handle)
  while stack.len > 0:
    let current = stack.pop()
    if current in doomed: continue
    doomed.incl(current)
    for handle, entity in merged:
      if entity.parent == current: stack.add(handle)
  for handle in doomed: merged.del(handle)

proc withoutPopoverBodies(entities: Table[NodeHandle, MountedEntity]):
    Table[NodeHandle, MountedEntity] =
  ## A panel body is laid out inside its own owned window; it must never take
  ## part in page flow, modal preflight measurement or modal composition.
  result = entities
  var bodies: HashSet[NodeHandle]
  for handle, entity in entities:
    if entity.props.standardUi.isSome and
        entity.props.standardUi.get.role == UiRole.popoverContent:
      var stack = @[handle]
      while stack.len > 0:
        let current = stack.pop()
        if current in bodies: continue
        bodies.incl(current)
        for child, childEntity in entities:
          if childEntity.parent == current: stack.add(child)
  for handle in bodies: result.del(handle)

proc preparePopoverBodies(win: Win32Backend, removed: HashSet[NodeHandle]) =
  ## Candidate precheck: a body that cannot fit the work area must be refused as
  ## a revision, before anything is accepted or published. This keeps the accepted
  ## tree, geometry, EDIT draft and focus exactly as they were.
  var merged = win.mergedEntities()
  dropPlannedRemovals(merged, removed)
  merged = withoutScrollBodies(merged)
  if merged.len == 0: return
  let area = workArea(win.calls, win.host.windowHandle)
  if not area.known: return
  # Measure the candidate body itself: it lives in its own window, so its own
  # subtree (not the page/modal flow) is the right input.
  var scope = initLayoutScope(merged,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      win.measureControl(entity, available))
  proc logicalOwner(tree: Table[NodeHandle, MountedEntity],
                    handle: NodeHandle): NodeHandle =
    var current = tree.getOrDefault(handle).parent
    var depth = 0
    while current != NoHandle and depth <= MaxDepth:
      let item = tree.getOrDefault(current)
      if item.handle == NoHandle: return NoHandle
      if item.overlay.isSome: return current
      current = item.parent
      inc depth
    NoHandle
  for handle, entity in merged:
    if entity.popover.isNone or not entity.popover.get.open: continue
    # A panel belongs to one owning top-level for its whole lifetime: a candidate
    # whose accepted panel would change owner domain is refused before anything
    # is accepted, so the old tree/owner/body/focus stay intact.
    if win.current.hasKey(handle) and win.popovers.hasKey(handle):
      let before = logicalOwner(win.current, handle)
      let after = logicalOwner(merged, handle)
      if before != after:
        fail("popover owner domain change requires a new popover root: " &
          entity.nodeId)
    var content = NoHandle
    for child, childEntity in merged:
      if childEntity.parent == handle and childEntity.props.standardUi.isSome and
          childEntity.props.standardUi.get.role == UiRole.popoverContent:
        content = child
        break
    if content == NoHandle: continue
    let width = entity.popover.get.popoverWidth
    let available = area.height - 2.0 * PopoverMargin
    if available <= 0: continue
    let measured = scope.measureSubtree(content, DipSize(width: width,
      height: available))
    if measured.height > available:
      fail("popover content does not fit the work area: " & entity.nodeId &
        " needs " & $measured.height & " DIP at width " & $width &
        " but the area offers " & $available & " DIP")

proc prepareOverlays(win: Win32Backend, removed: HashSet[NodeHandle] = initHashSet[NodeHandle]()) =
  ## Whole-candidate preflight, run inside prepare before anything is shown,
  ## disabled or focused: depth budget, hidden native windows, measured content
  ## height per level and the work-area fit rule. A rejection here leaves the
  ## previously accepted layout completely untouched.
  when defined(leafProtocolProbes): inc win.stats.overlayPreflights
  win.preparePopoverBodies(removed)
  win.overlayPlans.clear()
  var merged = win.mergedEntities()
  dropPlannedRemovals(merged, removed)
  merged = withoutScrollBodies(merged)
  if win.popovers.len != 0: merged = withoutPopoverBodies(merged)
  var open: seq[NodeHandle]
  for handle in win.overlayOpenOrder(merged):
    let entity = merged.getOrDefault(handle)
    if entity.overlay.isSome and entity.overlay.get.open: open.add(handle)
  if open.len > MaxOverlayDepth:
    fail("modal overlay nesting exceeds " & $MaxOverlayDepth & " levels")
  # Nothing to validate when this transaction only removes levels: an unrelated
  # work-area size must not block a pure close/removal.
  if open.len == 0: return
  let area = win.overlayWorkArea()
  var scope = initLayoutScope(merged,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      win.measureControl(entity, available))
  for handle in open:
    let entity = merged.getOrDefault(handle)
    if not win.overlays.hasKey(handle): discard win.ensureOverlayHost(entity)
    let props = entity.overlay.get
    var width = props.overlayWidth
    var availableHeight = 100_000.0
    if area.known:
      let availableWidth = area.width - 2 * ModalMargin
      availableHeight = area.height - 2 * ModalMargin
      if availableWidth < width: width = availableWidth
      if width <= 0 or availableHeight <= 0:
        fail("modal overlay has no usable work area")
    let measured = scope.measureSubtree(handle, DipSize(width: width,
      height: availableHeight))
    # Only an already published level may preserve non-growing content when
    # its environment becomes smaller. Do not depend on cached scroll ranges:
    # an edit can arrive before the geometry turn notices the shrink.
    var retainsAcceptedExtent = false
    let constrained = area.known and
      (width < MinOverlayWidth or measured.height > availableHeight)
    if constrained and win.overlayAcceptedPlans.hasKey(handle):
      let overlay = win.overlays.getOrDefault(handle)
      let previousEntity = win.current.getOrDefault(handle)
      if overlay != nil and overlay.isVisible and previousEntity.overlay.isSome and
          previousEntity.overlay.get.open and
          previousEntity.overlay.get.overlayWidth == props.overlayWidth:
        var currentScope = initLayoutScope(withoutScrollBodies(withoutPopoverBodies(win.current)),
          proc(item: MountedEntity, available: DipSize): DipSize =
            win.measureControl(item, available))
        let previous = currentScope.measureSubtree(handle,
          DipSize(width: width, height: availableHeight))
        retainsAcceptedExtent = measured.height <= previous.height and
          measured.width <= previous.width
    if area.known and width < MinOverlayWidth and not retainsAcceptedExtent and not props.dockRight:
      fail("modal overlay cannot fit this work area width")
    if area.known and measured.height > availableHeight and not retainsAcceptedExtent and not props.dockRight:
      fail("modal overlay content needs " & $measured.height &
        " DIP of height at width " & $width & " but the work area offers " &
        $availableHeight & " DIP; candidate increases unsupported overflow")
    win.overlayPlans[handle] = OverlayPlan(open: true, width: width,
      height: (if retainsAcceptedExtent: min(measured.height, availableHeight)
        else: measured.height))

proc placeOverlayBoxes(win: Win32Backend, root: NodeHandle,
                       boxes: seq[LayoutBox], dpi: int,
                       source = "placeLevel") =
  ## Parent-relative placement for one modal subtree. Runs while the level may
  ## still be hidden, so it is a pure geometry step with no focus side effects.
  var byHandle: Table[NodeHandle, LayoutBox]
  for box in boxes: byHandle[box.handle] = box
  for box in boxes:
    if box.handle notin win.controls: continue
    let control = win.controls[box.handle]
    if box.clip.width <= 0 or box.clip.height <= 0 or
        box.rect.x >= box.clip.x + box.clip.width or
        box.rect.y >= box.clip.y + box.clip.height or
        box.rect.x + box.rect.width <= box.clip.x or
        box.rect.y + box.rect.height <= box.clip.y:
      win.showControl(control, false, source)
      continue
    let pixels = pixelEdges(box.rect, dpi)
    var left = pixels.left
    var top = pixels.top
    if box.handle != root and byHandle.hasKey(control.entity.parent):
      let parent = pixelEdges(byHandle[control.entity.parent].rect, dpi)
      left -= parent.left
      top -= parent.top
    let clip = pixelEdges(box.clip, dpi)
    when defined(leafProtocolProbes):
      var winRect: RECT
      discard win.calls.windowRect(control.window, addr winRect)
      echo "BOX h=" & $uint64(box.handle) & " rect=" & $formatFloat(box.rect.x, ffDefault, 1) &
        "," & $formatFloat(box.rect.y, ffDefault, 1) & " " &
        $formatFloat(box.rect.width, ffDefault, 1) & "x" &
        $formatFloat(box.rect.height, ffDefault, 1) &
        " clip=" & $formatFloat(box.clip.x, ffDefault, 1) & "," &
        $formatFloat(box.clip.y, ffDefault, 1) & " " &
        $formatFloat(box.clip.width, ffDefault, 1) & "x" &
        $formatFloat(box.clip.height, ffDefault, 1) &
        " pos=" & $(left) & "," & $(top) & " vis=" & $IsWindowVisible(control.window) &
        " wr=" & $(winRect.left) & "," & $(winRect.top) & " " &
        $(winRect.right - winRect.left) & "x" & $(winRect.bottom - winRect.top)
    win.placeControl(control,
      (left, top, pixels.right - pixels.left, pixels.bottom - pixels.top),
      (max(0, clip.left - pixels.left), max(0, clip.top - pixels.top),
       max(0, min(pixels.right, clip.right) - pixels.left),
       max(0, min(pixels.bottom, clip.bottom) - pixels.top)))
  var siblings: Table[NodeHandle, seq[MountedEntity]]
  var inside: HashSet[NodeHandle]
  for box in boxes: inside.incl(box.handle)
  for handle in inside:
    let entity = win.current.getOrDefault(handle)
    if entity.handle != NoHandle: siblings.mgetOrPut(entity.parent, @[]).add(entity)
  for parent, children in siblings.mpairs:
    children.sort(proc(a, b: MountedEntity): int = cmp(a.index, b.index))
    var order: seq[HWND]
    for child in children:
      if win.controls.hasKey(child.handle):
        order.add(win.controls[child.handle].window)
    var previous: HWND
    for window in order:
      if win.calls.windowPos(window, previous, 0, 0, 0, 0,
          0x0001'u32 or 0x0002'u32 or SWP_NOACTIVATE) == 0:
        nativeError("SetWindowPos overlay tab order")
      previous = window

proc overlayBarThickness(dpi: int): float64 =
  ## Native scrollbar thickness in DIP for this DPI.
  let effective = max(96, dpi)
  let scale = float64(effective) / 96.0
  max(0.0, float64(GetSystemMetricsForDpi(SM_CXVSCROLL, UINT(effective))) / scale)

proc publishOverlayBars(win: Win32Backend, overlay: Win32Overlay,
                        plan: var OverlayPlan, dpi: int) =
  ## Publishes the accepted geometry's bars. Every step is recorded inside the
  ## overlay host, so a failure keeps a retryable receipt instead of pretending
  ## the level has working scrollbars.
  if overlay == nil: return
  let scale = max(1.0, float64(max(96, dpi)) / 96.0)
  overlay.setOverlayPixelScale(scale)
  let g = plan.geom
  let rects = g.barRects()
  let px = g.scrollbarPixels(scale)
  proc edge(value: float64): int32 =
    int32(max(0.0, min(float64(high(int32) - 1), (value * scale) + 0.5)))
  plan.barFault = false
  when defined(leafProtocolProbes):
    echo "BARPUB posY=" & $px.posYPx & " rangeY=" & $px.rangeYPx & " pageY=" &
      $px.pageYPx & " hasV=" & $g.verticalBar & " hasH=" & $g.horizontalBar
  try:
    if g.verticalBar:
      overlay.placeOverlayScrollbar(true, edge(rects.vertical.x), edge(rects.vertical.y),
        max(1'i32, edge(rects.vertical.width)), max(1'i32, edge(rects.vertical.height)))
      overlay.applyOverlayScrollInfo(true, px.rangeYPx, px.pageYPx, px.posYPx)
    else:
      overlay.hideOverlayScrollbar(true)
    if g.horizontalBar:
      overlay.placeOverlayScrollbar(false, edge(rects.horizontal.x),
        edge(rects.horizontal.y), max(1'i32, edge(rects.horizontal.width)),
        max(1'i32, edge(rects.horizontal.height)))
      overlay.applyOverlayScrollInfo(false, px.rangeXPx, px.pageXPx, px.posXPx)
    else:
      overlay.hideOverlayScrollbar(false)
  except CatchableError:
    # Receipts stay as they are and the accepted plan is kept; the next tick
    # retries the failed step instead of dropping the level's geometry.
    plan.barFault = true

proc levelPartRole(win: Win32Backend, handle: NodeHandle): Option[UiRole] =
  let entity = win.current.getOrDefault(handle)
  if entity.props.standardUi.isSome: some(entity.props.standardUi.get.role)
  else: none(UiRole)

proc levelParts(win: Win32Backend, root: NodeHandle):
    tuple[header, content, footer: NodeHandle, exact: bool] =
  ## Exact modal shape: header/content/footer each at most once and no other
  ## accepted child. Anything else (custom composition) is not silently
  ## rearranged - it falls back to the plain subtree layout and is reported.
  let children = win.childrenOf(root)
  var header, content, footer: NodeHandle
  var other = 0
  for child in children:
    let role = win.levelPartRole(child.handle)
    if role.isNone:
      inc other
      continue
    case role.get
    of UiRole.dialogHeader:
      if header != NoHandle: inc other else: header = child.handle
    of UiRole.dialogContent:
      if content != NoHandle: inc other else: content = child.handle
    of UiRole.dialogFooter:
      if footer != NoHandle: inc other else: footer = child.handle
    else:
      inc other
  (header, content, footer, other == 0 and footer != NoHandle)

proc intersectDip(a, b: DipRect): DipRect =
  DipRect(x: max(a.x, b.x), y: max(a.y, b.y),
    width: min(a.x + a.width, b.x + b.width) - max(a.x, b.x),
    height: min(a.y + a.height, b.y + b.height) - max(a.y, b.y))

proc composeLevelBoxes(win: Win32Backend, scope: var LayoutScope, root: NodeHandle,
                       geom: OverlayGeometry, pinFooter: bool,
                       contentRects: var Table[NodeHandle, DipRect]): seq[LayoutBox] =
  ## Level composition. Without pinning it is one subtree layout, which is the
  ## normal case because the content was measured to fit at this width.
  ## With pinning (the runtime work area shrank after acceptance) the header
  ## stays on top and the footer is pinned to the bottom of the *clamped* client
  ## so the safe actions stay fully visible; the content viewport is clipped in
  ## between and every control that ends up outside it is hidden (and therefore
  ## leaves the tab order).
  let clip = DipRect(x: geom.viewportX, y: geom.viewportY,
    width: geom.viewportWidth, height: geom.viewportHeight)
  let clientWidth = clip.width
  let clientHeight = clip.height
  if geom.rangeX > 0.0 or geom.rangeY > 0.0:
    # Vertical scroll: lay the level out at its natural content height, then
    # shift every descendant by the scroll offset and clip it to the viewport.
    # Controls outside the viewport are hidden by the placement pass and the
    # logical focus order still sees them (see tabFocus).
    let contentWidth = max(geom.contentWidth, geom.viewportWidth)
    let natural = scope.layoutSubtree(root,
      DipRect(x: 0.0, y: 0.0, width: contentWidth, height: geom.contentHeight),
      DipRect(x: 0.0, y: 0.0, width: contentWidth, height: geom.contentHeight))
    var scrolled: seq[LayoutBox]
    for box in natural:
      if box.handle == root:
        scrolled.add(LayoutBox(handle: root, rect: clip, clip: clip))
        continue
      var moved = box
      # Both axes: the content rect and its content-space clip move together,
      # then the viewport clips them. Boxes leaving the viewport stay emitted so
      # the placement pass hides them and no native geometry is left stale.
      contentRects[box.handle] = box.rect
      moved.rect = DipRect(x: box.rect.x - geom.scrollX,
        y: box.rect.y - geom.scrollY, width: box.rect.width, height: box.rect.height)
      moved.clip = intersectDip(DipRect(x: box.clip.x - geom.scrollX,
        y: box.clip.y - geom.scrollY, width: box.clip.width, height: box.clip.height), clip)
      scrolled.add(moved)
    return scrolled
  if not pinFooter:
    return scope.layoutSubtree(root, clip, clip)
  let parts = win.levelParts(root)
  if not parts.exact:
    # Unknown composition: keep the plain layout rather than invent a split.
    inc win.overlayUnexpectedCompositions
    return scope.layoutSubtree(root, clip, clip)
  let rootEntity = win.current.getOrDefault(root)
  let padX = rootEntity.props.layout.effectivePaddingX(12.0)
  let padY = rootEntity.props.layout.effectivePaddingY(12.0)
  let gap = rootEntity.props.layout.gap.get(8.0)
  let innerWidth = max(1.0, clientWidth - 2 * padX)
  var footerHeight = 0.0
  if parts.footer != NoHandle:
    footerHeight = scope.measureSubtree(parts.footer,
      DipSize(width: innerWidth, height: clientHeight)).height
  var headerHeight = 0.0
  if parts.header != NoHandle:
    headerHeight = scope.measureSubtree(parts.header,
      DipSize(width: innerWidth, height: clientHeight)).height
  # Supported minimum: padY + header + gap + a minimal content strip + gap +
  # footer. Below this the level is not shrunk at all (no negative coordinates
  # and no hidden safe actions); the caller keeps the previous geometry and the
  # keyboard/system close path remains available.
  let minContent = 24.0
  var required = padY * 2 + footerHeight + gap
  if parts.header != NoHandle: required += headerHeight + gap
  if parts.content != NoHandle: required += minContent
  if clientHeight < required:
    inc win.overlayUnsupportedShrinks
    return scope.layoutSubtree(root, clip, clip)
  var result: seq[LayoutBox]
  result.add(LayoutBox(handle: root, rect: clip, clip: clip))
  var cursor = padY
  if parts.header != NoHandle:
    let rect = DipRect(x: padX, y: cursor, width: innerWidth, height: headerHeight)
    for box in scope.layoutSubtree(parts.header, rect, clip): result.add(box)
    cursor += headerHeight + gap
  let footerTop = max(cursor, clientHeight - padY - footerHeight)
  if parts.content != NoHandle:
    let height = max(0.0, footerTop - gap - cursor)
    if height <= 0.0:
      # No room for content: hide its controls instead of drawing them under the
      # footer, and never emit a negative-height rect.
      for control in win.subtreeControls(parts.content, false):
        win.showControl(control, false, "overlayZero")
    else:
      let rect = DipRect(x: padX, y: cursor, width: innerWidth, height: height)
      for box in scope.layoutSubtree(parts.content, rect, rect): result.add(box)
  if parts.footer != NoHandle:
    let rect = DipRect(x: padX, y: footerTop, width: innerWidth,
      height: footerHeight)
    for box in scope.layoutSubtree(parts.footer, rect, clip): result.add(box)
  result

proc applyOverlayGeometry(win: Win32Backend) =
  ## Geometry-only preparation for every accepted open level: placement math,
  ## subtree layout, control placement, surface title and theme. Everything here
  ## still happens on hidden windows; showing, disabling the owner and moving
  ## focus belong to the ordinary-turn publish step.
  var stillOpenHandles: HashSet[NodeHandle]
  for handle in win.overlayOpenOrder(win.current): stillOpenHandles.incl(handle)
  for handle in toSeq(win.overlayAcceptedPlans.keys):
    if handle notin stillOpenHandles: win.overlayAcceptedPlans.del(handle)
  var open: seq[NodeHandle]
  for handle in win.overlayOpenOrder(win.current):
    let entity = win.current.getOrDefault(handle)
    if entity.overlay.isSome and entity.overlay.get.open: open.add(handle)
  if open.len != 0:
    let ctx = win.host.context
    let dpi = int(ctx.scale * 96)
    # Same layout domain as prepareOverlays/layoutOverlays: a popover body is
    # never part of a modal level's measured subtree, including this apply path.
    var applyEntities = win.current
    if win.popovers.len != 0: applyEntities = withoutPopoverBodies(win.current)
    applyEntities = withoutScrollBodies(applyEntities)
    var scope = initLayoutScope(applyEntities,
      proc(entity: MountedEntity, available: DipSize): DipSize =
        win.measureControl(entity, available))
    for index, handle in open:
      let overlay = win.overlays.getOrDefault(handle)
      if overlay == nil: continue
      let entity = win.current.getOrDefault(handle)
      var plan = win.overlayPlans.getOrDefault(handle)
      # Only a level that was already published keeps its offset: a fresh open
      # starts at the origin, and a closed level drops its memory below.
      if overlay.isVisible and win.overlayAcceptedPlans.hasKey(handle):
        let accepted = win.overlayAcceptedPlans[handle]
        plan.scrollX = accepted.scrollX
        plan.scrollY = accepted.scrollY
      if plan.width <= 0:
        plan = OverlayPlan(open: true, width: entity.overlay.get.overlayWidth,
          height: 0.0)
      var owner = win.host.windowHandle
      if index > 0:
        let below = win.overlays.getOrDefault(open[index - 1])
        if below != nil: owner = below.surfaceHandle
      let placement = overlay.placementFor((if entity.overlay.get.dockRight:entity.overlay.get.overlayWidth else:plan.width),
        plan.height,owner,entity.overlay.get.dockRight)
      plan.x = placement.x
      plan.y = placement.y
      plan.widthPx = placement.widthPx
      plan.heightPx = placement.heightPx
      plan.scrimRect = (placement.scrimLeft, placement.scrimTop,
        placement.scrimRight, placement.scrimBottom)
      plan.placed = true
      # Single source of truth: validated width plus the height measured at it.
      let clientWidth = placement.clientWidth
      let clientHeight = placement.clientHeight
      let bar = overlayBarThickness(dpi)
      var measureScope = scope
      let rootHandle = handle
      let measured = planOverlayGeometry(clientWidth, clientHeight, bar, bar,
        proc(width: float64): tuple[width, height: float64] =
          let size = measureScope.measureSubtree(rootHandle,
            DipSize(width: width, height: 100_000.0))
          (size.width, size.height), plan.scrollX, plan.scrollY)
      plan.geom = measured
      plan.contentW = measured.contentWidth
      plan.contentH = measured.contentHeight
      plan.rangeX = measured.rangeX
      plan.rangeY = measured.rangeY
      plan.scrollX = measured.scrollX
      plan.scrollY = measured.scrollY
      let viewport = DipRect(x: measured.viewportX, y: measured.viewportY,
        width: measured.viewportWidth, height: measured.viewportHeight)
      plan.contentRects.clear()
      let boxes = win.composeLevelBoxes(scope, handle, measured, false,
        plan.contentRects)
      win.placeOverlayBoxes(handle, boxes, dpi, "applyLevel")
      overlay.setTitle(entity.props.control.label.get(""))
      overlay.overlayTheme(win.theme)
      # Scroll range: the content height was measured at the final width, so the
      # range is pure data here. A level that fits keeps range 0 and the normal
      # layout; no scrollbar, no offset, no API change.
      overlay.setScrollable(plan.rangeY > 0.0 or plan.rangeX > 0.0)
      win.publishOverlayBars(overlay, plan, dpi)
      win.overlayAcceptedPlans[handle] = plan
    # Only a visible level needs a geometry pass; an ordinary update without
    # modal levels must keep its existing single layout pass.
    win.overlayDirty = true
  win.overlayPublishPending = true

proc showOverlayLevel(win: Win32Backend, root: NodeHandle) =
  let overlay = win.overlays.getOrDefault(root)
  if overlay == nil: return
  let entity = win.current.getOrDefault(root)
  if entity.handle == NoHandle or entity.overlay.isNone: return
  # A visible surface is not a finished publish: a failure between show and the
  # owner/stack commit must be completed by the next turn, never skipped.
  if overlay.isVisible and overlay.published: return
  if win.overlayStack.order.len >= MaxOverlayDepth:
    fail("modal overlay nesting exceeds " & $MaxOverlayDepth & " levels")
  if not win.overlayFocusBefore.hasKey(root):
    win.overlayFocusBefore[root] = GetFocus()
  overlay.overlayTheme(win.theme)
  let plan = win.overlayAcceptedPlans.getOrDefault(root)
  if plan.placed:
    overlay.applyPlacement(OverlayPlacement(x: plan.x, y: plan.y,
      widthPx: plan.widthPx, heightPx: plan.heightPx, owner: win.overlayOwnerWindow(root),
      scrimLeft: plan.scrimRect[0], scrimTop: plan.scrimRect[1],
      scrimRight: plan.scrimRect[2], scrimBottom: plan.scrimRect[3],
      clientWidth: plan.width, clientHeight: plan.height))
  overlay.showOverlay(win.overlayOwnerWindow(root))
  # The stack follows the state that really exists: only a level whose show
  # completed becomes the modal target.
  if activateOverlay(win.overlayStack, root.raw) == overlayBudgetExceeded:
    fail("modal overlay nesting exceeds " & $MaxOverlayDepth & " levels")
  win.overlayPendingFocus.incl(root)
  let target = win.planInitialFocus(root)
  if target != nil: discard SetFocus(target)
  inc win.stats.overlayShows
  win.overlayDirty = true

proc hideOverlayLevel(win: Win32Backend, root: NodeHandle) =
  let overlay = win.overlays.getOrDefault(root)
  if overlay == nil: return
  let wasTop = overlayIsTop(win.overlayStack, root.raw)
  let owner = win.overlayOwnerWindow(root)
  let previous = win.overlayFocusBefore.getOrDefault(root)
  # The step-wise hide may raise; every completed step is already recorded, so a
  # retry continues. The stack, the owner and the focus are committed only after
  # the level really stopped being visible.
  overlay.hideOverlay()
  discard deactivateOverlay(win.overlayStack, root.raw)
  win.overlayFocusBefore.del(root)
  win.overlayPendingFocus.excl(root)
  win.overlayDirty = true
  if wasTop: win.restoreOverlayFocus(owner, previous)

proc dropOverlayLevel(win: Win32Backend, root: NodeHandle) =
  ## Resource-safe teardown: the table entry and the live counter are only
  ## released after the native windows/classes really went away, so a failure
  ## keeps a retry receipt instead of a fake zero.
  let overlay = win.overlays.getOrDefault(root)
  if overlay == nil: return
  win.hideOverlayLevel(root)
  let failure = overlay.closeWindows()
  if failure != nil:
    raise failure
  win.overlays.del(root)
  win.overlayAcceptedPlans.del(root)
  win.overlayPlans.del(root)
  dec win.stats.liveOverlays
  win.overlayDirty = true

proc publishOverlays(win: Win32Backend) =
  ## Ordinary-turn OS publish of the accepted modal state: close levels that are
  ## no longer accepted-open (top-down), then open the accepted ones bottom-up.
  ## Idempotent; a failure here is a real native error with retryable cleanup,
  ## never an attempt to pretend that already delivered focus input rolls back.
  if win.session == nil: return
  if not win.overlayPublishPending and win.overlayStack.order.len == 0 and
      win.overlays.len == 0: return
  var index = win.overlayStack.order.len - 1
  while index >= 0:
    let root = NodeHandle(win.overlayStack.order[index])
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.overlay.isNone or not entity.overlay.get.open:
      when defined(leafProtocolProbes):
        echo "HIDEREQ root=" & $uint64(root) & " stack=" & $win.overlayStack.order.len
      win.hideOverlayLevel(root)
      when defined(leafProtocolProbes):
        echo "HIDEDONE root=" & $uint64(root) & " stack=" & $win.overlayStack.order.len
    dec index
  for root in win.overlayOpenOrder(win.current):
    let entity = win.current.getOrDefault(root)
    if entity.overlay.isNone or not entity.overlay.get.open: continue
    when defined(leafProtocolProbes):
      try:
        win.showOverlayLevel(root)
      except CatchableError as error:
        echo "PUBFAIL root=" & $uint64(root) & " err=" & error.msg
        raise error
    else:
      win.showOverlayLevel(root)
  var stale: seq[NodeHandle]
  for root in win.overlays.keys:
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.overlay.isNone: stale.add(root)
  for root in stale: win.dropOverlayLevel(root)
  win.preparedOverlays.setLen(0)
  win.overlayPublishPending = false

proc disposeOverlays(win: Win32Backend) =
  var roots: seq[NodeHandle]
  for root in win.overlays.keys: roots.add(root)
  var first: ref CatchableError
  for root in roots:
    try: win.dropOverlayLevel(root)
    except CatchableError as error:
      if first == nil: first = error
      else: first.msg.add("; overlay cleanup: " & error.msg)
  win.overlayStack = OverlayStack()
  win.overlayAcceptedPlans.clear()
  win.overlayPlans.clear()
  if first != nil: raise first

proc scrollTurn(win: Win32Backend)
proc relayout*(win: Win32Backend, content: DipSize, dpi: int)
proc layoutOverlays(win: Win32Backend, dpi: int)

proc focusCandidates(win: Win32Backend, root: NodeHandle): seq[NativeControl] =
  ## Logical focus order inside one level: the accepted tab order, skipping only
  ## business-disabled controls. Viewport clipping is NOT a filter, so a target
  ## that was hidden by scrolling can still be reached and scrolled into view.
  for control in win.subtreeControls(root, false):
    if control.window == nil: continue
    if control.entity.kind notin {NodeKind.button, NodeKind.input,
        NodeKind.checkbox, NodeKind.toggle, NodeKind.virtualList}: continue
    let enabled = control.entity.props.control.enabled
    if enabled.isSome and not enabled.get: continue
    result.add(control)

proc scrollFocusIntoView(win: Win32Backend, root: NodeHandle,
                         control: NativeControl) =
  ## Reveal a focus target on both axes from the accepted layout, never from the
  ## HWND rect: a control hidden by scrolling keeps its stale window position.
  ## The viewport is the candidate's (client minus bars), not the full client.
  let overlay = win.overlays.getOrDefault(root)
  if overlay == nil or control.window == nil: return
  var plan = win.overlayAcceptedPlans.getOrDefault(root)
  let g = plan.geom
  if g.rangeX <= 0.0 and g.rangeY <= 0.0: return
  when defined(leafProtocolProbes):
    echo "REVEAL h=" & $uint64(control.handle) & " hasRect=" &
      $plan.contentRects.hasKey(control.handle) & " sxy=" & $plan.scrollX & "," &
      $plan.scrollY & " range=" & $plan.geom.rangeX & "," & $plan.geom.rangeY &
      " vp=" & $plan.geom.viewportWidth & "x" & $plan.geom.viewportHeight
  if not plan.contentRects.hasKey(control.handle): return
  let content = plan.contentRects[control.handle]
  let vw = g.viewportWidth
  let vh = g.viewportHeight
  var sx = plan.scrollX
  var sy = plan.scrollY
  # Deterministic anchor: a target bigger than the viewport aligns its leading
  # edge; otherwise the trailing edge is revealed first, then the leading one.
  if content.height >= vh: sy = content.y
  elif content.y + content.height > sy + vh: sy = content.y + content.height - vh
  elif content.y < sy: sy = content.y
  if content.width >= vw: sx = content.x
  elif content.x + content.width > sx + vw: sx = content.x + content.width - vw
  elif content.x < sx: sx = content.x
  sy = clamp(sy, 0.0, g.rangeY)
  sx = clamp(sx, 0.0, g.rangeX)
  when defined(leafProtocolProbes):
    echo "REVEALCTRL h=" & $uint64(control.handle) & " rect=" & $content.x & "," &
      $content.y & " " & $content.width & "x" & $content.height & " -> sx=" & $sx &
      " sy=" & $sy & " (was " & $plan.scrollX & "," & $plan.scrollY & ")"
  if sx == plan.scrollX and sy == plan.scrollY: return
  plan.scrollX = sx
  plan.scrollY = sy
  plan.geom.scrollX = sx
  plan.geom.scrollY = sy
  win.overlayAcceptedPlans[root] = plan
  let context = win.host.context
  win.relayout(DipSize(width: context.contentWidth, height: context.contentHeight),
    int(context.scale * 96))

proc tabFocus(win: Win32Backend, root: NodeHandle, direction: int) =
  ## USER32 cannot cycle to a control that the scroll pass hid, so the modal
  ## keeps its own logical order: pick the next/previous candidate, scroll it
  ## into view, then give it the real native focus.
  let candidates = win.focusCandidates(root)
  if candidates.len == 0: return
  let focus = GetFocus()
  var index = -1
  for position, control in candidates:
    if control.window == focus:
      index = position
      break
  let target = if index < 0:
      (if direction > 0: candidates[0] else: candidates[^1])
    else:
      candidates[(index + direction + candidates.len) mod candidates.len]
  win.scrollFocusIntoView(root, target)
  discard SetFocus(target.window)

proc overlayTurn(win: Win32Backend) =
  ## Ordinary-turn modal work: publish the accepted state, consume at most one
  ## recorded close request per level and keep focus inside the topmost level.
  ## Never called from a window callback.
  when defined(leafProtocolProbes):
    echo "TURN dirty=" & $win.overlayDirty & " stack=" & $win.overlayStack.order.len &
      " overlays=" & $win.overlays.len
  win.publishOverlays()
  # One bounded modal geometry pass per ordinary turn when the accepted state is
  # still dirty (a failed bar step or a pending scroll target). No timers, no
  # self-posted retries: the next external turn is the only retry driver.
  if win.overlayDirty:
    let context = win.host.context
    win.layoutOverlays(int(context.scale * 96))
  if win.overlayStack.order.len == 0: return
  var index = win.overlayStack.order.len - 1
  while index >= 0:
    let root = NodeHandle(win.overlayStack.order[index])
    let overlay = win.overlays.getOrDefault(root)
    if overlay != nil:
      var source: OverlayDismiss
      if overlay.takeRequest(source):
        win.queueDismiss(root, source)
      if overlay.needsLayout: win.dirty = true
    dec index
  let top = NodeHandle(win.overlayStack.topOverlay)
  let overlay = win.overlays.getOrDefault(top)
  if overlay == nil or not overlay.isVisible: return
  let scrollRequest = overlay.takeScroll()
  let barRequest = overlay.takeOverlayScrollbar()
  var plan = win.overlayAcceptedPlans.getOrDefault(top)
  let dpiScale = if win.host.context.scale > 0.0: win.host.context.scale else: 1.0
  var changed = false
  if plan.geom.rangeY > 0.0:
    var requestedY = plan.scrollY
    if barRequest.hasAbsolutePx and barRequest.vertical:
      # Thumb track / Home / End: the 32-bit nTrackPos is the latest intent.
      requestedY = barRequest.absolutePx / dpiScale
    elif barRequest.pageDir != 0 and barRequest.vertical:
      requestedY += float64(barRequest.pageDir) * plan.geom.viewportHeight
    elif barRequest.px != 0.0 and barRequest.vertical:
      requestedY += barRequest.px / dpiScale
    elif scrollRequest.hasAbsolute:
      requestedY = if scrollRequest.absolute < 0.0: 0.0 else: plan.geom.rangeY
    elif scrollRequest.notches != 0.0:
      # Wheel notches accumulate in the host; three 24 DIP lines per notch.
      requestedY += scrollRequest.notches * 72.0
    let movedY = clamp(requestedY, 0.0, plan.geom.rangeY)
    if movedY != plan.scrollY:
      plan.scrollY = movedY
      changed = true
  if plan.geom.rangeX > 0.0:
    var requestedX = plan.scrollX
    if barRequest.hasAbsolutePx and not barRequest.vertical:
      requestedX = barRequest.absolutePx / dpiScale
    elif barRequest.pageDir != 0 and not barRequest.vertical:
      requestedX += float64(barRequest.pageDir) * plan.geom.viewportWidth
    elif barRequest.px != 0.0 and not barRequest.vertical:
      requestedX += barRequest.px / dpiScale
    let movedX = clamp(requestedX, 0.0, plan.geom.rangeX)
    if movedX != plan.scrollX:
      plan.scrollX = movedX
      changed = true
  if changed:
    # The plan carries the requested offset; the geometry mirrors it so the
    # same candidate is used by the commit below.
    plan.geom.scrollX = plan.scrollX
    plan.geom.scrollY = plan.scrollY

    win.overlayAcceptedPlans[top] = plan
    # Commit in this ordinary turn so wheel, keys and bar input are visible
    # immediately through the same single geometry pass.
    let context = win.host.context
    win.relayout(DipSize(width: context.contentWidth, height: context.contentHeight),
      int(context.scale * 96))

  let tabRequest = overlay.takeTab()
  if tabRequest != 0: win.tabFocus(top, tabRequest)
  let surface = overlay.surfaceHandle
  let focus = GetFocus()
  # GetFocus is thread-local. An empty focus is not evidence that our modal
  # group owns the foreground; do not activate it over an unrelated window.
  let reference = if focus != nil: focus else: GetForegroundWindow()
  let focusRoot = if reference != nil: ancestorRoot(reference, 2) else: nil
  if focus != nil and focusRoot == surface: return
  var ours = focusRoot != nil and focusRoot == win.host.windowHandle
  if not ours and focusRoot != nil:
    for _, level in win.overlays:
      if level.surfaceHandle == focusRoot:
        ours = true
        break
  if not ours: return
  let target = win.planInitialFocus(top)
  if target != nil: discard SetFocus(target)

proc listWindow(win: Win32Backend, owner: uint64): HWND =
  ## Parent window of a parked group's root: the viewport that owns it.
  if owner == 0: return nil
  for handle, control in win.controls:
    if handle.raw == owner and control.window != nil: return control.window
  for handle, control in win.retiring:
    if handle.raw == owner and control.window != nil: return control.window
  for handle, list in win.lists:
    if handle.raw == owner: return list.window
  nil

proc depthIn(window: pointer, parents: Table[uint64, uint64],
             limit: int): int {.raises: [].} =
  ## Depth inside the owned entry graph. A parent outside the pass stops the walk
  ## and the limit (entry count) bounds a cycle instead of clamping the depth.
  var current = uint64(cast[uint](window))
  var guard = 0
  while guard <= limit:
    let parent = parents.getOrDefault(current, 0)
    if parent == 0 or parent == current: break
    inc result
    current = parent
    inc guard

proc noteFailure(first: var ref CatchableError, group: ResGroup,
                 failure: ref CatchableError) =
  ## Store the original exception ref and the group's secondary first. No string
  ## concatenation or allocation happens while an authoritative transition may
  ## still be pending.
  if group != nil and group.secondary == nil: group.secondary = failure
  if first == nil: first = failure

proc controlEntries(win: Win32Backend, includeStaged: bool): seq[ResEntry] =
  ## Non-owning view over the entries of controls that are not group-owned.
  var seen: HashSet[uint64]
  for handle, control in win.controls:
    if control.entry == nil or control.entry.window == nil: continue
    let identity = uint64(cast[uint](control.entry.window))
    if identity in seen: continue
    seen.incl(identity)
    result.add(control.entry)
  for handle, control in win.retiring:
    if control.entry == nil or control.entry.window == nil: continue
    let identity = uint64(cast[uint](control.entry.window))
    if identity in seen: continue
    seen.incl(identity)
    result.add(control.entry)
  for handle, control in win.prepared:
    if control.staged and not includeStaged: continue
    if control.entry == nil or control.entry.window == nil: continue
    let identity = uint64(cast[uint](control.entry.window))
    if identity in seen: continue
    seen.incl(identity)
    result.add(control.entry)

proc pruneFonts(win: Win32Backend) =
  if not win.measurement.hasStyledFonts and win.retiredMeasures.len == 0: return
  var held: HashSet[pointer]
  # The typed store owns live/prepared/retiring controls. Parked or partially
  # retired windows may have no binding, but keep the same group entry.
  for control in win.bindings.values:
    if control.entry != nil and control.entry.window != nil: held.incl(control.entry.font)
  for group in win.resources.groups:
    for entry in group.entries:
      if entry.window != nil: held.incl(entry.font)
  win.measurement.pruneFonts(held)
  for i in countdown(win.retiredMeasures.high, 0):
    let old = win.retiredMeasures[i]
    if old != nil: old.pruneFonts(held, retiring=true)
    if old == nil or old.liveFonts == 0: win.retiredMeasures.delete(i)

proc preparedEntries(win: Win32Backend): seq[ResEntry] =
  var seen: HashSet[uint64]
  for handle, control in win.prepared:
    if control.staged or control.entry == nil or control.entry.window == nil:
      continue
    let identity = uint64(cast[uint](control.entry.window))
    if identity in seen: continue
    seen.incl(identity)
    result.add(control.entry)

proc releaseResources(win: Win32Backend, owner: uint64, allGroups: bool,
                      extra: seq[ResEntry]): ref CatchableError =
  ## Release the entries of the in-scope groups plus `extra` control entries,
  ## child-first. Authority is the entry phase: a successful native BOOL updates
  ## it as the very first step. A BOOL 0 / CatchableError keeps the entry,
  ## records the original ref and blocks every ancestor; independent siblings
  ## continue. Defect is never caught. The finish step only drops groups whose
  ## entries all ended; it never decides that a window was released.
  var first: ref CatchableError
  var entries: seq[ResEntry]
  var entryGroups: seq[ResGroup]
  var indexByWindow: Table[uint64, int]
  var parents: Table[uint64, uint64]
  for group in win.resources.groups:
    if not (allGroups or group.owner == owner): continue
    for entry in group.entries:
      if entry.window == nil: continue
      let identity = uint64(cast[uint](entry.window))
      if indexByWindow.hasKey(identity): continue
      indexByWindow[identity] = entries.len
      parents[identity] = uint64(cast[uint](entry.parent))
      entries.add(entry)
      entryGroups.add(group)
  for entry in extra:
    if entry == nil or entry.window == nil: continue
    let identity = uint64(cast[uint](entry.window))
    if indexByWindow.hasKey(identity): continue
    indexByWindow[identity] = entries.len
    parents[identity] = uint64(cast[uint](entry.parent))
    entries.add(entry)
    entryGroups.add(nil)
  # The typed store is the Nim root: enumerate it (not only the groups) and
  # retire bindings whose native side already ended or never got a window. This
  # covers a general control's interrupted Nim cleanup and a failed creation;
  # a live native entry keeps its binding untouched.
  var endedBindings: seq[ResEntry]
  var windowlessTokens: seq[uint64]
  var orphanTokens: seq[uint64]
  for token, control in win.bindings:
    if control.entry != nil:
      if control.entry.phase == epEnded: endedBindings.add(control.entry)
      elif control.entry.window == nil: windowlessTokens.add(control.bindingToken)
    elif control.window == nil:
      orphanTokens.add(token)
  for entry in endedBindings: win.retireBinding(entry)
  for token in windowlessTokens: win.retireOrphanBinding(token)
  for token in orphanTokens: win.retireOrphanBinding(token)
  for group in win.resources.groups:
    if not (allGroups or group.owner == owner): continue
    for entry in group.entries:
      if entry.phase == epEnded and entry.token != 0: win.retireBinding(entry)
  var blocked = newSeq[bool](entries.len)
  var order = newSeq[int](entries.len)
  for index in 0 ..< entries.len: order[index] = index
  order.sort(proc(a, b: int): int =
    let byDepth = cmp(depthIn(entries[b].window, parents, entries.len),
                      depthIn(entries[a].window, parents, entries.len))
    if byDepth != 0: byDepth
    else: cmp(uint64(cast[uint](entries[b].window)),
              uint64(cast[uint](entries[a].window))))
  proc blockAncestorsOf(entry: ResEntry) =
    var current = uint64(cast[uint](entry.window))
    var guard = 0
    while guard <= entries.len:
      let parent = parents.getOrDefault(current, 0)
      if parent == 0 or parent == current: return
      let parentIndex = indexByWindow.getOrDefault(parent, -1)
      if parentIndex < 0: return
      blocked[parentIndex] = true
      current = parent
      inc guard
  var retirement: seq[int]
  for index in 0 ..< entries.len:
    if entries[index].phase != epEnded and entries[index].subclassed:
      retirement.add(index)
  retirement.sort(proc(a, b: int): int =
    let controlA = win.controlFor(entries[a].token)
    let controlB = win.controlFor(entries[b].token)
    let viewportA = controlA != nil and controlA.viewport
    let viewportB = controlB != nil and controlB.viewport
    let byViewport = cmp(ord(viewportB), ord(viewportA))
    if byViewport != 0: byViewport
    else: cmp(uint64(cast[uint](entries[b].window)),
              uint64(cast[uint](entries[a].window))))
  for index in retirement:
    let entry = entries[index]
    if entry.phase == epEnded or not entry.subclassed: continue
    let lease = win.controlFor(entry.token)
    if lease!=nil and lease.carouselHost!=nil:
      try:win.stopCarousel(lease,retire=true,teardown=true)
      except CatchableError as error:
        noteFailure(first,entryGroups[index],error)
        if lease.carouselHost!=nil:
          blockAncestorsOf(entry)
          continue
    if lease!=nil and lease.speech!=nil:
      try:win.retireSpeech(lease)
      except CatchableError as error:
        noteFailure(first,entryGroups[index],error)
        if lease.speechTimer!=nil:
          blockAncestorsOf(entry)
          continue
    let remover = if lease != nil and lease.viewport: listProc else: controlProc
    var ok = false
    try:
      ok = win.calls.removeSubclass(cast[HWND](entry.window), remover, entry.cookie) != 0
    except CatchableError as error:
      noteFailure(first, entryGroups[index], error)
      blockAncestorsOf(entry)
      continue
    if not ok:
      noteFailure(first, entryGroups[index], captureNative("RemoveWindowSubclass"))
      blockAncestorsOf(entry)
      continue
    # First authoritative step, then stop routing only. A general (non-park)
    # release keeps the typed binding, its capture and the reverse entry link
    # rooted until the window really ends in stage 2: deleting them here would
    # lose the only enumerable owner when stage 2 fails and would leave a stale
    # window on the typed view when it succeeds.
    noteSubclassRemoved(entry)
    if lease != nil:
      controlsByCookie.del(lease.cookie)
      listsByCookie.del(lease.cookie)
      lease.subclassed = false
      lease.armed = false
  for index in order:
    let entry = entries[index]
    if entry.phase == epEnded: continue
    if blocked[index]: continue
    if entry.subclassed: continue          # remover failed; ancestors blocked
    var ok = false
    try:
      if entry.plainColorProps:
        clearPlainColors(cast[HWND](entry.window))
        entry.plainColorProps = false
      win.annotations.clear(cast[HWND](entry.window))
      ok = win.calls.destroyWindow(cast[HWND](entry.window)) != 0
    except CatchableError as error:
      noteFailure(first, entryGroups[index], error)
      blockAncestorsOf(entry)
      continue
    if not ok:
      noteFailure(first, entryGroups[index], captureNative("DestroyWindow"))
      blockAncestorsOf(entry)
      continue
    # First authoritative step (scalar on the stable entry), then the Nim
    # cleanup under the store lease; the store entry is deleted last.
    noteWindowEnded(entry)
    inc win.stats.destroys
    let lease = win.controlFor(entry.token)
    if lease != nil:
      finalizeControl(lease)
      win.forgetControl(lease)
    win.unbindControl(entry.token)
    entry.token = 0
  # Finish: only groups whose entries all ended leave the registry.
  var groupIndex = 0
  while groupIndex < win.resources.groups.len:
    let group = win.resources.groups[groupIndex]
    if (allGroups or group.owner == owner) and group.allEnded:
      discard win.resources.removeGroup(group)
    else:
      inc groupIndex
  first

proc releasePrepared(win: Win32Backend): ref CatchableError =
  ## Creation views whose window never appeared still hold a typed binding. The
  ## names are collected first: no table/store is mutated while it is iterated
  ## (a Table length change during iteration is an AssertionDefect). Each failed
  ## creation is then closed exactly like an orphan binding: cookie/list-cookie,
  ## capture, reverse entry link, store token and the prepared view together.
  var failedCreations: seq[NodeHandle]
  for handle, control in win.prepared:
    if control.staged: continue
    if control.entry == nil or control.entry.window == nil:
      failedCreations.add(handle)
  for handle in failedCreations:
    let control = win.prepared.getOrDefault(handle)
    if control == nil: continue
    let token = control.bindingToken
    win.retireOrphanBinding(token)
    control.bindingToken = 0
    win.prepared.del(handle)
  win.releaseResources(0, false, win.preparedEntries)

proc releaseControlTree(win: Win32Backend, root: NativeControl): ref CatchableError =
  when defined(leafProtocolProbes):
    if win.popovers.len != 0:
      echo "RELEASETREE handle=", uint64(root.entity.handle), " body=",
        win.popoverBody(root.entity.handle)
  ## Release one control's native subtree child-first; a viewport also hands its
  ## parked and failed groups to the same primitive.
  var extra: seq[ResEntry]
  var seen: HashSet[uint64]
  var wanted: HashSet[uint64]
  if root.window != nil: wanted.incl(uint64(cast[uint](root.window)))
  var all: seq[tuple[handle: NodeHandle, control: NativeControl]]
  for handle, control in win.controls: all.add((handle, control))
  for handle, control in win.retiring: all.add((handle, control))
  for handle, control in win.prepared: all.add((handle, control))
  var changed = true
  while changed:
    changed = false
    for item in all:
      let control = item.control
      if control.window == nil: continue
      let identity = uint64(cast[uint](control.window))
      if identity in wanted: continue
      if uint64(cast[uint](control.parentWindow)) in wanted:
        wanted.incl(identity)
        changed = true
  for item in all:
    let control = item.control
    if control.entry == nil or control.entry.window == nil: continue
    if uint64(cast[uint](control.window)) notin wanted: continue
    let identity = uint64(cast[uint](control.entry.window))
    if identity in seen: continue
    seen.incl(identity)
    extra.add(control.entry)
  var owner = 0'u64
  if root.viewport: owner = root.entity.handle.raw
  win.releaseResources(owner, false, extra)

proc syncFocusedListTraversal(win: Win32Backend, focus: HWND) =
  # WS_EX_CONTROLPARENT makes USER32's dialog/default-button search safe when
  # focus is *inside* a row. Keeping it on globally would skip the viewport's
  # own Tab/arrow entry. Change it before native focus handlers run, using the
  # incoming focus (WM_KILLFOCUS.wParam), not a stale GetFocus() observation.
  for list in win.lists.values:
    var childFocus = false
    var parent = if focus != nil: GetParent(focus) else: nil
    var depth = 0
    while parent != nil and depth <= MaxDepth:
      if parent == list.window:
        childFocus = true
        break
      parent = GetParent(parent)
      inc depth
    let current = GetWindowLongW(list.window, -20)
    let desired = if childFocus: current or 0x00010000
      else: current and not 0x00010000
    if desired != current:
      setLastError(0)
      if win.calls.setWindowData(list.window, -20, int(desired)) == 0 and lastError() != 0:
        nativeError("SetWindowLongPtrW viewport focus traversal")

proc releasePointerCapture(control: NativeControl) =
  if GetCapture() == control.window and ReleaseCapture() == 0:
    nativeError("Canvas ReleaseCapture")

proc queuePointer(win: Win32Backend, control: NativeControl, event: CanvasPointerEvent): bool =
  var listened = false
  for token in event.sourceRouteInternal:
    if (token.mask and (1'u32 shl ord(event.kind))) != 0: listened = true
  if not listened: return false
  inc win.sequence
  result = win.session.enqueue(EventEnvelope(session: win.sessionId,
    mountGeneration: win.generation, bindingGeneration: control.binding,
    handle: control.handle, sequence: win.sequence, observedRevision: win.revision,
    source: sourceUser, event: Event(kind: EventKind.canvasInput,
      canvas: nativeCanvasDeliveryInternal(event))))
  discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)

proc flushPointer(win: Win32Backend, control: NativeControl) =
  for event in control.pointerMachine.drain():
    discard win.queuePointer(control, event)
  if not control.pointerMachine.captureWanted:
    control.pointerOwner = none(CanvasBindingId)
    win.turnWork[capturedPointer].excl(control.handle)
    control.releasePointerCapture()

proc currentPointerTarget(control: NativeControl): Option[PointerTarget] =
  if control.pointerOwner.isNone: return none(PointerTarget)
  let id = control.pointerOwner.get
  if not control.canvas.inputBindingAlive(id):
    control.pointerMachine.retire(id)
    return none(PointerTarget)
  result = control.canvas.inputTarget(id)
  if result.isNone or result.get.parentFromCanvas.inverse.isNone or result.get.localFromCanvas.inverse.isNone:
    control.pointerMachine.cancel(PointerCancelReason.nonInvertible)
    result = none(PointerTarget)

proc pointerModifiers(wp: WPARAM, mouse: bool): set[PointerModifier] =
  if (mouse and (wp and 4) != 0) or (not mouse and GetKeyState(16) < 0): result.incl(PointerModifier.shift)
  if (mouse and (wp and 8) != 0) or (not mouse and GetKeyState(17) < 0): result.incl(PointerModifier.control)
  if GetKeyState(18) < 0: result.incl(PointerModifier.alt)
  if GetKeyState(91) < 0 or GetKeyState(92) < 0: result.incl(PointerModifier.meta)

proc rawPointer(win: Win32Backend, control: NativeControl, target: Option[PointerTarget],
    kind: PointerEventKind, sample: PointerSample, wheelDelta = vec2(0, 0),
    keyCode = 0'u32, keyRepeat = false): bool =
  if target.isSome:
    result = win.queuePointer(control, rawCanvasEventInternal(target.get, kind, sample,
      wheelDelta, keyCode, keyRepeat))

proc retireWorkspacePointer(win:Win32Backend,control:NativeControl):bool =
  if not win.hasWorkspace or control.pointerOwner.isNone or
      win.session.workspaceInputEligible(control.handle,control.workspacePointerRevision):return false
  control.pointerMachine.cancel(PointerCancelReason.captureLost)
  control.pointerMachine.updateHover(control.lastPointer,[])
  discard control.pointerMachine.drain()
  control.pointerOwner=none(CanvasBindingId)
  win.turnWork[capturedPointer].excl(control.handle)
  control.releasePointerCapture()
  true

proc capturePointer(win: Win32Backend, control: NativeControl, message: UINT,
    wp: WPARAM, lp: LPARAM): bool =
  if control.pointerMachine == nil or not control.armed or win.session == nil or
      win.session.closing or win.session.disposed or win.session.faulted: return false
  if win.retireWorkspacePointer(control) and message in [0x0200'u32,0x0202'u32,0x0205'u32,0x0208'u32]:
    return true
  if win.hasWorkspace and not win.session.workspaceInputEligible(control.handle) and
      message notin [0x02a3'u32,0x0215'u32,0x001f'u32,0x0008'u32]:return false
  case message
  of 0x0200'u32, 0x0201'u32, 0x0202'u32, 0x0203'u32, 0x0204'u32, 0x0205'u32,
      0x0206'u32, 0x0207'u32, 0x0208'u32, 0x0209'u32:
    var point = POINT(x: int32(cast[int16](lp and 0xffff)), y: int32(cast[int16]((lp shr 16) and 0xffff)))
    if ClientToScreen(control.window, addr point) == 0: nativeError("Canvas ClientToScreen")
    var sample = PointerSample(pointerId: 1, button: PointerButton.primary,
      screenPosition: vec2(float64(point.x), float64(point.y)), modifiers: pointerModifiers(wp, true))
    if (wp and 1) != 0: sample.buttons.incl(PointerButton.primary)
    if (wp and 2) != 0: sample.buttons.incl(PointerButton.secondary)
    if (wp and 16) != 0: sample.buttons.incl(PointerButton.middle)
    if message in [0x0204'u32, 0x0205'u32, 0x0206'u32]: sample.button = PointerButton.secondary
    elif message in [0x0207'u32, 0x0208'u32, 0x0209'u32]: sample.button = PointerButton.middle
    control.lastPointer = sample
    let hit = control.canvas.pointerAtScreen(sample.screenPosition)
    # STATIC uses CS_DBLCLKS: the second down arrives as *_DBLCLK.
    if message in [0x0201'u32, 0x0203'u32, 0x0204'u32, 0x0206'u32, 0x0207'u32, 0x0209'u32]:
      if control.canvas.acceptedFrame.focusable:
        discard SetFocus(control.window)
      discard win.rawPointer(control, hit, PointerEventKind.pointerDown, sample)
      if hit.isSome:
        control.pointerMachine.press(sample, hit.get)
        if control.pointerMachine.captureWanted:
          control.workspacePointerRevision=win.revision
          control.pointerOwner = some(hit.get.id)
          win.turnWork[capturedPointer].incl(control.handle)
          discard SetCapture(control.window)
          if GetCapture() != control.window: fail("Canvas mouse capture failed")
    elif message == 0x0200:
      if not control.trackingMouse:
        var tracking = MouseTracking(cbSize: DWORD(sizeof(MouseTracking)), dwFlags: 2, hwndTrack: control.window)
        if TrackMouseEvent(addr tracking) == 0: nativeError("Canvas TrackMouseEvent")
        control.trackingMouse = true
      let captured = control.currentPointerTarget()
      discard win.rawPointer(control, (if captured.isSome: captured else: hit), PointerEventKind.pointerMove, sample)
      control.pointerMachine.move(sample, captured)
      control.pointerMachine.updateHover(sample, control.canvas.hoverAtScreen(sample.screenPosition))
    else:
      let captured = control.currentPointerTarget()
      discard win.rawPointer(control, (if captured.isSome: captured else: hit), PointerEventKind.pointerUp, sample)
      control.pointerMachine.release(sample, captured,
        (if hit.isSome: some(hit.get.id) else: none(CanvasBindingId)))
    win.flushPointer(control)
    true
  of WM_MOUSEWHEEL, 0x020E'u32:
    var sample = PointerSample(pointerId: 1, screenPosition: vec2(
      float64(cast[int16](lp and 0xffff)), float64(cast[int16]((lp shr 16) and 0xffff))),
      modifiers: pointerModifiers(wp, true))
    if (wp and 1) != 0: sample.buttons.incl(PointerButton.primary)
    if (wp and 2) != 0: sample.buttons.incl(PointerButton.secondary)
    if (wp and 16) != 0: sample.buttons.incl(PointerButton.middle)
    let amount = float64(cast[int16]((wp shr 16) and 0xffff))/120
    let delta = if message == WM_MOUSEWHEEL: vec2(0, amount) else: vec2(amount, 0)
    win.rawPointer(control, control.canvas.pointerAtScreen(sample.screenPosition), PointerEventKind.wheel, sample, delta)
  of WM_KEYDOWN, 0x0104'u32:
    if wp == 9 or (message == 0x0104 and wp == 115): return false # Native Tab / Alt+F4.
    if not control.canvas.acceptedFrame.focusable or GetFocus() != control.window: return false
    var sample = PointerSample(modifiers: pointerModifiers(0, false))
    var point: POINT
    if GetCursorPos(addr point) == 0: nativeError("Canvas keyboard pointer position")
    sample.screenPosition = vec2(float64(point.x), float64(point.y))
    win.rawPointer(control, control.canvas.rootInputTarget(), PointerEventKind.keyDown, sample,
      keyCode=uint32(wp), keyRepeat=(lp and (1 shl 30)) != 0)
  of WM_GETDLGCODE:
    if control.canvas.acceptedFrame.focusable: return false
    false
  of 0x02A3'u32: # WM_MOUSELEAVE
    control.trackingMouse = false
    control.pointerMachine.updateHover(control.lastPointer, [])
    win.flushPointer(control)
    true
  of 0x0215'u32, 0x001F'u32, 0x0008'u32: # CAPTURECHANGED / CANCELMODE / KILLFOCUS
    control.pointerMachine.cancel(if message == 0x0008: PointerCancelReason.focusLost else: PointerCancelReason.captureLost)
    win.flushPointer(control)
    false
  else: false

proc containerInput(win: Win32Backend, control: NativeControl, message: UINT,
                    wp: WPARAM, lp: LPARAM): bool =
  if win.containerFrames.len == 0 or not control.armed or win.depth != 0 or
      win.restoring or win.replaying or win.layingOutContainers or win.hasStagedContainers: return false
  let wheel = message in [WM_MOUSEWHEEL, 0x020E'u32]
  # Scroll messages from child controls belong to those controls (e.g. sliders).
  if not wheel and lp != 0: return false
  if wheel and control.entity.kind == NodeKind.input and
      control.entity.props.control.multiline.get(false): return false
  var owner = control.handle
  while owner != NoHandle:
    if owner in win.containerFrames:
      var frame = win.containerIntents.getOrDefault(owner, win.containerFrames[owner])
      let horizontal = message in [WM_HSCROLL, 0x020E'u32] or
        (message == WM_MOUSEWHEEL and ((wp and 4) != 0 or frame.y.first == frame.y.last))
      let axis = if horizontal: addr frame.x else: addr frame.y
      if axis.first < axis.last:
        if win.overlays.len != 0 and not win.modalAllows(control.handle): return false
        let before = axis.pos
        let line = max(1, frame.dpi div 4)
        if wheel:
          let delta = int(cast[int16](uint16((wp shr 16) and 0xffff)))
          let sign = if message == 0x020E'u32: 1 else: -1
          axis.pos += int(round(float64(sign * delta * line) / 60.0))
        else:
          case int(wp and 0xffff)
          of SB_LINEUP: axis.pos -= line
          of SB_LINEDOWN: axis.pos += line
          of SB_PAGEUP: axis.pos -= axis.page
          of SB_PAGEDOWN: axis.pos += axis.page
          of SB_TOP: axis.pos = axis.first
          of SB_BOTTOM: axis.pos = axis.last
          of SB_THUMBTRACK, SB_THUMBPOSITION:
            var info = SCROLLINFO(cbSize: UINT(sizeof(SCROLLINFO)), fMask: SIF_TRACKPOS)
            if win.calls.scrollInfo(control.window, (if horizontal: SB_HORZ else: SB_VERT),
                addr info) == 0: nativeError("GetScrollInfo container thumb")
            axis.pos = int(info.nTrackPos)
          else: return true
        axis.pos = clamp(axis.pos, axis.first, axis.last)
        if axis.pos != before:
          # PostMessage queues, it does not dispatch. If the wake fails, leave
          # both this owner's earlier intent and unrelated dirty work intact.
          if win.calls.postMessage(win.host.windowHandle, WM_HOST_TICK, 0, 0) == 0:
            let error = newException(ContainerScrollError, "PostMessageW container scroll failed: " & $lastError())
            error.retryable = true
            raise error
          win.containerIntents[owner] = frame
          win.dirty = true
          return true
        if not wheel: return true
    if not wheel: break
    owner = win.current.getOrDefault(owner).parent

proc captureControl(win: Win32Backend, control: NativeControl, message: UINT,
                    wp: WPARAM, lp: LPARAM): LRESULT =
  try:
    let entity=control.entity
    if control.speech!=nil:
      let owned=control.speech
      if message==wmSpeechReady:
        if uint(wp)==control.cookie and cast[uint](lp)==owned.nonce and owned.nonce!=0 and not owned.ready:
          owned.ready=true
          discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)
        return 0
      if (message==0x0018 and wp==0) or message==0x001f:
        owned.forced=true
        discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)
    if win.hasWorkspace and control.armed and control.setterDepth==0 and
        (message==BM_CLICK or (entity.kind==NodeKind.input and
          message in [WM_CHAR,WM_KEYDOWN,WM_SETTEXT,0x00c2'u32,EM_UNDO,
            0x0300'u32,0x0302'u32,0x0303'u32,WM_UNDO,WM_IME_STARTCOMPOSITION])) and
        not win.session.workspaceInputEligible(control.handle):
      # Do not let an addressed hidden HWND start new input or replace native
      # content/Undo. IMM completion, focus and framework setters still run.
      return 0
    if message==0x004e'u32:
      if win.documentNotification(control.window,lp):return 0
      let reply=win.galleryDataNotice(control.window,lp)
      if reply.isSome:return reply.get
      if win.tabNotification(control.window,lp):return 0
    if message in [0x0007'u32,0x0008'u32] and win.carouselRequested and win.carouselRoot(control)!=nil:
      win.carouselWake()
    if entity.carouselButton.isSome and control.setterDepth==0 and control.armed and IsWindowEnabled(control.window)!=0:
      let vk=if message==WM_GETDLGCODE and lp!=0:cast[ptr MSG](lp).wParam else:wp
      let action=carouselKey(vk)
      if action.isSome and message==WM_GETDLGCODE and lp!=0:
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      if action.isSome and message==WM_KEYDOWN:
        win.requestCarousel(win.carouselRoot(control),action.get)
        return 0
    let doc=entity.document
    if entity.uiRoleIs(UiRole.galleryDocumentGutter) and message in [0x000f'u32,0x0318'u32]:
      var target:NativeControl
      for peer in win.controls.values:
        if peer.parentWindow==control.parentWindow and peer.entity.document.isSome:
          target=peer;break
      if target!=nil:drawRichGutter(control.window,target.window,message,wp,target.richFormat,win.theme)
      else:drawRichGutter(control.window,nil,message,wp,RichFormat(),win.theme)
      return 0
    if doc.isSome and control.setterDepth==0:
      let writable=entity.props.control.enabled.get(true) and not entity.props.standardUi.get.readOnly
      case message
      of 0x000c'u32,0x449'u32,0x461'u32,0x446'u32: # no SETTEXT auto-RTF, STREAMIN, SETTEXTEX, OLE callback
        return 0
      of 0x440'u32: # PASTESPECIAL
        if not writable or wp!=13:return 0
      of 0x0302'u32: # WM_PASTE
        if writable and control.armed and win.modalAllows(control.handle):pasteUnicode(control.window)
        return 0
      of WM_KEYDOWN:
        if (wp==86 and keyState(0x11)<0) or (wp==45 and keyState(0x10)<0):
          if writable and control.armed and win.modalAllows(control.handle):pasteUnicode(control.window)
          return 0
        if doc.get.mode==DocumentMode.text and wp==13 and keyState(0x11)<0:
          win.documentLink(control,richSelection(control.window))
          return 0
      of 0x0102'u32: # Ctrl+V and Ctrl+Enter must not be replayed by the class.
        if wp==22 or (doc.get.mode==DocumentMode.text and wp==13 and keyState(0x11)<0):return 0
      else:discard
      if message in [0x000f'u32,0x0115'u32,0x020a'u32,0x00b6'u32,0x4de'u32]:
        win.invalidateDocumentGutter(control)
    if control.dataView!=nil and control.setterDepth==0:
      if message==lvSetItemState:
        let gesture=listSelectionWrite(control.dataView,wp,lp)
        if gesture.consumed:
          if not control.armed or not win.modalAllows(control.handle) or IsWindowEnabled(control.window)==0:return 0
          win.emitData(control,gesture)
          return LRESULT(ord(not gesture.veto))
      if message==WM_SIZE:
        inc control.setterDepth
        try:sizeColumns(control.window,control.dataView,win.host.context.scale)
        finally:dec control.setterDepth
      elif message==WM_GETDLGCODE and lp!=0 and
          cast[ptr MSG](lp).wParam in [13'u,32'u,35'u,36'u,37'u,38'u,39'u,40'u]:
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      elif control.armed and win.modalAllows(control.handle) and IsWindowEnabled(control.window)!=0:
        if message==WM_KEYDOWN:
          let gesture=moveData(control.window,control.dataView,wp)
          if gesture.consumed:
            win.emitData(control,gesture)
            return 0
        elif message in [0x0101'u32,0x0102'u32] and wp in [13'u,32'u]:return 0
    if entity.uiRoleIs(UiRole.galleryDisclosureTrigger) and message==wmDisclosureState:
      let desired=lp==1
      if uint(wp)==control.cookie and lp in [0,1] and control.armed and
          win.modalAllows(control.handle) and IsWindowEnabled(control.window)!=0 and
          desired!=entity.props.control.checked.get(false):
        discard win.calls.send(control.window,BM_SETCHECK,WPARAM(ord(desired)),0)
        win.sendEvent(control,change)
      return 0
    if entity.uiRoleIs(UiRole.galleryTabStrip):
      if message==WM_GETDLGCODE and lp!=0 and
          cast[ptr MSG](lp).wParam in [13'u,32'u,35'u,36'u,37'u,38'u,39'u,40'u]:
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      if win.tabInput(control,message,wp,lp):return 0
    if win.workspaceInput(control,message,wp,lp):
      if message==WM_GETDLGCODE:return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      return 0
    if entity.uiRoleIs(UiRole.galleryDivider):
      if message==WM_GETDLGCODE and lp!=0 and
          (cast[ptr MSG](lp).wParam in [35'u,36'u,37'u,38'u,39'u,40'u] or
           (control.dividerDragging and cast[ptr MSG](lp).wParam==27)):
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      if message==wmSliderRangeValue:
        if uint(wp)==control.cookie:discard win.requestSlider(control,int(lp))
        return 0
      if win.dividerInput(control,message,wp,lp):return 0
    let actionUi=control.entity.props.standardUi
    # Only keyboard requests can use this route. Paint and its nested native
    # callbacks must not traverse the accepted modal tree.
    let dlgKey=message==WM_GETDLGCODE and lp!=0
    if control.armed and (message==WM_KEYDOWN or dlgKey):
      let key=if dlgKey:cast[ptr MSG](lp).wParam else:wp
      if key in [35'u,36'u,37'u,38'u,39'u,40'u]:
        let parent=win.entityOf(entity.parent)
        if ((parent.uiRoleIs(UiRole.galleryToolbar) and key in [35'u,36'u,37'u,39'u]) or
            (parent.uiRoleIs(UiRole.galleryStepperRail) and key in [35'u,36'u,38'u,40'u])) and
            win.modalAllows(control.handle):
          if dlgKey:return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
          var candidates:seq[HWND]
          var index= -1
          for child in win.childrenOf(parent.handle):
            let native=win.controls.getOrDefault(child.handle)
            if usableFocus(native):
              if native==control:index=candidates.len
              candidates.add(native.window)
          if index>=0:
            let dst=case key
              of 35:candidates.high
              of 36:0
              of 37,38:(index+candidates.len-1) mod candidates.len
              else:(index+1) mod candidates.len
            discard SetFocus(candidates[dst])
          # ScrollArea consumes the new HWND's WM_SETFOCUS and reveals it.
          return 0
      if key in [13'u,37'u,39'u] and entity.uiRoleIs(UiRole.galleryDisclosureTrigger) and
          win.modalAllows(control.handle):
        if dlgKey:return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
        if key==13:
          discard win.calls.send(control.window,BM_CLICK,0,0)
          return 0
        let desired=key==39
        if desired!=entity.props.control.checked.get(false):
          discard win.calls.send(control.window,BM_SETCHECK,WPARAM(ord(desired)),0)
          win.sendEvent(control,change)
        return 0
    if message==WM_KEYDOWN and wp==27 and win.tipOwner!=nil:
      let tip=win.tipOwner
      win.dismissTipOnEscape()
      if tip==control:return 0
    if control.armed and actionUi.isSome:
      case actionUi.get.role
      of UiRole.galleryMenuTrigger:
        if message==WM_KEYDOWN and wp in [13'u,38'u,40'u]:
          win.setupMenu(control)
          return 0
        if message==WM_GETDLGCODE and lp!=0 and cast[ptr MSG](lp).wParam in [13'u,38'u,40'u]:
          return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      of UiRole.galleryTooltip:
        case message
        of 0x0200'u32:
          if not control.tipTracking:
            control.tipTracking=trackTipMouse(control.window)
        of 0x02a1'u32:
          control.tipHover=true
          if not control.tipDismissed:
            win.publishTip(control,actionUi.get.tooltip)
        of 0x02a3'u32,0x0008'u32,0x0018'u32:
          if message!=0x0018 or wp==0:
            win.dismissTip(control)
            if message==0x02a3:
              control.tipHover=false
              control.tipTracking=false
            if message==0x0008:control.tipFocus=false
            if not control.tipHover and not control.tipFocus:control.tipDismissed=false
        of 0x0007'u32:
          control.tipFocus=true
          control.tipDismissed=false
          win.publishTip(control,actionUi.get.tooltip)
        of WM_KEYDOWN:
          if wp==27:
            control.tipDismissed=true
            win.dismissTip(control)
            return 0
        of WM_GETDLGCODE:
          if lp!=0 and cast[ptr MSG](lp).wParam==27 and control.tip.tipWindow!=nil:
            return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
        else:discard
      of UiRole.galleryToastClose:
        if message==WM_TIMER:
          if control.toastTimer!=0 and wp==control.toastTimer:
            win.requestToast(control,ToastDismissal.timeout)
            # Unusable modal/disabled controls must not leave a periodic tick.
            if control.toastTimer!=0:
              control.stopToast()
          return 0
      else:discard
      if actionUi.get.role==UiRole.galleryCommandItem:
        if message==WM_GETDLGCODE and lp!=0 and cast[ptr MSG](lp).wParam==13:
          # Keep IsDialogMessage from sending IDOK instead of clicking this candidate.
          return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
        if wp==13 and message in [WM_KEYDOWN, WM_CHAR]:
          if message==WM_KEYDOWN and (lp and 0x40000000)==0 and
              GetFocus()==control.window and usableFocus(control) and
              control.setterDepth==0 and win.modalAllows(control.handle) and
              win.commandGroup(control.handle)!=NoHandle:
            discard win.calls.send(control.window,BM_CLICK,0,0)
            let returned=GetFocus()
            if returned!=control.window:win.commandEnterReturn=returned
          return 0
      if actionUi.get.role==UiRole.galleryCommandItem or
          (actionUi.get.editKeys==StructuredKeys.command and control.editor.phase==compositionNone):
        let vk=if message==WM_GETDLGCODE and lp!=0:cast[ptr MSG](lp).wParam else:wp
        let move=if actionUi.get.role==UiRole.galleryCommandItem:vk in [27'u,35'u,36'u,38'u,40'u]
          else:vk in [27'u,38'u,40'u] or (vk in [35'u,36'u] and (GetKeyState(0x11) and 0x8000'i16)!=0)
        if move and message==WM_GETDLGCODE and lp!=0:
          return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
        if move and message==WM_KEYDOWN and win.commandKeys(control,vk):return 0
    if message == 0x003D and cast[int32](lp) == -25 and control.live != nil:
      return control.live.objectResult(wp, lp)
    if message == 0x003D and cast[int32](lp) == -25 and
        IsWindowVisible(control.window) != 0:
      # A select trigger answers with the dedicated select provider instead of
      # the stock BUTTON proxy. Every other control keeps its stock provider.
      # A hidden trigger keeps the stock proxy: publishing a provider for a
      # hidden control deadlocks the UI thread inside UiaReturnRawElementProvider.
      let root = win.selectRootOf(control.entity.handle)
      let selectHost = win.selects.getOrDefault(root)
      if selectHost != nil and not selectHost.props.editable and
          standardRoleOf(control)==some(UiRole.selectTrigger):
        let answer = selectHost.triggerObjectResult(wp, lp)
        if answer != 0: return answer
    if control.entity.sliderProps.isSome:
      if message==wmSliderRangeValue:
        if uint(wp)==control.cookie and win.requestSlider(control,int(lp)):
          win.setSliderPosition(control,int(lp))
        return 0
      if control.entity.sliderReadOnly and control.setterDepth==0:
        case message
        of 0x0201'u32,0x0202'u32,0x0203'u32,0x020a'u32,0x020e'u32:
          return 0 # pointer, wheel
        of 0x0200'u32:
          if (wp and 1)!=0:return 0 # drag
        of WM_KEYDOWN,0x0104'u32:
          if wp in [32'u,33'u,34'u,35'u,36'u,37'u,38'u,39'u,40'u]:return 0
        of tbSetPos,0x0422'u32,tbSetRangeMin,tbSetRangeMax,0x0406'u32:
          return 0 # stock position and range writers
        else:discard
    if control.handle in win.containerFrames and message in [0x0084'u32, 0x00A1'u32]:
      return DefWindowProcW(control.window, message, wp, lp)
    if message in [WM_VSCROLL, WM_HSCROLL, WM_MOUSEWHEEL, 0x020E'u32] and
        win.containerInput(control, message, wp, lp): return 0
    if control.armed:
      let scroll = win.scrollOwner(control)
      if scroll != nil:
        let rootWindow = control.window == scroll.viewport
        if message == 0x0007: # reveal once on focus change, not after every wheel
          win.scrollFocus = control.window
          if win.calls.postMessage(win.host.windowHandle, WM_HOST_TICK, 0, 0) == 0:
            nativeError("PostMessageW scroll area wake")
        if rootWindow and message in [0x0084'u32, 0x00A1'u32]:
          return DefWindowProcW(control.window, message, wp, lp)
        if rootWindow and message == WM_VSCROLL:
          scroll.noteCommand(int(wp and 0xffff))
          if win.calls.postMessage(win.host.windowHandle, WM_HOST_TICK, 0, 0) == 0:
            nativeError("PostMessageW scroll area wake")
          return 0
        if message == WM_MOUSEWHEEL:
          if control.entity.kind == NodeKind.input and
              control.entity.props.control.multiline.get(false):
            return win.calls.defaultSubclass(control.window, message, wp, lp)
          let delta = cast[int16](uint16((wp shr 16) and 0xffff))
          if scroll.noteWheel(float64(delta) / 120.0) and
              win.calls.postMessage(win.host.windowHandle, WM_HOST_TICK, 0, 0) == 0:
            nativeError("PostMessageW scroll area wake")
          return 0
        if rootWindow and message == WM_GETDLGCODE:
          return win.calls.defaultSubclass(control.window, message, wp, lp) or DLGC_WANTARROWS
        if rootWindow and message == WM_KEYDOWN:
          var code = -1
          case wp
          of VK_UP: code = SB_LINEUP
          of VK_DOWN: code = SB_LINEDOWN
          of VK_PRIOR: code = SB_PAGEUP
          of VK_NEXT: code = SB_PAGEDOWN
          of VK_HOME: code = SB_TOP
          of VK_END: code = SB_BOTTOM
          else: discard
          if code >= 0:
            scroll.noteCommand(code)
            if win.calls.postMessage(win.host.windowHandle, WM_HOST_TICK, 0, 0) == 0:
              nativeError("PostMessageW scroll area wake")
            return 0
    if control.canvas != nil:
      if message in [0x0007'u32, 0x0008'u32]:
        if InvalidateRect(control.window, nil, 0) == 0: nativeError("Canvas focus invalidation")
      if message == WM_GETDLGCODE and control.canvas.acceptedFrame.focusable:
        return DLGC_WANTARROWS # Never WANTALLKEYS: Tab belongs to USER32.
      if win.capturePointer(control, message, wp, lp): return 0
      if message == 0x0014: return 1 # WM_ERASEBKGND: Direct2D owns all pixels.
      if message == 0x000F: # WM_PAINT: accepted cache only, never an app render.
        let busy = win.depth != 0 or win.applying or win.restoring or
          (win.session != nil and win.session.runtime.installingUpdate)
        control.canvas.handlePaint(busy)
        if control.canvas.needsRebuild or (busy and not control.canvasRepaint):
          control.canvasRepaint = busy
          win.turnWork[canvasService].incl(control.handle)
          discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)
        return 0
    let calendarUi=control.entity.props.standardUi
    if control.armed and calendarUi.isSome and calendarUi.get.calendarDay.len!=0:
      let code=if message==WM_GETDLGCODE and lp!=0:cast[ptr MSG](lp).wParam else:wp
      let key=case code
        of 37:some(StructuredKey.left)
        of 39:some(StructuredKey.right)
        of 38:some(StructuredKey.up)
        of 40:some(StructuredKey.down)
        of 33:some(StructuredKey.pageUp)
        of 34:some(StructuredKey.pageDown)
        of 36:some(StructuredKey.first)
        of 35:some(StructuredKey.last)
        else:none(StructuredKey)
      if (key.isSome or code==13) and message==WM_GETDLGCODE and lp!=0:
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      if code==13 and message in [WM_KEYDOWN, WM_CHAR]:
        # IsDialogMessage would send Enter to the Host's default command
        # rather than invoke this focused date. Use the normal button route.
        if message==WM_KEYDOWN and (lp and 0x40000000)==0 and
            GetFocus()==control.window and IsWindowEnabled(control.window)!=0 and
            win.modalAllows(control.handle):
          discard win.calls.send(control.window,BM_CLICK,0,0)
        return 0
      if key.isSome and message==WM_KEYDOWN and GetFocus()==control.window:
        let root=win.galleryAncestor(control.entity.parent,UiRole.galleryCalendar)
        if win.enqueueControlEvent(control,click,key=key)!=0 and root!=NoHandle:
          win.calendarFocus=root
          win.calendarFocusSource=control.window
        return 0
    if message == WM_KEYDOWN and control.armed and
        win.popoverKeyFrom(control, int32(wp)):
      return 0
    if message == WM_KEYDOWN and standardRole(control.window) == some(UiRole.popoverTrigger):
      if int32(wp) in [0x0D]:
        if control.armed:
          let root = win.popoverRootOf(control.entity.handle)
          if root != NoHandle:
            when defined(leafProtocolProbes): echo "POPSRC toggle key=", control.entity.nodeId
            win.requestPopoverToggle(root)
        return 0
    if standardRole(control.window) == some(UiRole.radioGroupItem) and
        message == 0x0007: # WM_SETFOCUS
      # A stock radio checks itself when it gains focus. The accepted controlled
      # value stays authoritative: run the native focus handling, then restore
      # the accepted check state so focus never becomes a selection request.
      let accepted = control.entity.props.control.checked.get(false)
      control.radioFocusGuard = true
      try:
        let answer = win.calls.defaultSubclass(control.window, message, wp, lp)
        discard win.calls.send(control.window, BM_SETCHECK, WPARAM(ord(accepted)), 0)
        if control.entity.parent != NoHandle and win.controls.getOrDefault(control.handle) == control:
          for item in win.radioItems(control.entity.parent):
            discard win.calls.invalidate(item.window, nil, 0)
        return answer
      finally:
        control.radioFocusGuard = false
    if standardRole(control.window) == some(UiRole.radioGroupItem):
      # Arrow keys belong to the group; Tab still leaves it through USER32.
      if message == WM_GETDLGCODE:
        return win.calls.defaultSubclass(control.window, message, wp, lp) or DLGC_WANTARROWS
      if message == WM_KEYDOWN:
        var move = none(RadioMove)
        case wp
        of VK_UP: move = some(radioUp)
        of VK_DOWN: move = some(radioDown)
        of 37:
          if win.entityOf(control.entity.parent).kind==NodeKind.row:move=some(radioUp)
        of 39:
          if win.entityOf(control.entity.parent).kind==NodeKind.row:move=some(radioDown)
        of VK_HOME: move = some(radioHome)
        of VK_END: move = some(radioEnd)
        else: discard
        if move.isSome:
          let items = win.radioItems(control.entity.parent)
          var states: seq[RadioItem]
          var current = -1
          for index, item in items:
            states.add(radioState(item.entity))
            if item.window == control.window: current = index
          if current >= 0:
            let target = radioMove(states, current, move.get)
            if target >= 0 and target < items.len and target != current:
              # Focus only: no selection request and no business callback here.
              discard SetFocus(items[target].window)
              if win.entityOf(control.entity.parent).kind==NodeKind.row:
                discard win.calls.send(items[target].window,0x00f5,0,0) # BM_CLICK
          return 0
    if message == WM_KEYDOWN and standardRole(control.window) == some(UiRole.selectTrigger):
      # Enter/F4/Up/Down open the popup; Space stays with the real BUTTON, whose
      # BN_CLICKED becomes the same typed open/close request.
      let key = int32(wp)
      if key in [0x0D, 0x73, 0x26, 0x28]:
        if control.armed:
          let root = win.selectRootOf(control.entity.handle)
          if root != NoHandle: win.requestSelectOpen(root)
        return 0
    if win.theme.hasRuntimeUiTheme and message==0x0201 and control.armed and
        standardRole(control.window) in [some(UiRole.inputGroup),some(UiRole.inputGroupAddon),some(UiRole.inputGroupText)]:
      let editor=inputGroupEditor(inputGroupOf(control.window))
      if editor!=nil and IsWindowEnabled(editor)!=0:discard SetFocus(editor)
      return 0
    if win.theme.hasRuntimeUiTheme and message==0x0201 and control.armed and
        standardRole(control.window)==some(UiRole.label) and
        standardRole(control.parentWindow)==some(UiRole.field):
      # A direct Field label shares its EDIT with the existing UIA annotation.
      for sibling in win.controls.values:
        if sibling.parentWindow==control.parentWindow and
            standardRole(sibling.window)==some(UiRole.input) and IsWindowEnabled(sibling.window)!=0:
          discard SetFocus(sibling.window)
          break
      return 0
    if win.theme.hasRuntimeUiTheme and message in [0x0007'u32,0x0008'u32,0x0128'u32,0x0047'u32]:
      if win.theme.hasRuntimeUiTheme and (control.entity.kind==NodeKind.button or
          control.entity.uiRoleIs(UiRole.galleryDivider) or control.entity.uiRoleIs(UiRole.galleryWorkspaceDivider)) and message!=0x0047:
        discard win.calls.invalidate(control.window,nil,0)
      if message != 0x0047'u32 or GetFocus() == control.window or
          (win.focusAdornment != nil and win.focusAdornment.windowHandle != nil):
        discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)
    if message == 0x0008 and control.handle == win.overflowFocus:
      win.overflowFocus = NoHandle
      win.dirty = true # now hide the empty focus chain on the ordinary owner turn
      discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)
    if message == 0x0008 and win.deferredScrollableTabs.len!=0:
      discard PostMessageW(win.host.windowHandle,WM_HOST_TICK,0,0)
    if message == 0x0007: win.syncFocusedListTraversal(control.window) # WM_SETFOCUS
    elif message == 0x0008: win.syncFocusedListTraversal(cast[HWND](wp)) # WM_KILLFOCUS
    if control.entity.kind == NodeKind.text:
      let role = control.entity.props.control.readingRole
      if role != ReadingRole.none:
        if readingTextMessage(win.theme, control.window, message, wp, role): return 0
      elif labelMessage(win.theme, control.window, message, wp): return 0
    if control.entity.kind == NodeKind.separator and
        workbenchSeparatorMessage(win.theme, control.window, message, wp): return 0
    var paintReply: LRESULT
    if control.entity.props.standardUi.isSome and
        galleryMediaMessage(win.theme,control.window,message,wp,control.entity.props.standardUi.get,control.mediaPixels):
      return 0
    let composing = control.entity.kind == NodeKind.input and
      control.editor.phase in {compositionStart, compositionUpdate, compositionResult}
    let nativeEditPaint = composing and message in [0x000f'u32, 0x0318'u32]
    if not nativeEditPaint and skinMessage(win.theme, control.window, message, wp, lp, paintReply):
      return paintReply
    let updateEditPaint = win.theme.isShadcn and control.entity.kind == NodeKind.input and
      control.entity.document.isNone and not control.refreshingEditPaint and
      (not composing or message in [WM_IME_STARTCOMPOSITION, WM_IME_ENDCOMPOSITION])
    let editPaint = if updateEditPaint: captureEditPaint(control.window, message, wp)
      else: EditPaintRefresh()
    if editPaint.active: control.refreshingEditPaint = true
    defer:
      if editPaint.active:
        try: refreshEditPaint(control.window, editPaint)
        finally: control.refreshingEditPaint = false
      elif updateEditPaint:
        invalidateEditText(control.window, message)
    if win.captureNavigation(message, wp, lp):
      return if message == BackAppCommand: 1 else: 0
    if message == WM_COMMAND and win.command(control.window, wp, lp): return 0
    if message == WM_HSCROLL and win.sendSlider(control.window,wp,lp):return 0
    if message == WM_MOUSEWHEEL or message == WM_KEYDOWN:
      let root = win.overlayRootOf(control.entity.handle)
      let topRoot = NodeHandle(win.overlayStack.topOverlay)
      let host = win.overlays.getOrDefault(root)
      if root != NoHandle and root == topRoot and host != nil and
          host.isScrollable():
        if message == WM_MOUSEWHEEL:
          let raw = cast[int16](uint16((wp shr 16) and 0xffff))
          let notches = -float64(raw) / 120.0
          if notches != 0.0:
            host.addWheel(notches)
            return 0
        else:
          let key = int32(wp)
          if key == 0x09: # Tab: keep cycling inside the modal (logical order)
            host.noteTab((GetKeyState(0x10) and 0x8000'i16) != 0)
            return 0
    if message == WM_MOUSEWHEEL:
      var window = GetParent(control.window)
      var depth = 0
      while window != nil and depth <= MaxDepth:
        for list in win.lists.values:
          if list.window == window:
            list.handleWheel(int32(cast[int16](wp shr 16)),
              int(GetDpiForWindow(window)))
            return 0
        window = GetParent(window)
        inc depth
      return win.calls.defaultSubclass(control.window, message, wp, lp)
    if control.entity.kind == NodeKind.input:
      let inputUi=control.entity.props.standardUi
      if inputUi.isSome and inputUi.get.readOnly and control.setterDepth==0:
        case message
        of 0x000c'u32,0x00c2'u32,0x00cf'u32:return 0 # WM_SETTEXT, EM_REPLACESEL, EM_SETREADONLY
        of WM_KEYDOWN:
          if wp==13 or control.structuredEditKey(wp).isSome:return 0
        else:discard
      if win.commandEnterReturn==control.window and inputUi.isSome and
          inputUi.get.editKeys==StructuredKeys.command:
        # BM_CLICK returns focus to the query during this same physical press.
        if message==WM_KEYDOWN and wp==13 and (lp and 0x40000000)!=0:return 0
        if message==0x0008 or (wp==13 and message in [WM_KEYDOWN,0x0101'u32]):
          win.commandEnterReturn=nil
      if inputUi.isSome and inputUi.get.editKeys==StructuredKeys.search and
          control.editor.phase==compositionNone and control.armed:
        let root=win.selectRootOf(control.handle)
        let host=win.selects.getOrDefault(root)
        let open=host!=nil and host.isVisible
        let navigationKey=(if message==WM_GETDLGCODE and lp!=0:cast[ptr MSG](lp).wParam else:wp)
        if root!=NoHandle and (navigationKey in [38'u,40'u] or
            (open and navigationKey in [13'u,27'u,33'u,34'u,35'u,36'u])):
          if message==WM_GETDLGCODE and lp!=0:
            return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
          if message==WM_KEYDOWN:
            if open:host.editKey(int32(wp))
            else:win.requestSelectState(root,true)
            return 0
        if open and message==0x0008 and GetParent(cast[HWND](wp))!=control.parentWindow:
          win.requestSelectState(root,false)
      if message==WM_GETDLGCODE and lp!=0 and control.editor.phase==compositionNone and
          control.structuredEditKey(cast[ptr MSG](lp).wParam).isSome:
        return win.calls.defaultSubclass(control.window,message,wp,lp) or 4
      if message==WM_KEYDOWN and control.editor.phase==compositionNone:
        let key=control.structuredEditKey(wp)
        if key.isSome:
          win.sendEvent(control,submit,key=key)
          return 0
      if message == WM_GETDLGCODE and (wp == 13 or (lp != 0 and cast[ptr MSG](lp).wParam == 13)):
        return win.calls.defaultSubclass(control.window, message, wp, lp) or 4
      if message == WM_KEYDOWN and wp == 13 and control.editor.phase == compositionNone and
          not control.entity.props.control.multiline.get(false):
        win.sendEvent(control, submit)
        return 0
      if message == WM_CHAR and wp == 13 and not control.entity.props.control.multiline.get(false): return 0
      let previousPhase = control.editor.phase
      let observedBefore = control.editor.latestObserved
      case message
      of WM_IME_STARTCOMPOSITION: control.editor.phase = compositionStart
      of WM_IME_COMPOSITION:
        control.editor.phase = if (lp and 0x800) != 0: compositionResult else: compositionUpdate
      else: discard
      result = win.calls.defaultSubclass(control.window, message, wp, lp)
      if message == WM_IME_STARTCOMPOSITION or message == WM_IME_COMPOSITION:
        # Default EDIT processing may already send a synchronous EN_CHANGE.
        # Emit a phase-only observation only when that chain did not observe it.
        if control.editor.latestObserved == observedBefore and
            (previousPhase != control.editor.phase or control.readText() != control.editor.native.text):
          win.sendEvent(control, change, control.editor.phase)
      elif message == WM_IME_ENDCOMPOSITION:
        if inputUi.isSome and inputUi.get.readOnly:
          # Read-only EDITs emit no business envelope, hence no settlement will
          # clear compositionEnd. Do not strand Enter after re-enabling edits.
          control.editor.phase = compositionNone
        else:
          control.editor.phase = compositionEnd
          win.sendEvent(control, change, compositionEnd)
      return
    return win.calls.defaultSubclass(control.window, message, wp, lp)
  except CatchableError as error:
    if win.workspaceDrag!=nil and win.workspaceDrag.grip==control:
      try:win.cancelWorkspace(true)
      except CatchableError as cleanup:error.msg.add("; workspace cleanup: " & cleanup.msg)
    if control.pointerMachine != nil:
      win.pendingInputFailure = true
      control.pointerMachine = nil
      control.pointerOwner = none(CanvasBindingId)
      win.turnWork[capturedPointer].excl(control.handle)
      if GetCapture() == control.window: discard ReleaseCapture()
      discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)
    win.markError(error)
    return 0

proc rowRootOf(win: Win32Backend, handle: NodeHandle): NodeHandle =
  ## Nearest row root (self included) according to the typed row sidecar.
  var current = handle
  var depth = 0
  while current != NoHandle:
    let entity = win.current.getOrDefault(current, win.controls.getOrDefault(current).entity)
    if entity.handle == NoHandle: return NoHandle
    if entity.row.isSome: return current
    current = entity.parent
    inc depth
    if depth > MaxDepth: return NoHandle
  NoHandle

proc subtreeOrder(win: Win32Backend, entities: Table[NodeHandle, MountedEntity],
                  root: NodeHandle): seq[NodeHandle] =
  ## Pre-order handles of one row subtree (children in accepted sibling order).
  var children: Table[NodeHandle, seq[MountedEntity]]
  for handle, entity in entities:
    if handle == root: continue
    children.mgetOrPut(entity.parent, @[]).add(entity)
  proc walk(parent: NodeHandle, order: var seq[NodeHandle]) =
    ## The owned output is passed explicitly: capturing the enclosing return
    ## slot from a nested proc violates Nim's memory-safety check.
    var kids = children.getOrDefault(parent)
    kids.sort(proc(a, b: MountedEntity): int = cmp(a.index, b.index))
    for child in kids:
      order.add(child.handle)
      walk(child.handle, order)
  result.add(root)
  walk(root, result)

proc rowSignature(win: Win32Backend, entities: Table[NodeHandle, MountedEntity],
                  root: NodeHandle): string =
  let order = win.subtreeOrder(entities, root)
  var kinds: seq[NodeKind]
  var parents: seq[int]
  var multiline: seq[bool]
  var groups: seq[bool]
  var checkClasses: string
  var seen: Table[NodeHandle, int]
  for handle in order:
    let entity = entities.getOrDefault(handle)
    if entity.handle == NoHandle: continue
    # A radio/three-state/custom-drawn BUTTON cannot be reborrowed as a
    # stock caption just because both nodes have kind checkbox.
    if entity.kind==NodeKind.checkbox and entity.props.standardUi.isSome:
      checkClasses.add(":" & $kinds.len & "/" & $entity.props.standardUi.get.role &
        "/" & $entity.props.control.checkState.isSome)
    kinds.add(entity.kind)
    multiline.add(entity.kind == NodeKind.input and entity.props.control.multiline.get(false))
    groups.add(entity.props.standardUi.isSome and entity.props.standardUi.get.role in UiGroupRoles)
    parents.add(if entity.parent in seen: seen[entity.parent] else: -1)
    seen[handle] = kinds.len - 1
  rowSignature(kinds, parents, multiline, groups) & checkClasses

proc galleryReturnTarget(win:Win32Backend,handle:NodeHandle):NodeHandle =
  let disclosure=win.galleryAncestor(handle,UiRole.galleryDisclosure)
  if disclosure!=NoHandle:
    for child in win.childrenOf(disclosure):
      if child.uiRoleIs(UiRole.galleryDisclosureTrigger) and child.handle!=handle:return child.handle
  let panel=win.galleryAncestor(handle,UiRole.galleryTabPanel)
  if panel!=NoHandle:
    for child in win.childrenOf(win.entityOf(panel).parent):
      if child.uiRoleIs(UiRole.galleryTabStrip):return child.handle
  NoHandle

proc shedRow(win: Win32Backend, handle: NodeHandle) =
  ## Keep a removed row descendant hidden and unbound until its row root decides
  ## between parking and destruction; never leaves a stale cookie/subclass.
  let control = win.controls.getOrDefault(handle)
  if control == nil: return
  win.rememberToastFocus(control)
  let galleryFocus=if control.window==GetFocus():win.galleryReturnTarget(handle) else:NoHandle
  if control.window==GetFocus() and control.entity.uiRoleIs(UiRole.galleryCommandItem):
    win.commandFallbackFocus=win.commandGroup(control.handle)
  if control.toastTimer!=0:control.stopToast()
  if win.tipOwner==control:win.dismissTip(control)
  control.armed = false
  discard win.calls.showWindow(control.window, SW_HIDE)
  if galleryFocus!=NoHandle:
    win.galleryReturnFocus=galleryFocus
    win.galleryFocusAfterHide=GetFocus()
  win.retiring[handle] = control
  win.removeLiveControl(handle)

proc destroyRetiring(win: Win32Backend, handle: NodeHandle) =
  ## Release one shed descendant through the same child-first primitive; the
  ## owner entry is removed only when its window really went away.
  let control = win.retiring.getOrDefault(handle)
  if control == nil: return
  let first = win.releaseControlTree(control)
  if first != nil: raise first

proc destroyRowSubtree(win: Win32Backend, root: NodeHandle) =
  ## Explicit cleanup owner for a row that cannot be parked: the root, its live
  ## children and its already-shed descendants are released child-first.
  let control = win.controls.getOrDefault(root, win.retiring.getOrDefault(root))
  if control == nil: return
  let first = win.releaseControlTree(control)
  if first != nil: raise first

proc hasRoomForSlot(win: Win32Backend): bool =
  ## The global bound counts every group that still owns windows: parking,
  ## parked, borrowing and failed groups. A failed group is never reusable.
  win.resources.liveGroups() < MaxParkedRows

proc parkRow(win: Win32Backend, root: NodeHandle): bool =
  ## Move a complete row subtree (root + live descendants + descendants already
  ## shed into `retiring`) into a stable owned group. The group is prepared from
  ## the *same* per-window entries and published before the first cookie or
  ## control-table removal; only then are windows hidden/retired. A raise at any
  ## later step leaves the whole group enumerable (phase `gpFailed`).
  let rootControl = win.controls.getOrDefault(root)
  if rootControl == nil or rootControl.window == nil: return false
  var entities: Table[NodeHandle, MountedEntity]
  for handle, control in win.controls:
    if handle == root or win.rowRootOf(handle) == root:
      entities[handle] = control.entity
  for handle, control in win.retiring:
    if win.rowRootOf(handle) == root: entities[handle] = control.entity
  let order = win.subtreeOrder(entities, root)
  if order.len != entities.len: return false
  # Validate before any ownership change.
  let focused = win.calls.focusWindow()
  for handle in order:
    let control = win.controls.getOrDefault(handle, win.retiring.getOrDefault(handle))
    if control == nil or control.window == nil: return false
    if focused != nil and control.window == focused: return false
    if control.entity.kind == NodeKind.input and
        control.editor.phase != compositionNone: return false
  if not win.hasRoomForSlot(): return false
  for handle in order:
    let control=win.controls.getOrDefault(handle,win.retiring.getOrDefault(handle))
    win.stopCarousel(control,retire=true,teardown=true)
    if control.speech!=nil:win.retireSpeech(control)
  # Prepare: the group keeps the same per-window authority entries; nothing is
  # moved or removed yet, so a failure here changes no owner.
  var group = newGroup(rootControl.entity.row.get.listHandle.raw,
                       win.rowSignature(entities, root))
  for handle in order:
    let control = win.controls.getOrDefault(handle, win.retiring.getOrDefault(handle))
    if control == nil or control.window == nil: return false
    var entry = control.entry
    if entry == nil:
      entry = newEntry(cast[pointer](control.window),
        cast[pointer](control.parentWindow), handle, control.cookie, 0'u64,
        control.subclassed, token = control.bindingToken)
      control.entry = entry
    group.attachEntry(entry)
  group.root = group.entries[0].window
  win.resources.reservePublish()
  # Publish the single owner BEFORE the first cookie/control-map removal. This
  # step only stores the phase and the group ref, so it cannot fail.
  if not publishOwner(win.resources, group, gpParking):
    return false
  for handle in order:
    win.speeches.del(handle)
    win.removeLiveControl(handle)
    win.retiring.del(handle)
  # Retire subclass identities and hide the windows. ShowWindow returns the
  # *previous* visibility, so only a raised CatchableError is a failure.
  try:
    for entry in group.entries:
      # The store still roots the old control; the lease keeps it alive across
      # every deletion below and is dropped after the last access.
      let lease = win.controlFor(entry.token)
      if lease != nil: lease.armed = false
      if entry.subclassed:
        if win.calls.removeSubclass(cast[HWND](entry.window), controlProc,
            entry.cookie) == 0:
          raise captureNative("RemoveWindowSubclass parked row")
        # First the authoritative native progress, then the old binding is
        # retired: an alive HWND is never marked ended here.
        noteSubclassRemoved(entry)
        if lease != nil:
          controlsByCookie.del(lease.cookie)
          lease.subclassed = false
          lease.capture = nil
          lease.entry = nil
        win.unbindControl(entry.token)
        entry.token = 0
      discard win.calls.showWindow(cast[HWND](entry.window), SW_HIDE)
  except CatchableError as error:
    group.phase = gpFailed
    if group.primary == nil: group.primary = error
    raise error
  group.phase = gpParked
  true

proc abandonBorrow(win: Win32Backend, group: ResGroup,
                   primary: ref CatchableError) {.raises: [].} =
  ## Keep a failed hand-over enumerable and retryable: withdraw only installed
  ## subclass identities that could be removed. A refused remover keeps its exact
  ## cookie/callback/id (and its secondary error) so cleanup retries precisely
  ## that identity; nothing is destroyed here and `primary` keeps its object
  ## identity and text.
  var secondary: ref CatchableError
  for entry in group.entries:
    let lease = win.controlFor(entry.token)
    if lease != nil: lease.armed = false
    if not entry.subclassed: continue
    try:
      if win.calls.removeSubclass(cast[HWND](entry.window), controlProc,
          entry.cookie) != 0:
        noteSubclassRemoved(entry)
        if lease != nil:
          controlsByCookie.del(lease.cookie)
          lease.subclassed = false
          lease.capture = nil
          lease.entry = nil
        win.unbindControl(entry.token)
        entry.token = 0
      else:
        if secondary == nil:
          secondary = captureNative("RemoveWindowSubclass abandoned row")
    except CatchableError as error:
      if secondary == nil: secondary = error
  if group.secondary == nil: group.secondary = secondary
  group.primary = primary
  group.phase = gpFailed

proc attachParkedRow(win: Win32Backend, root: NodeHandle): bool =
  ## Re-key a parked group for the candidate row: fresh command id, GWLP_ID,
  ## subclass and editor state (no transient/selection/IME carry-over).
  ##
  ## The group stays the single owner of every HWND until the whole group is
  ## re-keyed; the controls are progress and point at the same entries. On
  ## failure the group keeps slot identity, cookies, callbacks, remover progress
  ## and the primary/secondary errors, and is never reusable. Success stages the
  ## prepared views (allocating inserts) while the group still owns them; the
  ## commit only flips flags and drops the group record.
  let group = win.borrowGroup
  if group == nil: return false
  let order = win.subtreeOrder(win.candidate, root)
  if order.len != group.entries.len:
    group.phase = gpFailed
    if group.primary == nil:
      group.primary = newException(UiError, "stale parked row topology")
    return false
  try:
    for index, handle in order:
      let entity = win.candidate.getOrDefault(handle)
      if entity.handle == NoHandle:
        raise newException(UiError, "stale parked row entity")
      inc nextCookie
      if nextCookie == 0: fail("native control cookie space exhausted")
      let entry = group.entries[index]
      var control = NativeControl(cookie: nextCookie,
        commandId: win.controlIds.allocate(), window: cast[HWND](entry.window),
        # The reused HWND still holds the *previous* row's OS state. Never seed
        # the editor with the new value as if the OS already showed it; `fresh`
        # forces a complete real setter pass on the next apply.
        parentWindow: cast[HWND](entry.parent), handle: entity.handle, owner: win,
        entry: entry, entity: entity, editor: newEditorState(ControlValue()),
        fresh: true)
      control.capture = proc(c: NativeControl, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT =
        win.captureControl(c, msg, wp, lp)
      # Root the new binding in the typed store before SetCtrlId/SetSubclass.
      entry.token = win.bindControl(control)
      entry.handle = handle
      controlsByCookie[control.cookie] = control
      # GWLP_ID is a metadata insert: SetWindowLongPtrW returns the previous id
      # (0 is legal), so only a 0 return together with an immediately readable
      # last-error is a failure. Never swallow the BOOL answer.
      setLastError(0)
      let previous = win.calls.setCtrlId(control.window, int(control.commandId))
      if previous == 0 and lastError() != 0:
        fail("SetWindowLongPtrW GWLP_ID failed: " & $lastError())
      if win.calls.setSubclass(control.window, controlProc, control.cookie, control.cookie) == 0:
        nativeError("SetWindowSubclass reused row")
      noteSubclassInstalled(entry, control.cookie, cast[uint](controlProc))
      control.subclassed = true
      win.installFont(control, control.entity, 0)
      # ShowWindow returns the previous visibility; only a raise is a failure.
      discard win.calls.showWindow(control.window, SW_HIDE)
  except CatchableError as error:
    win.abandonBorrow(group, error)
    raise error
  # Whole group ready: stage the prepared views while the group still owns every
  # window, then commit (drop the group record; the controls keep the entries).
  for index, handle in order:
    let control = win.controlFor(group.entries[index].token)
    control.staged = true
    win.prepared[handle] = control
  for entry in group.entries:
    let control = win.controlFor(entry.token)
    if control != nil: control.staged = false
  discard win.resources.removeGroup(group)
  win.borrowGroup = nil
  inc win.reusedBorrows
  true

const SingleLineLabel = 0x0c'u32 or 0x0200'u32 or 0x4000'u32
  # SS_LEFTNOWORDWRAP | SS_CENTERIMAGE | SS_ENDELLIPSIS.

proc usesPresentation(win: Win32Backend, entity: MountedEntity): bool =
  ((win.theme.buttonPresentation) and entity.kind == NodeKind.button) or
    (win.theme.hasRuntimeUiTheme and entity.props.standardUi.isSome and
      entity.props.standardUi.get.role in {UiRole.button, UiRole.galleryIcon, UiRole.galleryAvatar,
        UiRole.galleryMenuTrigger,UiRole.galleryTooltip,UiRole.galleryCommandItem,UiRole.galleryToastClose,
        UiRole.galleryToggle})

proc registerScrollableClass(win: Win32Backend): string =
  if win.scrollableClass.len==0:
    let name="LeafScrollable-" & $cast[uint](win.host.windowHandle)
    let wide=checkedWide(name)
    var cls=WNDCLASSEXW(cbSize:UINT(sizeof(WNDCLASSEXW)),lpfnWndProc:DefWindowProcW,
      hInstance:GetModuleHandleW(nil),lpszClassName:unsafeAddr wide[0])
    if win.calls.registerClass(addr cls)==0:nativeError("RegisterClassExW Scrollable")
    win.scrollableClass=name
  win.scrollableClass

proc makeControl(win: Win32Backend, entity: MountedEntity): NativeControl =
  if win.prepared.hasKey(entity.handle): return win.prepared[entity.handle]
  var className = "STATIC"
  var exStyle = 0'u32
  var style = WS_CHILD or WS_CLIPSIBLINGS
  case entity.kind
  of NodeKind.column, NodeKind.row, NodeKind.navigation:
    style = style or WS_CLIPCHILDREN
    if entity.overlay.isSome: style = style or WS_TABSTOP
    exStyle = 0x00010000'u32 # WS_EX_CONTROLPARENT: recursive native tab traversal
  of NodeKind.virtualList:
    # A real scrollable viewport: Unicode child window owning its row subtrees.
    # WS_TABSTOP puts it in the native tab order so it can hold real keyboard
    # focus; without it the arrows below could never reach this window.
    style = style or WS_VSCROLL or WS_CLIPCHILDREN or WS_TABSTOP
  of NodeKind.canvasHost:
    style = style or 0x100'u32 # SS_NOTIFY: receive physical mouse input, not HTTRANSPARENT.
    if entity.canvas.isSome and entity.canvas.get.focusable: style = style or WS_TABSTOP
  of NodeKind.text, NodeKind.tag:
    style = style or SS_NOPREFIX
    if win.theme.hasRuntimeUiTheme and entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.label:
      style = style or 0x0100'u32 # SS_NOTIFY: the label is a real mouse target.
    let parent=win.entityOf(entity.parent)
    if entity.uiRoleIs(UiRole.galleryWorkspaceStatus):
      style=style or 0x4000'u32 # SS_ENDELLIPSIS
    elif parent.uiRoleIs(UiRole.galleryStatusBar):
      style=style or 0x4000'u32 or uint32(clamp(entity.index,0,2)) # SS_ENDELLIPSIS + LEFT/CENTER/RIGHT
    elif entity.props.control.singleLine: style = style or SingleLineLabel
  of NodeKind.button: className = "BUTTON"; style = style or WS_TABSTOP
  of NodeKind.input:
    className = "EDIT"
    style = stockEditStyle(entity.props.control.multiline.get(false),
      win.theme == systemTheme or highContrastActive())
  of NodeKind.checkbox, NodeKind.toggle:
    className = "BUTTON"
    if entity.props.standardUi.isSome and
        entity.props.standardUi.get.role == UiRole.radioGroupItem:
      # A real stock radio button. BS_RADIOBUTTON (not BS_AUTORADIOBUTTON) is
      # the type whose siblings USER32 never clears behind our back: the
      # accepted controlled value stays the only selection authority.
      style = style or WS_TABSTOP or BS_RADIOBUTTON
    elif entity.props.control.checkState.isSome:
      style = style or WS_TABSTOP or 6'u32 # BS_AUTO3STATE, stock UIA TogglePattern
    else:
      style = style or WS_TABSTOP or BS_AUTOCHECKBOX
  of NodeKind.progress: className = "msctls_progress32"
  of NodeKind.spinner: className = "msctls_progress32"; style = style or PBS_MARQUEE
  of NodeKind.separator:
    if entity.props.standardUi.isNone and not (win.theme.buttonPresentation): style = style or SS_ETCHEDHOR
  if entity.document.isSome:
    if win.richModule==nil:
      win.richModule=loadRichEdit()
      if win.richModule==nil:nativeError("load system Msftedit")
    let doc=entity.document.get
    className=RichClass
    style=WS_CHILD or WS_CLIPSIBLINGS or WS_TABSTOP or WS_BORDER or WS_VSCROLL or
      0x1144'u32 or 8'u32 # multiline, autovscroll, show selection, WantReturn, no OLE drop
    if doc.mode==DocumentMode.editor:style=style or 0x100080'u32 # no wrapping in Editor
    if entity.props.standardUi.get.readOnly:style=style or 0x800'u32
  if entity.uiRoleIs(UiRole.galleryData):
    let data=entity.props.standardUi.get.data.get
    style=WS_CHILD or WS_CLIPSIBLINGS or WS_TABSTOP or WS_BORDER
    if data.kind==GalleryDataKind.tree:
      className="SysTreeView32"
      style=style or 0x0027'u32 # lines, root lines, buttons, show selection
    else:
      className="SysListView32"
      style=style or 0x000d'u32 # report, single selection, show selection
      if data.kind==GalleryDataKind.list:style=style or 0x4000'u32 # no column header
  if entity.uiRoleIs(UiRole.galleryTabStrip):
    className="SysTabControl32"
    style=WS_CHILD or WS_TABSTOP or WS_CLIPSIBLINGS or 0x0100'u32 # TCS_BUTTONS
  if entity.uiRoleIs(UiRole.galleryDivider) or entity.uiRoleIs(UiRole.galleryWorkspaceDivider):
    className="BUTTON"
    style=WS_CHILD or WS_TABSTOP or WS_CLIPSIBLINGS
  if entity.sliderProps.isSome:
    className="msctls_trackbar32"
    style=WS_CHILD or WS_TABSTOP or WS_CLIPSIBLINGS or 0x10'u32 # TBS_NOTICKS
  if entity.props.standardUi.isSome and (entity.props.standardUi.get.role in UiGroupRoles or
      (entity.kind==NodeKind.row and entity.props.standardUi.get.role==UiRole.radioGroup) or
      entity.props.standardUi.get.role==UiRole.galleryTabPanel):
    className = "BUTTON"
    style = style or 7'u32 # BS_GROUPBOX: stock UIA Group, retaining native child hierarchy.
  if entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.inputGroupText:
    style=style or 0x100'u32 # SS_NOTIFY: actual addon text receives mouse focus intent.
  if entity.isScrollRole(UiRole.scrollArea):
    style = style or WS_VSCROLL
    if entity.isGalleryScrollable:
      # Stable class across passive/composite updates; the style below is
      # published only after the entire prospective subtree has validated.
      className=win.registerScrollableClass()
    else:
      style = style or WS_TABSTOP
  if entity.carouselInfo.isSome:
    style=style or 0x0100'u32 # SS_NOTIFY: the full content surface receives real hover.
  # Exactly one native parent is selected here. A popover panel body and a modal
  # surface are never page children, so neither may be overwritten by the generic
  # parent branch below (that was the mount bug: the body was parented to the
  # page even after the panel handle was resolved).
  var parent: HWND
  var parentChosen = false
  if entity.props.standardUi.isSome and
      entity.props.standardUi.get.role == UiRole.popoverContent:
    let hostParent = win.popoverContentParent(entity)
    if hostParent == nil:
      fail("popover content requires its panel window: " & entity.nodeId)
    parent = hostParent
    parentChosen = true
  if entity.overlay.isSome:
    if parentChosen:
      fail("popover content cannot also be a modal surface: " & entity.nodeId)
    # A modal level lives in its own owned window, never inside the page.
    parent = win.ensureOverlayHost(entity).surfaceHandle
    parentChosen = true
  if not parentChosen:
    parent = win.host.windowHandle
    if entity.parent != NoHandle:
      if entity.parent in win.prepared: parent = win.prepared[entity.parent].window
      elif entity.parent in win.controls: parent = win.controls[entity.parent].window
      else: fail("native control parent not prepared")
  inc nextCookie
  if nextCookie == 0: fail("native control cookie space exhausted")
  let entry = newEntry(nil, cast[pointer](parent), entity.handle, nextCookie,
    0'u64, false)
  let control = NativeControl(cookie: nextCookie, commandId: win.controlIds.allocate(),
    parentWindow: parent, entity: entity, handle: entity.handle, owner: win,
    entry: entry, editor: newEditorState(entity.value))
  control.capture = proc(c: NativeControl, msg: UINT, wp: WPARAM, lp: LPARAM): LRESULT =
    win.captureControl(c, msg, wp, lp)
  # The typed binding and the creation view are both rooted before the window
  # (and any callback) exists, so a create failure is enumerable from either.
  entry.token = win.bindControl(control)
  win.prepared[entity.handle] = control
  controlsByCookie[control.cookie] = control
  let cls = checkedWide(className)
  # A modal level's accessible name lives on the surface window (UIA Name); the
  # container STATIC must not also paint it as a stock caption.
  let controlLabel = if entity.document.isSome or entity.overlay.isSome or
      (entity.props.standardUi.isSome and entity.props.standardUi.get.role in
        {UiRole.popover, UiRole.popoverContent, UiRole.galleryWorkspace, UiRole.galleryWorkspacePanel}): "" else: entity.label
  let title = checkedWide(controlLabel)
  control.window = win.calls.createWindow(exStyle, unsafeAddr cls[0], unsafeAddr title[0], style,
    0, 0, 0, 0, parent, cast[HMENU](uint(control.commandId)), GetModuleHandleW(nil), nil)
  if control.window == nil: nativeError("CreateWindowExW control")
  if entity.document.isSome:prepareRich(control.window,entity.document.get.mode)
  setEntryWindow(entry, cast[pointer](control.window), cast[pointer](parent))
  if (style and WS_VSCROLL) != 0:
    # Real native scrollbars exist only here: style them once at creation and
    # again on every runtime light/dark switch.
    syncScrollbarTheme(win.theme, control.window)
  inc win.stats.creates
  if (entity.uiRoleIs(UiRole.galleryDivider) or entity.uiRoleIs(UiRole.galleryWorkspaceDivider)) and setToggleSkin(control.window)==0:
    nativeError("SetPropW Gallery divider")
  if win.usesPresentation(entity):
    # Initial entity equality is intentional: creation already installed the
    # native caption and input value. Install button visuals here rather than
    # changing the recycled-control freshness contract for every kind.
    let props = entity.props.control
    if (props.buttonIcon != ButtonIcon.none or props.buttonLeading) and
        setButtonPresentation(control.window, props.buttonIcon, props.buttonLeading) == 0:
      nativeError("SetPropW initial button presentation")
  if entity.isScrollRole(UiRole.scrollArea):
    win.scrolls[entity.handle] = newScrollArea(win.calls, control.window)
  if entity.kind == NodeKind.virtualList:
    if entity.list.isNone: fail("virtual list has no list metadata")
    var list = newListHost(entity.handle, control.window, entity.list.get, win.calls)
    list.wake = proc() = discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)
    list.commands = proc(receiver: HWND, wp: WPARAM, lp: LPARAM): bool =
      win.command(receiver, wp, lp)
    win.lists[entity.handle] = list
    listsByCookie[control.cookie] = list
    if win.calls.setSubclass(control.window, listProc, control.cookie, control.cookie) == 0:
      nativeError("SetWindowSubclass viewport")
    noteSubclassInstalled(entry, control.cookie, cast[uint](listProc))
    control.viewport = true
  else:
    if win.calls.setSubclass(control.window, controlProc, control.cookie, control.cookie) == 0:
      nativeError("SetWindowSubclass")
    noteSubclassInstalled(entry, control.cookie, cast[uint](controlProc))
  control.subclassed = true
  win.installFont(control, entity, 0)
  win.arm(control)
  control.armed = false
  if entity.kind == NodeKind.input and entity.props.control.resetToken.isSome:
    control.editor.acceptModel(entity.value, 0, entity.props.control.resetToken)
    control.editor.completeReset(entity.props.control.resetToken.get)
  if entity.kind == NodeKind.canvasHost:
    control.canvas = newCanvasSurface(control.window, win.renderer)
    let dpi = GetDpiForWindow(control.window)
    control.pointerMachine = newCanvasPointerMachine(vec2(
      float64(GetSystemMetricsForDpi(68, dpi)), float64(GetSystemMetricsForDpi(69, dpi))))
  result = control

proc refreshMedia(control:NativeControl,width,height:int) =
  if control.entity.props.standardUi.isNone:return
  let props=control.entity.props.standardUi.get
  if props.imageSource.isNone or min(width,height)<=0 or control.mediaSize==(width,height):return
  control.mediaPixels=decodeGalleryMedia(props.imageSource.get,width,height,props.imageFit)
  control.mediaSize=(width,height) # Cache failure too; never retry in WM_PAINT.
  discard InvalidateRect(control.window,nil,0)

proc mediaSource(entity:MountedEntity):tuple[source:Option[GalleryImageSource],fit:ImageFit] =
  if entity.props.standardUi.isSome:
    let props=entity.props.standardUi.get
    if props.imageSource.isSome:return (props.imageSource,props.imageFit)

proc refreshDataColors(win:Win32Backend,control:NativeControl) =
  if control.dataView==nil:return
  let palette=win.theme.uiPalette
  func colorRef(rgb:uint32):uint32 =
    ((rgb and 0xff) shl 16) or (rgb and 0xff00) or (rgb shr 16)
  applyDataColors(control.window,control.dataView,colorRef(rgb24(palette[UiColorToken.card])),
    colorRef(rgb24(palette[UiColorToken.foreground])),highContrastActive() or not win.theme.hasRuntimeUiTheme)

func pageMember(e: MountedEntity): uint =
  if e.plainPageContainer(true): 1
  elif e.kind == NodeKind.text and not e.surfaceBoundary and e.props.standardUi.isNone and
      e.props.control.variant.get(variantDefault) == variantDefault and e.props.control.readingRole == ReadingRole.none: 2
  else: 0

proc setStandardPaint(win: Win32Backend, control: NativeControl,
    visual: Option[StandardUiProps], pulseOnly: bool) =
  if setStandardUi(control.window, visual) == 0:
    nativeError("SetPropW standard UI metadata")
  if pulseOnly and win.calls.invalidate(control.window, nil, 0) == 0:
    nativeError("InvalidateRect animated control")

proc properties(win: Win32Backend, control: NativeControl, entity: MountedEntity, installing = false) =
  let old = control.entity
  var complete=false
  defer:
    if not complete and entity.document.isSome:win.invalidateDocument(control)
  if entity.speechConfig.isSome:
    if control.speech==nil:control.speech=OwnedSpeech(dirty:true)
    elif old.speechConfig!=entity.speechConfig:win.silenceSpeech(control)
    win.speeches[entity.handle]=control
  elif control.speech!=nil:fail("changing Speech root role requires a new key")
  if entity.speechAction.isSome:
    let owner=win.controls.getOrDefault(win.galleryAncestor(entity.parent,UiRole.gallerySpeech))
    if owner!=nil and owner.speech!=nil:owner.speech.dirty=true
  if entity.workspaceMeta.isSome:win.hasWorkspace=true
  if old.workspaceMeta!=entity.workspaceMeta:win.renewBinding(control)
  if old.carouselInfo!=entity.carouselInfo or (control.fresh and entity.carouselInfo.isSome):
    win.stopCarousel(control,retire=true)
    control.carouselGate=CarouselGate()
    win.renewBinding(control)
  if entity.rangeProps.isSome:
    let s=entity.rangeProps.get
    if win.liveContext==nil:
      win.liveContext=newLiveContext()
      win.liveContext.setWake(win.host.windowHandle,WM_HOST_TICK)
    if control.live==nil:
      control.live=win.liveContext.newRangeProvider(control.window,entity.label,control.cookie,wmSliderRangeValue,
        divider=entity.uiRoleIs(UiRole.galleryDivider) or entity.uiRoleIs(UiRole.galleryWorkspaceDivider))
    control.live.stageSlider(entity.label,s.range.minimum,s.range.maximum,s.range.step,s.value,
      entity.props.control.enabled.get(true),entity.sliderReadOnly)
    win.turnWork[livePublish].incl(control.handle)
  if entity.uiRoleIs(UiRole.galleryDisclosureTrigger):
    if win.liveContext==nil:
      win.liveContext=newLiveContext()
      win.liveContext.setWake(win.host.windowHandle,WM_HOST_TICK)
    if control.live==nil:
      control.live=win.liveContext.newExpandProvider(control.window,entity.label,control.cookie,wmDisclosureState)
    control.live.stageDisclosure(entity.label,entity.props.control.checked.get(false),entity.props.control.enabled.get(true))
    win.turnWork[livePublish].incl(control.handle)
  if entity.props.standardUi.isSome and
      (entity.props.standardUi.get.role in UiLiveRoles or entity.isGalleryScrollable):
    let kind = if entity.isGalleryScrollable: LiveKind.scrollPane
               elif entity.props.standardUi.get.role == UiRole.alert: LiveKind.alert
               else: LiveKind.status
    if win.liveContext == nil:
      win.liveContext = newLiveContext()
      win.liveContext.setWake(win.host.windowHandle, WM_HOST_TICK)
    if control.live == nil:
      control.live = win.liveContext.newLiveProvider(control.window, kind, entity.label)
      win.turnWork[livePublish].incl(control.handle)
    elif old.label != entity.label or old.isGalleryScrollable != entity.isGalleryScrollable or
        old.uiRoleIs(UiRole.alert) != entity.uiRoleIs(UiRole.alert):
      control.live.stage(kind, entity.label)
      win.turnWork[livePublish].incl(control.handle)
  if entity.kind==NodeKind.text and not win.entityOf(entity.parent).uiRoleIs(UiRole.galleryStatusBar):
    let centered=entity.props.standardUi.isSome and
      entity.props.standardUi.get.role in {UiRole.emptyTitle,UiRole.emptyDescription}
    let wasCentered=old.props.standardUi.isSome and
      old.props.standardUi.get.role in {UiRole.emptyTitle,UiRole.emptyDescription}
    if centered or wasCentered or old.props.control.singleLine != entity.props.control.singleLine:
      let current=GetWindowLongW(control.window,GWL_STYLE)
      let desired=(current and not int32(0x1f'u32 or SingleLineLabel)) or
        (if entity.props.control.singleLine: int32(SingleLineLabel) elif centered: 1'i32 else: 0'i32)
      if current!=desired:
        setLastError(0)
        if win.calls.setWindowData(control.window,GWL_STYLE,int(desired))==0 and lastError()!=0:
          nativeError("SetWindowLongPtrW Empty text alignment")
        if win.calls.invalidate(control.window,nil,1)==0:nativeError("InvalidateRect Empty text")
  inc control.setterDepth
  defer: dec control.setterDepth
  let d = entity.props.decoration
  let hasColors = d.color.isSome or d.background.isSome
  let member = entity.pageMember
  if entity.kind in {NodeKind.text,NodeKind.input,NodeKind.row,NodeKind.column} and
      ((installing and (hasColors or member != 0 or control.entry.plainColorProps)) or
       member != old.pageMember or
       old.props.decoration.color != d.color or old.props.decoration.background != d.background):
    control.entry.plainColorProps = true # owns even a partially completed pair of setters
    let roleChanged = syncPageMember(control.window,member,win.calls.setProp)
    if syncPlainColors(control.window,d,win.calls.setProp) or roleChanged:
      let children = if entity.kind in {NodeKind.row,NodeKind.column}: 0x80'u32 else: 0'u32
      if win.calls.redrawWindow(control.window,nil,nil,0x405'u32 or children) == 0:
        nativeError("RedrawWindow plain colors")
    control.entry.plainColorProps = hasColors or member != 0
  if old.props.decoration.fontSize != entity.props.decoration.fontSize or
      old.props.decoration.weight != entity.props.decoration.weight:
    win.installFont(control, entity, 1)
  if old.props.control.readingRole != entity.props.control.readingRole:
    win.installFont(control, entity, 0)
    discard refreshSkin(control.window)
  # Reuse only the standard paint metadata. The stock BUTTON, its command
  # routing and the application's original node stay unchanged.
  let visual = if win.theme.isShadcn and entity.props.standardUi.isNone and
      entity.kind in {NodeKind.checkbox, NodeKind.toggle}:
      some(StandardUiProps(role: if entity.kind == NodeKind.checkbox: UiRole.checkbox else: UiRole.switch))
    else: entity.props.standardUi
  if old.props.standardUi != entity.props.standardUi or
      standardRole(control.window) != (if visual.isSome: some(visual.get.role) else: none(UiRole)):
    let pulseOnly=old.props.standardUi.isSome and entity.props.standardUi.isSome and
      old.props.standardUi.get.role==entity.props.standardUi.get.role and
      entity.props.standardUi.get.role in UiAnimatedRoles
    win.setStandardPaint(control, visual, pulseOnly)
    if not pulseOnly:
      if entity.props.standardUi.isNone or entity.props.standardUi.get.role != UiRole.theme:
        win.installFont(control, entity, 1)
      discard refreshSkin(control.window)
    if entity.kind==NodeKind.input:
      let group=inputGroupOf(control.window)
      if group!=nil and invalidateInputGroup(group)==0:nativeError("InvalidateRect input group")
  if win.theme != systemTheme and entity.kind in {NodeKind.checkbox, NodeKind.toggle} and
      not checkColorsPrepared(control.window,entity.kind==NodeKind.checkbox and visual.isNone and
        (d.fontSize.isSome or d.weight.isSome)):
    if entity.kind == NodeKind.toggle or
        (visual.isSome and visual.get.role in
          {UiRole.checkbox, UiRole.radioGroupItem, UiRole.galleryToggle,UiRole.galleryDisclosureTrigger}):
      # Standard checkbox and switch both need v6 NM_CUSTOMDRAW.
      # Keep v6 theming enabled: classic BUTTON does not send NM_CUSTOMDRAW.
      if setToggleSkin(control.window) == 0: nativeError("SetPropW native toggle")
    else:
      let status = useSystemCheckColors(control.window)
      if status < 0: fail("SetWindowTheme check colors failed: " & $status)
  if win.theme != systemTheme and entity.kind == NodeKind.button and
      (entity.props.control.variant.get(variantDefault) == variantPrimary) !=
        primaryButton(control.window):
    if setPrimaryButton(control.window,
        entity.props.control.variant.get(variantDefault) == variantPrimary) == 0:
      nativeError("SetPropW native button variant")
    if win.calls.invalidate(control.window, nil, 1) == 0: nativeError("InvalidateRect button variant")
  if win.theme != systemTheme and entity.kind in {NodeKind.column, NodeKind.row}:
    if setSurfaceVariant(control.window, entity.props.control.variant.get(variantDefault)) == 0:
      nativeError("SetPropW surface variant")
    if old.props.control.variant != entity.props.control.variant or control.fresh:
      discard refreshSkin(control.window)
  if win.usesPresentation(entity):
    let before = old.props.control
    let after = entity.props.control
    # The recycled HWND may retain a previous row's metadata, including
    # when the new binding has the default (empty) presentation.
    if control.fresh or before.buttonIcon != after.buttonIcon or
        before.buttonLeading != after.buttonLeading:
      if setButtonPresentation(control.window, after.buttonIcon, after.buttonLeading) == 0:
        nativeError("SetPropW button presentation")
      if win.calls.invalidate(control.window, nil, 1) == 0:
        nativeError("InvalidateRect button presentation")
  if win.theme != systemTheme and entity.kind in {NodeKind.text, NodeKind.input, NodeKind.button}:
    let variant = entity.props.control.variant.get(variantDefault)
    if semanticVariant(control.window) != variant:
      if setSemanticVariant(control.window, variant) == 0: nativeError("SetPropW semantic variant")
      win.installFont(control, entity, 1)
      discard refreshSkin(control.window)
  if entity.kind == NodeKind.input:
    # Native edits pending settlement and active IME are never overwritten by
    # an earlier accepted event. Settlement handles no-diff rejection too.
    when defined(leafProtocolProbes):
      if win.popovers.len != 0 and control.entity.kind == NodeKind.input:
        echo "INPUTWB h=", uint64(control.entity.handle), " fresh=", control.fresh,
          " latest=", control.editor.latestObserved, " settled=", control.editor.lastSettled,
          " nativeLen=", control.editor.native.text.len, " acceptedLen=", entity.label.len,
          " phase=", control.editor.phase
    var windowHoldsAccepted = false
    if not control.fresh and control.editor.phase in {compositionNone, compositionEnd} and
        control.editor.pendingReset.isNone:
      let current = control.readText()
      windowHoldsAccepted = current == entity.label
    # RichEdit is deliberately created with an empty caption (no RTF
    # auto-detection); its initial text is not installed by CreateWindowEx.
    let initialDocument=installing and entity.document.isSome
    if control.fresh or initialDocument or (control.editor.phase in {compositionNone, compositionEnd} and
        control.editor.latestObserved <= control.editor.lastSettled and
        control.editor.native.text != entity.label and not windowHoldsAccepted):
      win.applyEffects(control, @[EditEffect(kind: setText, value: entity.value,
        force:initialDocument, selection: (if control.fresh or initialDocument: Selection16()
          else: control.selection()))],recordUndo=entity.document.isSome)
    let readOnly=entity.props.standardUi.isSome and entity.props.standardUi.get.readOnly
    let beforeReadOnly=old.props.standardUi.isSome and old.props.standardUi.get.readOnly
    if readOnly!=beforeReadOnly or (readOnly and control.fresh):
      if win.calls.send(control.window,0x00cf,WPARAM(ord(readOnly)),0)==0: # EM_SETREADONLY
        nativeError("EM_SETREADONLY structured input")
    if entity.document.isSome:
      if initialDocument or control.fresh or old.document.get.selection!=entity.document.get.selection:
        control.pendingDocumentSelection=true
      win.syncDocument(control,entity)
    elif installing or control.fresh or old.props.control.placeholder != entity.props.control.placeholder:
      let cue = checkedWide(entity.props.control.placeholder.get(""))
      discard win.calls.send(control.window, EM_SETCUEBANNER, 0, cast[LPARAM](unsafeAddr cue[0]))
  elif entity.props.standardUi.isSome and (entity.props.standardUi.get.role in UiGroupRoles or
      (entity.kind==NodeKind.row and entity.props.standardUi.get.role==UiRole.radioGroup) or
      entity.props.standardUi.get.role==UiRole.galleryTabPanel):
    if control.fresh or old.label != entity.label:
      let wide = checkedWide(entity.label)
      if win.calls.setText(control.window, unsafeAddr wide[0]) == 0:
        nativeError("SetWindowTextW button group")
      inc win.stats.setTexts
      # GroupBox WM_SETTEXT can draw its native frame immediately and only
      # invalidate the caption area. Alert owns the whole rounded surface.
      if entity.props.standardUi.get.role == UiRole.alert:
        if win.calls.invalidate(control.window, nil, 1) == 0:
          nativeError("InvalidateRect alert caption")
  elif entity.kind notin {NodeKind.column, NodeKind.row, NodeKind.navigation,
      NodeKind.progress, NodeKind.spinner, NodeKind.separator}:
    if control.fresh or old.label != entity.label:
      let wide = checkedWide(entity.label)
      if win.calls.setText(control.window, unsafeAddr wide[0]) == 0: nativeError("SetWindowTextW")
      inc win.stats.setTexts
      # Stock label controls do not always invalidate their own client area for
      # WM_SETTEXT. Without this the visible text is only repainted where the
      # window region happens to grow, leaving stale glyphs until a resize.
      if win.calls.invalidate(control.window, nil, 1) == 0: nativeError("InvalidateRect")
  # An unrelated paint update must not re-enable a natively disabled EDIT/STATIC.
  if installing or control.fresh or entity.kind notin {NodeKind.input, NodeKind.text} or
      old.props.control.enabled.get(true) != entity.props.control.enabled.get(true):
    discard win.calls.enable(control.window, BOOL(ord(entity.props.control.enabled.get(true))))
  if entity.uiRoleIs(UiRole.galleryData):
    inc control.setterDepth
    try:
      applyData(control.window,control.dataView,entity.props.standardUi.get.data.get,win.host.context.scale)
      if installing or control.fresh:win.refreshDataColors(control)
    finally:dec control.setterDepth
  if entity.uiRoleIs(UiRole.galleryTabStrip):
    let ui=entity.props.standardUi.get
    let oldUi=old.props.standardUi
    if installing or control.fresh or oldUi.isNone or oldUi.get.navItems!=ui.navItems:
      let oldFocus=int(win.calls.send(control.window,tabFocusIndex,0,0))
      let previous=if oldUi.isSome and oldFocus in 0..<oldUi.get.navItems.len:
        oldUi.get.navItems[oldFocus].id else:""
      tabReplace(control.window,ui.navItems)
      let focused=choiceIndex(ui.navItems,previous)
      let next=if focused>=0 and not ui.navItems[focused].disabled:focused
        elif choiceIndex(ui.navItems,ui.selectedId)>=0:choiceIndex(ui.navItems,ui.selectedId)
        else:moveChoice(ui.navItems,-1,1)
      if next>=0:discard win.calls.send(control.window,tabSetFocus,WPARAM(next),0)
    let accepted=choiceIndex(ui.navItems,ui.selectedId)
    discard win.calls.send(control.window,tabSelect,cast[WPARAM](accepted),0)
  if entity.sliderProps.isSome:
    let s=entity.sliderProps.get
    if installing or control.fresh or old.sliderProps.isNone or old.sliderProps.get.range!=s.range:
      if s.range.minimum>int(win.calls.send(control.window,tbGetRangeMax,0,0)):
        discard win.calls.send(control.window,tbSetRangeMax,0,LPARAM(s.range.maximum))
        discard win.calls.send(control.window,tbSetRangeMin,1,LPARAM(s.range.minimum))
      else:
        discard win.calls.send(control.window,tbSetRangeMin,0,LPARAM(s.range.minimum))
        discard win.calls.send(control.window,tbSetRangeMax,1,LPARAM(s.range.maximum))
      discard win.calls.send(control.window,tbSetPageSize,0,LPARAM(s.range.step))
      discard win.calls.send(control.window,tbSetLineSize,0,LPARAM(s.range.step))
    if entity.sliderReadOnly:
      if not old.sliderReadOnly and GetCapture()==control.window:
        discard win.calls.send(control.window,0x001f,0,0) # WM_CANCELMODE
        if GetCapture()==control.window:discard ReleaseCapture()
      control.sliderObserved=0
    if control.sliderObserved==0:win.setSliderPosition(control,s.value)
  case entity.kind
  of NodeKind.checkbox, NodeKind.toggle:
    if control.fresh or control.editor.latestObserved <= control.editor.lastSettled:
      discard win.calls.send(control.window, BM_SETCHECK, nativeCheck(entity.value), 0)
      control.editor.native = entity.value
  of NodeKind.progress:
    discard win.calls.send(control.window, PBM_SETRANGE32, 0, 100)
    discard win.calls.send(control.window, PBM_SETPOS, WPARAM(int(entity.props.control.progress.get(0.0))), 0)
    if entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.progress:
      if win.calls.invalidate(control.window,nil,0)==0:nativeError("InvalidateRect standard progress")
  of NodeKind.spinner: discard win.calls.send(control.window, PBM_SETMARQUEE, 1, 30)
  else: discard
  if entity.kind == NodeKind.canvasHost:
    let currentStyle = GetWindowLongW(control.window, -16)
    let focusable = entity.canvas.get.focusable
    let desiredStyle = if focusable: currentStyle or int32(WS_TABSTOP) else: currentStyle and not int32(WS_TABSTOP)
    if currentStyle != desiredStyle:
      setLastError(0)
      if win.calls.setWindowData(control.window, -16, int(desiredStyle)) == 0 and lastError() != 0:
        nativeError("Canvas focusability update")
      if not focusable and GetFocus() == control.window: discard SetFocus(win.host.windowHandle)
  # Only after every real setter ran is the OS state the new entity's state.
  control.fresh = false
  control.entity = entity
  let oldWork = roleWork(old)
  let newWork = roleWork(entity)
  for kind in oldWork - newWork: win.turnWork[kind].excl(control.handle)
  for kind in newWork - oldWork: win.turnWork[kind].incl(control.handle)
  let oldTip=if old.props.standardUi.isSome:old.props.standardUi.get.tooltip else:""
  let newTip=if entity.props.standardUi.isSome:entity.props.standardUi.get.tooltip else:""
  if oldTip!=newTip:
    if win.tipOwner==control:win.tipOwner=nil
    if not control.tip.closeTip():nativeError("DestroyWindow changed Tooltip")
  if oldTip.len>0 and newTip.len==0 and control.tipTracking:
    discard trackTipMouse(control.window,true)
    control.tipTracking=false
  control.updateToastTimer()
  if old.mediaSource!=entity.mediaSource:
    control.mediaSize=(0,0)
    control.mediaPixels=none(GalleryImagePixels)
    if control.appliedPosition.isSome:
      let size=control.appliedPosition.get
      control.refreshMedia(size.width,size.height)
    discard InvalidateRect(control.window,nil,0)
  if entity.kind == NodeKind.virtualList:
    if entity.list.isNone: fail("virtual list has no list metadata")
    let list = win.lists.getOrDefault(entity.handle)
    if list == nil: fail("virtual list has no native viewport")
    list.updateSource(entity.list.get)
  complete=true

proc measureControl*(win: Win32Backend, entity: MountedEntity, available: DipSize): DipSize =
  win.checkLive()
  if win.measurement == nil:
    win.measurement = win.newMeasurement()
  let label = entity.label
  let reading = entity.props.control.readingRole
  if reading != ReadingRole.none:
    inc win.stats.measures
    return win.measurement.measureReading(label, available.width, reading, win.fontRole(entity))
  if entity.props.standardUi.isSome:
    # Standard roles/font/size are not encoded into the legacy byte-sized key.
    # Keep this bounded path uncached rather than aliasing different metrics.
    inc win.stats.measures
    let props=entity.props.standardUi.get
    case props.role
    of UiRole.kbd:
      result=win.measurement.measureText(label,role=win.fontRole(entity))
      result.width=max(20.0,result.width+8)
      result.height=20
    of UiRole.progress,UiRole.galleryIndeterminateProgress: result=DipSize(width:0,height:8)
    of UiRole.badge,UiRole.galleryTag:
      result=win.measurement.measureText(label,role=win.fontRole(entity))
      result.width+=18 # px-2 plus the two transparent/outline border pixels
      result.height=22
    of UiRole.separator: result=DipSize(width:1,height:1)
    of UiRole.galleryAvatar: result=DipSize(width:GalleryAvatarSize,height:GalleryAvatarSize)
    of UiRole.galleryIcon: result=DipSize(width:GalleryGlyphSize,height:GalleryGlyphSize)
    of UiRole.button,UiRole.galleryToggle,UiRole.dialogClose,UiRole.alertDialogCancel,UiRole.alertDialogAction,
        UiRole.popoverTrigger,UiRole.popoverClose,UiRole.galleryMenuTrigger,UiRole.galleryTooltip,
        UiRole.galleryCommandItem,UiRole.galleryToastClose:
      result=win.measurement.measureText(label,role=win.fontRole(entity))
      result.width+=2*horizontalInset(props.size)
      let height = if win.theme.isGallery or win.theme.isUnifiedTheme:
          galleryControlHeight(props.size)
        else: controlHeight(props.size)
      if (win.theme.isGallery or win.theme.isUnifiedTheme or win.theme.isShadcn) and
          entity.props.control.buttonIcon != ButtonIcon.none:
        result.width += (if win.theme.modernGeometry: NativeButtonIconSize else: GalleryButtonIconSize) + GalleryButtonIconGap
      result.height=max(height,result.height+8)
      if props.size.iconOnly: result.width=height
      # Command rows fill the bounded viewport; their native painter ellipsizes.
      if props.role==UiRole.galleryCommandItem: result.width=min(result.width,available.width)
    of UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem:
      let glyph=checkMetrics(props.role,props.size)
      result=win.measurement.measureText(label,role=win.fontRole(entity))
      result.width+=glyph.width+(if label.len>0:8.0 else:0.0)
      result.height=max(20.0,result.height)
    of UiRole.input,UiRole.textarea:
      let control=win.controls.getOrDefault(entity.handle,win.prepared.getOrDefault(entity.handle))
      result=win.measurement.measureInput(label,entity.props.control.placeholder.get(""),
        if control==nil:nil else:control.window)
    of UiRole.alertTitle,UiRole.alertDescription,UiRole.cardTitle,UiRole.cardDescription,UiRole.label,
        UiRole.fieldDescription,UiRole.fieldError,UiRole.emptyTitle,UiRole.emptyDescription,UiRole.inputGroupText,
        UiRole.dialogTitle,UiRole.dialogDescription:
      result=win.measurement.measureText(if label.len==0:"Mg" else:label,
        available.width,role=win.fontRole(entity))
    else: result=DipSize()
    return
  let hint = entity.props.control.placeholder.get("")
  let checked = entity.props.control.checked.get(false)
  let enabled = entity.props.control.enabled.get(true)
  let hasIcon = (win.theme.buttonPresentation) and
    entity.props.control.buttonIcon != ButtonIcon.none
  let singleLine = entity.props.control.singleLine
  let multiline = entity.kind == NodeKind.input and entity.props.control.multiline.get(false)
  let fontKey = win.measurement.fontKey(win.fontRole(entity), entity.props.decoration)
  let key: MeasureKey = (entity.kind, label, hint,
    uint8(ord(checked) or (ord(enabled) shl 1) or
      (ord(entity.props.control.variant.get(variantDefault)) shl 2) or
      (ord(hasIcon) shl 6) or (ord(singleLine) shl 7)), available.width, available.height,
    uint8(ord(fontKey.role)), fontKey.height, fontKey.weight, multiline)
  let cached = win.cache.get(key)
  if cached.isSome:
    inc win.measureCacheHits
    return cached.get
  inc win.stats.measures
  let font = if fontKey.height != 0 or fontKey.weight != 0 or entity.kind == NodeKind.input:
      win.measurement.ensureFont(fontKey)
    else: nil
  case entity.kind
  of NodeKind.column, NodeKind.row, NodeKind.navigation: result = DipSize()
  of NodeKind.canvasHost: result = DipSize(width: available.width, height: 0.0)
  of NodeKind.virtualList:
    # A list is a block-level scrollable viewport, not a text leaf: it takes the
    # finite width offered by its parent (like a fill child) so its real client width is not a text-width sliver.
    # The declared viewport height still arrives as a fixed dimension.
    result = DipSize(width: available.width, height: 0.0)
  of NodeKind.input:
    let control = win.controls.getOrDefault(entity.handle, win.prepared.getOrDefault(entity.handle))
    let editStyle = if multiline: stockEditStyle(true, win.theme == systemTheme or highContrastActive())
      else: SingleEditMeasureStyle
    result = win.measurement.measureInput(label, hint,
      (if control == nil: nil else: control.window), selected=font, editStyle=editStyle)
  of NodeKind.checkbox, NodeKind.toggle:
    if win.theme.isShadcn:
      let role = if entity.kind == NodeKind.checkbox: UiRole.checkbox else: UiRole.switch
      let glyph = checkMetrics(role, UiSize.normal)
      result = win.measurement.measureText(label, role=fontKey.role, font=font)
      result.width += glyph.width + (if label.len > 0: 8.0 else: 0.0)
      result.height = max(20.0, result.height)
    else:
      result = win.measurement.measureCheckbox(label, checked, not enabled, font)
    if win.theme != systemTheme and entity.kind == NodeKind.toggle:
      let caption = win.measurement.measureText(label)
      result.width = max(result.width, caption.width + 48)
      result.height = max(result.height, 40)
  of NodeKind.progress, NodeKind.spinner: result = win.measurement.measureProgress()
  of NodeKind.separator: result = win.measurement.measureSeparator()
  of NodeKind.button:
    if win.theme == systemTheme:
      result = win.measurement.measureButton(label, enabled, font)
    else:
      # The stock ideal size has different padding from the skinned painter.
      # Measure the same native font, then reserve the painter's insets/border.
      result = win.measurement.measureText(label, role=fontKey.role, font=font)
      result.width += 2 * NativeButtonInset + 2
      if hasIcon:
        result.width += NativeButtonIconSize + (if win.theme.modernGeometry: GalleryButtonIconGap else: NativeButtonIconGap)
      result.height = max(NativeButtonHeight, result.height + 8)
  else:
    result = win.measurement.measureText(if label.len == 0: "Mg" else: label,
      if entity.kind == NodeKind.text and not singleLine: available.width else: 0.0,
      role=fontKey.role, font=font)
  win.cache.put(key, result)

proc publishPendingFrames(win: Win32Backend) {.raises: [].}

proc listProtected(win: Win32Backend, listHandle: NodeHandle): seq[int]


proc projectRowPlan(win: Win32Backend, entity: MountedEntity, boxes: openArray[LayoutBox],
                    into: var seq[ListRowBox]) =
  ## Project the arranged row boxes into parent-local window rects, preserving
  ## their viewport-space clips. Runs once per
  ## affected attempt; a replay applies the stored boxes and never re-projects.
  var byHandle: Table[NodeHandle, DipRect]
  for box in boxes: byHandle[box.handle] = box.rect
  for box in boxes:
    let control = win.controls.getOrDefault(box.handle)
    if control == nil: continue
    var local = box.rect
    if box.handle != entity.handle:
      let parent = control.entity.parent
      if byHandle.hasKey(parent):
        let parentRect = byHandle[parent]
        local.x = box.rect.x - parentRect.x
        local.y = box.rect.y - parentRect.y
    into.add ListRowBox(handle: box.handle, local: local, rect: box.rect,
      clip: box.clip)

proc noteRowsetReadiness(win: Win32Backend, list: Win32ListHost,
                         frame: ListFrame) =
  ## Required typed rowset of this attempt: the visible range, one overscan ring
  ## and the protected rows. Scalars only - no set is built here, and accept never
  ## infers readiness from applied range equality. `frame.rows` is the typed rowset
  ## the attempt actually materialised.
  let overscan = max(0, list.props.overscan)
  let itemCount = max(0, list.props.itemCount)
  frame.neededFirst = max(0, frame.first - overscan)
  frame.neededFinish = min(itemCount, frame.finish + overscan)
  let protected = win.listProtected(list.handle)
  var inside = 0
  var outside = 0
  for binding in frame.rows:
    let index = binding.itemIndex
    if index >= frame.first and index < frame.finish:
      inc inside
    elif index < frame.neededFirst or index >= frame.neededFinish:
      var kept = false
      for item in protected:
        if item == index:
          kept = true
          break
      if not kept: inc outside
  let needed = max(0, frame.finish - frame.first)
  frame.rowsetReady = inside == needed and outside == 0
  frame.rowsPending = inside < needed
  frame.trimPending = outside > 0

proc workspaceFocusBeforeHide(win:Win32Backend,control:NativeControl) =
  let piece=control.entity.workspacePiece
  if piece.isNone or piece.get.part!=WorkspacePart.body or not windowWithin(control.window,GetFocus()):return
  let root=win.controls.getOrDefault(control.entity.parent)
  if root==nil or root.entity.workspaceMeta.isNone:return
  let layout=root.entity.workspaceMeta.get.layout
  var preferred=""
  if layout.kind==WorkspaceKind.dock:
    for n in layout.dock:
      if n.kind==DockKind.group and piece.get.id in n.tabs:preferred=n.active;break
  var fallback:HWND
  for child in win.childrenOf(root.handle):
    let chrome=child.workspacePiece
    if chrome.isNone or chrome.get.part!=WorkspacePart.tab or chrome.get.id==piece.get.id:continue
    let target=win.controls.getOrDefault(child.handle)
    if not usableFocus(target):continue
    if chrome.get.id==preferred:
      discard SetFocus(target.window)
      return
    if fallback==nil:fallback=target.window
  discard SetFocus(if fallback==nil:root.window else:fallback)

proc noninteractiveContainer(control:NativeControl):bool =
  control!=nil and control.window!=nil and control.entity.kind in {NodeKind.column,NodeKind.row} and
    (uint32(GetWindowLongW(control.window,GWL_STYLE)) and WS_TABSTOP)==0

proc showControl(win: Win32Backend, control: NativeControl, visible: bool,
                 source = "") =
  when defined(leafProtocolProbes):
    if win.popovers.len != 0 and control != nil and control.window != nil:
      let ws = GetWindowLongW(control.window, -16'i32)
      echo "SHOWCTL h=", uint64(control.entity.handle), " req=", visible,
        " src=", source,
        " applied=", control.appliedVisible,
        " wsVis=", (ws and 0x10000000) != 0,
        " body=", win.popoverBody(control.entity.handle)
  if control.appliedVisible == some(visible): return
  if visible and control.canvas != nil:
    win.markCanvasPresent(control.handle)
  if not visible and control.speech!=nil:win.silenceSpeech(control)
  if not visible and win.hasWorkspace:win.workspaceFocusBeforeHide(control)
  let w=control.window
  let toast=win.notificationSource
  var parent:NativeControl
  var binding,parentBinding:uint64
  if not visible and win.notificationRelayout and win.notificationFocus.len!=0 and
      toast!=nil and IsWindow(toast)==0 and w==win.notificationFocusAfterRemoval and
      GetFocus()==w and IsWindowVisible(w)!=0 and noninteractiveContainer(control):
    let owner=win.controls.getOrDefault(control.entity.parent)
    if noninteractiveContainer(owner) and GetParent(w)==owner.window and
        IsChild(win.host.windowHandle,owner.window)!=0:
      parent=owner
      binding=control.bindingToken
      parentBinding=owner.bindingToken
  discard win.calls.showWindow(w, if visible: SW_SHOW else: SW_HIDE)
  # Follow only the exact immediate parent reached by this synchronous hide.
  if parent!=nil and win.notificationSource==toast and IsWindow(toast)==0 and
      win.notificationFocusAfterRemoval==w and win.controlFor(binding)==control and control.window==w and
      win.controlFor(parentBinding)==parent and GetParent(w)==parent.window and
      IsWindowVisible(w)==0 and IsWindowVisible(parent.window)!=0 and GetFocus()==parent.window:
    win.notificationFocusAfterRemoval=parent.window
  control.appliedVisible = some(visible)

proc placeControl(win: Win32Backend, control: NativeControl,
                  position: tuple[x, y, width, height: int],
                  clip: PixelBox, rowSubtree = false, extra: seq[PixelBox] = @[]) =
  # Command/Toolbar viewports use the actual visible height, so ScrollArea
  # cannot reveal an action into a part clipped off by a short owner.
  var position=position
  if control.entity.isScrollRole(UiRole.scrollArea) and clip.top==0 and
      clip.bottom>0 and clip.bottom<position.height and
      (control.entity.props.standardUi.get.toolbarCount>0 or win.commandGroup(control.handle)!=NoHandle):
    position.height=clip.bottom
  # Cache receipts only after the corresponding API succeeds. Partial failure
  # leaves unapplied work due; rollback can compare against what actually ran.
  let positionOperation = if rowSubtree: "SetWindowPos row subtree" else: "SetWindowPos control"
  let regionSuffix = if rowSubtree: " row subtree" else: ""
  let reading = control.entity.kind == NodeKind.text and
    control.entity.props.control.readingRole != ReadingRole.none
  if control.appliedPosition != some(position):
    let previousPosition = control.appliedPosition
    if win.calls.windowPos(control.window, nil, int32(position.x), int32(position.y),
        int32(position.width), int32(position.height),
        SWP_NOZORDER or SWP_NOACTIVATE) == 0: nativeError(positionOperation)
    # Windows preserves valid client pixels on size changes. A rounded Card's
    # former bottom corners remain inside the new client area on growth, so
    # exposed-strip invalidation alone cannot clear them. Invalidate only this
    # resized standard Card; CLIPCHILDREN keeps child HWND painting independent.
    if win.theme.hasRuntimeUiTheme and standardRole(control.window) in [some(UiRole.card),some(UiRole.galleryGroupBox)] and
        control.appliedPosition.isSome and
        (control.appliedPosition.get.width!=position.width or
         control.appliedPosition.get.height!=position.height):
      if win.calls.invalidate(control.window,nil,1)==0:
        nativeError("InvalidateRect resized standard Card")
    if control.appliedPosition.isSome:
      let previous = control.appliedPosition.get
      let widthChanged = previous.width != position.width
      let reflow = reading or (control.entity.kind == NodeKind.text and control.entity.props.control.singleLine)
      let rounded = win.theme.modernGeometry and
        (control.entity.kind == NodeKind.button or control.entity.props.control.variant == some(variantSelected))
      if (reflow and widthChanged) or (rounded and (widthChanged or previous.height != position.height)):
        control.pendingReflowPaint = true
    if control.canvas != nil and
        (previousPosition.isNone or previousPosition.get.width != position.width or
         previousPosition.get.height != position.height):
      win.markCanvasPresent(control.handle)
    control.appliedPosition = some(position)
  control.refreshMedia(position.width,position.height)
  if control.appliedClip != some(clip) or control.appliedParts != extra:
    let region = win.calls.rectRegion(int32(clip.left), int32(clip.top),
      int32(clip.right), int32(clip.bottom))
    if region == nil: nativeError("CreateRectRgn" & regionSuffix)
    let owner = win.pendingRegions.len
    win.pendingRegions.add(region)
    var primary: ref CatchableError
    try:
      if extra.len > 0:
        let scratch = win.calls.rectRegion(0, 0, 0, 0)
        if scratch == nil: nativeError("CreateRectRgn overflow scratch")
        win.pendingRegions.add(scratch)
        for r in extra:
          if SetRectRgn(scratch, int32(r.left), int32(r.top), int32(r.right), int32(r.bottom)) == 0:
            nativeError("SetRectRgn overflow")
          if win.calls.unionRegion(region, scratch) == 0: nativeError("CombineRgn overflow")
      if win.calls.setRegion(control.window, region, 1) == 0: nativeError("SetWindowRgn" & regionSuffix)
      win.pendingRegions[owner] = nil # Only the union transfers, never the scratch.
      # Scrollbar correction can expose a strip without another width change.
      # A vertical scroll alone does not change line breaks.
      if reading and control.appliedClip.isSome:
        let old = control.appliedClip.get
        if old.left != clip.left or old.right != clip.right:
          control.pendingReflowPaint = true
      control.appliedClip = some(clip)
      control.appliedParts = extra
    except CatchableError as error: primary = error
    try: win.releaseRegions()
    except CatchableError as secondary:
      if primary != nil: primary.msg.add("; region cleanup secondary: " & secondary.msg)
      else: raise secondary
    if primary != nil: raise primary
  # SetWindowPos can preserve old line breaks, centered captions and corners.
  # Repaint against the final region, not just the newly exposed strip.
  # Keep the request due if installing the region or invalidating fails.
  if control.pendingReflowPaint:
    if win.calls.invalidate(control.window, nil, 1) == 0:
      nativeError("InvalidateRect reflowed control")
    control.pendingReflowPaint = false
  win.showControl(control, true)

proc flushMessageInput(scroll:Win32ScrollArea) =
  if scroll.published:
    while scroll.hasIntent:scroll.applyIntent(scroll.takeIntent())
    if nearMessageTail(scroll.offset,scroll.range):scroll.messages.unread= @[]

proc messageProtectFocus(scroll:Win32ScrollArea):bool =
  let focused=GetFocus()
  focused!=nil and (focused==scroll.viewport or IsChild(scroll.content,focused)!=0)

proc layoutScrollAreas(win: Win32Backend) =
  for handle, scroll in win.scrolls:
    if handle notin win.current or not win.controls.hasKey(handle): continue
    var body: NativeControl
    for child in win.controls.values:
      if child.entity.parent == handle and child.entity.isScrollRole(UiRole.scrollAreaContent):
        body = child
        break
    if body == nil: continue
    scroll.attachContent(body.window)
    var client: RECT
    if win.calls.clientRect(scroll.viewport, addr client) == 0:
      nativeError("GetClientRect scroll area")
    let dpi = max(96, int(win.calls.dpi(scroll.viewport)))
    let scale = float64(dpi) / 96.0
    var frame: RECT
    if win.calls.windowRect(scroll.viewport, addr frame) == 0:
      nativeError("GetWindowRect scroll area")
    # The borderless viewport's full width is stable whether its old bar is visible.
    let width = float64(frame.right - frame.left) / scale
    let height = float64(client.bottom - client.top) / scale
    if width <= 0 or height <= 0: continue
    let bar = overlayBarThickness(dpi)
    var scope = initLayoutScope(win.current,
      proc(entity: MountedEntity, available: DipSize): DipSize = win.measureControl(entity, available))
    let bodyHandle = body.handle
    var plan = planVerticalScroll(width, height, bar, scroll.offset,
      proc(w: float64): tuple[width, height: float64] =
        let size = scope.measureSubtree(bodyHandle, DipSize(width: w, height: 1_000_000))
        (size.width, size.height))
    if plan.contentOverflowsWidth: fail("scroll area content exceeds viewport width")
    let rect = DipRect(width: plan.viewportWidth, height: max(height, plan.contentHeight))
    let boxes = scope.layoutSubtree(bodyHandle, rect, rect)
    var positions: Table[NodeHandle, DipRect]
    for box in boxes: positions[box.handle] = box.rect
    let settings=win.controls[handle].entity.props.standardUi.get
    var messages:MessageScrollReceipt
    if settings.messageTail.isSome:
      scroll.flushMessageInput()
      if not win.restoring and handle in win.messageRollback:
        win.messageRollback[handle].offset=scroll.offset
        win.messageRollback[handle].range=scroll.range
        win.messageRollback[handle].unread=scroll.messages.unread
      let serial=settings.messageTail.get
      var previous=scroll.messages
      if win.restoring and handle in win.messageRollback:
        previous=win.messageRollback[handle]
      elif previous.valid:
        previous.offset=scroll.offset
        previous.range=scroll.range
      var lines:seq[MessageBox]
      for box in boxes:
        let entity=win.current.getOrDefault(box.handle)
        if entity.parent==bodyHandle and entity.uiRoleIs(UiRole.galleryMessage):
          lines.add(MessageBox(id:entity.props.standardUi.get.messageId,y:box.rect.y,height:box.rect.height))
      let forceTail=serial!=0 and serial!=previous.tailSerial
      let positioned=placeMessages(previous.rows,lines,previous.offset,previous.range,plan.range,
        previous.unread,scroll.messageProtectFocus(),forceTail)
      plan.offset=positioned.offset
      let reported=if previous.valid:previous.reported else: -1
      messages=MessageScrollReceipt(rows:lines,unread:positioned.unread,reported:reported,
        offset:plan.offset,range:plan.range,tailSerial:serial,valid:true)
    for box in boxes:
      if box.handle == bodyHandle: continue # host exclusively owns body position
      let control = win.controls.getOrDefault(box.handle)
      if control == nil: continue
      let px = pixelEdges(box.rect, dpi)
      let parent = pixelEdges(positions.getOrDefault(control.entity.parent), dpi)
      let w = max(0, px.right - px.left)
      let h = max(0, px.bottom - px.top)
      win.placeControl(control, (px.left - parent.left, px.top - parent.top, w, h),
        (0, 0, w, h))
    # The outer layout's sibling-order pass intentionally excludes this domain.
    # Restore its own native z/tab order rather than HWND creation/hash-table order.
    var siblings: Table[NodeHandle, seq[HWND]]
    for box in boxes:
      if box.handle == bodyHandle: continue
      let control = win.controls.getOrDefault(box.handle)
      if control != nil: siblings.mgetOrPut(control.entity.parent, @[]).add(control.window)
    for children in siblings.values:
      var previous: HWND
      for window in children:
        if win.calls.windowPos(window, previous, 0, 0, 0, 0,
            0x0001'u32 or 0x0002'u32 or SWP_NOACTIVATE) == 0:
          nativeError("SetWindowPos scroll area tab order")
        previous = window
    let geometryChanged=not scroll.published or scroll.viewportWidth!=plan.viewportWidth or
      scroll.viewportHeight!=plan.viewportHeight or scroll.scale!=scale
    scroll.applyPlan(plan, scale)
    if messages.valid:scroll.messages=messages
    if (geometryChanged and settings.toolbarCount>0) or messages.valid:
      let focused=GetFocus()
      if focused!=nil and IsChild(scroll.content,focused)!=0:win.scrollFocus=focused
    # The content domain is not clipped to the viewport via a persistent region:
    # the real viewport ancestor clips it, including after a scroll-only move.
    win.showControl(body, true)

proc applyScrollIntents(win: Win32Backend) =
  # Model values are read only on the ordinary turn, after accept. Reuse the
  # owned viewport and scroll intent ordering rather than remounting EDIT/rows.
  # Only registered command editors participate; ordinary controls never scan.
  for handle in win.commandEditors:
    when defined(leafProtocolProbes): inc win.stats.commandEditorVisits
    let editor = win.controls.getOrDefault(handle)
    if editor == nil or not editor.armed: continue
    let ui=editor.entity.props.standardUi
    if ui.isNone or ui.get.editKeys!=StructuredKeys.command or
        editor.commandScrollQuery==editor.entity.label:continue
    let root=win.commandGroup(editor.handle)
    if root==NoHandle:continue
    for subtree in win.subtreeControls(root,true):
      let scroll=win.scrolls.getOrDefault(subtree.handle)
      if scroll==nil or not scroll.published:continue
      scroll.noteCommand(SB_TOP)
      editor.commandScrollQuery=editor.entity.label
      break
  let focused = win.scrollFocus
  win.scrollFocus = nil
  for handle,scroll in win.scrolls:
    if not scroll.attached or not scroll.published: continue
    while scroll.hasIntent: scroll.applyIntent(scroll.takeIntent())
    if focused != nil and focused != scroll.viewport and IsChild(scroll.content, focused) != 0:
      var field, content: RECT
      if GetWindowRect(focused, addr field) == 0 or GetWindowRect(scroll.content, addr content) == 0:
        nativeError("GetWindowRect scroll focus")
      scroll.noteReveal(float64(field.top - content.top) / scroll.scale,
        float64(field.bottom - content.top) / scroll.scale)
      scroll.applyIntent(scroll.takeIntent())
    if scroll.messages.valid:
      if nearMessageTail(scroll.offset,scroll.range):scroll.messages.unread= @[]
      let count=scroll.messages.unread.len
      if scroll.messages.reported!=count:
        let native=win.controls.getOrDefault(handle)
        if native!=nil and native.armed and native.entity.props.control.hasChange and
            win.enqueueControlEvent(native,change,unread=some(count))!=0:
          scroll.messages.reported=count

proc scrollTurn(win: Win32Backend) =
  try: win.applyScrollIntents()
  except CatchableError as error:
    if win.session != nil and win.session.ownsBackend(win.protocol):
      win.session.faultBackendEffects(win.protocol, "scroll effects failed: " & error.msg)
    raise error

proc applyRowBoxes(win: Win32Backend, boxes: seq[ListRowBox], dpi: int32) =
  ## The only Position/Region/Show path for list row subtrees: commit apply,
  ## geometry apply and rollback replay all come through here. Rect, clip and DPI
  ## come from the selected plan/context, never from live legacy scalars. A FALSE
  ## BOOL blocks the whole attempt and keeps its original error; the single region
  ## owner is released here either way (never swallowed, never leaked).
  for item in boxes:
    let control = win.controls.getOrDefault(item.handle)
    if control == nil: continue
    # Round shared viewport boundaries BEFORE subtracting the parent origin.
    # Rounding a parent-local half pixel separately can move a negative row's
    # child by one pixel relative to the viewport-space region below.
    let bp = pixelEdges(item.rect, int(dpi))
    let parent = pixelEdges(DipRect(x: item.rect.x - item.local.x,
      y: item.rect.y - item.local.y), int(dpi))
    let width = max(0, bp.right - bp.left)
    let height = max(0, bp.bottom - bp.top)
    # Region coordinates are window-local. Subtract the window's viewport
    # rect from the viewport clip, NOT its parent-local placement: descendants
    # of nonzero/partially scrolled rows otherwise receive displaced regions.
    let cp = pixelEdges(item.clip, int(dpi))
    let left = clamp(cp.left - bp.left, 0, width)
    let top = clamp(cp.top - bp.top, 0, height)
    let right = max(left, clamp(cp.right - bp.left, 0, width))
    let bottom = max(top, clamp(cp.bottom - bp.top, 0, height))
    # CreateRectRgn normalizes inverted edges: clamp BOTH ends so completely
    # clipped overscan stays empty instead of becoming a positive rectangle.
    win.placeControl(control, (bp.left - parent.left, bp.top - parent.top, width, height),
      (left, top, right, bottom), rowSubtree = true)

proc applyListPlan(win: Win32Backend, list: Win32ListHost, frame: ListFrame) =
  ## One plan, one native apply: the frame's own scrollbar projection and the exact
  ## row-subtree boxes prepared with it. No measurement and no publication here.
  list.syncScrollbarFrame(frame)
  if not win.restoring and not win.replaying:
    var client: RECT
    if win.calls.clientRect(list.window, addr client) == 0:
      nativeError("GetClientRect list after scrollbar")
    let scale = float64(frame.dpi) / 96.0
    list.noteClientReadback(frame,
      float64(max(0'i32, client.right - client.left)) / scale,
      float64(max(0'i32, client.bottom - client.top)) / scale)
  win.applyRowBoxes(frame.boxes, frame.dpi)
  if win.restoring: inc win.restoreAppliedCount

proc dropPendingCandidates(win: Win32Backend) =
  ## A failed geometry attempt must not leave any candidate that a later accept
  ## could publish. Only this attempt's prepared plans are dropped; accepted plans
  ## and the persistent rollback pins stay untouched.
  for handle in win.pendingFrames:
    let list = win.lists.getOrDefault(handle)
    if list != nil: list.discardPreparedFrame()
  win.pendingFrames.setLen(0)
  for handle, list in win.lists:
    if list.preparedFrame != nil and list.preparedFrame != list.acceptedFrame:
      list.discardPreparedFrame()

proc relayoutPass(win: Win32Backend, content: DipSize, dpi: int)

proc geometryRelayout(win: Win32Backend, content: DipSize, dpi: int) =
  ## One geometry-only pass with a single bounded replay of the accepted plans.
  ## Nothing is published before the whole pass succeeded; a failure discards
  ## every pending candidate and replays the old accepted plans once (no
  ## measurement, no publication, no Runtime revision). A replay failure keeps the
  ## existing fault/close path and the original error as the primary.
  try:
    win.relayoutPass(content, dpi)
  except CatchableError as primary:
    if primary of ContainerScrollError: (ref ContainerScrollError)(primary).retryable = false
    win.dropPendingCandidates()
    win.replaying = true
    try:
      try:
        win.relayoutPass(content, dpi)
        if primary of ContainerScrollError:
          (ref ContainerScrollError)(primary).retryable = true
      finally: win.replaying = false
    except CatchableError as replayError:
      primary.msg.add("; accepted-plan replay failed: " & replayError.msg)
    # Replaying the old plan restores its geometry; it does not apply the new
    # viewport context. Keep that work due for the next ordinary turn, including
    # a resize with no new scroll intent to trigger a separate geometry pass.
    win.dirty = not (primary of ListGeometryConvergenceError)
    raise primary


proc geometryRelayout(win: Win32Backend) =
  let ctx = win.host.context
  win.geometryRelayout(DipSize(width: ctx.contentWidth, height: ctx.contentHeight), int(ctx.scale * 96))

proc computeOverlayCandidate(win: Win32Backend, scope: var LayoutScope,
    root: NodeHandle, plan: var OverlayPlan, owner: HWND, dpi: int):
    tuple[placement: OverlayPlacement, pinned: bool, boxes: seq[LayoutBox]] =
  ## One candidate computation used by prepare-time apply and the geometry tick:
  ## placement, the natural content height measured at the *final* client width,
  ## both scroll decisions and the complete box list are derived here and only
  ## then committed by the caller. No show/hide/focus/scrollbar state changes.
  let overlay = win.overlays.getOrDefault(root)
  if overlay == nil: return
  if win.overlayAcceptedPlans.hasKey(root):
    # Single authority: the accepted plan carries this level's offset.
    let accepted = win.overlayAcceptedPlans[root]
    if accepted.open:
      plan.scrollX = accepted.scrollX
      plan.scrollY = accepted.scrollY
  # Prepared width/height may be a constrained client from a controlled edit.
  # Re-derive natural dimensions from the accepted tree so restoring the work
  # area does not permanently retain that smaller client size.
  let entity = win.current.getOrDefault(root)
  let requestedWidth = entity.overlay.get.overlayWidth
  let area = win.overlayWorkArea()
  let measureWidth = if area.known:
      max(1.0, min(requestedWidth, area.width - 2 * ModalMargin))
    else: requestedWidth
  let natural = scope.measureSubtree(root,
    DipSize(width: measureWidth, height: 100_000.0))
  try:
    result.placement = overlay.placementFor(requestedWidth,natural.height,owner,entity.overlay.get.dockRight)
  except OverlayGeometryError:
    if entity.overlay.get.dockRight:raise
    result.placement = overlay.clampedPlacementFor(requestedWidth, natural.height, owner)
    result.pinned = true
  # One pure candidate owns the viewport, both ranges, the clamped offsets and
  # the bar rectangles; nothing downstream recomputes bar space.
  let bar = overlayBarThickness(dpi)
  var measureScope = scope
  let rootHandle = root
  let geom = planOverlayGeometry(result.placement.clientWidth,
    result.placement.clientHeight, bar, bar,
    proc(width: float64): tuple[width, height: float64] =
      let size = measureScope.measureSubtree(rootHandle,
        DipSize(width: width, height: 100_000.0))
      (size.width, size.height), plan.scrollX, plan.scrollY)
  plan.geom = geom
  plan.contentW = geom.contentWidth
  plan.contentH = geom.contentHeight
  plan.rangeX = geom.rangeX
  plan.rangeY = geom.rangeY
  plan.scrollX = geom.scrollX
  plan.scrollY = geom.scrollY
  plan.contentRects.clear()
  when defined(leafProtocolProbes):
    echo "CANDIDATE root=" & $uint64(root) & " dpi=" & $dpi &
      " client=" & $result.placement.clientWidth & "x" &
      $result.placement.clientHeight & " content=" & $geom.contentWidth & "x" &
      $geom.contentHeight & " viewport=" & $geom.viewportWidth & "x" &
      $geom.viewportHeight & " rangeX=" & $geom.rangeX & " rangeY=" &
      $geom.rangeY & " scrollX=" & $geom.scrollX & " scrollY=" & $geom.scrollY
  result.boxes = win.composeLevelBoxes(scope, root, plan.geom, result.pinned,
    plan.contentRects)

proc layoutOverlays(win: Win32Backend, dpi: int) =
  ## Geometry tick for already published levels: re-derive the placement from
  ## the current owning window (owner move/resize, DPI or work-area change) and
  ## re-place the content. Never shows, disables or focuses anything.
  if win.overlayStack.order.len == 0: return
  # A panel body is its own layout root inside the owned panel window: it must
  # never be measured or composed as part of a modal level either, otherwise a
  # growing popover body would inflate the dialog it is anchored in.
  var levelEntities = win.current
  if win.popovers.len != 0: levelEntities = withoutPopoverBodies(win.current)
  levelEntities = withoutScrollBodies(levelEntities)
  var scope = initLayoutScope(levelEntities,
    proc(entity: MountedEntity, available: DipSize): DipSize =
      win.measureControl(entity, available))
  for level, id in win.overlayStack.order:
    let root = NodeHandle(id)
    let overlay = win.overlays.getOrDefault(root)
    if overlay == nil: continue
    let entity = win.current.getOrDefault(root)
    if entity.handle == NoHandle or entity.overlay.isNone: continue
    var plan = win.overlayAcceptedPlans.getOrDefault(root)
    if plan.width <= 0: continue
    var owner = win.host.windowHandle
    if level > 0:
      let below = win.overlays.getOrDefault(NodeHandle(win.overlayStack.order[level - 1]))
      if below != nil: owner = below.surfaceHandle
    let candidate = win.computeOverlayCandidate(scope, root, plan, owner, dpi)
    if candidate.pinned: inc win.overlayShrinkFallbacks
    let placement = candidate.placement
    # Commit only after the whole candidate succeeded.
    overlay.applyPlacement(placement)
    overlay.setScrollable(plan.rangeY > 0.0 or plan.rangeX > 0.0)
    win.publishOverlayBars(overlay, plan, dpi)
    plan.x = placement.x
    plan.y = placement.y
    plan.widthPx = placement.widthPx
    plan.heightPx = placement.heightPx
    plan.scrimRect = (placement.scrimLeft, placement.scrimTop,
      placement.scrimRight, placement.scrimBottom)
    plan.placed = true
    win.overlayAcceptedPlans[root] = plan
    when defined(leafProtocolProbes):
      echo "GEO root=" & $uint64(root) & " scrollX=" & $formatFloat(plan.scrollX, ffDefault, 1) &
        " scrollY=" & $formatFloat(plan.scrollY, ffDefault, 1) &
        " rangeX=" & $formatFloat(plan.rangeX, ffDefault, 1) &
        " rangeY=" & $formatFloat(plan.rangeY, ffDefault, 1) &
        " content=" & $formatFloat(plan.contentW, ffDefault, 1) & "x" &
        $formatFloat(plan.contentH, ffDefault, 1) &
        " viewport=" & $formatFloat(plan.geom.viewportWidth, ffDefault, 1) & "x" &
        $formatFloat(plan.geom.viewportHeight, ffDefault, 1)
    win.placeOverlayBoxes(root, candidate.boxes, dpi, "levelGeometry")
    # A bar step that did not take effect keeps its target in the accepted plan;
    # marking the level dirty retries it on the next ordinary turn instead of
    # waiting for a new user request.
    if plan.barFault: win.overlayDirty = true
  var retry = false
  for _, accepted in win.overlayAcceptedPlans:
    if accepted.barFault: retry = true
  win.overlayDirty = retry

proc popoverBody(win: Win32Backend, handle: NodeHandle): bool =
  ## True when this entity is a popover panel body or one of its descendants.
  var current = handle
  var depth = 0
  while current != NoHandle:
    let entity = win.current.getOrDefault(current)
    if entity.handle == NoHandle: return false
    if entity.props.standardUi.isSome and
        entity.props.standardUi.get.role == UiRole.popoverContent:
      return true
    current = entity.parent
    inc depth
    if depth > MaxDepth: return false
  false

proc applyContainerBars(win: Win32Backend, control: NativeControl, frame: ContainerFrame) =
  if frame == control.appliedContainer and control.uncertainBars == {}: return
  for horizontal in [true, false]:
    let axis = if horizontal: frame.x else: frame.y
    let old = if horizontal: control.appliedContainer.x else: control.appliedContainer.y
    if horizontal notin control.uncertainBars and
        (axis == old or (axis.first == axis.last and old.first == old.last)): continue
    let bar = int32(if horizontal: SB_HORZ else: SB_VERT)
    let page = max(1, axis.page)
    var info = SCROLLINFO(cbSize: UINT(sizeof(SCROLLINFO)),
      fMask: SIF_RANGE or SIF_PAGE or SIF_POS, nMin: int32(axis.first),
      nMax: int32(axis.last + page - 1), nPage: UINT(page), nPos: int32(axis.pos))
    control.uncertainBars.incl(horizontal)
    discard win.calls.setScrollInfo(control.window, bar, addr info, 1)
    # SetScrollInfo returns the resulting position, *not* a success flag, and it
    # does not promise that the bar survives: a page that covers the range
    # removes it, and Windows may still answer GetScrollInfo for the removed bar
    # with a meaningless tuple. Verify the plan's post-condition instead: the
    # surviving style bit decides a removal, an exact readback a remaining bar.
    let expectation = barExpectation(info.nMin, info.nMax, info.nPage)
    var observed = BarObservation(windowValid: IsWindow(control.window) != 0)
    var got = SCROLLINFO(cbSize: info.cbSize, fMask: info.fMask)
    if observed.windowValid:
      setLastError(0)
      let style = GetWindowLongW(control.window, GWL_STYLE)
      if style == 0 and lastError() != 0:
        observed.styleQueryFailed = true # style 0 alone is a real observation
      else:
        observed.stylePresent =
          (uint32(style) and (if horizontal: WS_HSCROLL else: WS_VSCROLL)) != 0
        if observed.stylePresent:
          observed.readback = win.calls.scrollInfo(control.window, bar, addr got) != 0
          observed.matches = observed.readback and
            (got.nMin, got.nMax, got.nPage, got.nPos) ==
              (info.nMin, info.nMax, info.nPage, info.nPos)
    let verdict = classifyBar(expectation, observed)
    if verdict != barAccepted:
      # Keep the published message stable; the observation is reported separately.
      var error = newException(ContainerScrollError,
        "Win32 container scrollbar readback failed")
      error.axis = if horizontal: "horizontal" else: "vertical"
      error.failure = verdict
      error.written = (info.nMin, info.nMax, info.nPage, info.nPos)
      let readState = if observed.styleQueryFailed: "style query failed"
        elif not observed.stylePresent: "bar absent"
        elif observed.matches: "exact"
        elif observed.readback:
          "(" & $got.nMin & "," & $got.nMax & "," & $got.nPage & "," & $got.nPos & ")"
        else: "readback refused"
      error.detail = describeBarFailure(verdict) & ": " & error.axis &
        " expected " & $expectation & " wrote (" & $info.nMin & "," & $info.nMax &
        "," & $info.nPage & "," & $info.nPos & ") observed " & readState
      raise error
  if frame.dpi > 0 and control.appliedVisible.get(false) and control.appliedClip.isSome:
    let clip = control.appliedClip.get
    if clip.right > clip.left and clip.bottom > clip.top:
      var client: RECT
      if win.calls.clientRect(control.window, addr client) == 0:
        raise newException(ContainerScrollError, "GetClientRect container scroll failed: " & $lastError())
      if max(1, int(client.right-client.left)) != frame.x.page or
          max(1, int(client.bottom-client.top)) != frame.y.page:
        raise newException(ContainerScrollError, "native scrollbar client differs from container plan")
  control.uncertainBars = {}
  control.appliedContainer = frame

proc relayout*(win: Win32Backend, content: DipSize, dpi: int) =
  if not win.applying and not win.restoring and win.containerFrames.len > 0:
    win.geometryRelayout(content, dpi)
  else:
    win.relayoutPass(content, dpi)

proc acceptContainerLayout(win: Win32Backend) {.raises: [].} =
  if win.hasStagedContainers:
    win.containerFrames = move(win.stagedContainers)
    win.containerViewport = win.stagedViewport
    win.hasStagedContainers = false

proc finishContainerLayout(win: Win32Backend, scrolling: ContainerLayout, viewport: ContainerViewport) =
  if win.restoring and win.containerFrames.len != 0:
    # Recovery re-installs the accepted model. It is not a new geometry commit.
    if scrolling == nil or scrolling.frames != win.containerFrames:
      fail("container scroll recovery did not reproduce the accepted frames")
    return
  if not win.replaying:
    if scrolling == nil: win.stagedContainers.clear()
    else: win.stagedContainers = move(scrolling.frames)
    win.stagedViewport = viewport
    win.hasStagedContainers = true
    if not win.applying: win.acceptContainerLayout()

proc discardContainerLayout(win: Win32Backend) =
  win.hasStagedContainers = false
  win.stagedContainers.clear()

proc restoreContainerLayout(win: Win32Backend) =
  (win.containerViewport, win.containerFrames) = win.rollbackContainers
  win.containerIntents.clear()
  win.discardContainerLayout()

proc presentCanvases(win: Win32Backend, pendingOnly = false) =
  for control in win.workControls(canvasPresent):
    if pendingOnly and not control.canvas.hasPrepared: continue
    try:
      discard control.canvas.present()
      win.turnWork[canvasPresent].excl(control.handle)
    except UiError:
      if not win.applying and not win.restoring and not pendingOnly and control.canvas.needsRebuild:
        win.turnWork[canvasPresent].excl(control.handle)
        win.turnWork[canvasService].incl(control.handle)
        discard PostMessageW(win.host.windowHandle, WM_HOST_TICK, 0, 0)
      else: raise

proc markAllCanvasPresent(win: Win32Backend) =
  if not win.canvasesNeedAllPresent: return
  win.canvasesNeedAllPresent = false
  for handle in win.turnWork[canvasOwner]:
    if win.controls.hasKey(handle): win.markCanvasPresent(handle)

proc relayoutPass(win: Win32Backend, content: DipSize, dpi: int) =
  win.checkLive()
  win.markAllCanvasPresent()
  win.layingOutContainers = true
  defer: win.layingOutContainers = false
  # Consume only this turn's input. A later failure cannot put it back on the queue.
  let intents = move(win.containerIntents)
  let viewport: ContainerViewport = if (win.replaying or win.restoring) and win.containerFrames.len > 0:
      win.containerViewport
    else: (content, dpi)
  if win.current.len == 0:
    win.finishContainerLayout(nil, viewport)
    return
  if win.workspaceDrag!=nil:win.cancelWorkspace(true)
  win.releaseRegions()
  # Modal levels are their own layout roots: they never take part in the page
  # flow, and their controls are never ordered against page siblings.
  var page = win.current
  if win.overlays.len != 0:
    var filtered: Table[NodeHandle, MountedEntity]
    for handle, entity in win.current:
      if win.overlayRootOf(handle) == NoHandle: filtered[handle] = entity
    page = filtered
  if win.popovers.len != 0:
    # Same exclusion for the page flow: bodies are laid out only while shown.
    page = withoutPopoverBodies(page)
  page = withoutScrollBodies(page)
  var scrolling: ContainerLayout
  for entity in page.values:
    if entity.props.layout.scrollOverflow:
      scrolling = ContainerLayout(dpi: viewport.dpi, previous: win.containerFrames,
        verticalBarPx: int(win.calls.systemMetric(SM_CXVSCROLL, UINT(viewport.dpi))),
        horizontalBarPx: int(win.calls.systemMetric(SM_CYHSCROLL, UINT(viewport.dpi))))
      if not win.replaying and not win.restoring:
        for h, frame in intents: scrolling.previous[h] = frame
      break
  let boxes = layoutScrolledTree(page, viewport.size,
    proc(entity: MountedEntity, available: DipSize): DipSize = win.measureControl(entity, available),
    scrolling)
  var byHandle: Table[NodeHandle, LayoutBox]
  let hasVisible = win.visibleBranch.len > 0
  let focused = if hasVisible or win.overflowFocus != NoHandle: GetFocus() else: nil
  var keepEdit: NativeControl
  for box in boxes:
    byHandle[box.handle] = box
    if focused != nil and (box.handle == win.overflowFocus or box.handle in win.visibleBranch):
      let c = win.controls.getOrDefault(box.handle)
      if c != nil and c.entity.kind == NodeKind.input and c.window == focused: keepEdit = c
  win.overflowFocus = NoHandle
  template fullyClipped(c: NativeControl) =
    if keepEdit != nil and windowWithin(c.window, keepEdit.window):
      # SW_HIDE on the EDIT or an ancestor transfers focus. A NULLREGION
      # has no painted or hittable pixels, without disturbing selection/IME.
      win.placeControl(c, c.appliedPosition.get((0,0,0,0)), (0,0,0,0))
      win.overflowFocus = keepEdit.handle
    else:
      win.showControl(c, false, "relayout")
  var carriers: Table[NodeHandle, VisibleCarrier]
  if hasVisible: carriers = visibleCarriers(boxes, page, viewport.dpi)
  for box in boxes:
    if box.handle notin win.controls: continue
    let control = win.controls[box.handle]
    var pixels, clip: PixelBox
    var extra: seq[PixelBox]
    if hasVisible and box.handle in carriers:
      let carrier = carriers[box.handle]
      if carrier.parts.len == 0:
        fullyClipped(control)
        continue
      pixels = carrier.bounds
      for i, r in carrier.parts:
        let local: PixelBox = (r.left-pixels.left, r.top-pixels.top,
          r.right-pixels.left, r.bottom-pixels.top)
        if i == 0: clip = local else: extra.add(local)
    else:
      if box.clip.width <= 0 or box.clip.height <= 0 or
          box.rect.x >= box.clip.x + box.clip.width or
          box.rect.y >= box.clip.y + box.clip.height or
          box.rect.x + box.rect.width <= box.clip.x or
          box.rect.y + box.rect.height <= box.clip.y:
        fullyClipped(control)
        continue
      pixels = pixelEdges(box.rect, viewport.dpi)
      let visible = pixelEdges(box.clip, viewport.dpi)
      clip = (max(0, visible.left - pixels.left), max(0, visible.top - pixels.top),
        max(0, min(pixels.right, visible.right) - pixels.left),
        max(0, min(pixels.bottom, visible.bottom) - pixels.top))
    var left = pixels.left; var top = pixels.top
    let parent = control.entity.parent
    if parent != NoHandle:
      let origin = if hasVisible and parent in carriers: carriers[parent].bounds
        else: pixelEdges(byHandle[parent].rect, viewport.dpi)
      left -= origin.left; top -= origin.top
    win.placeControl(control, (left, top, pixels.right-pixels.left, pixels.bottom-pixels.top),
      clip, extra=extra)
  if scrolling != nil or win.containerFrames.len != 0:
    for box in boxes:
      let control = win.controls[box.handle]
      let frame = if scrolling == nil: ContainerFrame() else: scrolling.frames.getOrDefault(box.handle)
      win.applyContainerBars(control, frame)
  var siblings: Table[NodeHandle, seq[MountedEntity]]
  for entity in page.values: siblings.mgetOrPut(entity.parent, @[]).add(entity)
  var appliedOrders: Table[NodeHandle, seq[HWND]]
  for parent, children in siblings.mpairs:
    children.sort(proc(a,b: MountedEntity): int = cmp(a.index,b.index))
    var order: seq[HWND]
    for entity in children: order.add(win.controls[entity.handle].window)
    if win.appliedOrders.getOrDefault(parent) != order:
      # An unchanged predecessor alone is insufficient after a rotation: a
      # preceding move may have displaced it. Apply each changed group in full.
      var previous: HWND
      for window in order:
        if win.calls.windowPos(window, previous, 0, 0, 0, 0,
            0x0001'u32 or 0x0002'u32 or SWP_NOACTIVATE) == 0:
          nativeError("SetWindowPos tab order")
        previous = window
    appliedOrders[parent] = order
  win.appliedOrders = appliedOrders
  # List viewports: actual client size (scrollbar excluded) and one bounded row
  # geometry pass per list. Rows are children of the viewport, so their
  # coordinates are viewport-local DIP.
  if win.lists.len > 0:
    win.listScope = initLayoutScope(win.current,
      proc(entity: MountedEntity, available: DipSize): DipSize =
        win.measureControl(entity, available))
    for listHandle, list in win.lists:
      if list.window == nil: continue
      var client: RECT
      if win.calls.clientRect(list.window, addr client) == 0: nativeError("GetClientRect list")
      let listDpi = win.calls.dpi(list.window)
      if listDpi == 0 or listDpi > UINT(high(int32)):
        nativeError("GetDpiForWindow list")
      let scale = float64(listDpi) / 96.0
      let clientWidthDip = float64(max(0'i32, client.right - client.left)) / scale
      let viewportDip = float64(max(0'i32, client.bottom - client.top)) / scale
      var rows: seq[MountedEntity]
      for handle, entity in win.current:
        if entity.row.isSome and entity.row.get.listHandle == listHandle and
            win.controls.hasKey(handle):
          rows.add(entity)
      rows.sort(proc(a, b: MountedEntity): int =
        cmp(a.row.get.itemIndex, b.row.get.itemIndex))
      list.retireFrames()
      if list.props.heightMode != HostHeightMode.variable:
        # Uniform rows keep the legacy projection: the live client size is the
        # frame. Same native helper as the variable plan.
        list.setViewportSize(clientWidthDip, viewportDip)
        list.syncScrollbar()
        let viewport = DipRect(x: 0.0, y: 0.0, width: list.clientWidth,
          height: list.viewport)
        var uniformPlan: seq[ListRowBox]
        for entity in rows:
          let slot = list.rowRect(entity.row.get, viewport)
          win.projectRowPlan(entity, win.listScope.layoutUniformRow(entity.handle, slot, viewport),
            uniformPlan)
        win.applyRowBoxes(uniformPlan, int32(listDpi))
        continue
      # Variable rows: one private plan per list per pass. The candidate owns a
      # cloned height index and the projected row-subtree boxes; the accepted plan
      # stays read-only until every native step of the whole pass succeeded.
      var frame: ListFrame = nil
      var geoPhase = "plan"
      var placed = false
      defer:
        if not placed and frame != nil and frame != list.acceptedFrame:
          list.failedFrame = frame
          list.failedPhase = geoPhase
          list.preparedFrame = nil
          when defined(leafProtocolProbes):
            recordFailedFrame(win, frame, geoPhase)
      if win.restoring:
        # Rollback replay: the persistent pin is read *before* any measurement, so
        # the rejected candidate is never re-measured. A missing pin is an explicit
        # fault, never a fabricated empty old frame.
        var desiredOffset: float64
        var intentGeneration: uint64
        for pin in win.rollbackFrames:
          if pin.handle == listHandle and
              pin.frame.sourceGeneration == list.props.sourceGeneration:
            frame = pin.frame
            desiredOffset = pin.desiredOffset
            intentGeneration = pin.intentGeneration
            inc win.restoreReplayCount
            break
        if frame == nil:
          fail("variable list has no accepted plan for its handle/source")
        list.installFrame(frame, desiredOffset, intentGeneration)
      elif win.replaying:
        # Bounded geometry replay of this list's own accepted plan. Its accepted
        # metadata (and any pending user intent) is already installed, so nothing
        # here may reset it.
        frame = list.acceptedFrame
        if frame == nil:
          fail("variable list has no accepted plan for its handle/source")
      else:
        var typedRows: seq[NativeRowBinding]
        for entity in rows: typedRows.add(entity.row.get)
        if win.measurement == nil or
            win.measurement.pixelsToDip(float64(listDpi)) != 96.0:
          fail("list viewport DPI differs from native measurement DPI")
        frame = list.prepareFrame(list.props, clientWidthDip, viewportDip,
          int32(listDpi), list.desiredOffset, typedRows, win.nextPlanToken(),
          win.fontEpoch)
        list.preparedFrame = frame
        let planViewport = DipRect(x: 0.0, y: 0.0, width: frame.clientWidth,
          height: frame.viewport)
        for entity in rows:
          let preferred = win.listScope.measureSubtree(entity.handle,
            DipSize(width: clientWidthDip, height: viewportDip))
          inc win.rowMeasureCount
          frame.measureRow(entity.row.get.itemIndex, preferred.height)
        list.preserveAnchor(frame)
        frame.refreshRange()
        frame.projectBar()
        for entity in rows:
          let rect = frame.rowRectOf(entity.row.get, planViewport)
          win.projectRowPlan(entity, win.listScope.layoutSubtree(entity.handle, rect, planViewport),
            frame.boxes)
        win.noteRowsetReadiness(list, frame)
      geoPhase = "placement"
      win.applyListPlan(list, frame)
      placed = true
      if frame != list.acceptedFrame:
        # Commit candidates stay prepared until the real accept; geometry-only
        # candidates are published only after the *whole* pass succeeded (see the
        # end of relayout), so a later list failing accepts nothing.
        if listHandle notin win.pendingFrames: win.pendingFrames.add(listHandle)

  win.presentCanvases()
  if not win.applying and not win.restoring and not win.replaying:
    # Geometry-only pass: every list's candidate OS apply succeeded, so the
    # metadata publication may move the prepared frames now (no Runtime revision).
    win.publishPendingFrames()
  if win.overlayStack.order.len != 0:
    # layoutOverlays keeps the flag when a bar step still needs a retry, so this
    # pass must not clear it unconditionally.
    win.layoutOverlays(dpi)
  win.layoutScrollAreas()
  win.finishContainerLayout(scrolling, viewport)
  inc win.stats.layouts
  win.dirty = false
  win.listDirty = false

proc chartData(entity:MountedEntity):Option[ChartData] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.chart
  else:none(ChartData)

proc nativeCanvasFrame(entity:MountedEntity):CanvasFrame =
  if entity.chartData.isNone or not highContrastActive():return entity.canvas.get
  func refColor(c:DWORD):Color =
    Color(r:float32(c and 255)/255,g:float32((c shr 8) and 255)/255,b:float32((c shr 16) and 255)/255,a:1)
  let paper=refColor(chartSystemColor(5)) # COLOR_WINDOW
  let text=refColor(chartSystemColor(8))  # COLOR_WINDOWTEXT
  var ink=ChartInk(paper:paper,text:text,grid:text)
  for i in 0..<ink.series.len:ink.series[i]=text
  chartFrame(planChart(entity.chartData.get),ink)

proc prepareCanvases(win: Win32Backend) =
  for handle, entity in win.candidate:
    if entity.kind != NodeKind.canvasHost: continue
    var control: NativeControl
    if handle in win.prepared: control = win.prepared[handle]
    else: control = win.controls.getOrDefault(handle)
    if control == nil or control.canvas == nil: fail("Canvas owner is missing")
    let reason = canvasMetadataReason(entity.kind, entity.canvas)
    if reason.len != 0: fail(reason)
    if entity.chartData.isSome:
      if entity.canvas.get.focusable:fail("static Chart cannot have Canvas focus")
      for ignored in entity.canvas.get.interactions:fail("static Chart cannot carry pointer commands")
    let frame=nativeCanvasFrame(entity)
    if control.canvas.acceptedFrame != frame:
      control.canvas.prepareFrame(frame,inputSession=win.sessionId,inputMount=control.bindingToken)
      win.turnWork[canvasService].incl(handle)
      win.markCanvasPresent(handle)
      win.preparedCanvas = true

proc prepareModels(win: Win32Backend) =
  ## Prepare owned editor-model values for every entity this batch may accept.
  ## Accept then moves them into EditorState without copying dynamic text.
  reset(win.preparedModels)
  for handle, entity in win.candidate:
    var control: NativeControl
    if handle in win.prepared: control = win.prepared[handle]
    else: control = win.controls.getOrDefault(handle)
    if control == nil: continue
    win.preparedModels[handle] = prepareModelAccept(control.editor, entity.value)

proc discardPrepared(win: Win32Backend) =
  win.preparedWork = fullWork
  win.discardContainerLayout()
  for control in win.workControls(livePublish): control.live.discardStage()
  for control in win.workControls(canvasOwner): control.canvas.discardPrepared()
  var staleOverlays = win.preparedOverlays
  win.preparedOverlays.setLen(0)
  var overlayFailure: ref CatchableError
  for handle in staleOverlays:
    # An accepted level keeps its windows; only levels that exist solely for the
    # rejected candidate are withdrawn here.
    if win.current.hasKey(handle): continue
    try: win.dropOverlayLevel(handle)
    except CatchableError as error:
      if overlayFailure == nil: overlayFailure = error
      else: overlayFailure.msg.add("; overlay rollback: " & error.msg)
  let first = win.releasePrepared()
  win.candidate.clear()
  win.preparedModels.clear()
  for handle in win.pendingFrames:
    let list = win.lists.getOrDefault(handle)
    if list != nil: list.discardPreparedFrame()
  win.pendingFrames.setLen(0)
  win.rollbackFrames.setLen(0)
  if first != nil:
    if overlayFailure != nil: first.msg.add("; overlay rollback: " & overlayFailure.msg)
    raise first
  if overlayFailure != nil: raise overlayFailure
  win.pruneFonts()

iterator navigationCandidates(win: Win32Backend, delta: bool,
    removed: HashSet[NodeHandle]): MountedEntity =
  if delta:
    for handle, entity in win.current:
      if handle notin win.candidate and handle notin removed: yield entity
  for handle, entity in win.candidate:
    if handle notin removed: yield entity

proc validateNavigation(win: Win32Backend, batch: UpdateBatch, removed: HashSet[NodeHandle]) =
  when defined(leafProtocolProbes): inc win.stats.navigationPreflights
  # Candidate checks run before any HWND is created. This transient count table
  # is preparation work; accepted publication only copies scalar metadata.
  var visible, scrolling: bool
  win.preparedVisibleBranch.clear()
  var children: Table[NodeHandle, int]
  for entity in win.navigationCandidates(batch.isDelta, removed):
    if entity.kind in {NodeKind.checkbox,NodeKind.toggle}:
      let d=entity.props.decoration
      if d.fontSize.isSome or d.weight.isSome:
        let sidecar=entity.row.isSome or entity.list.isSome or entity.navigation.isSome or
          entity.canvas.isSome or entity.overlay.isSome or entity.select.isSome or entity.popover.isSome
        let caps=win.protocol.capabilities
        if (d.fontSize.isSome and not supportsFont(caps,dfFontSize,entity.props,some(entity.kind),sidecar)) or
            (d.weight.isSome and not supportsFont(caps,dfWeight,entity.props,some(entity.kind),sidecar)):
          fail("Win32 caption font requires an ordinary two-state checkbox: " & entity.nodeId)
    if entity.kind in {NodeKind.row, NodeKind.column} and entity.props.decoration.color.isSome:
      fail("Win32 containers do not support foreground color")
    if entity.kind in {NodeKind.row, NodeKind.column} and entity.props.decoration.background.isSome:
      if entity.props.decoration.background.get.a != 255: fail("Win32 container fill must be opaque")
      var current = entity
      for depth in 0..MaxDepth:
        if not current.plainPageContainer(true): fail("Win32 background outside ordinary page: " & entity.nodeId)
        if current.parent == NoHandle: break
        if depth == MaxDepth or current.parent in removed: fail("invalid container fill ancestry")
        current = if current.parent in win.candidate: win.candidate[current.parent]
          elif batch.isDelta: win.current.getOrDefault(current.parent)
          else: default(MountedEntity)
        if current.handle == NoHandle: fail("missing container fill ancestor")
    if entity.props.layout.visibleOverflow: visible = true
    if entity.props.layout.scrollOverflow: scrolling = true
    let canvasReason = canvasMetadataReason(entity.kind, entity.canvas)
    if canvasReason.len != 0: fail(canvasReason)
    if (entity.kind == NodeKind.navigation) != entity.navigation.isSome or
        (entity.props.control.hasBack and entity.kind != NodeKind.navigation):
      fail("Win32 navigation metadata does not match its kind")
    if entity.navigation.isSome:
      let reason = entity.navigation.get.invalidReason(MaxNodes)
      if reason.len != 0: fail(reason)
      children[entity.handle] = 0
  if visible or scrolling:
    var nodes: Table[NodeHandle, MountedEntity]
    for entity in win.navigationCandidates(batch.isDelta, removed): nodes[entity.handle] = entity
    win.preparedVisibleBranch = overflowMembers(nodes, true)
    if visible and win.calls.unionRegion == nil: fail("visible overflow requires native region union")
    for h in win.preparedVisibleBranch:
      let existing = win.controls.getOrDefault(h)
      if existing == nil: continue # a create will select its parent in makeControl
      let parent = nodes[h].parent
      let expected = if parent == NoHandle: win.host.windowHandle else: win.controlWindowOf(parent)
      if expected == nil or existing.parentWindow != expected:
        fail("page overflow requires matching logical and native parents: " & nodes[h].nodeId)
  if win.visibleBranch.len != 0 or visible or scrolling:
    for op in batch.ops:
      if op.kind == opMove and op.handle in win.current and win.current[op.handle].parent != op.parent and
          (op.handle in win.visibleBranch or op.handle in win.preparedVisibleBranch):
        fail("moving a page overflow subtree across HWND parents requires a new key")
  if children.len == 0: return
  for entity in win.navigationCandidates(batch.isDelta, removed):
    children.withValue(entity.parent, count): inc count[]
  for count in children.values:
    if count != 1: fail("Win32 navigation requires one active page")

proc preflightScrollGeometry(win: Win32Backend,
    entities: Table[NodeHandle, MountedEntity]) =
  var hasScroll = false
  for entity in entities.values:
    if entity.isScrollRole(UiRole.scrollArea): hasScroll = true
  if not hasScroll: return
  let domain = withoutScrollBodies(entities)
  let outer = withoutPopoverBodies(domain)
  let dpi = max(96, int(win.calls.dpi(win.host.windowHandle)))
  let bar = overlayBarThickness(dpi)
  var scope = initLayoutScope(entities,
    proc(entity: MountedEntity, size: DipSize): DipSize = win.measureControl(entity, size))
  proc validate(boxes: seq[LayoutBox]) =
    for box in boxes:
      let root = entities.getOrDefault(box.handle)
      if not root.isScrollRole(UiRole.scrollArea): continue
      let width = box.rect.width
      if width <= 0: fail("scroll area requires positive content width")
      for child in entities.values:
        if child.parent == root.handle and child.isScrollRole(UiRole.scrollAreaContent):
          let bodyHandle = child.handle
          let plan = planVerticalScroll(width, box.rect.height, bar, 0.0,
            proc(w: float64): tuple[width, height: float64] =
              let extent = scope.measureSubtree(bodyHandle, DipSize(width: w, height: 1_000_000))
              (extent.width, extent.height))
          if plan.contentOverflowsWidth: fail("scroll area content exceeds viewport width")
  var page = outer
  for handle, entity in outer:
    var node = entity
    var depth = 0
    while node.handle != NoHandle and depth <= MaxDepth:
      if node.overlay.isSome:
        page.del(handle)
        break
      node = outer.getOrDefault(node.parent)
      inc depth
  let context = win.host.context
  validate(layoutTree(page, DipSize(width: context.contentWidth, height: context.contentHeight),
    proc(entity: MountedEntity, size: DipSize): DipSize = win.measureControl(entity, size)))
  var outerScope = initLayoutScope(outer,
    proc(entity: MountedEntity, size: DipSize): DipSize = win.measureControl(entity, size))
  var panelScope = initLayoutScope(domain,
    proc(entity: MountedEntity, size: DipSize): DipSize = win.measureControl(entity, size))
  for handle, entity in outer:
    if entity.overlay.isSome:
      let width = entity.overlay.get.overlayWidth
      let size = outerScope.measureSubtree(handle, DipSize(width: width, height: 1_000_000))
      let rect = DipRect(width: width, height: size.height)
      validate(outerScope.layoutSubtree(handle, rect, rect))
  for handle, entity in domain:
    if entity.isScrollRole(UiRole.popoverContent):
      let parent = entities.getOrDefault(entity.parent)
      if parent.popover.isNone: continue
      let width = parent.popover.get.popoverWidth
      let size = panelScope.measureSubtree(handle, DipSize(width: width, height: 1_000_000))
      let rect = DipRect(width: width, height: size.height)
      validate(panelScope.layoutSubtree(handle, rect, rect))

proc passiveScrollableContent(entity: MountedEntity): bool =
  # Unknown/native composite roles stay recursive, even when currently
  # disabled, hidden, clipped, or lacking a callback.
  entity.kind in {NodeKind.column,NodeKind.row,NodeKind.text,NodeKind.separator} and
    (entity.props.standardUi.isNone or entity.props.standardUi.get.role in
      {UiRole.scrollAreaContent,UiRole.card,UiRole.cardHeader,UiRole.cardContent,
       UiRole.cardFooter,UiRole.cardTitle,UiRole.cardDescription,UiRole.label,
       UiRole.fieldDescription,UiRole.separator})

proc prepareStandardUi(win: Win32Backend, batch: UpdateBatch, removed: HashSet[NodeHandle]) =
  when defined(leafProtocolProbes): inc win.stats.standardUiPreflights
  win.preparedFields.clear()
  win.preparedPassiveScrolls.clear()
  win.preparedTheme=win.initialTheme
  # Legacy windows do not acquire a new full-tree pass. Their capabilities
  # already reject all required standard roles, including a theme root.
  if not win.initialTheme.hasRuntimeUiTheme:return
  var entities:Table[NodeHandle,MountedEntity]
  for entity in win.navigationCandidates(batch.isDelta,removed):entities[entity.handle]=entity
  var members: Table[NodeHandle, seq[MountedEntity]]
  for entity in entities.values:
    members.mgetOrPut(entity.parent, @[]).add(entity)
  proc passiveChildren(parent:NodeHandle):bool =
    for child in members.getOrDefault(parent):
      if not child.passiveScrollableContent or not passiveChildren(child.handle):return false
    true
  for entity in entities.values:
    let root = entity.isScrollRole(UiRole.scrollArea)
    let body = entity.isScrollRole(UiRole.scrollAreaContent)
    if entity.handle in win.current and
        (root != win.current[entity.handle].isScrollRole(UiRole.scrollArea) or
         body != win.current[entity.handle].isScrollRole(UiRole.scrollAreaContent) or
         entity.isGalleryScrollable != win.current[entity.handle].isGalleryScrollable):
      fail("changing a scroll role requires a new key")
    if entity.handle in win.current and win.current[entity.handle].parent != entity.parent:
      let previous = win.controls.getOrDefault(entity.handle)
      if previous != nil and win.scrollOwner(previous) != nil:
        fail("moving a scroll content control across native parents requires a new key")
    var inScroll = root
    var ancestor = entity.parent
    var depth = 0
    while ancestor != NoHandle and depth <= MaxDepth:
      let parent = entities.getOrDefault(ancestor)
      if parent.isScrollRole(UiRole.scrollArea): inScroll = true
      if root and (parent.kind == NodeKind.virtualList or parent.row.isSome):
        fail("scroll areas inside virtualized rows are not supported")
      if (entity.document.isSome or entity.uiRoleIs(UiRole.galleryDocumentGutter)) and
          (parent.kind==NodeKind.virtualList or parent.row.isSome):
        fail("native documents inside recyclable rows are not supported")
      ancestor = parent.parent
      inc depth
    if inScroll:
      if entity.overlay.isSome or entity.popover.isSome or entity.select.isSome or
          entity.kind == NodeKind.virtualList or entity.row.isSome:
        fail("overlay, popup and virtualized domains inside scroll content are not supported")
      if entity.handle in win.current and win.current[entity.handle].parent != entity.parent:
        fail("moving a scroll content control across native parents requires a new key")
    if root or body:
      if entity.kind != NodeKind.column: fail("scroll area roles require columns")
      if root:
        if entity.props.layout.height.isNone or entity.props.layout.height.get.kind != dkFixed:
          fail("scroll area requires fixed height")
        let reason = scrollAreaHeightReason(entity.props.layout.height.get.value)
        if reason.len != 0: fail(reason)
        let children = members.getOrDefault(entity.handle)
        if children.len != 1 or not children[0].isScrollRole(UiRole.scrollAreaContent):
          fail("scroll area requires exactly one content child")
        if entity.isGalleryScrollable and passiveChildren(entity.handle):
          win.preparedPassiveScrolls.incl(entity.handle)
        let toolbarCount=entity.props.standardUi.get.toolbarCount
        if entity.props.standardUi.get.messageTail.isSome:
          let rows=members.getOrDefault(children[0].handle)
          if toolbarCount>0 or rows.len notin 1..MaxMessages:
            fail("invalid message scroll content size")
          var messageIds:HashSet[string]
          for row in rows:
            if not row.uiRoleIs(UiRole.galleryMessage):
              if rows.len!=1 or row.kind!=NodeKind.text:fail("message scroll requires keyed message rows")
            else:
              let id=row.props.standardUi.get.messageId
              if id in messageIds:fail("duplicate message row ID")
              messageIds.incl(id)
        if toolbarCount>0:
          let body=members.getOrDefault(children[0].handle)
          if body.len!=1 or not body[0].uiRoleIs(UiRole.galleryToolbar):
            fail("Toolbar viewport requires exactly one toolbar row")
          let actions=members.getOrDefault(body[0].handle)
          if actions.len!=toolbarCount or actions.anyIt(it.kind notin {NodeKind.button,NodeKind.checkbox}):
            fail("Toolbar viewport requires matching action count")
        var ancestor = entity.parent
        var depth = 0
        while ancestor != NoHandle and depth <= MaxDepth:
          let parent = entities.getOrDefault(ancestor)
          if parent.isScrollRole(UiRole.scrollArea): fail("nested scroll areas are not supported")
          ancestor = parent.parent
          inc depth
      else:
        if not entities.getOrDefault(entity.parent).isScrollRole(UiRole.scrollArea):
          fail("scroll area content requires its viewport parent")
        if members.getOrDefault(entity.handle).len == 0:
          fail("scroll area requires non-empty content")
  for entity in entities.values:
    if entity.carouselButton.isSome:
      var parent=entities.getOrDefault(entity.parent)
      for _ in 0..<MaxDepth:
        if parent.handle==NoHandle or parent.carouselInfo.isSome:break
        parent=entities.getOrDefault(parent.parent)
      if parent.carouselInfo.isNone:fail("carousel button requires its owner")
      let button=entity.carouselButton.get
      let available=carouselIntent(parent.carouselInfo.get,button.action,button.target).fromId!=""
      if available!=entity.props.control.enabled.get(true):
        fail("carousel button does not match the accepted owner state")
  for entity in entities.values:
    if not entity.uiRoleIs(UiRole.galleryDocumentGutter):continue
    let parent=entities.getOrDefault(entity.parent)
    if entity.parent==NoHandle or parent.kind!=NodeKind.row:
      fail("RichEdit gutter requires its editor row")
    var partners=0
    for child in members.getOrDefault(parent.handle):
      if child.document.isSome and child.document.get.mode==DocumentMode.editor:inc partners
    if partners!=1:fail("RichEdit gutter requires one editor sibling")
  win.preflightScrollGeometry(entities)
  # Validate both against the whole candidate before any HWND creation.
  # GroupBox cannot morph to/from a STATIC at a stable row identity. Reject
  # before native effects; callers change the group's key for that transition.
  var groups: Table[NodeHandle, seq[MountedEntity]]
  for entity in entities.values:
    let grouped = entity.props.standardUi.isSome and entity.props.standardUi.get.role in UiGroupRoles
    if entity.uiRoleIs(UiRole.galleryData) and (entity.parent==NoHandle or
        entities.getOrDefault(entity.parent).kind notin {NodeKind.row,NodeKind.column,NodeKind.navigation}):
      fail("native Gallery data requires a containing window")
    if entity.handle in win.controls:
      let previous = win.controls[entity.handle].entity.props.standardUi
      let wasGrouped = previous.isSome and previous.get.role in UiGroupRoles
      if grouped != wasGrouped: fail("changing a button group role requires a new key")
      let wasMessageScroll=previous.isSome and previous.get.messageTail.isSome
      let messageScroll=entity.props.standardUi.isSome and entity.props.standardUi.get.messageTail.isSome
      if wasMessageScroll!=messageScroll:fail("changing message scroll mode requires a new key")
      let prior=win.controls[entity.handle].entity
      if entity.uiRoleIs(UiRole.galleryData) and prior.uiRoleIs(UiRole.galleryData) and
          entity.props.standardUi.get.data.get.kind!=prior.props.standardUi.get.data.get.kind:
        fail("changing native Gallery data class requires a new key")
      for role in [UiRole.galleryTabStrip,UiRole.galleryDivider,UiRole.galleryWorkspaceDivider,UiRole.galleryDisclosureTrigger,UiRole.galleryData]:
        if entity.uiRoleIs(role)!=prior.uiRoleIs(role):fail("changing native Gallery class requires a new key")
      if entity.document.isSome!=prior.document.isSome or
          (entity.document.isSome and entity.document.get.mode!=prior.document.get.mode):
        fail("changing RichEdit mode/class requires a new key")
      if entity.sliderProps.isSome!=prior.sliderProps.isSome:
        fail("changing the Slider native class requires a new key")
      let live = entity.props.standardUi.isSome and entity.props.standardUi.get.role in UiLiveRoles
      let wasLive = previous.isSome and previous.get.role in UiLiveRoles
      if live != wasLive: fail("changing a live status role requires a new key")
    if grouped and entity.props.standardUi.get.role == UiRole.buttonGroup:
      if entity.kind != NodeKind.row or entity.props.layout.gap.get(0) != 0 or
          entity.props.layout.effectivePaddingX() != 0 or
          entity.props.layout.effectivePaddingY() != 0:
        fail("button group requires a horizontal zero-gap row")
      groups[entity.handle] = @[]
  for entity in entities.values:
    if entity.parent in groups: groups[entity.parent].add(entity)
  for children in groups.values:
    if children.len == 0: fail("button group requires buttons")
    var size = UiSize.normal
    for i, child in children:
      if child.kind != NodeKind.button or child.props.standardUi.isNone or
          child.props.standardUi.get.role != UiRole.button:
        fail("button group only supports direct standard buttons")
      if i == 0: size = child.props.standardUi.get.size
      elif child.props.standardUi.get.size != size:
        fail("button group requires equal button sizes")
  var speechParts:Table[NodeHandle,set[SpeechAction]]
  var speechStatus:CountTable[NodeHandle]
  for entity in entities.values:
    let action=entity.speechAction
    if action.isSome:
      let owner=entities.getOrDefault(entities.getOrDefault(entity.parent).parent)
      if owner.speechConfig.isNone or action.get in speechParts.getOrDefault(owner.handle):
        fail("Speech action must be unique under its native owner")
      speechParts.mgetOrPut(owner.handle,{}).incl(action.get)
    if entity.uiRoleIs(UiRole.gallerySpeechStatus):
      if entities.getOrDefault(entity.parent).speechConfig.isNone:fail("Speech status requires its owner")
      speechStatus.inc(entity.parent)
  for entity in entities.values:
    if entity.speechConfig.isSome and (speechParts.getOrDefault(entity.handle)!={low(SpeechAction)..high(SpeechAction)} or
        speechStatus.getOrDefault(entity.handle)!=1):fail("Speech requires each action and exactly one status")
  for entity in entities.values:
    let piece=entity.workspacePiece
    if piece.isSome and entities.getOrDefault(entity.parent).workspaceMeta.isNone:
      fail("workspace chrome and panel bodies must be direct children of their owner")
    let spec=entity.workspaceMeta
    if spec.isNone:continue
    let meta=spec.get
    var parts:HashSet[(WorkspacePart,string,int)]
    var staticNodes=0
    proc account(node:MountedEntity,depth:int) =
      if node.row.isSome:return # Virtualized content has its own viewport budget.
      inc staticNodes
      if staticNodes>MaxWorkspaceContentNodes or depth>MaxWorkspaceContentDepth:
        fail("workspace static mounting budget exceeded")
      for child in members.getOrDefault(node.handle):account(child,depth+1)
    proc take(part:WorkspacePart,id="",index=0) =
      if (part,id,index) notin parts:fail("workspace is missing a typed part")
      parts.excl((part,id,index))
    for e in members.getOrDefault(entity.handle):
      let item=e.workspacePiece
      if item.isNone:fail("workspace has an untyped direct child")
      let p=item.get
      let identity=(p.part,p.id,p.split)
      if identity in parts:fail("duplicate native workspace piece")
      parts.incl(identity)
      if p.part==WorkspacePart.body:
        let contents=members.getOrDefault(e.handle)
        if contents.len!=1:fail("workspace body owns exactly one persistent content root")
        account(contents[0],1)
      if p.part==WorkspacePart.divider:
        if p.split notin 0..<meta.layout.dock.len or meta.layout.dock[p.split].kind==DockKind.group or
            e.props.standardUi.get.workspaceRatio!=meta.layout.dock[p.split].ratio or
            e.props.control.enabled.get(true)==(meta.disabled or splitLocked(meta.layout,meta.panels,p.split)):
          fail("workspace divider disagrees with its accepted branch")
    take(WorkspacePart.status)
    for panel in meta.panels:
      take(WorkspacePart.tab,panel.id)
      take(WorkspacePart.body,panel.id)
      take(WorkspacePart.commands,panel.id)
      if meta.layout.kind==WorkspaceKind.grid:take(WorkspacePart.stretch,panel.id)
    for i,n in meta.layout.dock:
      if n.kind!=DockKind.group:take(WorkspacePart.divider,index=i)
    if parts.len!=0:fail("workspace has undeclared chrome")
  for entity in entities.values:
    if entity.props.standardUi.isNone:continue
    let role=entity.props.standardUi.get.role
    if role==UiRole.inputGroup:
      if entity.kind!=NodeKind.row or entity.props.layout.gap.get(0)!=0 or
          entity.props.layout.effectivePaddingX()!=1 or entity.props.layout.effectivePaddingY()!=1:
        fail("input group requires horizontal inset layout")
      var editors=0;var addons=0
      for child in members.getOrDefault(entity.handle):
        if child.props.standardUi.isNone:fail("input group requires typed children")
        case child.props.standardUi.get.role
        of UiRole.input:
          if child.kind!=NodeKind.input or child.props.control.multiline.get(false):fail("input group requires single-line EDIT")
          inc editors
        of UiRole.inputGroupAddon:inc addons
        else:fail("unsupported input group child")
      if editors!=1 or addons>2:fail("input group requires one input and at most two text addons")
    elif role in {UiRole.inputGroupAddon,UiRole.inputGroupText}:
      if entity.parent notin entities:fail("input addon requires its group")
      let parent=entities[entity.parent].props.standardUi
      let expected=if role==UiRole.inputGroupAddon:UiRole.inputGroup else:UiRole.inputGroupAddon
      if parent.isNone or parent.get.role!=expected:fail("input addon has an invalid parent")
      if role==UiRole.inputGroupAddon:
        var texts=0
        for child in members.getOrDefault(entity.handle):
          if child.props.standardUi.isSome and child.props.standardUi.get.role==UiRole.inputGroupText:inc texts
          elif child.kind!=NodeKind.column or members.getOrDefault(child.handle).len!=0 or child.props.standardUi.isSome:
            fail("input addon supports text and layout spacers only")
        if texts!=1:fail("input addon requires exactly one text")
  # Radio groups are real stock radio buttons with one accepted value. The
  # accepted value is validated here as well: a caller that renders an option
  # list which no longer contains the accepted value is refused instead of
  # silently showing the first option.
  # Stable native identity and role changes. This pre-pass compares the
  # *accepted* old role with the candidate new role for every live entity before
  # any native effect. A radio role on either side with any change (including
  # to/from "no standard role" and across node kinds) is refused outright: the
  # HWND keeps the button type and static class it was created with, so patching
  # the metadata would silently leave behaviour behind the declared role.
  for entity in entities.values:
    if entity.handle notin win.controls: continue
    let accepted = win.controls[entity.handle].entity.props
    if accepted.control.checkState.isSome != entity.props.control.checkState.isSome:
      fail("changing checkbox state arity requires a new key")
    let previous = accepted.standardUi
    let candidate = entity.props.standardUi
    let oldRole = if previous.isSome: some(previous.get.role) else: none(UiRole)
    let newRole = if candidate.isSome: some(candidate.get.role) else: none(UiRole)
    if oldRole == newRole: continue
    if (oldRole.isSome and oldRole.get in {UiRole.radioGroup, UiRole.radioGroupItem}) or
        (newRole.isSome and newRole.get in {UiRole.radioGroup, UiRole.radioGroupItem}):
      fail("changing a radio role requires a new key")
  for entity in entities.values:
    if entity.props.standardUi.isNone: continue
    let role = entity.props.standardUi.get.role
    if role notin {UiRole.radioGroup, UiRole.radioGroupItem}: continue
    if role == UiRole.radioGroup:
      if entity.kind notin {NodeKind.column,NodeKind.row}:fail("invalid radio group layout")
      if entity.kind==NodeKind.row and not win.preparedTheme.hasRuntimeUiTheme:
        fail("horizontal radio group requires a modern theme")
      var states: seq[RadioItem]
      for child in members.getOrDefault(entity.handle):
        if child.kind != NodeKind.checkbox or not isRadioItemRole(child):
          fail("radio group only supports direct radio options")
        if child.props.standardUi.get.ratingMark!=RatingMark.none and entity.kind!=NodeKind.row:
          fail("Rating stars require a horizontal radio group")
        states.add(radioState(child))
      let reason = radioSelectionReason(states, entity.props.control.radioValue.get(""))
      if reason.len != 0: fail(reason)
    else:
      if entity.kind != NodeKind.checkbox: fail("radio option must be a check control")
      if entity.parent == NoHandle or entity.parent notin entities:
        fail("radio option requires its radio group")
      let group = entities[entity.parent]
      if not isRadioGroupRole(group): fail("radio option requires its radio group")
      let accepted = group.props.control.radioValue.get("")
      let optionValue = entity.props.control.radioValue.get("")
      if accepted.len != 0 and optionValue != accepted and
          entity.props.control.checked.get(false):
        fail("radio option cannot be accepted outside its group")
  win.preparedTheme=resolveTheme(entities,win.initialTheme)
  win.preparedFields=resolveFields(entities)
  if win.preparedTheme.hasRuntimeUiTheme:
    for entity in entities.values:
      if entity.select.isSome and entity.select.get.editable:
        var edits,triggers:int
        for child in members.getOrDefault(entity.handle):
          let ui=child.props.standardUi
          if ui.isSome and ui.get.editKeys==StructuredKeys.search:inc edits
          if ui.isSome and ui.get.role==UiRole.selectTrigger:inc triggers
        if edits!=1 or triggers!=1:fail("editable Select requires one direct EDIT and one toggle")
        let old=win.current.getOrDefault(entity.handle).select
        if old.isSome and not old.get.editable:fail("changing to editable Select requires a new key")
      elif entity.select.isSome:
        let old=win.current.getOrDefault(entity.handle).select
        if old.isSome and old.get.editable:fail("changing from editable Select requires a new key")
      if entity.props.standardUi.isSome and entity.props.standardUi.get.role in
          {UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.galleryTabStrip,UiRole.galleryTabPanel,
           UiRole.scrollArea,UiRole.galleryStepperRail,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel} and
          entity.label.len>0:
        win.preparedFields[entity.handle]=FieldAssociation(name:entity.label)
      if entity.uiRoleIs(UiRole.galleryDisclosure):
        var children=members.getOrDefault(entity.handle)
        children.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
        if children.len notin 1..2 or not children[0].uiRoleIs(UiRole.galleryDisclosureTrigger) or
            children[0].props.control.checked.get(false)!=(children.len==2):
          fail("disclosure must mount content only while expanded")
      if entity.uiRoleIs(UiRole.gallerySplit):
        var children=members.getOrDefault(entity.handle)
        children.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
        if entity.props.layout.gap.get(0.0)!=0 or
            entity.props.layout.effectivePaddingX()!=0 or entity.props.layout.effectivePaddingY()!=0 or
            children.len!=3 or not children[1].uiRoleIs(UiRole.galleryDivider) or
            children[1].props.standardUi.get.split!=entity.props.standardUi.get.split:
          fail("Resizable requires its two panes and matching divider")
      if entity.uiRoleIs(UiRole.galleryDivider) and
          not entities.getOrDefault(entity.parent).uiRoleIs(UiRole.gallerySplit):
        fail("divider requires its split parent")
      if entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.galleryTooltip:
        win.preparedFields[entity.handle]=FieldAssociation(name:entity.label,help:entity.props.standardUi.get.tooltip)
      if entity.props.standardUi.isSome and entity.props.standardUi.get.calendarDay.len!=0:
        let parent=entities.getOrDefault(entity.parent)
        let root=entities.getOrDefault(parent.parent)
        if root.props.standardUi.isNone or root.props.standardUi.get.role!=UiRole.galleryCalendar:
          fail("Calendar day must be a child of a Calendar week")
        let date=entity.props.control.placeholder.get("")
        if date.len!=0:win.preparedFields[entity.handle]=FieldAssociation(name:date)

proc applyTheme(win: Win32Backend) =
  if win.theme == win.preparedTheme:return
  win.theme=win.preparedTheme
  win.host.setNativeThemeInternal(win.theme)
  for control in win.controls.values:
    win.refreshDataColors(control)
    if (GetWindowLongW(control.window, GWL_STYLE) and int32(WS_VSCROLL)) != 0:
      # A scroll area viewport, virtual list, multiline EDIT or document owns a
      # real scrollbar: it follows the new darkness without recreating a HWND.
      syncScrollbarTheme(win.theme, control.window)
    if control.entity.document.isSome:win.syncDocument(control,control.entity)

proc applyFields(win:Win32Backend) =
  if not win.theme.hasRuntimeUiTheme:return
  var fields:Table[HWND,FieldAssociation]
  for handle,association in win.preparedFields:
    # A failed prepare may have released a level whose field handles are still
    # listed; retarget only controls that really exist in the accepted view.
    let control = win.controls.getOrDefault(handle)
    if control == nil: continue
    fields[control.window]=association
  win.annotations.retain(fields)
  for window,field in fields:win.annotations.annotate(window,field)

proc updateCandidate(entity: var MountedEntity, op: UpdateOp) =
  discard checkedWide(op.props.control.label.get(""))
  discard checkedWide(op.props.control.value.get(""))
  if entity.kind == NodeKind.input and
      entity.props.control.multiline.get(false) != op.props.control.multiline.get(false):
    fail("changing input multiline mode requires a new key")
  entity.surfaceBoundary = op.surfaceBoundary
  entity.props = op.props
  entity.list = op.list
  entity.row = op.row
  entity.navigation = op.navigation
  entity.canvas = op.canvas
  entity.overlay = op.overlay
  entity.select = op.select
  entity.popover = op.popover

proc prepare(win: Win32Backend, batch: UpdateBatch) =
  win.checkLive()
  win.preparedCanvas = false
  if win.prepared.len != 0: win.discardPrepared()
  win.preparedWork = fullWork
  # Never elide pending geometry, restoration or a drag lease ending at commit.
  let clean = batch.isDelta and win.current.len > 0 and
    not (win.restoring or win.dirty or win.fontDirty or win.listDirty or
         win.overlayDirty or win.overlayPublishPending or win.hasStagedContainers) and
    win.workspaceDrag == nil and win.pendingFrames.len == 0 and win.pendingError == nil
  # Rollback pin: established only for a new attempt. During the recovery path
  # the persistent vector is preserved across teardown and the recovery
  # prepare/apply, so the old frames survive the old host.
  if not win.restoring:
    win.rollbackContainers = (win.containerViewport, win.containerFrames)
    win.messageRollback.clear()
    for handle,scroll in win.scrolls:
      if scroll.messages.valid:
        var receipt=scroll.messages
        receipt.offset=scroll.offset
        receipt.range=scroll.range
        win.messageRollback[handle]=receipt
    win.rollbackFrames.setLen(0)
    win.pendingFrames.setLen(0)
    for handle, list in win.lists:
      if list.acceptedFrame != nil:
        win.rollbackFrames.add((handle, list.acceptedFrame.sourceGeneration,
          list.acceptedFrame, list.desiredOffset, list.intentGeneration))
  # A later participant can still reject after apply, even for an empty delta.
  # Keep the ordinary rollback pins until accept settles the transaction.
  if clean and batch.revisionOnly:
    win.preparedWork = revisionWork
    reset(win.preparedModels)
    return
  if batch.isDelta:
    reset(win.candidate)
    if win.measurement==nil:
      win.measurement=win.newMeasurement()
    inc win.depth
    defer:dec win.depth
    # Pass 1: the complete candidate entity view (a reused row needs its whole
    # subtree before any window is created). Entities removed by this batch are
    # recorded so the overlay preflight can exclude them.
    var removedHandles: HashSet[NodeHandle]
    for op in batch.ops:
      case op.kind
      of opCreate:
        if op.handle in win.current:fail("duplicate native handle")
        win.candidate[op.handle]=MountedEntity(handle:op.handle,parent:op.parent,
          index:op.index,nodeId:op.nodeId,kind:op.nodeKind,props:op.props,surfaceBoundary:op.surfaceBoundary,
          list:op.list,row:op.row,navigation:op.navigation,canvas:op.canvas,
          overlay:op.overlay,select:op.select,popover:op.popover)
      of opUpdate,opMove:
        if op.handle notin win.current:fail("unknown native handle")
        var entity=win.candidate.getOrDefault(op.handle,win.current.getOrDefault(op.handle))
        if op.kind==opUpdate:
          entity.updateCandidate(op)
        else:
          entity.parent=op.parent;entity.index=op.index
          if op.row.isSome:entity.row=op.row
        win.candidate[op.handle]=entity
      of opRemove:
        if op.handle notin win.current:fail("unknown native handle")
        removedHandles.incl(op.handle)
    if clean and win.theme.hasRuntimeUiTheme and win.retiring.len == 0 and
        batch.visualOnlyDelta(win.current, win.candidate):
      win.prepareModels()
      win.preparedWork = visualWork
      return
    # Pass 2: create windows; a direct row root first tries to reuse a parked
    # subtree with the same structural signature.
    win.validateNavigation(batch, removedHandles)
    win.prepareStandardUi(batch, removedHandles)
    for op in batch.ops:
      if op.kind != opCreate: continue
      let entity=win.candidate[op.handle]
      var reuse=false
      if entity.row.isSome:
        let signature=win.rowSignature(win.candidate,op.handle)
        let owner=entity.row.get.listHandle.raw
        # Claim one reusable group; the phase change is scalar and the group is
        # the single owner while it is re-keyed.
        let claimed = win.resources.takeParked(owner, signature)
        if claimed != nil:
          win.borrowGroup = claimed
          reuse = win.attachParkedRow(op.handle)
          if not reuse: win.borrowGroup = nil
      if not reuse: discard win.makeControl(entity)
    win.prepareCanvases()
    win.prepareModels()
    win.prepareOverlays(removedHandles)
    return
  win.candidate = win.current
  if win.measurement == nil:
    win.measurement = win.newMeasurement()
  inc win.depth
  defer: dec win.depth
  for op in batch.ops:
    case op.kind
    of opCreate, opMove:
      if op.kind == opMove:
        if op.handle notin win.candidate: fail("move of absent native control")
        let old = win.candidate[op.handle]
        for handle, entity in win.candidate.mpairs:
          if entity.parent == old.parent and entity.index > old.index: dec entity.index
      elif op.handle in win.candidate: fail("duplicate native handle")
      for handle, entity in win.candidate.mpairs:
        if entity.parent == op.parent and entity.index >= op.index: inc entity.index
      if op.kind == opCreate:
        let entity = MountedEntity(handle: op.handle, parent: op.parent, index: op.index,
          kind: op.nodeKind, nodeId: op.nodeId, props: op.props, surfaceBoundary: op.surfaceBoundary, list: op.list,
          row: op.row, navigation: op.navigation, canvas: op.canvas,
          overlay: op.overlay, select: op.select, popover: op.popover)
        win.candidate[op.handle] = entity
      else:
        win.candidate[op.handle].parent = op.parent
        win.candidate[op.handle].index = op.index
    of opUpdate:
      if op.handle notin win.candidate: fail("update of absent native control")
      win.candidate[op.handle].updateCandidate(op)
    of opRemove:
      when defined(leafProtocolProbes):
        echo "REMOVE op handle=", uint64(op.handle), " inCandidate=",
          win.candidate.hasKey(op.handle), " inCurrent=", win.current.hasKey(op.handle)
      if op.handle notin win.candidate: fail("remove of absent native control")
      let old = win.candidate[op.handle]
      win.candidate.del(op.handle)
      for handle, entity in win.candidate.mpairs:
        if entity.parent == old.parent and entity.index > old.index: dec entity.index
  if win.candidate.len > MaxNodes: fail("native entity budget exceeded")
  let removed = default(HashSet[NodeHandle])
  win.validateNavigation(batch, removed)
  win.prepareStandardUi(batch, removed)
  for op in batch.ops:
    if op.kind == opCreate: discard win.makeControl(win.candidate[op.handle])
  win.prepareCanvases()
  win.prepareModels()
  win.prepareOverlays()
proc updateScrollableTab(win:Win32Backend,w:HWND,passive:bool) =
  const controlParent=0x00010000'i32
  for (index,flag,on) in [(-20'i32,controlParent,not passive),(GWL_STYLE,int32(WS_TABSTOP),passive)]:
    let current=GetWindowLongW(w,index)
    let desired=if on:current or flag else:current and not flag
    if desired!=current:
      setLastError(0)
      if win.calls.setWindowData(w,index,int(desired))==0 and lastError()!=0:
        nativeError("SetWindowLongPtrW Scrollable Tab traversal")

proc applyScrollableTabs(win:Win32Backend) =
  win.deferredScrollableTabs.clear()
  for handle in win.scrolls.keys:
    let control=win.controls.getOrDefault(handle)
    if control==nil or not control.entity.isGalleryScrollable:continue
    let passive=handle in win.preparedPassiveScrolls
    if passive and IsChild(control.window,GetFocus())!=0:
      win.deferredScrollableTabs.incl(handle)
    else:
      win.updateScrollableTab(control.window,passive)

proc settleScrollableTabs(win:Win32Backend) =
  if win.deferredScrollableTabs.len==0:return
  for handle in toSeq(win.deferredScrollableTabs):
    let control=win.controls.getOrDefault(handle)
    if control==nil:
      win.deferredScrollableTabs.excl(handle)
    elif IsChild(control.window,GetFocus())==0:
      win.updateScrollableTab(control.window,true)
      win.deferredScrollableTabs.excl(handle)

proc apply(win: Win32Backend, batch: UpdateBatch) =
  win.checkLive()
  let work = win.preparedWork
  win.preparedWork = fullWork
  if work == revisionWork:
    when defined(leafProtocolProbes): inc win.stats.revisionOnlyBatches
    return
  inc win.depth
  defer: dec win.depth
  if work == visualWork:
    # No full preflight ran. Keep accepted branches, theme, fields, scrolling
    # and modal geometry intact, including after a discarded full candidate.
    for op in batch.ops:
      let control = win.controls.getOrDefault(op.handle)
      if control == nil or control.window == nil: fail("missing animated native control")
      inc control.setterDepth
      defer: dec control.setterDepth
      win.setStandardPaint(control, win.candidate[op.handle].props.standardUi, true)
    win.reportError()
    for handle, entity in win.candidate:
      win.controls[handle].entity = entity
      win.current[handle] = entity
    reset(win.candidate)
    return
  var needsLayout = win.dirty or win.fontDirty
  for op in batch.ops:
    if op.kind != opUpdate:
      needsLayout = true
    elif win.current.hasKey(op.handle) and
        layoutAffected(win.current[op.handle], win.candidate[op.handle]):
      needsLayout = true
  if win.workspaceDrag!=nil:win.cancelWorkspace(true)
  if win.hasWorkspace:
    var stale:HashSet[NodeHandle]
    for op in batch.ops:
      if op.kind==opUpdate:continue
      var item=win.current.getOrDefault(op.handle,win.candidate.getOrDefault(op.handle))
      for _ in 0..<MaxDepth:
        if item.handle==NoHandle:break
        if item.workspaceMeta.isSome:stale.incl(item.handle)
        item=win.current.getOrDefault(item.parent,win.candidate.getOrDefault(item.parent))
    for handle in stale:
      let root=win.controls.getOrDefault(handle)
      if root!=nil:win.renewBinding(root)
  win.applyTheme()
  let focusBefore=GetFocus()
  var returnGallery=NoHandle
  var questionnaire=NoHandle
  var focusCarousel=NoHandle
  if focusBefore!=nil:
    for op in batch.ops:
      let control=win.controls.getOrDefault(op.handle)
      if control==nil or control.window!=focusBefore:continue
      if op.kind==opRemove:
        win.rememberToastFocus(control)
        if control.entity.uiRoleIs(UiRole.galleryCommandItem):
          win.commandFallbackFocus=win.commandGroup(control.handle)
        returnGallery=win.galleryReturnTarget(control.handle)
        questionnaire=win.galleryAncestor(control.handle,UiRole.galleryQuestionnaire)
        focusCarousel=win.galleryAncestor(control.handle,UiRole.galleryCarousel)
        break
      if op.kind==opUpdate and control.entity.carouselButton.isSome and
          not op.props.control.enabled.get(true):
        focusCarousel=win.galleryAncestor(control.handle,UiRole.galleryCarousel)
        break
  for op in batch.ops:
    case op.kind
    of opCreate:
      let control = win.prepared[op.handle]
      win.installLiveControl(control)
      win.prepared.del(op.handle)
      # The creation entity already owns its caption/EDIT value; only stock
      # Trackbar and Tab have range/item state not installed by CreateWindowEx.
      win.properties(control, win.candidate[op.handle], installing=true)
    of opUpdate: win.properties(win.controls[op.handle], win.candidate[op.handle])
    of opRemove:
      let control = win.controls.getOrDefault(op.handle)
      when defined(leafProtocolProbes):
        echo "REMOVE control handle=", uint64(op.handle), " nil=", control == nil
      if control == nil: fail("remove of absent native control")
      if control.viewport:
        let first = win.releaseControlTree(control)
        if first != nil: raise first
      else:
        let root = win.rowRootOf(op.handle)
        if root == NoHandle:
          let first = win.releaseControlTree(control)
          if first != nil: raise first
        elif root == op.handle:
          # The root stays owned by `controls` until parkRow detaches the whole
          # subtree; deleting it first would make the claim look up nothing.
          if not win.parkRow(op.handle): win.destroyRowSubtree(op.handle)
        else:
          win.shedRow(op.handle)
    of opMove: discard
  # USER32 can move focus to a sibling while destroying the focused HWND.
  # Only reclaim that specific automatic successor, not later user focus.
  if win.calendarFocus!=NoHandle and focusBefore!=nil and
      focusBefore==win.calendarFocusSource and
      (IsWindow(focusBefore)==0 or IsWindowEnabled(focusBefore)==0):
    win.calendarFocusSource=GetFocus()
  let removedFocusedToast=focusBefore!=nil and win.notificationSource==focusBefore and
    win.notificationFocus.len!=0 and IsWindow(focusBefore)==0
  if removedFocusedToast:
    win.notificationFocusAfterRemoval=GetFocus()
  if win.commandFallbackFocus!=NoHandle and focusBefore!=nil:
    win.commandFocusAfterRemoval=GetFocus()
  if returnGallery!=NoHandle and returnGallery in win.controls:
    win.galleryReturnFocus=returnGallery
    win.galleryFocusAfterHide=GetFocus()
  if questionnaire!=NoHandle and questionnaire in win.controls:
    win.questionFocus=(questionnaire,GetFocus())
  if focusCarousel!=NoHandle and focusCarousel in win.controls:
    win.carouselFocus=(focusCarousel,GetFocus())
  for handle, entity in win.candidate:
    let control = win.controls.getOrDefault(handle)
    if control != nil:
      control.entity = entity
      win.noteActiveEditor(control)
      win.trackReset(control, entity)
  var stale: seq[NodeHandle]
  for handle in win.retiring.keys:
    let root = win.rowRootOf(handle)
    if root == NoHandle or not win.controls.hasKey(root): stale.add(handle)
  for handle in stale: win.destroyRetiring(handle)
  if batch.isDelta:
    for op in batch.ops:
      if op.kind==opRemove:win.current.del(op.handle)
    for handle,entity in win.candidate:win.current[handle]=entity
    # Release the mount-sized scratch buffer before small, frequent deltas.
    reset(win.candidate)
  else:win.current=win.candidate
  # Only a stable focused EDIT in the old branch may need a focus-preserving
  # empty region when visible is removed. No reparenting or focus restoration.
  if needsLayout and focusBefore != nil and win.visibleBranch.len > 0:
    for h in win.visibleBranch:
      let c = win.controls.getOrDefault(h)
      if c != nil and c.window == focusBefore and c.entity.kind == NodeKind.input:
        win.overflowFocus = h
        break
  win.visibleBranch = move(win.preparedVisibleBranch)
  win.applyOverlayGeometry()
  if win.overlayDirty: needsLayout = true
  win.applyFields()
  win.maintainRadioGroups()
  if needsLayout and batch.ops.len > 0:
    let ctx = win.host.context
    # Commit-apply entry: candidate frames stay prepared until the real accept.
    win.applying = true
    win.notificationRelayout=removedFocusedToast
    try:
      win.relayout(DipSize(width: ctx.contentWidth, height: ctx.contentHeight), int(ctx.scale * 96))
    finally:
      win.notificationRelayout=false
      win.applying = false
  elif win.preparedCanvas:
    # Candidate draws still belong to apply and can fail the whole commit.
    win.presentCanvases(pendingOnly=true)
  win.applyScrollableTabs()
  win.pruneFonts()
  win.reportError()
proc publishPendingFrames(win: Win32Backend) {.raises: [].} =
  ## Accept-side publication: only frames whose whole native apply already
  ## succeeded are handed over (pointer/scalar move). No OS call, no allocation,
  ## no measurement, and no Runtime revision change here.
  for handle in win.pendingFrames:
    let list = win.lists.getOrDefault(handle)
    if list == nil: continue
    list.publishPreparedFrame()
  win.pendingFrames.setLen(0)
  win.rollbackFrames.setLen(0)

proc accept(win: Win32Backend, entities: Table[NodeHandle, MountedEntity], revision: uint64) {.raises: [].} =
  win.revision = revision
  win.acceptContainerLayout()
  win.rollbackContainers.frames.clear()
  win.messageRollback.clear()
  win.publishPendingFrames()
  for handle, control in win.controls.mpairs:
    if handle notin entities: continue
    let entity = entities.getOrDefault(handle)
    if revision!=0 and revision in entity.workspaceHides:win.workspaceSweep=true
    if control.canvas != nil: control.canvas.acceptPrepared()
    control.live.accept()
    control.acceptedNavigation = entity.navigation
    control.backEnabled = entity.props.control.hasBack and entity.props.control.enabled.get(true)
    var preparedAccept = false
    win.preparedModels.withValue(handle, prepared):
      control.editor.acceptPreparedModel(prepared[], revision, entity.props.control.resetToken)
      preparedAccept = true
    if not preparedAccept:
      control.editor.acceptModel(entity.value, revision, entity.props.control.resetToken)
    if control.editor.pendingReset.isSome: control.armed = false
    elif win.bound: control.armed = true
proc acceptDelta(win:Win32Backend,delta:HostAcceptedDelta) {.raises:[].}=
  # Accepted metadata is owned by the native consumer; the backend only
  # settles control editor models here. No table grows in the accept window.
  for entity in delta.upserts:
    if delta.revision!=0 and delta.revision in entity.workspaceHides:win.workspaceSweep=true
    let control=win.controls.getOrDefault(entity.handle)
    if control!=nil:
      if control.canvas!=nil:control.canvas.acceptPrepared()
      control.live.accept()
      control.acceptedNavigation=entity.navigation
      control.backEnabled=entity.props.control.hasBack and entity.props.control.enabled.get(true)
      var preparedAccept=false
      win.preparedModels.withValue(entity.handle,prepared):
        control.editor.acceptPreparedModel(prepared[],delta.revision,entity.props.control.resetToken)
        preparedAccept=true
      if not preparedAccept:
        control.editor.acceptModel(entity.value,delta.revision,entity.props.control.resetToken)
      if control.editor.pendingReset.isSome:control.armed=false
      elif win.bound:control.armed=true
  win.publishPendingFrames()
  win.revision=delta.revision
  win.acceptContainerLayout()
  win.rollbackContainers.frames.clear()
  win.messageRollback.clear()
proc rebind(win: Win32Backend, id, generation: uint64) =
  win.checkLive()
  if id == 0 or generation == 0: fail("invalid native binding identity")
  win.sessionId = id; win.generation = generation
  win.sequence = 0
  win.rebound = true
  for control in win.controls.values: win.arm(control)
proc restore(win: Win32Backend, entities: Table[NodeHandle, MountedEntity]) =
  win.checkLive()
  # The persistent rollback vector is intentionally *not* cleared here: it must
  # survive the teardown and the recovery prepare/apply, because the old list
  # hosts (and their frames) are gone after `releaseResources`.
  win.pendingFrames.setLen(0)
  win.restoreReplayCount = 0
  win.restoreAppliedCount = 0
  win.questionFocus=(NoHandle,nil)
  win.carouselFocus=(NoHandle,nil)
  win.carouselTracked=nil
  win.restoreMeasureBase = win.rowMeasureCount
  win.restoreCacheBase = win.measureCacheHits
  # Capture the latest intent before teardown destroys its list host. The frame
  # pin stays immutable, while a genuine scroll may have arrived during apply.
  for pin in win.rollbackFrames.mitems:
    let list = win.lists.getOrDefault(pin.handle)
    if list != nil:
      pin.desiredOffset = list.desiredOffset
      pin.intentGeneration = list.intentGeneration
  var watermarks: Table[NodeHandle, uint64]
  for handle, control in win.controls: watermarks[handle] = control.editor.consumedResetToken
  let teardown = win.releaseResources(0, true, win.controlEntries(true))
  if teardown != nil: raise teardown
  win.windowControls.clear()
  win.commandEditors.clear()
  win.lists.clear()
  win.current.clear()
  win.restoreContainerLayout()
  win.appliedOrders.clear()
  var ordered: seq[MountedEntity]
  for entity in entities.values: ordered.add(entity)
  ordered.sort(proc(a,b: MountedEntity): int = cmp(uint64(a.handle),uint64(b.handle)))
  var batch = UpdateBatch(revision: win.revision)
  for entity in ordered:
    batch.ops.add entity.toUpdateOp(opCreate)
  # Rollback replay entry: the pinned accepted frames are installed by relayout
  # *before* any measurement, so the rejected candidate is never re-measured and
  # no ordinary measure/layout pass runs first.
  win.restoring = true
  try:
    win.prepare(batch)
    win.apply(batch)
  finally:
    win.restoring = false
    win.rollbackFrames.setLen(0)
    win.pendingFrames.setLen(0)
  for handle, control in win.controls.mpairs:
    control.armed = false
    control.editor.consumedResetToken = watermarks.getOrDefault(handle)
    win.trackReset(control, entities.getOrDefault(handle))
  win.accept(entities, win.revision)
  if win.containerFrames.len != 0:
    # WM_SIZE/WM_DPICHANGED may precede a rejected synchronous model refresh.
    # Replay used the pin, not that resize. Let the ordinary tick read the
    # latest OS context; the window may already have changed again by then.
    let live = win.host.context
    if win.containerViewport != (DipSize(width: live.contentWidth, height: live.contentHeight), int(live.scale*96)):
      win.dirty = true
  for control in win.controls.values: control.armed = false
proc settleWorkspaceEdit(win:Win32Backend,control:NativeControl,through:uint64) =
  if control.entity.kind notin {NodeKind.input,NodeKind.checkbox,NodeKind.toggle}:return
  let seen=control.editor.latestObserved
  if seen<=through:
    if control.entity.kind==NodeKind.input:
      # User32 may synchronously generate IME/EN_CHANGE during cancellation;
      # existing setterDepth suppresses business and duplicate observations.
      if control.editor.phase in {compositionStart,compositionUpdate,compositionResult}:
        win.applyEffects(control,@[EditEffect(kind:forceCancelComposition)],allowMissingContext=true)
      control.editor.selection=control.selection()
      let text=ControlValue(text:control.readText())
      win.applyEffects(control,control.editor.rejectHiddenEdit(text,seen))
    else:
      win.applyEffects(control,control.editor.rejectHiddenEdit(control.editor.native,seen))
  if control.entity.document.isSome:
    if control.documentSelectionSequence!=0 and control.documentSelectionSequence<=through:
      control.documentSelectionSequence=0
      control.pendingDocumentSelection=true
    win.syncDocument(control,control.entity)

proc maintainWorkspaceEdits(win:Win32Backend) =
  if not win.workspaceSweep or win.session==nil:return
  win.workspaceSweep=false
  for control in win.workControls(workspaceEditor):
    var through=control.workspaceRejectedThrough
    control.workspaceRejectedThrough=0
    if control.entity.kind==NodeKind.input and control.editor.phase!=compositionNone and
        not win.session.workspaceInputEligible(control.handle,control.workspaceEditRevision):
      # Hiding may remove IME focus even if no further notification arrives.
      through=max(through,control.editor.latestObserved)
      win.settleWorkspaceEdit(control,through)
    elif through!=0:win.settleWorkspaceEdit(control,through)

proc settle(win: Win32Backend, settlement: EventSettlement) =
  win.checkLive()
  if settlement.handle notin win.controls: return
  let control = win.controls[settlement.handle]
  if settlement.bindingGeneration != control.binding: return
  let select = win.selects.getOrDefault(settlement.handle)
  if select != nil and select.outsideCloseSequence == settlement.sequence:
    select.outsideCloseSequence = 0
    select.returnOutsideFocus = not settlement.workspaceRejected and
      control.entity.select.isSome and not control.entity.select.get.open
  let popover = win.popovers.getOrDefault(settlement.handle)
  if popover != nil and popover.outsideCloseSequence == settlement.sequence:
    popover.outsideCloseSequence = 0
    popover.returnOutsideFocus = not settlement.workspaceRejected and
      control.entity.popover.isSome and not control.entity.popover.get.open
  control.toastGate.settleToast(settlement.sequence)
  control.carouselGate.settle(settlement.sequence)
  if control.dataView!=nil and control.dataView.data.kind==GalleryDataKind.list:
    inc control.setterDepth
    try:restoreListSelection(control.window,control.dataView)
    finally:dec control.setterDepth
  if control.entity.rangeProps.isSome and control.sliderObserved!=0 and
      settlement.sequence>=control.sliderObserved:
    if control.entity.sliderProps.isSome:
      win.setSliderPosition(control,control.entity.sliderProps.get.value)
    control.sliderObserved=0
  if settlement.workspaceRejected:
    win.settleWorkspaceEdit(control,settlement.sequence)
    win.reportError()
    return
  win.applyEffects(control, control.editor.settleEditor(settlement.sequence))
  if control.editor.phase == compositionEnd: control.editor.phase = compositionNone
  if control.entity.document.isSome:
    if control.documentSelectionSequence!=0 and settlement.sequence>=control.documentSelectionSequence:
      control.pendingDocumentSelection=true
      control.documentSelectionSequence=0
    win.syncDocument(control,control.entity)
  win.reportError()
proc listProtected(win: Win32Backend, listHandle: NodeHandle): seq[int] =
  ## Item indices of rows that must stay materialized: the focused row and any
  ## row with an active composition, found through the native parent chain.
  let focused = win.calls.focusWindow()
  var window = focused
  var depth = 0
  var rowRoot = NoHandle
  while window != nil and depth <= MaxDepth:
    for handle, control in win.controls:
      if control.window != window: continue
      if control.entity.row.isSome and control.entity.row.get.listHandle == listHandle:
        rowRoot = handle
      if control.entity.kind == NodeKind.input and
          control.editor.phase != compositionNone:
        let root = win.rowRootOf(handle)
        if root != NoHandle and win.controls.hasKey(root) and
            win.controls[root].entity.row.isSome and
            win.controls[root].entity.row.get.listHandle == listHandle:
          result.add(win.controls[root].entity.row.get.itemIndex)
      break
    if rowRoot != NoHandle: break
    window = GetParent(window)
    inc depth
  if rowRoot != NoHandle:
    let binding = win.controls[rowRoot].entity.row.get
    if binding.itemIndex notin result: result.add(binding.itemIndex)

proc hasDesiredRowset(win: Win32Backend, list: Win32ListHost): bool =
  ## Geometry may advance without a Runtime transaction only when the accepted
  ## typed rows already equal this intent's visible + overscan + protected set.
  ## A range/offset change alone does not imply that the materialized set changed.
  let frame = list.acceptedFrame
  if frame == nil or frame.sourceGeneration != list.props.sourceGeneration:
    return false
  let visible = list.desiredRange
  let first = max(0, visible.first - max(0, list.props.overscan))
  let finish = min(list.props.itemCount,
    visible.finish + max(0, list.props.overscan))
  let protected = win.listProtected(list.handle)
  var inside = 0
  for binding in frame.rows:
    if binding.sourceGeneration != list.props.sourceGeneration: return false
    if binding.itemIndex >= first and binding.itemIndex < finish:
      inc inside
    elif binding.itemIndex notin protected:
      return false
  if inside != finish - first: return false
  for index in protected:
    if index < 0 or index >= list.props.itemCount: continue
    if index >= first and index < finish: continue
    var present = false
    for binding in frame.rows:
      if binding.itemIndex == index:
        present = true
        break
    if not present: return false
  true

proc applyAcceptedListJumps(win:Win32Backend) =
  for handle,list in win.lists:
    let control=win.controls.getOrDefault(handle)
    if control==nil or not control.armed or not control.entity.uiRoleIs(UiRole.galleryVirtualViewport):continue
    let jump=control.entity.props.standardUi.get.dataJump
    if jump.serial==0 or jump.serial==control.dataJumpSerial:continue
    control.dataJumpSerial=jump.serial
    discard list.handleScrollCode(if jump.last:SB_BOTTOM else:SB_TOP)

proc publishListFacts(win: Win32Backend) =
  ## One safe-turn step: turn recorded scroll intent into owned viewport facts.
  ## Only one fact per list per turn; a refused fact (backpressure) waits for a
  ## later real turn instead of spinning.
  if win.session == nil: return
  for listHandle, list in win.lists:
    if list.generation == 0: continue
    let range = list.desiredRange
    let moved = list.desiredOffset != list.appliedOffset
    if not (list.want or moved or range.first != list.appliedFirst or
        range.finish != list.appliedFinish): continue
    if list.props.heightMode == HostHeightMode.variable and
        win.hasDesiredRowset(list):
      # The ordinary geometry phase applies this intent to the accepted rows.
      # Re-requesting the identical set would publish empty Runtime revisions.
      continue
    if range.finish <= range.first and list.heights != nil and
        list.heights[].len > 0: continue
    let protected = win.listProtected(listHandle)
    let fact = list.viewportFact(win.sessionId, win.generation, protected)
    if win.session.queueRows(fact):
      list.want = false
      list.noteRowFactRequested(fact.first, fact.finish)
      inc win.stats.scrollTicks

proc listGeometry(win: Win32Backend) =
  ## At most one bounded geometry pass per turn, and only for a list whose applied
  ## typed rows cover the desired viewport (a failed or pending fact never exposes
  ## a half-new rowset). The geometry attempt prepares/applies/publishes its own
  ## measured plan; applied range equality is not a rowset readiness test.
  if win.lists.len == 0: return
  var ready = true
  for listHandle, list in win.lists:
    let range = list.desiredRange
    if list.props.heightMode == HostHeightMode.variable:
      if not win.hasDesiredRowset(list):
        # The pending fact is already recorded by the publication ack (or was
        # refused by backpressure); a geometry pass must not invent applied rows.
        ready = false
      elif list.desiredOffset != list.appliedOffset or
          range.first != list.appliedFirst or range.finish != list.appliedFinish or
          list.correctionDue:
        # Same typed set: use the transactional geometry path without a business
        # commit. It publishes only after every list's native placement succeeds.
        win.listDirty = true
    else:
      var present = 0
      for handle, entity in win.current:
        if entity.row.isSome and entity.row.get.listHandle == listHandle and
            entity.row.get.itemIndex >= range.first and
            entity.row.get.itemIndex < range.finish:
          inc present
      if present < max(0, range.finish - range.first): ready = false
  if not ready: return
  for listHandle, list in win.lists:
    if list.props.heightMode == HostHeightMode.variable:
      # A measured list applies and publishes its own plan inside the pass; no
      # accepted scalar may move here.
      continue
    let range = list.desiredRange
    if list.desiredOffset != list.appliedOffset or
        range.first != list.appliedFirst or range.finish != list.appliedFinish:
      list.confirmOffset(list.desiredOffset, range.first, range.finish)
      win.listDirty = true
  if win.listDirty or win.dirty:
    win.geometryRelayout()

proc maintainPointers(win: Win32Backend) =
  # Acceptance only publishes metadata. Reconcile OS capture at an ordinary
  # boundary, even when the new geometry makes further mouse messages impossible.
  for control in win.workControls(capturedPointer):
    if control.canvas != nil and control.pointerMachine != nil and control.pointerOwner.isSome:
      if not win.retireWorkspacePointer(control):
        discard control.currentPointerTarget()
        win.flushPointer(control)

type FocusOwnerPosition = object
  window,insertAfter: HWND
  x,y,width,height: int32
  flags: UINT

proc GetAncestor(window: HWND,flags: UINT): HWND {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc maintainFocus(win: Win32Backend, afterInput=false) =
  if win.carouselFocus.root!=NoHandle:
    let (root,afterRemoval)=win.carouselFocus
    win.carouselFocus=(NoHandle,nil)
    let focused=GetFocus()
    if root in win.controls and win.modalAllows(root) and
        (focused==nil or focused==afterRemoval or focused==win.host.windowHandle):
      for candidate in win.focusCandidates(root):
        if candidate.entity.carouselButton.isSome and usableFocus(candidate):
          discard SetFocus(candidate.window)
          break
  if win.questionFocus.root!=NoHandle:
    let (root,afterRemoval)=win.questionFocus
    win.questionFocus=(NoHandle,nil)
    let focused=GetFocus()
    if root in win.controls and win.modalAllows(root) and
        (focused==nil or focused==afterRemoval or focused==win.host.windowHandle):
      for candidate in win.focusCandidates(root):
        if usableFocus(candidate) and candidate.entity.kind in {NodeKind.input,NodeKind.checkbox}:
          discard SetFocus(candidate.window)
          break
  if win.galleryReturnFocus!=NoHandle:
    let target=win.controls.getOrDefault(win.galleryReturnFocus)
    let afterHide=win.galleryFocusAfterHide
    win.galleryReturnFocus=NoHandle
    win.galleryFocusAfterHide=nil
    let focused=GetFocus()
    if usableFocus(target) and win.modalAllows(target.handle) and
        (focused==nil or focused==afterHide or focused==win.host.windowHandle or focused==target.parentWindow):
      discard SetFocus(target.window)
  if win.tipOwner!=nil and (not usableFocus(win.tipOwner) or not win.modalAllows(win.tipOwner.handle)):
    win.dismissTip(win.tipOwner)
  if win.notificationFocus.len!=0:
    let key=win.notificationFocus
    let source=win.notificationSource
    let afterRemoval=win.notificationFocusAfterRemoval
    win.notificationFocus=""
    win.notificationSource=nil
    win.notificationFocusAfterRemoval=nil
    let focused=GetFocus()
    if IsWindow(source)==0 and
        (focused==nil or focused==afterRemoval or focused==win.host.windowHandle) and win.session!=nil:
      try:
        let target=win.controls.getOrDefault(win.session.handleFor(win.session.runtime.find(key).id))
        if usableFocus(target) and win.modalAllows(target.handle):discard SetFocus(target.window)
      except UiError:discard # the declared target left the tree
  if win.commandFallbackFocus!=NoHandle:
    let root=win.commandFallbackFocus
    let afterRemoval=win.commandFocusAfterRemoval
    win.commandFallbackFocus=NoHandle
    win.commandFocusAfterRemoval=nil
    let focused=GetFocus()
    let scope=win.controls.getOrDefault(root)
    if scope!=nil and win.modalAllows(root):
      let choices=win.subtreeControls(root,true)
      var lost=focused==nil or focused==afterRemoval or focused==scope.window or focused==win.host.windowHandle
      for control in choices:
        if focused==control.window and control.entity.isScrollRole(UiRole.scrollArea):lost=true
      if lost:
        for control in choices:
          let ui=control.entity.props.standardUi
          if usableFocus(control) and ui.isSome and ui.get.editKeys==StructuredKeys.command:
            discard SetFocus(control.window)
            break
  # The earlier native tick runs before the business event drain and still
  # sees the old accepted cursor. Only the post-drain turn may consume this.
  if afterInput and win.calendarFocus!=NoHandle:
    let root=win.calendarFocus
    let source=win.calendarFocusSource
    win.calendarFocus=NoHandle
    win.calendarFocusSource=nil
    let focused=GetFocus()
    let calendar=win.controls.getOrDefault(root)
    if calendar!=nil and IsWindowVisible(calendar.window)!=0 and win.modalAllows(root) and
        focused==source and GetForegroundWindow()==GetAncestor(calendar.window,2):
      for child in win.subtreeControls(root,true):
        let ui=child.entity.props.standardUi
        if ui.isSome and ui.get.calendarDay in ["active","active-blocked"] and usableFocus(child):
          discard SetFocus(child.window)
          break
  let target=GetFocus()
  let role=if target!=nil:standardRole(target) else:none(UiRole)
  # EDIT's active editing/caret context remains focus-visible even when its
  # native UI-state still hides button focus cues (normally query value 3).
  if not win.theme.hasRuntimeUiTheme or highContrastActive() or target==nil or
      GetForegroundWindow()!=win.host.windowHandle or
      GetAncestor(target,2)!=win.host.windowHandle or
      role.isNone or role.get notin {UiRole.button,UiRole.input,UiRole.textarea,
        UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem,UiRole.galleryToggle} or
      IsWindowVisible(target)==0 or IsWindowEnabled(target)==0 or
      (role.get in {UiRole.button,UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem,UiRole.galleryToggle} and
        (SendMessageW(target,0x0129,0,0) and 1)!=0):
    hideFocusRing(win.focusAdornment)
    return
  let ringAlpha = if win.theme==systemTheme: 0.35'f64
    else: win.theme.semanticStatus.focusRingAlpha
  if role.get in {UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem}:
    let glyph=checkMetrics(role.get,standardSize(target))
    showFocusRing(win.focusAdornment,win.host.windowHandle,target,
      standardFocusColor(win.theme,target),win.calls,radiusDip=glyph.radius,
      anchorWidthDip=glyph.width,anchorHeightDip=glyph.height,alpha=ringAlpha)
  else:
    let group=if role.get==UiRole.input:inputGroupOf(target) else:nil
    showFocusRing(win.focusAdornment,win.host.windowHandle,(if group!=nil:group else:target),
      standardFocusColor(win.theme,target),win.calls,
      radiusDip=win.theme.standardControlRadius,alpha=ringAlpha)

proc maintainLive(win: Win32Backend) =
  if win.liveContext == nil: return
  # No outbound UIA calls inside accept, window callbacks or apply. Hold the
  # existing local-busy fence against COM reentry while flushing stable leases.
  inc win.depth
  defer: dec win.depth
  win.liveContext.drainRetired()
  for control in win.workControls(livePublish):
    win.turnWork[livePublish].excl(control.handle)
    discard control.live.flush()

proc safeListTurn*(win: Win32Backend) =
  ## Production and test entry for one ordinary native list turn:
  ## genuine events -> this turn's viewport facts -> one bounded drain -> one
  ## bounded geometry pass. Never called from a window callback.
  win.checkLive()
  if win.session == nil: return
  win.reportError()
  win.maintainWorkspaceDrag()
  win.maintainPointers()
  # A recorded modal close request becomes one typed event before this turn
  # drains, exactly like the production native turn.
  win.overlayTurn()
  win.selectTurn()
  win.popoverTurn()
  for list in win.lists.values: list.beginGeometryTurn()
  win.menuTurn()
  try:
    # User wheel/key intent preceding a queued append is part of the old view.
    for scroll in win.scrolls.values:
      if scroll.messages.valid:scroll.flushMessageInput()
  except CatchableError as error:
    if win.session.ownsBackend(win.protocol):
      win.session.faultBackendEffects(win.protocol,"message scroll effects failed: " & error.msg)
    raise error
  win.maintainSpeech()
  win.session.drainEvents()
  win.maintainSpeech()
  win.maintainWorkspaceEdits()
  win.maintainPointers()
  win.applyAcceptedListJumps()
  win.publishListFacts()
  discard win.session.drainRowRequests()
  win.listGeometry()
  win.scrollTurn()
  win.maintainFocus(afterInput=true)
  try:win.maintainCarousels()
  except CatchableError as error:
    if win.session.ownsBackend(win.protocol):
      win.session.faultBackendEffects(win.protocol,"carousel timer failed: " & error.msg)
    raise error
  win.maintainLive()
  win.reportError()

proc nativeTurn(win: Win32Backend) =
  win.checkLive()
  win.reportError()
  if win.session!=nil:win.maintainSpeech()
  win.maintainWorkspaceDrag()
  win.maintainWorkspaceEdits()
  win.menuTurn()
  for control in win.workControls(canvasService):
    win.turnWork[canvasService].excl(control.handle)
    control.canvas.recoverOnce()
    control.canvas.maintain()
    if control.canvasRepaint:
      control.canvasRepaint = false
      if win.calls.invalidate(control.window, nil, 0) == 0:
        nativeError("InvalidateRect deferred Canvas paint")
  win.maintainPointers()
  for list in win.lists.values: list.beginGeometryTurn()
  if win.fontDirty:
    let fresh = win.newMeasurement()
    discard fresh.ensureFont()
    win.retiredMeasures.add(win.measurement)
    win.measurement = fresh
    for control in win.controls.values:
      if control.entity.document.isNone:
        win.installFont(control, control.entity, 1)
      else:win.syncDocument(control,control.entity)
      if control.canvas!=nil and control.entity.chartData.isSome:
        let frame=nativeCanvasFrame(control.entity)
        if control.canvas.acceptedFrame!=frame:
          control.canvas.prepareFrame(frame,inputSession=win.sessionId,inputMount=control.bindingToken)
          try:
            discard control.canvas.presentPrepared()
            control.canvas.acceptPrepared()
            win.turnWork[canvasService].incl(control.handle)
          except CatchableError:
            control.canvas.discardPrepared()
            raise
    inc win.fontEpoch
    win.fontDirty = false
    win.cache.clear()
    win.pruneFonts()
  for control in win.workControls(editorReset):
    if control.editor.pendingReset.isSome:
      let token = control.editor.pendingReset.get
      win.applyEffects(control, control.editor.resetEffects())
      control.editor.completeReset(token)
      win.arm(control)
      if control.entity.document.isSome:
        control.pendingDocumentSelection=true
        win.syncDocument(control,control.entity)
    if control.editor.pendingReset.isNone:
      win.turnWork[editorReset].excl(control.handle)
  if win.dirty and win.current.len > 0:
    win.geometryRelayout()
  else:
    for list in win.lists.values:
      if list.correctionDue:
        win.listGeometry()
        break
  win.overlayTurn()
  win.selectTurn()
  win.popoverTurn()
  win.scrollTurn()
  win.settleScrollableTabs()
  win.maintainFocus()
  win.maintainCarousels()
  win.maintainLive()
proc tick(win: Win32Backend) =
  try: win.nativeTurn()
  except CatchableError as error:
    if error of ContainerScrollError and (ref ContainerScrollError)(error).retryable:
      raise error # Report the original failed turn without faulting a restored session.
    for root in toSeq(win.speeches.values):
      if root.speech!=nil and root.speech.session.live:
        try:win.retireSpeech(root)
        except CatchableError as cleanup:error.msg.add("; Speech cleanup: " & cleanup.msg)
    if win.session != nil and win.session.ownsBackend(win.protocol):
      win.session.faultBackendEffects(win.protocol, "native effects failed: " & error.msg)
    raise error

proc dispose(win: Win32Backend) =
  win.checkOwner()
  if win.closed: return
  if win.speechHolder!=nil:win.retireSpeech(win.speechHolder,strict=true)
  win.cancelWorkspace(false)
  closeFocusRing(win.focusAdornment)
  win.disposeOverlays()
  win.disposeSelects()
  win.disposePopovers()
  if win.selectContext != nil:
    win.selectContext.drainRetired()
    win.selectContext.close()
    win.selectContext = nil
  win.releaseContexts()
  win.releaseRegions()
  win.windowControls.clear()
  win.commandEditors.clear()
  let first = win.releaseResources(0, true, win.controlEntries(true))
  if first != nil: raise first
  win.lists.clear()
  if win.richModule!=nil:
    if unloadRichEdit(win.richModule)==0:nativeError("FreeLibrary Msftedit")
    win.richModule=nil
  win.annotations.close()
  win.liveContext.close()
  if win.scrollableClass.len!=0:
    let name=checkedWide(win.scrollableClass)
    if win.calls.unregisterClass(unsafeAddr name[0],GetModuleHandleW(nil))==0:
      nativeError("UnregisterClassW Scrollable")
    win.scrollableClass=""
  if win.measurement != nil: win.measurement.close()
  for old in win.retiredMeasures:
    if old != nil: old.close()
  win.retiredMeasures.setLen(0)
  win.containerFrames.clear(); win.rollbackContainers.frames.clear()
  win.containerIntents.clear(); win.stagedContainers.clear()
  win.current.clear(); win.preparedModels.clear(); win.cache.clear()
  # Every binding was retired by the release above; a residue is a bug and must
  # be visible, never silently cleared.
  if win.bindings.len != 0:
    fail("native binding store still owns " & $win.bindings.len &
      " controls after release")
  if win.carouselHosts.len!=0:fail("native Gallery timer host still owned after release")
  if win.speechHolder!=nil or win.speeches.len!=0:fail("Speech resources still owned after release")
  releaseCaptions()
  win.closed = true
proc newWin32Backend*(host: Win32Host, calls: Win32Calls = systemWin32Calls(),
    renderer = CanvasRenderer.hardware): Win32Backend =
  discard host.context
  let win = Win32Backend(host: host, theme: host.nativeTheme, initialTheme: host.nativeTheme,
    preparedTheme: host.nativeTheme, renderer: renderer,
    calls: calls, owner: GetCurrentThreadId())
  win.selectContext = newSelectContext()
  win.selectContext.setWake(host.windowHandle, WM_HOST_TICK)
  win.protocol = Backend(capabilities: win32Capabilities(win.theme))
  win.protocol.prepare = proc(batch: UpdateBatch) = win.prepare(batch)
  win.protocol.apply = proc(batch: UpdateBatch) = win.apply(batch)
  win.protocol.discardPrepared = proc() = win.discardPrepared()
  win.protocol.restore = proc(entities: Table[NodeHandle, MountedEntity]) = win.restore(entities)
  win.protocol.dispose = proc() = win.dispose()
  win.protocol.acceptedDelta=proc(delta:HostAcceptedDelta) {.raises:[].}=win.acceptDelta(delta)
  win.protocol.accepted = proc(entities: Table[NodeHandle, MountedEntity], revision: uint64) {.raises: [].} = win.accept(entities, revision)
  win.protocol.rebind = proc(id, generation: uint64) = win.rebind(id, generation)
  win.protocol.bindingValid = proc(handle: NodeHandle, generation: uint64): bool =
    let control = win.controls.getOrDefault(handle)
    if control==nil or control.window==nil or not control.armed or control.binding!=generation:return false
    if control.speech!=nil:
      if control.speech.opening or control.speech.closing or control.speech.forced or (control.speech.pending.isSome and
          control.speech.pending.get in {SpeechAction.cancel,SpeechAction.revoke,SpeechAction.cleanup}) or
          control.entity.speechConfig.isNone or control.speech.session.config!=control.entity.speechConfig.get or
          not win.speechVisible(control,control.speech.originRevision):return false
    if control.entity.workspaceMeta.isSome and not win.workspaceCanRequest(control):return false
    if control.entity.carouselInfo.isSome:
      if control.carouselFailed or not win.carouselAlive(control):
        if control.carouselGate.held:
          control.carouselGate=CarouselGate()
          win.renewBinding(control)
        return false
      if control.carouselGate.automatic and not win.canTickCarousel(control,carouselHit()):
        control.carouselGate=CarouselGate()
        win.renewBinding(control)
        return false
    let doc=control.entity.document
    if doc.isNone or doc.get.mode!=DocumentMode.text:return true
    var actual:string
    win.readyLinkSnapshot(control,actual).isSome
  win.protocol.projectCanvasInput = proc(handle: NodeHandle, source: CanvasPointerEvent): Option[CanvasDelivery] =
    let control = win.controls.getOrDefault(handle)
    if control == nil or control.canvas == nil: return none(CanvasDelivery)
    control.canvas.projectInput(source)
  win.protocol.settle = proc(value: EventSettlement) = win.settle(value)
  win.lease = host.claimBackendOwner(HostBackendBridge(
    syncFocusTraversal: proc(target: HWND) = win.syncFocusedListTraversal(target),
    observePointer:proc(window:HWND,message:UINT) {.raises:[].} =
      try:
        {.cast(raises:[CatchableError]).}:
          win.observeCarouselPointer(window,message)
      except CatchableError as error:win.markError(error),
    observeEscape: proc() {.raises:[].} =
      try: win.dismissTipOnEscape()
      except CatchableError as error:win.markError(error),
    modalScrollable: proc(): bool {.raises: [].} =
      {.cast(raises: []).}:
        if win.overlayStack.order.len == 0: return false
        let overlay = win.overlays.getOrDefault(NodeHandle(win.overlayStack.topOverlay))
        if overlay == nil: return false
        let plan = win.overlayAcceptedPlans.getOrDefault(
          NodeHandle(win.overlayStack.topOverlay))
        overlay.isVisible and (plan.rangeY > 0.0 or plan.rangeX > 0.0),
    pointerButton: proc(window: HWND) {.raises: [].} =
      {.cast(raises: []).}:
        win.selectPointerButton(window)
        win.popoverPointerButton(window),
    modalTarget: proc(): HWND {.raises: [].} =
      {.cast(raises: []).}:
        if win.overlayStack.order.len == 0: return nil
        let overlay = win.overlays.getOrDefault(NodeHandle(win.overlayStack.topOverlay))
        if overlay == nil: return nil
        if overlay.isVisible: overlay.surfaceHandle else: nil,
    capture: proc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): bool {.raises: [].} =
      try:
        {.cast(raises: [CatchableError]).}:
          if message == 0x0021 and cast[HWND](wp) == window and
              (lp and 0xffff) == 1 and ((lp shr 16) and 0xffff) in [0x0201, 0x0203]:
            win.selectMouseActivation(window)
          elif message==0x0006 and (wp and 0xffff)==2: # WA_CLICKACTIVE
            win.popoverOwnerClick(window,cast[HWND](lp))
          elif message==0x0006 and (wp and 0xffff)==0:
            win.cancelWorkspace(false)
            for root in win.speeches.values:root.speech.forced=true
            hideFocusRing(win.focusAdornment)
          elif message==0x0046 and lp!=0 and
              (cast[ptr FocusOwnerPosition](lp).flags and 3)!=3:
            # Pure z-order/activation changes while arranging owned windows
            # must not hide the overlay being shown; only geometry hides it.
            hideFocusRing(win.focusAdornment)
          if message == WM_COMMAND: return win.command(window, wp, lp)
          if message == 0x004e'u32: return win.documentNotification(window,lp) or win.tabNotification(window,lp)
          if message == WM_HSCROLL: return win.sendSlider(window,wp,lp)
          return win.captureNavigation(message, wp, lp)
      except CatchableError as error: win.markError(error),
    invalidate: proc(ctx: HostContext, reasons: set[NativeInvalidation]) {.raises: [].} =
      if win.workspaceDrag!=nil:win.workspaceGeometry=win.workspaceGeometry + 1'u64
      win.dirty = true
      if fontChanged in reasons or themeChanged in reasons:
        win.fontDirty = true
        win.canvasesNeedAllPresent = true
      win.cache.clear(),
    nativeTick: proc() = win.tick(),
    localBusy: proc(): bool {.raises: [].} = win.depth != 0,
    resourcesReleased: proc(): bool {.raises: [].} = win.closed and (win.session == nil or win.session.disposed),
    matchesSession: proc(session: BackendSession): bool {.raises: [].} =
      win.bound and win.session == session and session.ownsBackend(win.protocol),
    closeStartup: proc() =
      if win.session != nil: win.session.dispose()
      elif not win.closed and win.rebound: fail("NeedsContext: unobserved retained Session cannot release startup owner")
      else: win.dispose()))
  retainCaptions()
  var common = INITCOMMONCONTROLSEX(dwSize: DWORD(sizeof(INITCOMMONCONTROLSEX)), dwICC: ICC_PROGRESS_CLASS or 0x0f'u32) # ICC_BAR_CLASSES includes trackbar
  if initControls(addr common) == 0: nativeError("InitCommonControlsEx")
  win
when defined(leafProtocolProbes):
  proc observeCompositionForTest*(win: Win32Backend, handle: NodeHandle,
      text: string) =
    ## Probe-only seam: put the editor into an active composition without
    ## driving OS IME messages, so the prepared conflict path is measurable.
    win.checkLive()
    let control = win.controls.getOrDefault(handle)
    if control == nil: fail("missing editor control")
    control.editor.observeEditor(ControlValue(text: text), compositionStart,
      Selection16(), control.editor.latestObserved + 1)

  proc useSpeechDriverForTest*(win:Win32Backend,driver:SpeechDriver) =
    win.checkOwner()
    if win.bound or win.speeches.len!=0:fail("inject Speech driver before binding")
    win.speechDriverForTest=some(driver)

  proc speechStateForTest*(win:Win32Backend,handle:NodeHandle):SpeechState =
    win.checkOwner()
    win.controls[handle].speech.session.state

  proc speechNoticeIdentityForTest*(win:Win32Backend,handle:NodeHandle):tuple[cookie,nonce:uint] =
    win.checkOwner()
    let root=win.controls[handle]
    (root.cookie,root.speech.nonce)

  proc expireSpeechForTest*(win:Win32Backend,handle:NodeHandle) =
    win.checkOwner()
    let root=win.controls[handle]
    let lease=root.speechTimer
    if lease==nil or not lease.speech:fail("Speech test requires its live timer lease")
    lease.alarm.deadline=0
    discard SendMessageW(cast[HWND](lease.entry.window),WM_TIMER,lease.alarm.timer,0)

  proc editorSettlementForTest*(win:Win32Backend,handle:NodeHandle):
      tuple[phase:CompositionPhase,observed,settled:uint64] =
    win.checkOwner()
    let state=win.controls[handle].editor
    (state.phase,state.latestObserved,state.lastSettled)

  proc conflictTextForTest*(win: Win32Backend, handle: NodeHandle): string =
    let control = win.controls.getOrDefault(handle)
    if control == nil or control.editor.conflict.isNone: return ""
    control.editor.conflict.get.text

proc asBackend*(win: Win32Backend): Backend = win.checkOwner(); win.protocol
proc bindSession*(win: Win32Backend, session: BackendSession) =
  win.checkLive()
  if session == nil or not session.ownsBackend(win.protocol): fail("foreign backend session")
  if win.bound or (win.session != nil and win.session != session): fail("native Session already bound")
  if session.sessionId != win.host.context.sessionId: fail("foreign Host Session")
  win.session = session; win.bound = true
  for control in win.controls.values: win.arm(control)
proc attachWin32Backend*(win: Win32Backend, runtime: Runtime, mode: CapabilityMode = compatible): BackendSession =
  win.checkLive()
  attachBackendObserved(runtime, win.protocol, win.host.context, mode,
    proc(session: BackendSession) {.raises: [].} = win.session = session)

when defined(leafProtocolProbes):
  proc selectHostForTest*(win: Win32Backend, handle: NodeHandle): Win32Select =
    ## Test-only access to the accepted select host (provider + geometry).
    win.checkOwner()
    win.selects.getOrDefault(handle)

  proc selectStateForTest*(win: Win32Backend, handle: NodeHandle): tuple[
      live, visible: bool, popup: HWND, candidate, firstRow, rows: int,
      rect: tuple[x, y, width, height: int32], closes, commits, requests,
      gateDrops, liveSelects, shows, repositions: int] =
    ## Test-only read-only observation of the accepted anchored popup.
    win.checkOwner()
    let host = win.selects.getOrDefault(handle)
    result.live = host != nil
    result.visible = host != nil and host.isVisible
    result.popup = if host == nil: nil else: host.popupHandle
    if host != nil:
      result.candidate = host.selectedCandidate
      result.firstRow = host.firstRow
      result.rows = host.rows
    result.rect = win.selectRects.getOrDefault(handle)
    result.closes = win.stats.selectCloses
    result.commits = win.stats.selectCommits
    result.requests = win.stats.selectRequests
    result.gateDrops = win.stats.selectGateDrops
    result.liveSelects = win.stats.liveSelects
    result.shows = win.stats.selectShows
    result.repositions = win.stats.selectRepositions

  proc liveProviderCountsForTest*(win: Win32Backend): tuple[owned,objects:int] =
    win.liveContext.counts()

  proc overlayStateForTest*(win: Win32Backend): tuple[live, open, visible,
      disabledOwners, plans, acceptedPlans, pendingFocus, gateDrops,
      shrinkFallbacks, unexpectedCompositions, unsupportedShrinks: int,
      publishPending: bool, top, scrim: HWND] =
    ## Test-only read-only observation of the accepted modal levels.
    win.checkOwner()
    result.live = win.overlays.len
    result.open = win.overlayStack.order.len
    result.plans = win.overlayPlans.len
    result.acceptedPlans = win.overlayAcceptedPlans.len
    result.pendingFocus = win.overlayPendingFocus.len
    result.gateDrops = int(win.overlayGateDrops)
    result.shrinkFallbacks = win.overlayShrinkFallbacks
    result.unexpectedCompositions = win.overlayUnexpectedCompositions
    result.unsupportedShrinks = win.overlayUnsupportedShrinks
    result.publishPending = win.overlayPublishPending
    for overlay in win.overlays.values:
      if overlay.isVisible:
        inc result.visible
        if overlay.ownsDisabledOwner: inc result.disabledOwners
    if win.overlayStack.order.len != 0:
      let top = win.overlays.getOrDefault(NodeHandle(win.overlayStack.topOverlay))
      if top != nil and top.isVisible:
        result.top = top.surfaceHandle
        result.scrim = top.scrimHandle

  proc overlaySurfaceForTest*(win: Win32Backend, handle: NodeHandle): HWND =
    win.checkOwner()
    let overlay = win.overlays.getOrDefault(handle)
    if overlay == nil: return nil
    overlay.surfaceHandle

  proc useCancelledMenuChoiceForTest*(win:Win32Backend,id:string) =
    win.checkOwner()
    win.menuCancelledSelectionForTest=id

  proc actionWindowsForTest*(win:Win32Backend,handle:NodeHandle):tuple[tip:HWND,timer:uint] =
    win.checkOwner()
    let control=win.controls.getOrDefault(handle)
    if control!=nil:result=(control.tip.tipWindow,uint(control.toastTimer))

  proc overlayPlanForTest*(win: Win32Backend, handle: NodeHandle): OverlayPlan =
    win.checkOwner()
    win.overlayAcceptedPlans.getOrDefault(handle)

  proc overlayHandleForTest*(win: Win32Backend, index: int): NodeHandle =
    ## Published stack entry by level, bottom-up.
    win.checkOwner()
    if index < 0 or index >= win.overlayStack.order.len: return NoHandle
    NodeHandle(win.overlayStack.order[index])

  proc overlayWindowsLiveForTest*(win: Win32Backend, handle: NodeHandle): bool =
    win.checkOwner()
    let overlay = win.overlays.getOrDefault(handle)
    overlay != nil and not overlay.resourcesReleased

  proc focusAdornmentForTest*(win: Win32Backend): HWND =
    win.focusAdornment.windowHandle

  proc popoverCountForTest*(win: Win32Backend): int =
    ## Probe-only receipt: how many owned panel hosts the backend still keeps.
    win.stats.livePopovers

  proc controlBindingForTest*(win: Win32Backend, handle: NodeHandle): uint64 =
    ## Probe-only: the current native binding generation of one live control, so
    ## an envelope can be built that the session really accepts.
    win.checkOwner()
    let control = win.controls.getOrDefault(handle)
    if control == nil: 0'u64 else: control.binding

  proc popoverPublishedRectForTest*(win: Win32Backend, handle: NodeHandle): bool =
    ## Probe-only receipt: was a panel rectangle ever PUBLISHED for this root?
    ## A placed-but-not-shown panel must not be reported as published.
    win.checkOwner()
    win.popoverRects.hasKey(handle)

  proc popoverStateForTest*(win: Win32Backend, handle: NodeHandle):
      Win32Popover =
    ## Native test accessor: the live panel host of one accepted popover root.
    win.popovers.getOrDefault(handle)

  proc holdTextViewSyncForTest*(win:Win32Backend,hold:bool) =
    win.checkLive()
    win.holdTextViewSync=hold

  proc beforeTextViewFormatForTest*(win:Win32Backend,probe:proc(window:HWND,published:bool) {.closure.}) =
    win.checkLive()
    win.beforeTextViewFormat=probe

  proc alterTextViewForTest*(win:Win32Backend,handle:NodeHandle,value:string) =
    ## Change the real HWND without publishing a model or touching its receipt.
    win.checkLive()
    let control=win.controls[handle]
    if control.entity.document.isNone or control.entity.document.get.mode!=DocumentMode.text:
      fail("probe requires TextView")
    inc control.setterDepth
    defer:dec control.setterDepth
    replaceRichText(control.window,value,true,2)

  proc withoutTextViewCookieForTest*(win:Win32Backend,handle:NodeHandle,input:proc() {.closure.}) =
    ## Simulate an HWND notification during cookie retirement without fabricating
    ## a different link payload or bypassing the production capture path.
    win.checkLive()
    let control=win.controls[handle]
    controlsByCookie.del(control.cookie)
    defer:controlsByCookie[control.cookie]=control
    input()

  proc nativeWindowForTest*(win: Win32Backend, handle: NodeHandle): HWND =
    win.checkLive()
    let control = win.controls.getOrDefault(handle)
    if control != nil and control.entry != nil and
        win.controlFor(control.bindingToken) == control and
        cast[HWND](control.entry.window) == control.window:
      return control.window

  proc carouselTimerForTest*(win:Win32Backend,handle:NodeHandle):
      tuple[timer:UINT_PTR,deadline:uint64,held,automatic:bool] =
    win.checkLive()
    let root=win.controls.getOrDefault(handle)
    if root==nil:return (0'u,0'u64,false,false)
    let alarm=if root.carouselHost==nil:CarouselAlarm() else:root.carouselHost.alarm
    (alarm.timer,alarm.deadline,root.carouselGate.held,root.carouselGate.automatic)

  proc carouselHostForTest*(win:Win32Backend,handle:NodeHandle):HWND =
    win.checkOwner()
    let root=win.controls.getOrDefault(handle)
    if root!=nil and root.carouselHost!=nil:cast[HWND](root.carouselHost.entry.window)
    else:nil

  proc canvasWindowForTest*(win: Win32Backend, handle: NodeHandle): HWND =
    let control = win.controls.getOrDefault(handle)
    if control != nil and control.canvas != nil: return win.nativeWindowForTest(handle)

  proc failCanvasDrawForTest*(win: Win32Backend, handle: NodeHandle, status: int32) =
    win.checkLive()
    let control = win.controls.getOrDefault(handle)
    if control == nil or control.canvas == nil: fail("Canvas handle is not live")
    control.canvas.failNextDrawForTest(status)

  proc rowWindowForTest*(win: Win32Backend, rootHandle: NodeHandle): HWND =
    ## Test-only read-only observation: the live HWND of a current accepted row
    ## root. It resolves the handle through the existing control index and then
    ## re-checks liveness through the existing typed binding store (the strong
    ## lease must still be this very control, with a matching entry/window and
    ## entity handle). It installs no userdata, reads no raw pointer/RootRef back,
    ## never uses IsWindow to zero ownership, and changes no table, counter or
    ## lifetime. Returns nil when the handle is unknown, not a current row root,
    ## no longer strongly bound, or window-less.
    if win == nil: return nil
    win.checkLive()
    if rootHandle == NoHandle: return nil
    let entity = win.current.getOrDefault(rootHandle)
    if entity.handle != rootHandle or entity.row.isNone: return nil
    let indexed = win.controls.getOrDefault(rootHandle)
    if indexed == nil or indexed.bindingToken == 0'u64: return nil
    let bound = win.controlFor(indexed.bindingToken)
    if bound == nil or bound != indexed: return nil
    if bound.entity.handle != rootHandle: return nil
    if bound.window == nil: return nil
    if bound.entry == nil: return nil
    if cast[HWND](bound.entry.window) != bound.window: return nil
    bound.window

when defined(leafProtocolProbes):
  proc listIntentForTest*(win: Win32Backend, listHandle: NodeHandle):
      tuple[valid: bool, desiredOffset, appliedOffset: float64,
            intentGeneration: uint64] =
    ## RED instrumentation only: scalar reads from the existing typed host.
    ## No pointer readback, mutation, allocation or new lifetime authority.
    win.checkLive()
    let list = win.lists.getOrDefault(listHandle)
    if list != nil:
      result = (true, list.desiredOffset, list.appliedOffset,
        list.intentGeneration)

  type ListFrameFacts* = object
    ## Read-only scalar/per-index view of one list's private frames. Observational
    ## only: no physical identity, no owner claim, no business data.
    hasAccepted*, hasPrepared*, hasFailed*: bool
    acceptedSource*, preparedSource*: uint64
    acceptedOffset*, preparedOffset*: float64
    acceptedFirst*, acceptedFinish*: int
    acceptedMeasured*, preparedMeasured*: int
    acceptedFrameId*, preparedFrameId*, failedFrameId*: uint64
    acceptedToken*, preparedToken*: uint64
      ## Backend-wide plan tokens: they survive a recreated host, so a recovery
      ## receipt can be tied to the very accepted plan, not to a resetting id.
    rowsetReady*, rowsPending*, trimPending*: bool
    neededFirst*, neededFinish*: int
    failedPhase*: string
    acceptedRows*: seq[tuple[index: int, key: string, height, prefix: float64]]
    failedHeights*: seq[tuple[index: int, height: float64]]

  proc listFrameForTest*(win: Win32Backend, listHandle: NodeHandle): ListFrameFacts =
    win.checkLive()
    let list = win.lists.getOrDefault(listHandle)
    if list == nil: return
    if list.acceptedFrame != nil:
      let frame = list.acceptedFrame
      result.hasAccepted = true
      result.acceptedSource = frame.sourceGeneration
      result.acceptedOffset = frame.offset
      result.acceptedFirst = frame.first
      result.acceptedFinish = frame.finish
      result.acceptedMeasured = frame.measuredRows
      result.acceptedFrameId = frame.frameId
      result.acceptedToken = frame.token
      result.rowsetReady = frame.rowsetReady
      result.rowsPending = frame.rowsPending
      result.trimPending = frame.trimPending
      result.neededFirst = frame.neededFirst
      result.neededFinish = frame.neededFinish
      if frame.heights != nil:
        for row in frame.rows:
          if row.itemIndex < 0 or row.itemIndex >= frame.heights[].len: continue
          result.acceptedRows.add((row.itemIndex, row.itemKey,
            frame.heights[].height(row.itemIndex),
            frame.heights[].prefix(row.itemIndex)))
    if list.preparedFrame != nil:
      let frame = list.preparedFrame
      result.hasPrepared = true
      result.preparedSource = frame.sourceGeneration
      result.preparedOffset = frame.offset
      result.preparedMeasured = frame.measuredRows
      result.preparedFrameId = frame.frameId
      result.preparedToken = frame.token
    if list.failedFrame != nil and list.failedFrame.heights != nil:
      let frame = list.failedFrame
      result.hasFailed = true
      result.failedFrameId = frame.frameId
      result.failedPhase = list.failedPhase
      for row in frame.rows:
        if row.itemIndex < 0 or row.itemIndex >= frame.heights[].len: continue
        result.failedHeights.add((row.itemIndex,
          frame.heights[].height(row.itemIndex)))
    elif win.lastFailedValid and win.lastFailedFrame != nil and
        win.lastFailedFrame.heights != nil:
      # The bounded metadata reference survives the old host teardown; the index
      # is materialised here, outside any fence or exception chain.
      let frame = win.lastFailedFrame
      result.hasFailed = true
      result.failedFrameId = frame.frameId
      result.failedPhase = win.lastFailedPhase
      for row in frame.rows:
        if row.itemIndex < 0 or row.itemIndex >= frame.heights[].len: continue
        result.failedHeights.add((row.itemIndex,
          frame.heights[].height(row.itemIndex)))

when defined(leafProtocolProbes):
  proc frameScalarsForTest*(win: Win32Backend, listHandle: NodeHandle):
      tuple[acceptedValid: bool, preparedValid: bool, preparedMeasured: int32,
      preparedRow0, acceptedRow0: float64] =
    ## Allocation-free scalar query used by an injection wrapper: it only reads
    ## refs and scalars, never a sequence.
    win.checkLive()
    let list = win.lists.getOrDefault(listHandle)
    if list == nil: return
    if list.acceptedFrame != nil and list.acceptedFrame.heights != nil:
      result.acceptedValid = true
      if list.acceptedFrame.heights[].len > 0:
        result.acceptedRow0 = list.acceptedFrame.heights[].height(0)
    if list.preparedFrame != nil and list.preparedFrame.heights != nil:
      result.preparedValid = true
      result.preparedMeasured = int32(list.preparedFrame.measuredRows)
      if list.preparedFrame.heights[].len > 0:
        result.preparedRow0 = list.preparedFrame.heights[].height(0)

when defined(leafProtocolProbes):
  proc restoreReceiptsForTest*(win: Win32Backend):
      tuple[replayed, measured, applied, cacheHits: int32] =
    ## Read-only scalars of the recovery window, each named separately: pinned
    ## plans selected (`replayed`), rows that entered the real row-measurement
    ## entry (`measured`), whole plans whose native apply completed (`applied`)
    ## and measurement cache hits (`cacheHits`). No sequence is built here.
    (int32(win.restoreReplayCount),
     int32(win.rowMeasureCount - win.restoreMeasureBase),
     int32(win.restoreAppliedCount),
     int32(win.measureCacheHits - win.restoreCacheBase))

proc canvasDiagnostics*(win: Win32Backend, handle: NodeHandle): CanvasDiagnostics =
  win.checkOwner()
  let control = win.controls.getOrDefault(handle)
  if control == nil or control.canvas == nil: fail("Canvas handle is not live")
  control.canvas.diagnostics

when defined(leafCanvasMeasure):
  proc canvasWindowForMeasurementInternal*(win: Win32Backend, handle: NodeHandle): HWND =
    ## Instrumented standalone producer only; no API/clock cost in default builds.
    win.checkOwner()
    let control = win.controls.getOrDefault(handle)
    if control == nil or control.canvas == nil: fail("Canvas handle is not live")
    control.window

  proc repaintCanvasForMeasurementInternal*(win: Win32Backend, handle: NodeHandle): bool =
    ## Same accepted-frame paint path as WM_PAINT, never a second commit path.
    win.checkOwner()
    let control = win.controls.getOrDefault(handle)
    if control == nil or control.canvas == nil: fail("Canvas handle is not live")
    control.canvas.paintAccepted()

proc diagnostics*(win: Win32Backend): Win32Diagnostics =
  win.checkOwner()
  result = win.stats
  result.liveWindows+=ord(win.focusAdornment.windowHandle!=nil)
  for cookie,lease in win.carouselHosts:
    if lease.speech:inc result.liveSpeechTimers
    else:inc result.liveCarouselHosts
    inc result.liveWindows
    result.liveSubclasses+=ord(lease.entry.subclassed)
    result.liveRoots+=ord(carouselHostsByCookie.getOrDefault(cookie)==lease)
  for control in win.speeches.values:
    if control==win.speechHolder:continue
    if control.speech.port!=nil or control.speech.session.live:inc result.liveSpeechSessions
  if win.speechHolder!=nil:inc result.liveSpeechSessions
  for control in win.controls.values:
    result.liveWindows += ord(control.window != nil)
    result.liveSubclasses += ord(control.subclassed)
  for control in win.prepared.values:
    result.liveWindows += ord(control.window != nil)
    result.liveSubclasses += ord(control.subclassed)
  result.liveFonts = if win.measurement == nil: 0 else: win.measurement.liveFonts
  if win.measurement != nil: result.liveWindows += win.measurement.liveMeasureWindows
  for old in win.retiredMeasures:
    if old != nil:
      result.liveFonts += old.liveFonts
      result.liveWindows += old.liveMeasureWindows
  result.listViewports = win.lists.len
  for list in win.lists.values: result.scrollTicks = list.scrollbars
  result.parkedRows = win.resources.liveGroups()
  result.reusedRows = win.reusedBorrows
  for handle, entity in win.current:
    if entity.row.isSome: inc result.liveRows
  result.liveRoots += ord(win.host.backendOwnerActive(win.lease))
  for control in win.controls.values:
    result.liveRoots += ord(controlsByCookie.getOrDefault(control.cookie) == control)
  for control in win.prepared.values:
    result.liveRoots += ord(controlsByCookie.getOrDefault(control.cookie) == control)

when defined(leafProtocolProbes):
  proc fieldAnnotationCountsForTest*(win:Win32Backend):tuple[services,windows:int] =
    win.checkOwner()
    win.annotations.counts()
