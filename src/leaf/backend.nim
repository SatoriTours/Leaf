## Backend-neutral native protocol: capabilities, typed update batches, entity
## handles and the synchronous Backend / Host contracts.
##
## This module owns no platform lifecycle, no FFI and no graphics imports. It
## turns the validated typed properties from `styles.nim` into the exact data a
## native backend needs, and declares which of those properties that backend
## can honour. Callbacks, Node references and native pointers never appear here.
import std/[tables, hashes, options, sets, unicode]
import ./[core, styles, list_protocol, navigation_protocol, graphics, canvas_input,
  overlay_protocol, select_protocol, popover_protocol, scroll_area_protocol, gallery_navigation_protocol]
# `HostListProps` is a pure owned value; the backend stores the same type the
# host wire uses, without importing `host_protocol` (which would be a cycle).
export list_protocol, navigation_protocol

type
  CapabilityMode* = enum
    ## `compatible` degrades known decorations with a structured issue;
    ## `strict` refuses any undeclared property before mounting.
    compatible, strict

  NodeHandle* = distinct uint64
    ## Opaque, checked entity identity. Never a Nim object address.

  NativeRowBinding* = object
    ## Typed identity of one row root that is a direct child of a virtual list.
    ## A pure owned value: the root handle is the record/op/entity handle, and
    ## `itemIndex` is the list item index, never an active sibling position.
    ## `none` means "does not carry a direct list row", not "delete a subtree".
    listHandle*: NodeHandle
    sourceGeneration*: uint64
    itemIndex*: int
    itemKey*: string

  CapabilityIssue* = object
    nodeId*: string
    property*: string
    reason*: string

  LayoutFeature* = enum
    ## Required layout features. A backend that does not declare one must be
    ## rejected rather than silently approximating it.
    lfGap, lfPadding, lfWidth, lfHeight, lfFlexGrow, lfAlign, lfJustify,
    lfOverflow, lfMinMax, lfFlexShrink

  DecorationFeature* = enum
    ## Purely decorative properties: unknown/undeclared ones may degrade.
    dfColor, dfBackground, dfBorderColor, dfRadius, dfBorderWidth,
    dfOpacity, dfFontSize, dfWeight

  ControlFeature* = enum
    ## Explicit control behaviours a backend must declare. These are required
    ## capabilities: an undeclared one is rejected, never degraded.
    cfInputReset, cfInputMultiline, cfCheckState, cfStandardVectorButton, cfGalleryImageDecode, cfGalleryStructuredInputs, cfGalleryActions, cfGalleryNavigation, cfGalleryData, cfGalleryMessages, cfGalleryDocuments, cfGalleryVisuals, cfGalleryWorkspace, cfGallerySpeech, cfGalleryOfflineSpeech

  PopoverFeature* = enum
    ## Explicit non-modal popover behaviours a backend must declare. Required:
    ## an undeclared feature is rejected, never degraded into an inline panel.
    pfNonModal

  ScrollAreaFeature* = enum
    ## Explicit scroll-area behaviours a backend must declare. Required: an
    ## undeclared feature is rejected, never degraded into an inline clip.
    saVertical

  SelectFeature* = enum
    ## Explicit select behaviours a backend must declare. Required: an
    ## undeclared feature is rejected, never degraded into an inline list.
    sfSingle

  BackendCapabilities* = object
    ## Everything a backend explicitly supports. Extended enum values are
    ## listed individually so supporting `justify` never implies `around`.
    kinds*: set[NodeKind]
    layouts*: set[LayoutFeature]
    alignments*: set[Align]
    justifications*: set[Justify]
    overflows*: set[Overflow]
    plainContainerBackground*: bool ## Opaque fill only within ordinary clipping page containers.
    plainNativeColors*: bool ## Opaque ink/fill on ordinary STATIC text and EDIT only.
    plainCheckboxFonts*: bool ## Bounded caption font of a stock two-state checkbox only.
    plainNativeFontSize*, plainNativeFontWeight*: bool ## Independent fields on ordinary widgets.
    plainNativeFonts*: bool ## Bounded font_size/weight on stock text, EDIT and button.
    plainBooleansOnly*: bool ## No radio, glyph or tri-state projection onto a boolean field.
    untitledContainersOnly*: bool ## Ordinary row/column titles are unsupported.
    namedMessageViewport*: bool ## Independent named ScrollArea message follow/unread contract.
    titledContainerRoles*: set[UiRole] ## Explicit named semantic group or typed popup root; default empty.
    plainContainerScroll*: bool ## Per-axis overflow on ordinary native page rows/columns only.
    plainVisibleOnly*: bool ## visible is restricted to ordinary native container subtrees.
    decorations*: set[DecorationFeature]
    variants*: set[ControlVariant]
    kindVariants*: array[NodeKind, set[ControlVariant]]
      ## Additional variants supported only by a specific control kind.
    controls*: set[ControlFeature]
    standardUi*: set[UiRole]
    overlays*: set[OverlayKind]
    scrollAreas*: set[ScrollAreaFeature]
      ## Real scrollable viewports a backend hosts; an undeclared axis is
      ## rejected instead of turning hidden overflow into a fake scroll.
    selects*: set[SelectFeature]
    popovers*: set[PopoverFeature]
      ## Owned non-modal anchored panel features.
      ## Anchored non-modal select features hosted as a real owned popup.
      ## Modal overlay kinds this backend hosts in a real owned window. An
      ## undeclared kind is rejected, never rendered as an ordinary container.

  MountedEntity* = object
    ## Backend-visible accepted entity. `props` are the complete normalized
    ## properties; `index` is the sibling position in the accepted tree.
    handle*: NodeHandle
    parent*: NodeHandle
    nodeId*: string
    kind*: NodeKind
    props*: NormalizedProps
    navigation*: Option[HostNavigationProps]
    canvas*: Option[CanvasFrame]
    list*: Option[HostListProps]
      ## Complete typed list description; `none` for ordinary controls.
    row*: Option[NativeRowBinding]
      ## Set only on a list's direct row root.
    overlay*: Option[OverlayProps]
      ## Complete typed modal overlay description; none for ordinary nodes.
    select*: Option[SelectProps]
      ## Complete typed select description; none for ordinary nodes.
    popover*: Option[PopoverProps]
      ## Complete typed popover description; none for ordinary nodes.
    index*: int
    surfaceBoundary*: bool ## Raw title/variant can be lost in effective props.
    requestedPageFill*: Option[Rgba] ## Adapter declaration across ancestor-only deltas.
    workspaceHides*: seq[uint64] ## Accepted workspace roots only, aligned by panel ID.

  UpdateKind* = enum
    opCreate, opUpdate, opMove, opRemove

  UpdateOp* = object
    surfaceBoundary*: bool ## Replayed with the effective props; not native painter state.
    ## A single batch operation. create/update carry complete typed properties;
    ## there is no callback, Node reference or platform pointer. `opRemove` is
    ## authoritative by `handle`; its `index` is historical and must not be
    ## used for sibling positioning.
    kind*: UpdateKind
    handle*: NodeHandle
    parent*: NodeHandle
    index*: int
    nodeId*: string
    nodeKind*: NodeKind
    props*: NormalizedProps
    navigation*: Option[HostNavigationProps]
    canvas*: Option[CanvasFrame]
    list*: Option[HostListProps]
      ## create/update carry the accepted list facts (`none` for ordinary
      ## controls); move/remove never use it.
    row*: Option[NativeRowBinding]
      ## create/update/move carry the row binding of a list row root (`none`
      ## otherwise). The native host consumes this owned sidecar directly.

    overlay*: Option[OverlayProps]
      ## create/update carry the accepted overlay description (none for
      ## ordinary nodes); move/remove never use it.

    select*: Option[SelectProps]
      ## create/update carry the accepted single-select description; a stale
      ## request refers to it by option key, never by display index.

    popover*: Option[PopoverProps]
      ## create/update carry the accepted popover description and its accepted
      ## open state; every dismissal is a request recorded by the host.

  RowSlotTable* = Table[NodeHandle, tuple[indexes: HashSet[int],
    keys: HashSet[string]]]
    ## Per-list row slot accounting shared by the host reconciler and the native
    ## adapter, so both gates apply the same uniqueness rule.

  HostChildOrder* = object
    parent*:NodeHandle
    children*:seq[NodeHandle]
  HostAcceptedDelta* = object
    revision*:uint64
    upserts*:seq[MountedEntity]
    removals*:seq[NodeHandle]
    orders*:seq[HostChildOrder]
    issues*:seq[CapabilityIssue]
  UpdateBatch* = object
    revision*: uint64
    ops*: seq[UpdateOp]
    isDelta*:bool
    finalOrders*:seq[HostChildOrder]

  EventSettlement* = object
    ## UI metadata emitted after an event has been handled and the Runtime
    ## scope has fully returned. It carries no Node, callback or native handle
    ## beyond the opaque entity handle.
    sessionId*: uint64
    mountGeneration*: uint64
    bindingGeneration*: uint64
    sequence*: uint64
    revision*: uint64
    handle*: NodeHandle
    props*: NormalizedProps
    workspaceRejected*: bool ## Business delivery refused; the native lease still settles.

  Backend* = ref object
    ## Synchronous backend contract. `prepare` must not mutate visible entities;
    ## `restore` remounts the accepted descriptions and rebuilds listener
    ## identity. A1 does not run platform lifecycle.
    capabilities*: BackendCapabilities
    prepare*: proc(batch: UpdateBatch) {.closure.}
    apply*: proc(batch: UpdateBatch) {.closure.}
    discardPrepared*: proc() {.closure.}
    restore*: proc(entities: Table[NodeHandle, MountedEntity]) {.closure.}
    dispose*: proc() {.closure.}
    accepted*: proc(entities: Table[NodeHandle, MountedEntity],
                     revision: uint64) {.closure, raises: [].}
    acceptedDelta*:proc(delta:HostAcceptedDelta) {.closure,raises:[].}
    rebind*: proc(sessionId, mountGeneration: uint64) {.closure.}
    bindingValid*: proc(handle: NodeHandle, bindingGeneration: uint64): bool {.closure.}
    settle*: proc(value: EventSettlement) {.closure.}
    projectCanvasInput*: proc(handle: NodeHandle, source: CanvasPointerEvent): Option[CanvasDelivery] {.closure.}
      ## Pure native identity/projection lookup at ordinary delivery time. Never
      ## called by enqueue/WndProc, and never stores application callbacks.
    sessionOwner: uint64
    sessionCounter: uint64

  HostContext* = object
    sessionId*: uint64
    mountGeneration*: uint64
    contentWidth*, contentHeight*: float64
    scale*: float64

const NoHandle* = NodeHandle(0)

func toUpdateOp*(entity: MountedEntity, kind: UpdateKind): UpdateOp =
  ## Live deltas and accepted-state replay must carry identical sidecars.
  UpdateOp(kind: kind, handle: entity.handle, parent: entity.parent,
      index: entity.index, nodeKind: entity.kind, nodeId: entity.nodeId,
      surfaceBoundary: entity.surfaceBoundary, props: entity.props, list: entity.list, row: entity.row,
      navigation: entity.navigation, canvas: entity.canvas,
      overlay: entity.overlay, select: entity.select, popover: entity.popover)

func workspaceMeta*(entity:MountedEntity):Option[WorkspaceMeta] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.workspace
  else:none(WorkspaceMeta)

func workspacePiece*(entity:MountedEntity):Option[WorkspacePiece] =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.workspacePiece
  else:none(WorkspacePiece)

proc carryWorkspaceHides*(next:var MountedEntity,previous:MountedEntity,revision:uint64) =
  ## Prepare only. A stable panel ID retains its last visible→hidden revision
  ## even after resurfacing. No HWND/control binding is retired by visibility.
  let model=next.workspaceMeta
  if model.isNone:return
  let old=previous.workspaceMeta
  next.workspaceHides=newSeq[uint64](model.get.panels.len)
  if old.isNone:return
  for i,panel in model.get.panels:
    for j,was in old.get.panels:
      if panel.id!=was.id:continue
      if j<previous.workspaceHides.len:next.workspaceHides[i]=previous.workspaceHides[j]
      if old.get.layout.workspaceVisible(panel.id) and not model.get.layout.workspaceVisible(panel.id):
        next.workspaceHides[i]=revision
      break

proc reserveSession*(backend: Backend): uint64 =
  ## Claim this instance's resources before mounting. A Backend cannot be
  ## shared by live sessions, including sessions on different Runtimes.
  if backend.sessionOwner != 0: fail("backend already owned by a session")
  inc backend.sessionCounter
  backend.sessionOwner = backend.sessionCounter
  backend.sessionOwner

proc ownsSession*(backend: Backend, owner: uint64): bool =
  owner != 0 and backend.sessionOwner == owner

proc releaseSession*(backend: Backend, owner: uint64) =
  ## Release only after resources have been disposed successfully. A stale
  ## owner cannot release a later session's reservation.
  if backend.ownsSession(owner): backend.sessionOwner = 0

proc `==`*(a, b: NodeHandle): bool {.borrow.}
proc `<`*(a, b: NodeHandle): bool {.borrow.}
proc hash*(handle: NodeHandle): Hash {.borrow.}
proc cmp*(a, b: NodeHandle): int = cmp(uint64(a), uint64(b))
proc `$`*(handle: NodeHandle): string = $uint64(handle)
proc raw*(handle: NodeHandle): uint64 = uint64(handle)

proc rowBindingReason*(binding: NativeRowBinding, meta: HostListProps,
                       parent, root: NodeHandle): string =
  ## "" when one row binding is internally consistent for `parent`/`root`.
  ## Shared by every gate so the shape rules cannot drift.
  if binding.listHandle == NoHandle: return "row binding has no list handle"
  if root == NoHandle: return "row binding has no row root"
  if parent != binding.listHandle:
    return "row root is not a direct child of its list"
  if meta.sourceGeneration != binding.sourceGeneration:
    return "row binding is stale for its list source"
  if binding.itemIndex < 0 or binding.itemIndex >= meta.itemCount:
    return "row index is outside its list source"
  if binding.itemKey.len > MaxStringBytes: return "row key exceeds 1 MiB"
  if validateUtf8(binding.itemKey) != -1: return "row key is not valid UTF-8"
  ""

proc reserveRowSlot*(slots: var RowSlotTable, binding: NativeRowBinding): string =
  ## Reserve one (index, key) pair inside its list. Returns "" when it is free,
  ## otherwise the structured reason; shared by both candidate gates.
  var entry = slots.mgetOrPut(binding.listHandle,
    (initHashSet[int](), initHashSet[string]()))
  if binding.itemIndex in entry.indexes: return "duplicate row index in one list"
  if binding.itemKey in entry.keys: return "duplicate row key in one list"
  entry.indexes.incl(binding.itemIndex)
  entry.keys.incl(binding.itemKey)
  slots[binding.listHandle] = entry
  ""

proc canvasMetadataReason*(kind: NodeKind, frame: Option[CanvasFrame]): string =
  if (kind == NodeKind.canvasHost) != frame.isSome:
    return "Canvas frame must belong to a Canvas host"
  if frame.isSome and frame.get.isNil: return "Canvas frame is missing"
  ""

proc fullCapabilities*(): BackendCapabilities =
  ## Capabilities of a backend that supports every A1 property. Backends should
  ## start from this and remove what they cannot honour.
  BackendCapabilities(
    kinds: {column, row, text, button, input, checkbox, toggle, progress, tag,
      separator, spinner, virtualList, navigation, canvasHost},
    layouts: {lfGap, lfPadding, lfWidth, lfHeight, lfFlexGrow, lfAlign,
      lfJustify, lfOverflow, lfMinMax, lfFlexShrink},
    alignments: {alignStart, alignEnd, alignCenter, alignStretch},
    justifications: {justifyStart, justifyEnd, justifyCenter, justifyBetween,
      justifyAround, justifyEvenly},
    overflows: {overflowScroll, overflowHidden, overflowVisible},
    decorations: {dfColor, dfBackground, dfBorderColor, dfRadius, dfBorderWidth,
      dfOpacity, dfFontSize, dfWeight},
    variants: {variantDefault, variantPrimary, variantDanger, variantSuccess,
      variantWarning, variantInfo, variantOutline, variantGhost, variantSecondary},
    controls: {cfInputReset, cfInputMultiline},
    standardUi: {low(UiRole)..high(UiRole)},
    scrollAreas: {saVertical},
    overlays: {low(OverlayKind)..high(OverlayKind)})

proc supportsVariant(capabilities: BackendCapabilities, variant: ControlVariant,
                     kind: Option[NodeKind]): bool =
  variant in capabilities.variants or
    (kind.isSome and variant in capabilities.kindVariants[kind.get])

func visibleOverflow*(p: LayoutProps): bool =
  p.overflow.get(overflowHidden) == overflowVisible

func scrollOverflow*(p: LayoutProps): bool =
  p.overflow.get(overflowHidden) == overflowScroll

func specialOverflowDomain(e: MountedEntity): bool =
  e.kind in {NodeKind.navigation, NodeKind.virtualList, NodeKind.canvasHost} or
    e.props.standardUi.isSome or e.row.isSome or e.overlay.isSome or
    e.select.isSome or e.popover.isSome or e.list.isSome or e.navigation.isSome or e.canvas.isSome

func plainPageContainer*(e: MountedEntity, allowScroll: bool): bool =
  e.kind in {NodeKind.row, NodeKind.column} and not e.surfaceBoundary and
    not e.specialOverflowDomain and
    (e.props.layout.overflow.get(overflowHidden) == overflowHidden or
      (allowScroll and e.props.layout.scrollOverflow)) and
    e.props.control.variant.get(variantDefault) == variantDefault and
    e.props.control.radioValue.isNone and e.props.control.readingRole == ReadingRole.none and
    e.props.control.label.get("").len == 0 and e.props.accessibility.label.get("").len == 0

func plainPageContainer*(e: MountedEntity): bool = e.plainPageContainer(false)

proc checkVisibleOwner(e: MountedEntity, text = "") =
  if e.kind notin {NodeKind.row, NodeKind.column} or e.specialOverflowDomain or
      e.props.decoration != default(DecorationProps) or
      e.props.control.variant.get(variantDefault) != variantDefault or
      text.len != 0 or e.props.control.label.get("").len != 0 or
      e.props.accessibility.label.get("").len != 0:
    fail("overflow=visible requires a plain undecorated row or column: " & e.nodeId)

proc overflowMembers*(nodes: Table[NodeHandle, MountedEntity], includeScroll: bool): HashSet[NodeHandle] =
  ## Validate only the owner's branch; unrelated special siblings stay legal.
  template scoped(n: MountedEntity): bool =
    n.props.layout.visibleOverflow or (includeScroll and n.props.layout.scrollOverflow)
  for node in nodes.values:
    let owner = scoped(node)
    if node.props.layout.visibleOverflow: node.checkVisibleOwner()
    if includeScroll and node.props.layout.scrollOverflow and not node.plainPageContainer(true):
      fail("overflow=scroll requires an ordinary page row or column: " & node.nodeId)
    var current = node
    for depth in 0..MaxDepth:
      if scoped(current):
        if node.specialOverflowDomain:
          fail("special native domain inside page overflow: " & node.nodeId)
        result.incl(node.handle)
      if owner:
        if current.specialOverflowDomain:
          fail("page overflow inside special native domain: " & node.nodeId)
        result.incl(current.handle)
      if current.parent == NoHandle: break
      current = nodes.getOrDefault(current.parent)
      if current.handle == NoHandle or depth == MaxDepth: fail("invalid page overflow ancestry")

proc visibleMembers*(nodes: Table[NodeHandle, MountedEntity]): HashSet[NodeHandle] =
  overflowMembers(nodes, false)

const MaxPlainFontDip* = 256.0

func supportsColor(c: BackendCapabilities, field: DecorationFeature,
                   p: NormalizedProps, kind: Option[NodeKind], blockedSurface = false): bool =
  if field in c.decorations: return true
  if field == dfBackground and c.plainContainerBackground and kind.isSome and
      kind.get in {NodeKind.row, NodeKind.column} and not blockedSurface and plainPageContainer(MountedEntity(kind: kind.get, props: p), c.plainContainerScroll):
    return p.decoration.background.isSome and p.decoration.background.get.a == 255
  if not c.plainNativeColors or kind.isNone or kind.get notin {NodeKind.text, NodeKind.input} or
      p.standardUi.isSome or p.control.readingRole != ReadingRole.none: return false
  let color = if field == dfColor: p.decoration.color else: p.decoration.background
  color.isSome and color.get.a == 255

func plainCheckCaption(p: NormalizedProps): bool =
  # checked absent is the stock unchecked default, not a third state.
  p.standardUi.isNone and p.control.checkState.isNone and p.control.radioValue.isNone and
    p.control.variant.get(variantDefault) == variantDefault and
    p.control.buttonIcon == ButtonIcon.none and not p.control.buttonLeading and
    p.control.readingRole == ReadingRole.none and not p.control.multiline.get(false)

func supportsFont*(c: BackendCapabilities, field: DecorationFeature,
                  p: NormalizedProps, kind: Option[NodeKind], checkSidecar=false): bool =
  if field in c.decorations: return true
  let stockCheck = c.plainCheckboxFonts and kind == some(NodeKind.checkbox) and
    not checkSidecar and p.plainCheckCaption
  let stockFont = ((c.plainNativeFontSize and field == dfFontSize) or
      (c.plainNativeFontWeight and field == dfWeight)) and
    p.control.buttonIcon == ButtonIcon.none and not p.control.buttonLeading
  let plainWidget = (c.plainNativeFonts or stockFont) and kind.isSome and
    kind.get in {NodeKind.text, NodeKind.input, NodeKind.button}
  if not (stockCheck or plainWidget) or
      p.standardUi.isSome or p.control.readingRole != ReadingRole.none or
      (p.control.multiline.get(false) and kind.get != NodeKind.input): return false
  field == dfWeight or (field == dfFontSize and
    p.decoration.fontSize.get(0.0) in 1.0..MaxPlainFontDip)

proc checkTypedCapabilities*(nodeId:string,kind:NodeKind,props:NormalizedProps,capabilities:BackendCapabilities,mode=compatible,
    overlay= none(OverlayProps),select= none(SelectProps),
    popover= none(PopoverProps), text = "", blockedSurface = false, checkSidecar=false):seq[CapabilityIssue]=
  var issues: seq[CapabilityIssue]
  if capabilities.plainContainerBackground and kind == NodeKind.row and
      props.control.radioValue.isSome and props.standardUi.isNone:
    # This is not a valid ordinary row. Initial hostCompatible snapshots
    # omit its unowned radio_value; fail on the raw declaration before attach.
    fail("radio value on a row requires a radio group: " & nodeId)
  if capabilities.plainCheckboxFonts and kind==NodeKind.checkbox and props.standardUi.isNone and
      props.control.buttonIcon!=ButtonIcon.none and
      (props.decoration.fontSize.isSome or props.decoration.weight.isSome):
    # hostCompatible drops a bare checkbox icon; refuse the contradictory
    # raw request before an initial fullBatch can turn it into a stock caption.
    fail("checkbox caption font requires an ordinary checkbox without an icon: " & nodeId)
  if capabilities.plainBooleansOnly and kind in {NodeKind.checkbox,NodeKind.toggle} and
      (props.control.checked.isNone or props.control.radioValue.isSome or
       props.control.checkState.isSome or props.control.buttonIcon != ButtonIcon.none):
    fail("backend requires a plain boolean control: " & nodeId)
  let standard = props.standardUi
  if capabilities.untitledContainersOnly and standard.isSome and
      (standard.get.role in {UiRole.galleryWorkspace, UiRole.galleryWorkspacePanel} or
       standard.get.workspace.isSome or
       (standard.get.workspacePiece.isSome and standard.get.workspacePiece.get.part == WorkspacePart.body)):
    let u = standard.get
    let root = u.role == UiRole.galleryWorkspace and u.workspace.isSome and u.workspacePiece.isNone
    let body = u.role == UiRole.galleryWorkspacePanel and u.workspace.isNone and
      u.workspacePiece.isSome and u.workspacePiece.get.part == WorkspacePart.body and u.workspacePiece.get.validPiece
    if not (root or body) or kind != NodeKind.column or cfGalleryWorkspace notin capabilities.controls or
        u.role notin capabilities.standardUi or u.role notin capabilities.titledContainerRoles or
        text.len == 0 or props.control.label != some(text) or props.accessibility.label != some(text) or
        overlay.isSome or select.isSome or popover.isSome or u.messageTail.isSome:
      fail("backend does not support this named workspace container: " & nodeId)
    # The independent workspace capability check below validates the layout.
  elif capabilities.untitledContainersOnly and props.standardUi.isSome and props.standardUi.get.messageTail.isSome:
    let u=props.standardUi.get
    if not capabilities.namedMessageViewport or cfGalleryMessages notin capabilities.controls or
        kind!=NodeKind.column or u.role!=UiRole.scrollArea or u.role notin capabilities.standardUi or
        u.role notin capabilities.titledContainerRoles or saVertical notin capabilities.scrollAreas or
        text.len==0 or props.control.label!=some(text) or props.accessibility.label!=some(text) or
        u.toolbarCount!=0 or u.galleryScrollable or overlay.isSome or select.isSome or popover.isSome or
        props.layout.height.isNone or props.layout.height.get.kind!=dkFixed or
        scrollAreaHeightReason(props.layout.height.get.value).len!=0:
      fail("backend does not support this named message viewport: " & nodeId)
  elif capabilities.untitledContainersOnly and kind in {column, row} and text.len != 0:
    let ui = props.standardUi
    var named = false
    if ui.isSome and ui.get.role in capabilities.standardUi and
        ui.get.role in capabilities.titledContainerRoles and
        props.control.label == some(text) and props.accessibility.label == some(text):
      # The sidecar-specific validation below remains authoritative for
      # option lists/placement. No other role inherits these exemptions.
      case ui.get.role
      of UiRole.select:
        if kind == NodeKind.column and overlay.isNone and select.isSome and popover.isNone and sfSingle in capabilities.selects:
          let s = select.get
          named = if s.editable: cfGalleryStructuredInputs in capabilities.controls and text == s.label
            else: text == s.accessibleName
      of UiRole.popover:
        named = kind == NodeKind.column and overlay.isNone and select.isNone and popover.isSome and
          pfNonModal in capabilities.popovers and text == popover.get.name
      of UiRole.dialog, UiRole.alertDialog:
        named = kind == NodeKind.column and overlay.isSome and select.isNone and popover.isNone and
          overlay.get.kind in capabilities.overlays and overlay.get.kind ==
            (if ui.get.role == UiRole.dialog: overlayDialog else: overlayAlertDialog)
      of UiRole.galleryStepperRail, UiRole.galleryTabPanel, UiRole.galleryStatusBar,
          UiRole.galleryToolbar, UiRole.scrollArea:
        let role=ui.get.role
        named=cfGalleryNavigation in capabilities.controls and overlay.isNone and select.isNone and popover.isNone and
          kind==(if role in {UiRole.galleryStatusBar,UiRole.galleryToolbar}:NodeKind.row else:NodeKind.column)
        if role==UiRole.scrollArea:
          let count=ui.get.toolbarCount
          named=named and saVertical in capabilities.scrollAreas and props.layout.height.isSome and
            props.layout.height.get.kind==dkFixed and scrollAreaHeightReason(props.layout.height.get.value).len==0 and
            ((ui.get.galleryScrollable and count==0) or
            (not ui.get.galleryScrollable and count in 1..MaxGalleryChoices and UiRole.galleryToolbar in capabilities.standardUi))
      of UiRole.buttonGroup, UiRole.inputGroup:
        named = kind == NodeKind.row and overlay.isNone and select.isNone and popover.isNone
      of UiRole.alert, UiRole.galleryGroupBox, UiRole.radioGroup:
        named = overlay.isNone and select.isNone and popover.isNone and (kind == NodeKind.column or ui.get.role == UiRole.radioGroup)
      else: discard
    if not named:
      fail("backend does not support titled containers: " & nodeId)
  if capabilities.plainContainerScroll and props.layout.scrollOverflow:
    if text.len != 0 or not plainPageContainer(MountedEntity(kind: kind, props: props,
        overlay: overlay, select: select, popover: popover), true):
      fail("overflow=scroll requires an ordinary page row or column: " & nodeId)
  if capabilities.plainVisibleOnly and props.layout.visibleOverflow:
    checkVisibleOwner(MountedEntity(kind: kind, props: props, nodeId: nodeId,
      overlay: overlay, select: select, popover: popover), text)
  if select.isSome:
    let reason = invalidSelectReason(select.get)
    if reason.len != 0: fail(reason & ": " & nodeId)
    if sfSingle notin capabilities.selects:
      fail("backend does not support single select: " & nodeId)
    if kind notin {column, row}:
      fail("backend cannot host a select popup on this control: " & nodeId)
  if popover.isSome:
    let reason = invalidPopoverReason(popover.get)
    if reason.len != 0: fail(reason & ": " & nodeId)
    if pfNonModal notin capabilities.popovers:
      fail("backend does not support non-modal popover: " & nodeId)
    if kind notin {column, row}:
      fail("backend cannot host a popover panel on this control: " & nodeId)
  if overlay.isSome:
    let reason = invalidOverlayReason(overlay.get)
    if reason.len != 0: fail(reason & ": " & nodeId)
    if overlay.get.kind notin capabilities.overlays:
      fail("backend does not support modal overlay " & $overlay.get.kind & ": " & nodeId)

  proc report(nodeId, property, reason: string) =
    if mode == strict:
      fail("backend capability rejected " & property & " on " & nodeId & ": " & reason)
    issues.add(CapabilityIssue(nodeId: nodeId, property: property, reason: reason))

  if props.control.readingRole in {ReadingRole.messageBody,ReadingRole.messageCaption} and cfGalleryMessages notin capabilities.controls:
    fail("backend does not support compact Message reading: " & nodeId)

  if props.standardUi.isSome and props.standardUi.get.role notin capabilities.standardUi:
    fail("backend does not support required standard UI role: " & nodeId)

  if props.standardUi.isSome and props.standardUi.get.imageSource.isSome and
      cfGalleryImageDecode notin capabilities.controls:
    fail("backend does not support required local image decoding: " & nodeId)

  if props.standardUi.isSome and (props.standardUi.get.slider.isSome or
      props.standardUi.get.calendarDay.len!=0 or props.standardUi.get.readOnly or
      props.standardUi.get.ratingMark!=RatingMark.none or props.standardUi.get.editKeys!=StructuredKeys.none) and
      cfGalleryStructuredInputs notin capabilities.controls:
    fail("backend does not support required structured input: " & nodeId)

  if ((overlay.isSome and overlay.get.dockRight) or
      (props.standardUi.isSome and props.standardUi.get.role in
        {UiRole.galleryMenuTrigger,UiRole.galleryTooltip,UiRole.galleryCommand,
         UiRole.galleryCommandItem,UiRole.galleryToastClose})) and cfGalleryActions notin capabilities.controls:
    fail("backend does not support required Gallery action: " & nodeId)

  if props.standardUi.isSome:
    let ui=props.standardUi.get
    if ui.role in {UiRole.gallerySpeech,UiRole.gallerySpeechStatus} or ui.speechAction.isSome:
      if cfGallerySpeech notin capabilities.controls:fail("backend does not support Desktop SAPI Speech: " & nodeId)
      if ui.role==UiRole.gallerySpeech and
          (kind!=NodeKind.column or ui.speech.isNone or not ui.speech.get.validSpeechConfig):
        fail("Speech requires a typed Desktop configuration")
    if ui.role in {UiRole.galleryOfflineSpeech,UiRole.galleryOfflineSpeechStatus} or ui.offlineSpeechAction.isSome:
      if cfGalleryOfflineSpeech notin capabilities.controls:
        fail("backend does not support Linux offline speech: " & nodeId)
      if ui.role==UiRole.galleryOfflineSpeech and kind!=NodeKind.column:
        fail("offline Speech requires a column")
      if ui.role==UiRole.galleryOfflineSpeechStatus and kind!=NodeKind.text:
        fail("offline Speech status requires text")
      if ui.offlineSpeechAction.isSome and kind!=NodeKind.button:
        fail("offline Speech action requires a button")
    if ui.role in {UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.galleryWorkspaceDivider,
                   UiRole.galleryWorkspaceStatus} or ui.workspacePiece.isSome:
      if cfGalleryWorkspace notin capabilities.controls:
        fail("backend does not support native Gallery workspace: " & nodeId)
      if ui.role==UiRole.galleryWorkspace:
        if kind!=NodeKind.column or ui.workspace.isNone:fail("workspace requires a typed layout")
        let meta=ui.workspace.get
        try:validateWorkspace(meta.layout,meta.panels)
        except ValueError:fail("invalid workspace layout")
      elif ui.workspacePiece.isNone or not ui.workspacePiece.get.validPiece:
        fail("missing typed workspace piece")
    if ui.role in {UiRole.galleryChartCanvas,UiRole.galleryCarousel} or ui.carouselButton.isSome:
      if cfGalleryVisuals notin capabilities.controls:
        fail("backend does not support native Gallery visuals: " & nodeId)
      if ui.role==UiRole.galleryChartCanvas and (kind!=NodeKind.canvasHost or ui.chart.isNone):
        fail("chart requires a typed Canvas model")
      if ui.role==UiRole.galleryCarousel and (kind!=NodeKind.column or ui.carousel.isNone):
        fail("carousel requires a typed container")
      try:
        if ui.chart.isSome:validateChart(ui.chart.get)
        if ui.carousel.isSome:validateCarousel(ui.carousel.get)
      except ValueError:fail("invalid Chart/Carousel semantics: " & nodeId)
    if ui.role in {UiRole.galleryDocument,UiRole.galleryDocumentGutter}:
      if cfGalleryDocuments notin capabilities.controls:
        fail("backend does not support native Gallery documents: " & nodeId)
      if ui.role==UiRole.galleryDocument:
        if kind!=NodeKind.input or ui.document.isNone or not props.control.multiline.get(false) or
            (ui.document.get.mode!=DocumentMode.editor and not ui.readOnly):
          fail("missing native document semantics: " & nodeId)
        try:validateDocumentProps(props.control.value.get(""),ui.document.get)
        except ValueError:fail("invalid native document: " & nodeId)
    elif ui.document.isSome:fail("document metadata requires the document role")
    if (ui.messageTail.isSome or ui.historyGeneration.isSome or ui.role in {UiRole.galleryBubble,UiRole.galleryMessage,UiRole.galleryQuestionnaire}) and
        cfGalleryMessages notin capabilities.controls:
      fail("backend does not support native Gallery messaging: " & nodeId)
    if ui.role in {UiRole.galleryData,UiRole.galleryVirtualViewport} and cfGalleryData notin capabilities.controls:
      fail("backend does not support native Gallery data semantics: " & nodeId)
    if ui.role==UiRole.galleryData:
      if kind!=NodeKind.tag or ui.data.isNone:fail("Gallery data requires a data payload: " & nodeId)
      try:validateData(ui.data.get)
      except ValueError:fail("invalid Gallery data: " & nodeId)
    elif ui.data.isSome:fail("Gallery data on an unrelated role: " & nodeId)
  if props.standardUi.isSome and (props.standardUi.get.toolbarCount>0 or props.standardUi.get.role in
      {UiRole.galleryDisclosure,UiRole.galleryDisclosureTrigger,UiRole.galleryTabStrip,UiRole.galleryTabPanel,
       UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.gallerySplit,UiRole.galleryDivider,UiRole.galleryStepperRail}) and
      cfGalleryNavigation notin capabilities.controls:
    fail("backend does not support required Gallery navigation: " & nodeId)

  if select.isSome and select.get.editable and cfGalleryStructuredInputs notin capabilities.controls:
    fail("backend does not support required editable select: " & nodeId)

  if props.control.checkState.isSome and cfCheckState notin capabilities.controls:
    fail("backend does not support required tri-state checkbox: " & nodeId)
  if kind == NodeKind.button and props.standardUi.isSome and
      props.control.buttonIcon != ButtonIcon.none and cfStandardVectorButton notin capabilities.controls:
    fail("backend does not support required standard button vector: " & nodeId)

  if props.standardUi.isSome and
      props.standardUi.get.role in {UiRole.scrollArea, UiRole.scrollAreaContent}:
    # A scroll area is a real viewport, never a clip fallback: the backend must
    # declare the axis and the root must carry an explicit finite height.
    if saVertical notin capabilities.scrollAreas:
      fail("backend does not support a vertical scroll area: " & nodeId)
    if props.standardUi.get.role == UiRole.scrollArea:
      if kind != NodeKind.column:
        fail("scroll area must be a column: " & nodeId)
      if props.layout.height.isNone or props.layout.height.get.kind != dkFixed:
        fail("scroll area requires an explicit finite height: " & nodeId)
      let reason = scrollAreaHeightReason(props.layout.height.get.value)
      if reason.len != 0: fail(reason & ": " & nodeId)

  if kind notin capabilities.kinds:
    fail("backend does not support control " & kind.kindName & ": " & nodeId)

  template requireLayout(feature: LayoutFeature, property: string) =
    if feature notin capabilities.layouts:
      fail("backend does not support required layout " & property & ": " & nodeId)

  if props.layout.gap.isSome: requireLayout(lfGap, "gap")
  if props.layout.padding.isSome: requireLayout(lfPadding, "padding")
  if props.layout.paddingX.isSome: requireLayout(lfPadding, "px")
  if props.layout.paddingY.isSome: requireLayout(lfPadding, "py")
  if props.layout.width.isSome: requireLayout(lfWidth, "width")
  if props.layout.height.isSome: requireLayout(lfHeight, "height")
  if props.layout.flexGrow.isSome: requireLayout(lfFlexGrow, "flex_grow")
  if props.layout.align.isSome: requireLayout(lfAlign, "align")
  if props.layout.justify.isSome: requireLayout(lfJustify, "justify")
  if props.layout.overflow.isSome: requireLayout(lfOverflow, "overflow")
  if props.layout.minWidth.isSome or props.layout.minHeight.isSome or
      props.layout.maxWidth.isSome or props.layout.maxHeight.isSome:
    requireLayout(lfMinMax, "min/max")
  if props.layout.flexShrink.isSome: requireLayout(lfFlexShrink, "flex_shrink")

  if props.layout.align.isSome and props.layout.align.get notin capabilities.alignments:
    fail("backend does not support alignment " & $props.layout.align.get & ": " & nodeId)
  if props.layout.justify.isSome and
      props.layout.justify.get notin capabilities.justifications:
    fail("backend does not support justification " &
      $props.layout.justify.get & ": " & nodeId)
  if props.layout.overflow.isSome and
      props.layout.overflow.get notin capabilities.overflows and
      not (capabilities.plainContainerScroll and props.layout.scrollOverflow):
    fail("backend does not support overflow " & $props.layout.overflow.get & ": " & nodeId)

  if props.decoration.color.isSome and not supportsColor(capabilities, dfColor, props, some(kind)):
    report(nodeId, "color", if capabilities.plainNativeColors and props.decoration.color.get.a != 255:
      "native colors must be opaque" else: "decoration not supported")
  if props.decoration.background.isSome and not supportsColor(capabilities, dfBackground, props, some(kind),
      blockedSurface or text.len != 0 or overlay.isSome or select.isSome or popover.isSome):
    report(nodeId, "background", if capabilities.plainNativeColors and props.decoration.background.get.a != 255:
      "native colors must be opaque" else: "decoration not supported")
  if props.decoration.borderColor.isSome and dfBorderColor notin capabilities.decorations:
    report(nodeId, "border_color", "decoration not supported")
  if props.decoration.radius.isSome and dfRadius notin capabilities.decorations:
    report(nodeId, "radius", "decoration not supported")
  if props.decoration.borderWidth.isSome and dfBorderWidth notin capabilities.decorations:
    report(nodeId, "border_width", "decoration not supported")
  if props.decoration.opacity.isSome and dfOpacity notin capabilities.decorations:
    report(nodeId, "opacity", "decoration not supported")
  if props.decoration.fontSize.isSome and not supportsFont(capabilities, dfFontSize, props, some(kind), checkSidecar):
    let reason = if (capabilities.plainNativeFonts or capabilities.plainNativeFontSize) and
        not (props.decoration.fontSize.get in 1.0..MaxPlainFontDip): "native font_size must be 1..256 DIP"
      else: "decoration not supported"
    report(nodeId, "font_size", reason)
  if props.decoration.weight.isSome and not supportsFont(capabilities, dfWeight, props, some(kind), checkSidecar):
    report(nodeId, "weight", "decoration not supported")
  if props.control.variant.isSome and
      not supportsVariant(capabilities, props.control.variant.get, some(kind)):
    report(nodeId, "variant", "variant not supported")
  # Required control behaviour: never degraded, even in compatible mode.
  if props.control.resetToken.isSome and props.control.resetToken.get != 0 and
      cfInputReset notin capabilities.controls:
    fail("backend does not support input reset token: " & nodeId)

  if props.control.multiline.get(false) and cfInputMultiline notin capabilities.controls:
    fail("backend does not support multiline input: " & nodeId)

  issues

proc checkCapabilities*(root: MountedNode, capabilities: BackendCapabilities,
                        mode = compatible): seq[CapabilityIssue] =
  ## Validate a mounted tree against a backend's declared capabilities.
  ## Missing required controls, required layout, extended enum values and
  ## min/max/flex_shrink are always `UiError`. Undeclared decorations and
  ## variants return structured issues in `compatible` and raise in `strict`.
  var issues: seq[CapabilityIssue]

  proc visit(mounted: MountedNode, inVisible = false, inSpecial = false, blockedSurface = false) =
    let props = normalizeProps(mounted.node)
    let e = MountedEntity(kind: mounted.node.kind, props: props, overlay: mounted.node.overlayProps,
      select: mounted.node.selectProps, popover: mounted.node.popoverProps)
    let visible = (capabilities.plainVisibleOnly and props.layout.visibleOverflow) or
      (capabilities.plainContainerScroll and props.layout.scrollOverflow)
    let special = (capabilities.plainVisibleOnly or capabilities.plainContainerScroll) and e.specialOverflowDomain
    if (inVisible and special) or (inSpecial and visible):
      fail("page overflow crosses a native domain: " & mounted.id)
    issues.add(checkTypedCapabilities(mounted.id, e.kind, props, capabilities, mode,
      e.overlay, e.select, e.popover, mounted.node.text, blockedSurface))
    let boundary = capabilities.plainContainerBackground and
      (not e.plainPageContainer(capabilities.plainContainerScroll) or mounted.node.text.len != 0)
    for child in mounted.children: visit(child, inVisible or visible, inSpecial or special, blockedSurface or boundary)

  visit(root)
  issues

proc effectiveProps*(capabilities: BackendCapabilities,
                     props: NormalizedProps,
                     kind = none(NodeKind), blockedSurface = false, checkSidecar=false): NormalizedProps =
  ## Typed capability adapter: remove decorations and variants this backend did
  ## not declare, so each backend applies its own effective properties without
  ## re-parsing strings. Required layout is left untouched and must already
  ## have passed `checkCapabilities`. Omitted kind retains the legacy global-only
  ## filtering contract; native adapters pass the real kind for scoped variants.
  result = props
  if props.standardUi.isSome and props.standardUi.get.role notin capabilities.standardUi:
    fail("cannot discard required standard UI semantics")
  if not supportsColor(capabilities, dfColor, props, kind): result.decoration.color = none(Rgba)
  if not supportsColor(capabilities, dfBackground, props, kind, blockedSurface): result.decoration.background = none(Rgba)
  if dfBorderColor notin capabilities.decorations: result.decoration.borderColor = none(Rgba)
  if dfRadius notin capabilities.decorations: result.decoration.radius = none(float64)
  if dfBorderWidth notin capabilities.decorations: result.decoration.borderWidth = none(float64)
  if dfOpacity notin capabilities.decorations: result.decoration.opacity = none(float64)
  if not supportsFont(capabilities, dfFontSize, props, kind, checkSidecar): result.decoration.fontSize = none(float64)
  if not supportsFont(capabilities, dfWeight, props, kind, checkSidecar): result.decoration.weight = none(FontWeight)
  if result.control.variant.isSome and
      not supportsVariant(capabilities, result.control.variant.get, kind):
    result.control.variant = none(ControlVariant)
