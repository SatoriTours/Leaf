## Synchronous Android Views adapter. Only immutable typed operations and DIP
## geometry cross the platform seam; business closures stay in BackendSession.
## Containers, labels and buttons use the basic seam. Input/reset is enabled
## only by a platform that supplies the editor effects. A list platform must
## explicitly opt in to typed row geometry; the older ABI never gains it.
import std/[tables, sets, algorithm, math, options, strutils, sequtils]
import ../../[core, styles, backend, backend_session, native_layout, native_edit, visual_change]
import ../../[gallery_action_protocol, overlay_protocol, popover_protocol, scroll_area_protocol, structured_input_protocol, gallery_navigation_protocol, gallery_data_protocol, gallery_message_protocol, gallery_document_protocol]
import ../../[select_protocol,temporal_protocol,format_input_protocol,native_theme,ui_contract,graphics,gallery_chart_protocol,gallery_carousel_protocol]
import ../../ui/[theme,fields]
import ./[editors, list_layout, list_delivery, list_geometry, list_protection, protection_delivery]
export editors

type
  AndroidListGeometryError* = object of UiError
    recoveryFailed*: bool
  AndroidPopoverFrame* = ref object
    root*, trigger*: NodeHandle
    x*, y*: float64
    body*: ref AndroidFrame
  AndroidMessagePlacement* = object
    handle*:NodeHandle
    offset*:float64
    unread*:int
  MessageReceipt = object
    rows:seq[MessageBox]
    unread:seq[string]
    offset,range:float64
    serial:uint64
    reported:int
  AndroidFrame* = object
    session*, mount*, revision*: uint64
    ops*: seq[UpdateOp]
    visual*: bool
    boxes*: seq[LayoutBox]
    editorWrites*: seq[AndroidEditorWrite]
    withControls*: bool
    withLists*: bool
    withNavigation*, withMultiline*, withFontSize*, withFontWeight*, withGallery*, withP2*, withActions*: bool
    theme*: NativeTheme
    fields*: Table[NodeHandle,FieldAssociation]
    listProjections*: seq[AndroidListProjection]
    dialog*: ref AndroidFrame
    dialogClosable*, dialogDockRight*: bool
    popover*: AndroidPopoverFrame
    message*:AndroidMessagePlacement
  AndroidPlatform* = object
    measure*: MeasureProc
    stage*: proc(frame: AndroidFrame) {.closure.}
    apply*, discardStage*, dispose*: proc() {.closure.}
    restore*: proc(frame: AndroidFrame) {.closure.}
    restoreGeometry*: proc(frame:AndroidFrame) {.closure.}
    rebind*: proc(session, mount: uint64) {.closure.}
    editEffects*: proc(write:AndroidEditorWrite) {.closure.}
    editorsActive*: proc(active:bool) {.closure.}
    editorSelection*: proc(handle:NodeHandle):Selection16 {.closure.}
    withControls*: bool
    withLists*: bool
    withNavigation*, withMultiline*, withFontSize*, withFontWeight*, withGallery*, withP2*, withActions*: bool
    theme*: NativeTheme
    menu*: proc(handle:NodeHandle,generation:uint64) {.closure.}
    withDisclosure*, withP5Navigation*, withP5Layouts*, withP6Data*, withP7*, withP8Documents*, withP8Visuals*, withP8Workspace*, withNamedInputs*, withRangeColor*, withCalendar*, withSelect*: bool
    withVisualIncrement*: bool
  PreparedFrame = ref object
    entities: Table[NodeHandle, MountedEntity]
    frame, replay: AndroidFrame
    visualOnly: bool
    replayIndex: Table[NodeHandle, int]
    page, modal: Table[NodeHandle, MountedEntity]
    modalRoot: NodeHandle
    popupBody: Table[NodeHandle,MountedEntity]
    popupRoot, popupTrigger, popupContent: NodeHandle
    commandQuery, commandViewport, commandOptions: NodeHandle
    commandRunnable: bool
    namedEditor,selectQuery:NodeHandle
    calendarActions,calendarDays:HashSet[NodeHandle]
    stepClicks: HashSet[NodeHandle]
    p5Scrolls: Table[NodeHandle,NodeHandle]
    questionInputs,documentReaders,documentEditors: HashSet[NodeHandle]
    messageViewport,messageBody,messageHistory:NodeHandle
    messageReceipt:MessageReceipt
    workspaceRoot:NodeHandle
    workspacePlan:WorkspacePlan
    workspacePieces:Table[NodeHandle,WorkspacePiece]
    carouselRoot:NodeHandle
    carouselButtons:HashSet[NodeHandle]
  AndroidState = ref object
    platform: AndroidPlatform
    size: DipSize
    session, mount: uint64
    accepted, pending, retired: PreparedFrame
    disposed: bool
    geometryFaulted: bool
    editors: AndroidEditors
    lists: AndroidLists
    protection: AndroidRowProtection
    protectionDelivery: AndroidProtectionDelivery
    scale: float64
    fontEpoch: uint64
    menu: Option[MenuReceipt]
    menuActions: seq[ActionItem]
    # Highest open generation this mount has accepted. Separate from the
    # clearable receipt: consume/frame change/pause never rewind or reuse it.
    menuHighWater: uint64
    toastGates: Table[NodeHandle,ToastGateState]
    dismissQueued, popoverQueued, commandQueued, disclosureQueued, tabQueued, splitQueued, dataQueued: uint64
    historyQueued,unreadQueued,messageScrollSequence,documentLinkQueued:uint64
    workspaceQueued,rangeQueued,calendarQueued:uint64
    carouselGate:CarouselGate
    carouselRevision:uint64
  ToastGateState = object
    generation: uint64
    gate: ToastCloseGate
  AndroidAdapter* = ref object
    protocol*: Backend
    state: AndroidState

const AndroidGalleryRoles* = {UiRole.theme,UiRole.cardTitle,UiRole.button,UiRole.input,UiRole.field,
  UiRole.fieldDescription,UiRole.fieldError,UiRole.label,UiRole.checkbox,UiRole.switch,UiRole.galleryAvatar,UiRole.galleryIcon}

const AndroidP2Roles* = {UiRole.textarea,UiRole.radioGroup,UiRole.radioGroupItem,UiRole.galleryToggle,UiRole.badge,UiRole.galleryTag,UiRole.kbd,UiRole.kbdGroup,UiRole.alert,UiRole.alertTitle,UiRole.alertDescription,UiRole.galleryGroupBox,UiRole.progress,UiRole.skeleton,UiRole.spinner,UiRole.galleryIndeterminateProgress,UiRole.galleryImage}

# ABI15/16 only: the sole implemented Gallery action role. Tooltip, Command,
# Notification and the other P4 roles remain unimplemented on Android.
const AndroidActionRoles* = {UiRole.galleryMenuTrigger,UiRole.galleryToastClose,UiRole.galleryTooltip}

const AndroidDialogRoles* = {UiRole.dialog, UiRole.dialogHeader, UiRole.dialogTitle,
  UiRole.dialogDescription, UiRole.dialogContent, UiRole.dialogFooter, UiRole.dialogClose}

const AndroidPopoverRoles* = {UiRole.popover,UiRole.popoverTrigger,UiRole.popoverContent,UiRole.popoverClose}

const AndroidCommandRoles* = {UiRole.galleryCommand, UiRole.galleryCommandItem,
  UiRole.scrollArea, UiRole.scrollAreaContent}
const AndroidDisclosureRoles* = {UiRole.galleryDisclosure,UiRole.galleryDisclosureTrigger}
const AndroidP5NavigationRoles* = {UiRole.galleryStepperRail, UiRole.galleryTabStrip, UiRole.galleryTabPanel}
const AndroidP5LayoutRoles* = {UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.gallerySplit,UiRole.galleryDivider}
const AndroidP7Roles = {UiRole.galleryBubble,UiRole.galleryMessage,UiRole.galleryQuestionnaire}
const AndroidCommandSubmitBit* = 1'u64 shl 63
const AndroidWorkspaceRoles* = {UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.galleryWorkspaceDivider,UiRole.galleryWorkspaceStatus}
const AndroidCarouselBit* = 1'u64 shl 62

proc negotiatedAndroidCapabilities(withEditors,withControls,withLists,withNavigation,withMultiline,withFontSize,withFontWeight:bool): BackendCapabilities =
  result=BackendCapabilities(plainNativeFontSize:withFontSize,plainNativeFontWeight:withFontWeight,kinds: {column, row, text, button},
    layouts: {lfGap, lfPadding, lfWidth, lfHeight, lfFlexGrow, lfAlign, lfJustify, lfOverflow,
      lfMinMax, lfFlexShrink},
    alignments: {alignStart, alignEnd, alignCenter, alignStretch},
    justifications: {justifyStart, justifyEnd, justifyCenter, justifyBetween, justifyAround, justifyEvenly},
    overflows: {overflowHidden}, variants: {variantDefault})
  if withEditors:
    result.kinds.incl(input)
    result.controls.incl(cfInputReset)
    if withMultiline:result.controls.incl(cfInputMultiline)
    if withControls:
      result.kinds=result.kinds+{checkbox,toggle,progress,tag,separator,spinner}
  if withLists:result.kinds.incl(virtualList)
  if withNavigation:result.kinds.incl(NodeKind.navigation)

proc androidCapabilities*(withEditors=false,withControls=false,withLists=false,withNavigation=false,withMultiline=false,withFontSize=false): BackendCapabilities =
  negotiatedAndroidCapabilities(withEditors,withControls,withLists,withNavigation,withMultiline,withFontSize,false)

proc checkSize(size: DipSize) =
  for value in [size.width, size.height]:
    if classify(value) in {fcNan, fcInf, fcNegInf} or value <= 0 or value > MaxStyleNumber:
      fail("Android content size must be finite and positive")

proc sortedEntities(entities: Table[NodeHandle, MountedEntity]): seq[MountedEntity] =
  var children = initTable[NodeHandle, seq[MountedEntity]]()
  for _, entity in entities: children.mgetOrPut(entity.parent, @[]).add(entity)
  for _, values in children.mpairs:
    values.sort(proc(a,b: MountedEntity): int = cmp(a.index,b.index))
  var ordered: seq[MountedEntity]
  proc visit(parent: NodeHandle, depth: int) =
    if depth > MaxDepth: fail("Android native tree exceeds depth budget")
    for entity in children.getOrDefault(parent):
      ordered.add(entity)
      visit(entity.handle, depth+1)
  visit(NoHandle, 0)
  if ordered.len != entities.len: fail("Android native tree contains unreachable entities")
  result = ordered

proc projectDialog(candidate: PreparedFrame) =
  # Pre-order traversal makes the parent ownership available before each child.
  # Closed children are still checked, but never reach layout, editor bindings or JNI.
  var roots: HashSet[NodeHandle]
  var members: HashSet[NodeHandle]
  var indexes: Table[NodeHandle,int]
  var closeCount: Table[NodeHandle,int]
  var owner: Table[NodeHandle,NodeHandle]
  for original in sortedEntities(candidate.entities):
    var entity=original
    let parent=entity.parent
    let role=if entity.props.standardUi.isSome: entity.props.standardUi.get.role else: UiRole.label
    if entity.overlay.isSome:
      let props=entity.overlay.get
      if props.kind!=overlayDialog or role!=UiRole.dialog or
          parent in members or parent==NoHandle or candidate.entities.getOrDefault(parent).kind!=column and
          candidate.entities.getOrDefault(parent).kind!=row:
        fail("Android supports only a single-layer Dialog or Sheet inside a container")
      roots.incl(entity.handle)
      owner[entity.handle]=entity.handle
      if props.open:
        if candidate.modalRoot!=NoHandle:fail("Android supports one open Dialog")
        candidate.modalRoot=entity.handle
    elif parent in members:
      owner[entity.handle]=owner.getOrDefault(parent)
    elif role in AndroidDialogRoles:
      fail("Android Dialog role outside a Dialog")
    if owner.hasKey(entity.handle):
      members.incl(entity.handle)
      let dialog=owner.getOrDefault(entity.handle)
      if entity.kind in {NodeKind.virtualList,NodeKind.navigation} or entity.list.isSome or entity.row.isSome or
          role in AndroidActionRoles:
        fail("Android Dialog does not host typed lists, navigation or action popups")
      if role==UiRole.dialogClose:
        if entity.kind!=button or entity.props.control.hasClick:
          fail("Android Dialog X is a dismiss-only button")
        inc closeCount.mgetOrPut(dialog,0)
      if dialog!=candidate.modalRoot:continue
      if entity.handle==dialog:entity.parent=NoHandle
      candidate.modal[entity.handle]=entity
    else:
      entity.index=indexes.getOrDefault(parent)
      indexes[parent]=entity.index+1
      candidate.page[entity.handle]=entity
  for dialog in roots:
    if closeCount.getOrDefault(dialog)!=(if candidate.entities.getOrDefault(dialog).overlay.get.closable:1 else:0):
      fail("Android Dialog requires exactly its declared X control")

proc role(entity:MountedEntity):UiRole =
  if entity.props.standardUi.isSome:entity.props.standardUi.get.role else:UiRole.label

proc projectPopover(candidate: PreparedFrame) =
  # The trigger remains in page flow. Only the accepted open body gets a
  # detached layout tree; a closed body has no native controls or bindings.
  var content, trigger: NodeHandle
  for entity in candidate.entities.values:
    if entity.popover.isSome:
      let reason=invalidPopoverReason(entity.popover.get)
      if reason.len!=0:fail(reason)
      if candidate.popupRoot!=NoHandle or candidate.modalRoot!=NoHandle or
          not candidate.page.hasKey(entity.handle) or entity.role!=UiRole.popover:
        fail("Android supports one independent Popover, outside a modal")
      var parent=entity.parent
      while parent!=NoHandle:
        let owner=candidate.entities.getOrDefault(parent)
        if owner.kind==virtualList or owner.row.isSome:
          fail("Android Popover does not anchor inside a typed list")
        parent=owner.parent
      candidate.popupRoot=entity.handle
  let root=candidate.popupRoot
  if root==NoHandle:
    for entity in candidate.entities.values:
      if entity.role in AndroidPopoverRoles:fail("unowned Android Popover role")
    return
  block:
    for entity in candidate.entities.values:
      if entity.parent!=root:continue
      case entity.role
      of UiRole.popoverTrigger:
        if trigger!=NoHandle or entity.kind!=button or entity.props.control.hasClick:
          fail("Android Popover trigger must be a request-only Button")
        trigger=entity.handle
      of UiRole.popoverContent:
        if content!=NoHandle or entity.kind!=column:fail("Android Popover needs one content container")
        content=entity.handle
      else:fail("unexpected Android Popover direct child")
    if trigger==NoHandle or content==NoHandle:fail("missing Android Popover trigger or content")
    candidate.popupTrigger=trigger
    candidate.popupContent=content
    candidate.page[trigger].index=0
  var body:HashSet[NodeHandle]
  let open=root!=NoHandle and candidate.entities.getOrDefault(root).popover.get.open
  for original in sortedEntities(candidate.entities):
    var entity=original
    if entity.handle==content or entity.parent in body:
      if not candidate.page.hasKey(entity.handle) or entity.kind in {NodeKind.virtualList,NodeKind.navigation} or
          entity.row.isSome or entity.list.isSome or entity.overlay.isSome or
          entity.role in AndroidActionRoles+{UiRole.popover,UiRole.popoverTrigger} or
          (entity.role==UiRole.popoverContent and entity.handle!=content):
        fail("Android Popover cannot contain other panels or typed lists")
      if entity.role==UiRole.popoverClose and (entity.kind!=button or entity.props.control.hasClick):
        fail("Android Popover close must be a request-only Button")
      body.incl(entity.handle)
      candidate.page.del(entity.handle)
      if open:
        if entity.handle==content:entity.parent=NoHandle;entity.index=0
        candidate.popupBody[entity.handle]=entity
    elif entity.role in AndroidPopoverRoles and entity.handle notin [root,trigger]:
      fail("unowned Android Popover role")

proc messageKey(e:MountedEntity,key:string):bool

proc projectSelect(candidate:PreparedFrame,enabled:bool) =
  var root:MountedEntity
  for e in candidate.entities.values:
    if e.select.isNone:continue
    if not enabled or root.handle!=NoHandle or candidate.popupRoot!=NoHandle or
        candidate.modalRoot!=NoHandle or e.role!=UiRole.select or e.kind!=column:
      fail("Android permits only one independent Select or Combobox")
    root=e
  if root.handle==NoHandle:
    for e in candidate.entities.values:
      if e.role==UiRole.selectTrigger:fail("orphan Android Select trigger")
    return
  let props=root.select.get
  if invalidSelectReason(props).len!=0 or not boundedName(props.label,160) or
      props.options.len>16 or props.options.anyIt(not boundedName(it.label,160) or not boundedName(it.key,128)):
    fail("invalid bounded Android Select description")
  var ancestor=root.handle
  while ancestor!=NoHandle:
    let e=candidate.entities.getOrDefault(ancestor)
    if e.kind==virtualList or e.row.isSome or e.role in
        {UiRole.scrollArea,UiRole.galleryCommand,UiRole.galleryWorkspace,UiRole.galleryCarousel}:
      fail("Android cannot embed a Select inside a compound surface")
    ancestor=e.parent
  proc kids(h:NodeHandle):seq[MountedEntity] =
    for e in candidate.page.values:
      if e.parent==h:result.add(e)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  let controls=kids(root.handle)
  if controls.len!=(if props.editable:3 else:1):fail("Android Select control count mismatch")
  let trigger=controls[if props.editable:1 else:0]
  if trigger.kind!=button or trigger.role!=UiRole.selectTrigger or trigger.props.control.hasClick or
      kids(trigger.handle).len!=0 or
      (props.open and (not trigger.props.control.enabled.get(true) or not props.openRequestAllowed)):
    fail("Android Select trigger must be a real request-only button")
  if props.editable:
    let parent=candidate.page.getOrDefault(root.parent)
    let field=kids(parent.handle)
    let query=controls[0]
    let clear=controls[2]
    if not root.messageKey("search-select") or not parent.messageKey("p3-combo") or
        parent.role!=UiRole.field or field.len!=2 or field[0].role!=UiRole.label or
        field[0].props.accessibility.label.get("")!="常用办公地" or props.label!="常用办公地" or
        not trigger.messageKey("show-options") or not query.messageKey("query") or query.role!=UiRole.input or
        query.kind!=input or query.props.standardUi.get.editKeys!=StructuredKeys.search or
        query.props.control.multiline.get(false) or query.props.control.hasSubmit or
        not query.props.control.hasChange or kids(query.handle).len!=0 or
        not clear.messageKey("clear-choice") or clear.role!=UiRole.button or clear.kind!=button or
        kids(clear.handle).len!=0:
      fail("Android Combobox requires its exact field, query and trigger")
    candidate.selectQuery=query.handle
  elif not root.messageKey("p3-select") or not trigger.messageKey("workspace-trigger") or
      props.label!="工作区" or trigger.props.control.label.get("")!=props.displayLabel:
    fail("Android Select requires its exact named trigger")
  for e in candidate.entities.values:
    if e.role==UiRole.selectTrigger and e.handle!=trigger.handle:
      fail("orphan Android Select trigger")
  candidate.popupRoot=root.handle
  candidate.popupTrigger=trigger.handle
  if props.open:
    # Detached presentation-only handle: never inserted into the logical
    # entity table, issued as an event target, or reused for a different root.
    let namespace=1'u64 shl 61
    if (root.handle.raw and not (namespace-1))!=0:fail("Android Select handle exceeds projection namespace")
    let pane=NodeHandle(namespace or root.handle.raw)
    if candidate.entities.hasKey(pane):fail("Android Select projection collides with a mounted handle")
    candidate.popupContent=pane
    let content=core.ui(NodeKind.column,key="choice-list",
      attributes=style({"ui_role":"selectContent"}))
    candidate.popupBody[pane]=MountedEntity(handle:pane,parent:NoHandle,kind:column,
      nodeId:root.nodeId & "/k:11:choice-list",props:normalizeProps(content),select:some(props))

proc validateDisclosure(entities:Table[NodeHandle,MountedEntity],enabled:bool) =
  var counts:Table[NodeHandle,int]
  var expanded:Table[NodeHandle,bool]
  for entity in entities.values:
    let parent=entities.getOrDefault(entity.parent)
    let role=entity.role
    if role in AndroidDisclosureRoles and not enabled:fail("Android disclosure requires its private capability")
    if role==UiRole.galleryDisclosure and entity.kind!=column:fail("invalid Android disclosure root")
    if role==UiRole.galleryDisclosureTrigger:
      if parent.role!=UiRole.galleryDisclosure or entity.index!=0 or entity.kind!=checkbox or
          entity.props.control.checked.isNone or entity.props.control.checkState.isSome or
          entity.props.control.hasClick or expanded.hasKey(entity.parent):
        fail("Android disclosure needs one checked, request-only trigger")
      expanded[entity.parent]=entity.props.control.checked.get
    if parent.role==UiRole.galleryDisclosure:
      if role!=UiRole.galleryDisclosureTrigger and (entity.kind!=column or entity.index!=1):
        fail("Android disclosure body must be a column after its trigger")
      inc counts.mgetOrPut(entity.parent,0)
  for entity in entities.values:
    if entity.role==UiRole.galleryDisclosure and (not expanded.hasKey(entity.handle) or
        counts.getOrDefault(entity.handle)!=(if expanded.getOrDefault(entity.handle):2 else:1)):
      fail("Android disclosure body must match accepted expanded")

proc validateP5Navigation(candidate:PreparedFrame,enabled:bool) =
  var typed:seq[MountedEntity]
  for entity in candidate.entities.values:
    if entity.role in AndroidP5NavigationRoles:typed.add(entity)
  if typed.len==0:return
  if not enabled:fail("Android requires the private P5 navigation capability")
  var children:Table[NodeHandle,seq[MountedEntity]]
  for entity in candidate.entities.values:children.mgetOrPut(entity.parent,@[]).add(entity)
  proc keyIs(e:MountedEntity,key:string):bool =
    e.nodeId.endsWith("/k:" & $key.len & ":" & key)
  proc title(e:MountedEntity):string =
    result=e.props.control.label.get("")
    if not boundedName(result,512) or e.props.accessibility.label!=some(result):
      fail("Android P5 navigation requires an exact accessible title")
  proc ordered(parent:NodeHandle):seq[MountedEntity] =
    result=children.getOrDefault(parent)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
    for index,e in result:
      if e.index!=index:fail("Android P5 navigation children must have contiguous indices")
  var paired:HashSet[NodeHandle]
  for entity in typed:
    if entity.role==UiRole.galleryTabPanel:continue
    if entity.parent==NoHandle or candidate.entities.getOrDefault(entity.parent).kind!=column:
      fail("Android P5 navigation requires a column owner")
    let group=ordered(entity.parent)
    case entity.role
    of UiRole.galleryTabStrip:
      discard entity.title()
      if entity.kind!=tag or entity.index!=0 or children.getOrDefault(entity.handle).len!=0:
        fail("Android Tabs requires a leaf strip first")
      let ui=entity.props.standardUi.get
      let reason=choiceReason(ui.navItems,ui.selectedId,true)
      if reason.len!=0:fail(reason)
      let selected=choiceIndex(ui.navItems,ui.selectedId)
      if group.len!=(if selected<0:1 else:2):fail("Android Tabs requires only the accepted panel")
      if selected>=0:
        let panel=group[1]
        if panel.role!=UiRole.galleryTabPanel or panel.kind!=column or
            not panel.keyIs("tab-panel-" & ui.selectedId) or panel.title()!=ui.navItems[selected].label or
            ordered(panel.handle).len!=1:
          fail("Android Tab panel must match the accepted choice")
        paired.incl(panel.handle)
    of UiRole.galleryStepperRail:
      if entity.kind!=column or entity.index!=1 or group.len notin 4..5 or
          group[0].role!=UiRole.cardTitle or group[0].props.accessibility.label.get("")!=entity.title() or
          (group.len==5 and group[3].role!=UiRole.fieldError):
        fail("Android Stepper rail must follow its exact title")
      let rail=ordered(entity.handle)
      if rail.len notin 1..MaxGalleryChoices:fail("Android Stepper rail must contain bounded steps")
      for button in rail:
        if button.kind!=NodeKind.button or button.role!=UiRole.button:
          fail("Android Stepper rail only hosts standard Buttons")
        candidate.stepClicks.incl(button.handle)
      let actions=group[^1]
      let buttons=ordered(actions.handle)
      if actions.kind!=row or not actions.keyIs("step-actions") or buttons.len!=2 or
          buttons[0].kind!=NodeKind.button or buttons[0].role!=UiRole.button or not buttons[0].keyIs("step-prev") or
          buttons[1].kind!=NodeKind.button or buttons[1].role!=UiRole.button or not buttons[1].keyIs("step-next"):
        fail("Android Stepper requires prior/next actions after content")
      for button in buttons:candidate.stepClicks.incl(button.handle)
    else:discard
  for entity in typed:
    if entity.role==UiRole.galleryTabPanel and entity.handle notin paired:
      fail("unowned Android Tab panel")

proc validateP5Layouts(candidate:PreparedFrame,enabled:bool) =
  var typed:seq[MountedEntity]
  for e in candidate.entities.values:
    if e.props.standardUi.isNone:continue
    let ui=e.props.standardUi.get
    if ui.role in AndroidP5LayoutRoles or ui.toolbarCount!=0 or ui.galleryScrollable:typed.add(e)
  if typed.len==0:return
  if not enabled:fail("Android requires the private P5 layout capability")
  var members:Table[NodeHandle,seq[MountedEntity]]
  for e in candidate.entities.values:members.mgetOrPut(e.parent,@[]).add(e)
  proc ordered(parent:NodeHandle):seq[MountedEntity] =
    result=members.getOrDefault(parent)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
    for index,e in result:
      if e.index!=index:fail("Android P5 layout children must have contiguous indices")
  proc keyIs(e:MountedEntity,key:string):bool=e.nodeId.endsWith("/k:" & $key.len & ":" & key)
  proc title(e:MountedEntity):string =
    result=e.props.control.label.get("")
    if not boundedName(result,512) or e.props.accessibility.label!=some(result):
      fail("Android P5 layout requires an exact accessible name")
  proc isolated(e:MountedEntity):bool =
    e.overlay.isNone and e.select.isNone and e.popover.isNone and e.list.isNone and
      e.row.isNone and e.navigation.isNone and e.canvas.isNone
  var paired:HashSet[NodeHandle]
  for e in typed:
    if not e.isolated or not candidate.page.hasKey(e.handle):
      fail("Android P5 layout requires unconflicted nodes on the main page")
    var parent=e.parent
    while parent!=NoHandle:
      let ancestor=candidate.entities.getOrDefault(parent)
      if ancestor.kind==virtualList or ancestor.row.isSome:
        fail("Android P5 layout does not run inside typed rows")
      parent=ancestor.parent
    let ui=e.props.standardUi.get
    case ui.role
    of UiRole.scrollArea:
      let name=e.title()
      let children=ordered(e.handle)
      if e.kind!=column or ui.galleryScrollable==(ui.toolbarCount>0) or children.len!=1 or
          children[0].kind!=column or children[0].role!=UiRole.scrollAreaContent or not children[0].isolated:
        fail("Android named viewport requires one exact Scrollable or Toolbar marker")
      var parent=e.parent
      while parent!=NoHandle:
        let ancestor=candidate.entities.getOrDefault(parent)
        if ancestor.role==UiRole.scrollArea:fail("Android does not nest P5 viewports")
        parent=ancestor.parent
      let body=children[0]
      candidate.p5Scrolls[e.handle]=body.handle
      if ui.toolbarCount>0:
        let rows=ordered(body.handle)
        if rows.len!=1 or rows[0].role!=UiRole.galleryToolbar or rows[0].kind!=row or
            not rows[0].keyIs("toolbar-actions") or rows[0].title()!=name:
          fail("Android Toolbar marker requires its exact labeled row")
        let tools=ordered(rows[0].handle)
        if tools.len!=ui.toolbarCount:fail("Android Toolbar count does not match its row")
        for tool in tools:
          if ((tool.kind!=button or tool.role!=UiRole.button) and
              (tool.kind!=checkbox or tool.role!=UiRole.galleryToggle)) or
              members.getOrDefault(tool.handle).len>0 or not tool.isolated:
            fail("Android Toolbar row only supports independent native tools")
        paired.incl(rows[0].handle)
      else:
        for child in ordered(body.handle):
          if child.role==UiRole.galleryToolbar:fail("Android Scrollable cannot claim Toolbar")
    of UiRole.galleryStatusBar:
      let name=e.title()
      let cells=ordered(e.handle)
      if e.kind!=row or cells.len!=3:fail("Android StatusBar requires three text cells")
      var suffix=""
      for i,cell in cells:
        if cell.kind!=NodeKind.text or not cell.isolated or not cell.props.control.singleLine or
            not cell.keyIs(["left","center","right"][i]) or members.getOrDefault(cell.handle).len>0:
          fail("invalid Android StatusBar cell shape")
        suffix.add(" · " & cell.props.accessibility.label.get(""))
      if not name.endsWith(suffix) or not boundedName(name[0..<name.len-suffix.len],512):
        fail("Android StatusBar name must describe its three cells")
    of UiRole.gallerySplit:
      let panes=ordered(e.handle)
      if e.kind!=row or e.props.layout.gap.get(0.0)!=0 or
          e.props.layout.effectivePaddingX()!=0 or e.props.layout.effectivePaddingY()!=0 or
          ui.split.isNone or not ui.split.get.validSplit or panes.len!=3 or
          not panes[0].keyIs("split-left") or not panes[1].keyIs("split-grip") or
          not panes[2].keyIs("split-right") or panes[0].kind!=column or panes[2].kind!=column or
          panes[1].kind!=tag or panes[1].role!=UiRole.galleryDivider or
          panes[1].props.standardUi.get.split!=ui.split or
          members.getOrDefault(panes[1].handle).len!=0 or
          ordered(panes[0].handle).len!=1 or ordered(panes[2].handle).len!=1:
        fail("Android Resizable requires two panes and its matching divider")
      discard panes[1].title()
      paired.incl(panes[1].handle)
    else:discard
  for e in typed:
    if e.role in {UiRole.galleryToolbar,UiRole.galleryDivider} and e.handle notin paired:
      fail("unowned Android Toolbar row or splitter")
  if candidate.p5Scrolls.len>0:
    for e in candidate.entities.values:
      if e.role!=UiRole.scrollArea and e.isolated and e.kind!=virtualList:continue
      var parent=e.parent
      while parent!=NoHandle:
        if candidate.p5Scrolls.hasKey(parent):fail("Android P5 viewport cannot contain another hosted surface")
        parent=candidate.entities.getOrDefault(parent).parent

proc validateP6Data(candidate:PreparedFrame,enabled:bool) =
  var occupied:HashSet[NodeHandle]
  for e in candidate.entities.values:occupied.incl(e.parent)
  for e in candidate.entities.values:
    if e.role notin {UiRole.galleryData,UiRole.galleryVirtualViewport}:continue
    let ui=e.props.standardUi.get
    let title=e.props.control.label.get("")
    if e.role==UiRole.galleryVirtualViewport:
      if not enabled or not candidate.page.hasKey(e.handle) or e.kind!=virtualList or
          e.list.isNone or e.row.isSome or e.navigation.isSome or e.overlay.isSome or
          e.popover.isSome or e.select.isSome or e.canvas.isSome or not boundedName(title,512) or
          e.props.accessibility.label!=some(title) or e.props.layout.height.isNone or
          e.props.layout.height.get.kind!=dkFixed or e.props.layout.height.get.value notin 60.0..1200.0:
        fail("Android requires a conflict-free, named Gallery VirtualList")
      let source=e.list.get
      if source.heightMode!=HostHeightMode.uniform or source.rowHeight notin 24.0..256.0:
        fail("Android Gallery VirtualList requires its declared fixed row geometry")
      var parent=e.parent
      while parent!=NoHandle:
        let ancestor=candidate.entities.getOrDefault(parent)
        if ancestor.kind==virtualList or ancestor.row.isSome or ancestor.role==UiRole.scrollArea:
          fail("Android Gallery VirtualList requires an independent viewport")
        parent=ancestor.parent
      continue
    if not enabled or not candidate.page.hasKey(e.handle) or e.kind!=tag or
        not boundedName(title,512) or e.props.accessibility.label!=some(title) or
        e.parent==NoHandle or candidate.entities.getOrDefault(e.parent).kind!=column or
        e.handle in occupied or e.row.isSome or e.navigation.isSome or e.list.isSome or
        e.overlay.isSome or e.popover.isSome or e.select.isSome or e.canvas.isSome or
        e.props.control.hasClick or not e.props.control.hasChange or ui.data.isNone:
      fail("Android P6 requires a conflict-free, named, leaf GalleryData surface")
    let data=ui.data.get
    # The compact report fits its page-owned viewport without an inner scroller.
    if data.kind==GalleryDataKind.report and (data.columns.len>3 or data.rows.len>3):
      fail("unsupported Android P6 data shape")
    validateData(data)
    if data.sort.column!="" and not data.columns[data.columns.columnIndex(data.sort.column)].sortable:
      fail("Android report sort requires a sortable column")
    var parent=e.parent
    while parent!=NoHandle:
      let ancestor=candidate.entities.getOrDefault(parent)
      if ancestor.kind==virtualList or ancestor.row.isSome or
          (data.kind!=GalleryDataKind.report and ancestor.role==UiRole.scrollArea):
        fail("Android List requires its own viewport outside hosted rows and scrolling")
      parent=ancestor.parent
    if e.props.layout.height.isNone or e.props.layout.height.get.kind!=dkFixed or
        e.props.layout.height.get.value notin 120.0..320.0:
      fail("Android data viewport requires a bounded fixed height")

proc messageKey(e:MountedEntity,key:string):bool=e.nodeId.endsWith("/k:" & $key.len & ":" & key)

proc validateP7(candidate:PreparedFrame,enabled:bool) =
  var members:Table[NodeHandle,seq[MountedEntity]]
  var typed:seq[MountedEntity]
  for e in candidate.entities.values:
    members.mgetOrPut(e.parent,@[]).add(e)
    let ui=e.props.standardUi
    if e.role in AndroidP7Roles or e.props.control.readingRole in
        {ReadingRole.messageBody,ReadingRole.messageCaption} or
        (ui.isSome and (ui.get.messageTail.isSome or ui.get.historyGeneration.isSome)):typed.add(e)
  if typed.len==0:return
  if not enabled:fail("Android requires the private P7 messaging capability")
  proc kids(h:NodeHandle):seq[MountedEntity] =
    result=members.getOrDefault(h)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
    for i,e in result:
      if i!=e.index:fail("Android P7 requires contiguous child indices")
  proc isolated(e:MountedEntity):bool =
    candidate.page.hasKey(e.handle) and e.row.isNone and e.list.isNone and e.navigation.isNone and
      e.overlay.isNone and e.select.isNone and e.popover.isNone and e.canvas.isNone
  var reading,rows:HashSet[NodeHandle]
  for e in typed:
    if not e.isolated:fail("Android P7 only supports conflict-free page nodes")
    var parent=e.parent
    while parent!=NoHandle:
      let ancestor=candidate.entities.getOrDefault(parent)
      if ancestor.kind==virtualList or ancestor.row.isSome:fail("Android P7 cannot be hosted in rows")
      parent=ancestor.parent
    let props=e.props.standardUi.get(default(StandardUiProps))
    if props.messageTail.isSome:
      let scroll=kids(e.handle)
      let siblings=kids(e.parent)
      let title=e.props.control.label.get("")
      if candidate.messageViewport!=NoHandle or candidate.modalRoot!=NoHandle or candidate.popupRoot!=NoHandle or
          e.role!=UiRole.scrollArea or e.kind!=column or
          not e.messageKey("viewport") or not readable(title,256) or e.props.accessibility.label!=some(title) or
          props.galleryScrollable or props.toolbarCount!=0 or not e.props.control.hasChange or
          e.props.layout.height.isNone or e.props.layout.height.get.kind!=dkFixed or
          e.props.layout.height.get.value notin 96.0..960.0 or
          scroll.len!=1 or scroll[0].kind!=column or scroll[0].role!=UiRole.scrollAreaContent or
          not scroll[0].messageKey("content") or not scroll[0].isolated or
          e.parent==NoHandle or candidate.entities.getOrDefault(e.parent).kind!=column or
          siblings.len!=2 or siblings[0].handle!=e.handle or siblings[1].kind!=row or
          not siblings[1].messageKey("operations") or not siblings[1].isolated:
        fail("Android MessageScroller requires its own named viewport and unconflicted content")
      let actions=kids(siblings[1].handle)
      if actions.len notin 1..2 or actions[^1].kind!=button or actions[^1].role!=UiRole.button or
          not actions[^1].messageKey("tail") or not actions[^1].isolated:
        fail("Android MessageScroller requires its own tail control")
      if actions.len==2:
        let history=actions[0]
        if history.kind!=button or history.role!=UiRole.button or not history.messageKey("history") or
            not history.isolated or history.props.standardUi.get.historyGeneration.isNone:
          fail("Android MessageScroller needs an exact history receipt")
        candidate.messageHistory=history.handle
      let messages=kids(scroll[0].handle)
      if messages.len notin 1..MaxMessages:fail("Android MessageScroller exceeds its row budget")
      var ids:HashSet[string]
      var bytes=0
      for message in messages:
        if messages.len==1 and message.kind==NodeKind.text and message.messageKey("message-empty") and
            message.props.control.readingRole==ReadingRole.messageBody and message.isolated:
          reading.incl(message.handle)
        else:
          if message.role!=UiRole.galleryMessage:fail("Android MessageScroller requires keyed messages")
          let id=message.props.standardUi.get.messageId
          if id in ids:fail("Android MessageScroller contains duplicate message IDs")
          ids.incl(id)
          bytes+=id.len
          for surface in kids(message.handle):
            if surface.role==UiRole.galleryBubble:
              for line in kids(surface.handle):bytes+=line.props.accessibility.label.get("").len
          if bytes>MaxMessageBytes:fail("Android MessageScroller exceeds its text budget")
      var ancestor=e.parent
      while ancestor!=NoHandle:
        let owner=candidate.entities.getOrDefault(ancestor)
        if owner.role==UiRole.scrollArea:fail("Android MessageScroller cannot nest in scroll areas")
        ancestor=owner.parent
      candidate.messageViewport=e.handle
      candidate.messageBody=scroll[0].handle
      candidate.messageReceipt.serial=props.messageTail.get
    case e.role
    of UiRole.galleryBubble:
      let row=candidate.entities.getOrDefault(e.parent)
      let sides=kids(row.handle)
      let body=kids(e.handle)
      let variant=e.props.standardUi.get.variant
      let outgoing=variant==UiVariant.secondary
      let message=row.role==UiRole.galleryMessage
      let surface=if outgoing:2 else:1
      if e.kind!=column or row.kind!=NodeKind.row or sides.len!=3 or
          not e.messageKey("surface") or variant notin {UiVariant.default,UiVariant.secondary} or
          sides[surface].handle!=e.handle or not sides[0].messageKey("minimum") or
          not sides[3-surface].messageKey("lane") or
          sides[0].kind!=column or sides[3-surface].kind!=column or
          members.hasKey(sides[0].handle) or members.hasKey(sides[3-surface].handle) or
          body.len!=(if message:2 else:1):
        fail("Android Bubble requires the shared directional row and reading shape")
      for i,child in body:
        let caption=message and i==0
        if child.kind!=NodeKind.text or child.props.standardUi.isSome or members.hasKey(child.handle) or
            not child.messageKey(if caption:"caption" else:"body") or not child.isolated or
            child.props.control.readingRole!=(if caption:ReadingRole.messageCaption else:ReadingRole.messageBody) or
            (caption and not child.props.accessibility.label.get("").startsWith(if outgoing:"发出 · " else:"收到 · ")):
          fail("Android Bubble has unowned or mismatched reading content")
        reading.incl(child.handle)
      if message:rows.incl(row.handle)
    of UiRole.galleryQuestionnaire:
      let view=kids(e.handle)
      if e.kind!=column or view.len!=3 or not view[0].messageKey("question-title") or
          view[0].role!=UiRole.fieldDescription or view[1].kind!=column or
          not view[2].messageKey("question-actions") or view[2].kind notin {row,column}:
        fail("Android Questionnaire requires the shared title, current question and action groups")
      let fields=kids(view[1].handle)
      if fields.len!=3 or not fields[0].messageKey("prompt") or
          fields[^1].role!=UiRole.fieldError or not fields[^1].messageKey("error"):
        fail("invalid Android question field shape")
      if view[1].role==UiRole.field:
        let answer=fields[1]
        if fields[0].role!=UiRole.label or not answer.isolated or not answer.messageKey("answer") or
            answer.kind!=input or answer.role!=UiRole.input or answer.props.control.multiline.get(false) or
            not answer.props.control.hasChange or not answer.props.control.hasSubmit or members.hasKey(answer.handle):
          fail("Android Questionnaire requires one exact single-line answer field")
        candidate.questionInputs.incl(answer.handle)
      elif fields[0].role!=UiRole.fieldDescription or not fields[1].messageKey("choices") or
          fields[1].kind!=column:
        fail("Android Questionnaire supports only native choice or check rows")
    else:discard
  for e in typed:
    if e.props.standardUi.isSome and e.props.standardUi.get.historyGeneration.isSome and
        e.handle!=candidate.messageHistory:fail("unowned Android history receipt")
    if (e.role==UiRole.galleryMessage and (e.handle notin rows or
        not e.messageKey(e.props.standardUi.get.messageId))) or
        (e.props.control.readingRole in {ReadingRole.messageBody,ReadingRole.messageCaption} and e.handle notin reading):
      fail("Android message reading requires its exact owned surface")

proc validateDocuments(candidate:PreparedFrame,enabled:bool) =
  var children:Table[NodeHandle,seq[MountedEntity]]
  for e in candidate.entities.values:children.mgetOrPut(e.parent,@[]).add(e)
  var gutters:HashSet[NodeHandle]
  for e in candidate.entities.values:
    if e.role!=UiRole.galleryDocument:continue
    let style=e.props.standardUi.get
    let parent=candidate.entities.getOrDefault(e.parent)
    let editor=style.document.isSome and style.document.get.mode==DocumentMode.editor
    let field=if editor:candidate.entities.getOrDefault(parent.parent) else:parent
    let siblings=children.getOrDefault(field.handle)
    if not enabled or e.kind!=input or not candidate.page.hasKey(e.handle) or
        e.row.isSome or e.list.isSome or e.overlay.isSome or e.popover.isSome or
        e.select.isSome or e.navigation.isSome or e.canvas.isSome or style.document.isNone or
        not e.messageKey("document") or children.hasKey(e.handle) or field.kind!=column or
        field.role!=UiRole.field or e.index!=1 or
        not siblings.anyIt(it.index==0 and it.kind==NodeKind.text and it.role==UiRole.label) or
        not e.props.control.multiline.get(false) or e.props.control.hasSubmit or
        e.props.layout.height.isNone or e.props.layout.height.get.kind!=dkFixed or
        e.props.layout.height.get.value notin 80.0..1000.0:
      fail("Android reader requires its exact typed field and an independent viewport")
    let doc=style.document.get
    if editor:
      let row=children.getOrDefault(parent.handle)
      if parent.kind!=NodeKind.row or parent.index!=1 or not parent.messageKey("editor-line") or
          row.len!=2 or siblings.len notin 2..3 or e.props.control.hasClick or not e.props.control.hasChange or
          (siblings.len==3 and not siblings.anyIt(it.index==2 and it.role==UiRole.fieldError and it.messageKey("document-limit"))) or
          not row.anyIt(it.index==0 and it.kind==NodeKind.text and it.role==UiRole.galleryDocumentGutter and
            it.messageKey("line-numbers") and not children.hasKey(it.handle)):
        fail("Android Editor requires its exact field, logical gutter and controlled input")
      for peer in row:
        if peer.role==UiRole.galleryDocumentGutter:gutters.incl(peer.handle)
      candidate.documentEditors.incl(e.handle)
    else:
      if siblings.len!=2 or not style.readOnly or e.props.control.hasChange or e.props.control.resetToken.isSome or
          doc.selection.isSome or e.props.control.hasClick!=(doc.mode==DocumentMode.text):
        fail("Android reader only supports the shared TextView and Diff surfaces")
      candidate.documentReaders.incl(e.handle)
    validateDocumentProps(e.props.control.value.get(""),doc)
    for span in doc.spans:
      if (doc.mode==DocumentMode.diff and span.format notin {DocFormat.added,DocFormat.removed}) or
          (doc.mode==DocumentMode.text and span.format notin
            {DocFormat.strong,DocFormat.emphasis,DocFormat.code,DocFormat.heading,DocFormat.quote,DocFormat.link}):
        fail("Android reader has unexpected formatting semantics")
      if editor and span.format notin {DocFormat.string,DocFormat.number,DocFormat.literal,DocFormat.hidden}:
        fail("Android JSON Editor has unexpected formatting semantics")
    var ancestorHandle=e.parent
    while ancestorHandle!=NoHandle:
      let ancestor=candidate.entities.getOrDefault(ancestorHandle)
      if ancestor.kind==virtualList or ancestor.row.isSome or ancestor.role==UiRole.scrollArea:
        fail("Android documents cannot nest or live in typed rows")
      ancestorHandle=ancestor.parent
  for e in candidate.entities.values:
    if e.role==UiRole.galleryDocumentGutter and e.handle notin gutters:
      fail("Android logical gutter requires its owned Editor")

proc validateVisuals(candidate:PreparedFrame,enabled:bool) =
  var members:Table[NodeHandle,seq[MountedEntity]]
  for e in candidate.entities.values:members.mgetOrPut(e.parent,@[]).add(e)
  proc kids(parent:NodeHandle):seq[MountedEntity] =
    result=members.getOrDefault(parent)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  proc checkLocal(e:MountedEntity) =
    if not enabled or not candidate.page.hasKey(e.handle) or e.row.isSome or e.list.isSome or
        e.overlay.isSome or e.popover.isSome or e.select.isSome or e.navigation.isSome:
      fail("Android P8b requires a conflict-free page view")
    var parent=e.parent
    while parent!=NoHandle:
      let ancestor=candidate.entities.getOrDefault(parent)
      if ancestor.kind==virtualList or ancestor.row.isSome or ancestor.role==UiRole.scrollArea:
        fail("Android P8b does not host these views inside rows or other viewports")
      parent=ancestor.parent
  for e in candidate.entities.values:
    if e.kind==canvasHost:
      e.checkLocal()
      if e.role!=UiRole.galleryChartCanvas or e.canvas.isNone or e.canvas.get.isNil or
          not e.messageKey("chart-canvas") or members.hasKey(e.handle) or e.props.control.hasChange or
          e.props.control.hasClick or not readable(e.props.accessibility.label.get(""),256) or
          e.props.layout.height.isNone or e.props.layout.height.get.kind!=dkFixed or
          e.props.layout.height.get.value notin 120.0..800.0:
        fail("Android only supports a typed, inert Gallery Chart canvas")
      let data=e.props.standardUi.get.chart.get
      if data.title!=e.props.accessibility.label.get(""):
        fail("Android Chart title does not match its data")
      let expected=planChart(data)
      if e.canvas.get!=chartFrame(expected,defaultChartInk(false)) and
          e.canvas.get!=chartFrame(expected,defaultChartInk(true)):
        fail("Android Chart frame does not match the shared typed projection")
      let parent=candidate.entities.getOrDefault(e.parent)
      let children=kids(parent.handle)
      if parent.kind!=column or children.len notin 4..6 or
          not children[0].messageKey("chart-title") or
          children[0].props.accessibility.label.get("")!=data.title or
          not children[1].messageKey("chart-legend") or children[^2].handle!=e.handle or
          not children[^1].messageKey("chart-summary"):
        fail("Android Chart requires its exact title, legend, canvas and summary")
    if e.role!=UiRole.galleryCarousel:continue
    e.checkLocal()
    if e.kind!=column or candidate.carouselRoot!=NoHandle or not e.props.control.hasChange or
        e.props.control.hasClick or e.canvas.isSome or candidate.popupRoot!=NoHandle or candidate.modalRoot!=NoHandle:
      fail("Android requires one independent typed Carousel")
    let info=e.props.standardUi.get.carousel.get
    validateCarousel(info)
    let children=kids(e.handle)
    let present=info.active!=""
    if children.len!=(if present:5 else:3) or
        not children[0].messageKey("carousel-title") or children[0].kind!=NodeKind.text or
        not readable(children[0].props.accessibility.label.get(""),256) or
        not children[1].messageKey("carousel-current") or children[1].kind!=NodeKind.text:
      fail("Android Carousel needs its accepted title, status and navigation")
    let nav=children[if present:3 else:2]
    if nav.kind!=row or not nav.messageKey("carousel-commands"):fail("missing Android Carousel navigation")
    proc button(b:MountedEntity,key:string,action:CarouselAction,target="") =
      b.checkLocal()
      let spec=CarouselButton(action:action,target:target)
      if b.kind!=NodeKind.button or b.role!=UiRole.button or not b.messageKey(key) or
          not b.props.control.hasClick or members.hasKey(b.handle) or
          b.props.standardUi.get.carouselButton!=some(spec) or
          b.props.control.enabled.get(true)!=(carouselIntent(info,action,target).fromId!=""):
        fail("invalid Android Carousel button metadata")
      candidate.carouselButtons.incl(b.handle)
    let commands=kids(nav.handle)
    if commands.len!=3:fail("Android Carousel has three command buttons")
    button(commands[0],"carousel-prev",CarouselAction.previous)
    button(commands[1],"carousel-next",CarouselAction.next)
    button(commands[2],"carousel-play",if info.playing:CarouselAction.pause else:CarouselAction.start)
    if present:
      let slide=children[2]
      let strip=children[4]
      if slide.kind!=column or not slide.messageKey("slide-" & info.active) or kids(slide.handle).len!=1 or
          strip.kind!=row or not strip.messageKey("carousel-indicators"):
        fail("Android Carousel can mount only the accepted slide and its indicators")
      let items=kids(strip.handle)
      let first=min(max(0,info.ids.find(info.active)-1),max(0,info.ids.len-3))
      if items.len!=min(info.ids.len,3):fail("invalid Android Carousel indicator window")
      for i,b in items:button(b,"indicator-" & info.ids[first+i],CarouselAction.choose,info.ids[first+i])
    candidate.carouselRoot=e.handle
  for e in candidate.entities.values:
    if e.props.standardUi.isSome and e.props.standardUi.get.carouselButton.isSome and
        e.handle notin candidate.carouselButtons:fail("unowned Android Carousel action")

proc validateNamedInput(candidate:PreparedFrame,e:MountedEntity,mode:StructuredKeys) =
  let ui=e.props.standardUi.get
  if candidate.namedEditor!=NoHandle or e.kind!=input or e.role!=UiRole.input or
      e.props.control.multiline.get(false) or e.row.isSome or e.props.control.hasClick or
      not e.props.control.hasChange or e.props.control.hasSubmit!=(mode!=StructuredKeys.otp) or
      (ui.readOnly and mode!=StructuredKeys.time) or
      candidate.modalRoot!=NoHandle or (candidate.popupRoot!=NoHandle and mode!=StructuredKeys.calendar):
    fail("Android supports only one independent named structured field")
  let parent=candidate.page.getOrDefault(e.parent)
  let field=if mode==StructuredKeys.number:candidate.page.getOrDefault(parent.parent) else:parent
  let (fieldKey,editKey,name)=case mode
    of StructuredKeys.number:("p3-number","value","副本数量")
    of StructuredKeys.time:("p3-time","time-edit","提醒时间")
    of StructuredKeys.otp:("p3-otp","otp-edit","六位验证码")
    of StructuredKeys.calendar:("p3-date","date-edit","截止日期")
    else:fail("unsupported Android structured input")
  proc kids(handle:NodeHandle):seq[MountedEntity] =
    for child in candidate.page.values:
      if child.parent==handle:result.add(child)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  let elements=kids(field.handle)
  let expected=if mode==StructuredKeys.otp:4 elif mode==StructuredKeys.calendar:3 else:2
  if field.role!=UiRole.field or not field.messageKey(fieldKey) or not e.messageKey(editKey) or
      elements.len notin expected..expected+1 or elements[0].role!=UiRole.label or
      elements[0].props.accessibility.label.get("")!=name or elements[1].handle!=
        (if mode==StructuredKeys.number:parent.handle else:e.handle) or
      (elements.len>expected and elements[^1].role!=UiRole.fieldError) or kids(e.handle).len!=0:
    fail("Android named edit has the wrong field structure")
  if mode==StructuredKeys.calendar and (candidate.popupRoot==NoHandle or
      elements[2].handle!=candidate.popupRoot or not elements[2].messageKey("date-picker-popup") or
      not candidate.entities.getOrDefault(candidate.popupTrigger).messageKey("date-trigger") or
      not candidate.entities.getOrDefault(candidate.popupContent).messageKey("date-panel") or
      e.props.control.placeholder.get("")!="YYYY-MM-DD"):
    fail("Android DatePicker requires its exact non-modal anchor")
  if mode==StructuredKeys.number:
    let row=kids(parent.handle)
    if parent.kind!=NodeKind.row or row.len!=3 or row[1].handle!=e.handle:
      fail("Android NumberInput requires two native steppers around the editor")
    for (i,key) in [(0,"decrement"),(2,"increment")]:
      let button=row[i]
      if button.kind!=NodeKind.button or button.role!=UiRole.button or not button.messageKey(key) or
          button.props.accessibility.label.get("")!=(if i==0:"减少" else:"增加") & name or kids(button.handle).len!=0:
        fail("Android NumberInput stepper mismatch")
  if mode==StructuredKeys.otp:
    let value=e.props.control.value.get("")
    let slots=kids(elements[2].handle)
    if not validOtp(value,6) or elements[2].kind!=row or
        elements[3].role!=UiRole.fieldDescription or slots.len!=6 or
        elements[3].props.accessibility.label.get("")!="已输入 " & $value.len & " / 6 位":
      fail("Android OTP requires six local ASCII slots")
    for i,slot in slots:
      if slot.kind!=NodeKind.text or slot.props.accessibility.label.get("")!=(if i<value.len: $value[i] else:"·") or kids(slot.handle).len!=0:
        fail("Android OTP slot projection mismatch")
  var trace=e.parent
  while trace!=NoHandle:
    let ancestor=candidate.page.getOrDefault(trace)
    if ancestor.kind==virtualList or ancestor.row.isSome or ancestor.role in
        {UiRole.scrollArea,UiRole.galleryCommand,UiRole.galleryWorkspace,UiRole.galleryCarousel}:
      fail("Android named edit cannot live in an interactive container")
    trace=ancestor.parent
  candidate.namedEditor=e.handle

proc validateCalendar(candidate:PreparedFrame,enabled:bool) =
  proc kids(parent:NodeHandle):seq[MountedEntity] =
    for e in candidate.entities.values:
      if e.parent==parent:result.add(e)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  proc label(e:MountedEntity):string=e.props.accessibility.label.get("")
  proc button(e:MountedEntity,key,name:string) =
    if e.kind!=NodeKind.button or e.role!=UiRole.button or
        not e.messageKey(key) or label(e)!=name or kids(e.handle).len!=0:
      fail("Android Calendar control mismatch: " & key)
    candidate.calendarActions.incl(e.handle)
  var found=false
  var embedded=false
  for root in candidate.entities.values:
    if root.role!=UiRole.galleryCalendar:continue
    if not enabled or found or root.kind!=column or candidate.modalRoot!=NoHandle:
      fail("Android requires one native Calendar")
    found=true
    embedded=root.messageKey("date-calendar")
    if embedded:
      if root.parent!=candidate.popupContent or not candidate.entities.getOrDefault(root.parent).messageKey("date-panel") or
          kids(root.parent).len!=1:
        fail("Android DatePicker calendar must be the sole panel body")
    elif not root.messageKey("p3-calendar") or candidate.popupRoot!=NoHandle:fail("Android Calendar requires its formal page")
    var ancestor=root.handle
    while ancestor!=NoHandle:
      let node=candidate.entities.getOrDefault(ancestor)
      if node.kind==virtualList or node.row.isSome or node.role in
          {UiRole.scrollArea,UiRole.galleryCommand,UiRole.galleryWorkspace,UiRole.galleryCarousel}:
        fail("Calendar cannot nest inside compound native controls")
      ancestor=node.parent
    let rows=kids(root.handle)
    if rows.len!=10 or rows[0].role!=UiRole.label or
        label(rows[0])!=(if embedded:"截止日期" else:"日历") or
        rows[1].kind!=row or rows[2].kind!=row:fail("invalid Android Calendar header")
    let header=kids(rows[1].handle)
    if header.len!=3 or header[1].role!=UiRole.fieldDescription or label(header[1]).len!=7:
      fail("Calendar needs one month heading")
    let month=parseDate(label(header[1]) & "-01")
    if month.isNone:fail("invalid Calendar month")
    button(header[0],"prev-month","上个月")
    button(header[2],"next-month","下个月")
    let week=kids(rows[2].handle)
    if week.len!=7:fail("Calendar requires named weekdays")
    for i,name in ["一","二","三","四","五","六","日"]:
      if week[i].kind!=text or label(week[i])!=name:fail("Calendar weekday mismatch")
    let first=month.get.weekday
    let count=daysInMonth(month.get.year,month.get.month)
    var active,selected:int
    for rowIndex in 0..<6:
      let strip=rows[3+rowIndex]
      let cells=kids(strip.handle)
      if strip.kind!=row or cells.len!=7:fail("Calendar needs six rows of seven")
      for i,cell in cells:
        let day=1+rowIndex*7+i-first
        if day notin 1..count:
          if cell.kind!=column or cell.props.standardUi.isSome or kids(cell.handle).len!=0:
            fail("Calendar blank cell is not a date")
        else:
          if cell.props.standardUi.isNone:fail("missing Calendar day marker")
          let ui=cell.props.standardUi.get
          let marker=ui.calendarDay
          let picked=ui.variant==UiVariant.secondary
          let blocked=marker in ["blocked","active-blocked"]
          if marker.len==0 or (not picked and ui.variant!=UiVariant.ghost) or
              (blocked and (picked or cell.props.control.enabled.get(true))) or
              not cell.props.control.hasClick:
            fail("invalid Calendar day projection")
          if marker in ["active","active-blocked"]:inc active
          if picked:inc selected
          button(cell,"day-" & $day,$day & (if picked:" ✓" elif blocked:" ×" else:""))
          candidate.calendarDays.incl(cell.handle)
    if active!=1 or selected>1:fail("invalid Calendar cursor or selection")
    button(rows[9],"clear-date","清除日期")
  for e in candidate.entities.values:
    if e.props.standardUi.isSome and e.props.standardUi.get.calendarDay.len!=0 and e.handle notin candidate.calendarDays:
      fail("unowned Android Calendar day")
  # A DatePicker's hidden calendar is validated too; no facts can address it.
  if embedded!=(candidate.namedEditor!=NoHandle and
      candidate.entities.getOrDefault(candidate.namedEditor).props.standardUi.get.editKeys==StructuredKeys.calendar):
    fail("Android DatePicker requires exactly one related Calendar")

proc validateRangeColor(candidate:PreparedFrame,enabled:bool) =
  proc kids(parent:NodeHandle):seq[MountedEntity] =
    for e in candidate.page.values:
      if e.parent==parent:result.add(e)
    result.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  proc name(e:MountedEntity):string=e.props.accessibility.label.get("")
  proc independent(e:MountedEntity) =
    if not enabled or candidate.modalRoot!=NoHandle or candidate.popupRoot!=NoHandle:
      fail("Android range/choice controls require an independent ABI15/16 page")
    var parent=e.handle
    while parent!=NoHandle:
      let node=candidate.page.getOrDefault(parent)
      if node.kind==virtualList or node.row.isSome or node.role in
          {UiRole.scrollArea,UiRole.galleryCommand,UiRole.galleryWorkspace,UiRole.galleryCarousel}:
        fail("Android range/choice controls cannot nest in an interactive surface")
      parent=node.parent
  proc range(e:MountedEntity,l,h,step:int,label:string) =
    if e.role!=UiRole.gallerySlider or e.kind!=tag or not e.props.control.hasChange or
        e.props.control.hasClick or e.props.control.hasSubmit or kids(e.handle).len!=0 or name(e)!=label:
      fail("invalid Android named range")
    let slider=e.props.standardUi.get.slider.get
    if slider.range!=DecimalRange(minimum:l,maximum:h,step:step) or not slider.range.acceptsNumber(slider.value):
      fail("invalid Android named range lattice")
  var owned:HashSet[NodeHandle]
  var root=false
  for e in candidate.page.values:
    let slider=e.role==UiRole.gallerySlider and e.messageKey("p3-slider")
    let rating=e.role==UiRole.radioGroup and e.messageKey("p3-rating") and
      kids(e.handle).anyIt(it.props.standardUi.isSome and it.props.standardUi.get.ratingMark!=RatingMark.none)
    let color=e.role==UiRole.field and e.messageKey("p3-color") and
      kids(e.handle).anyIt(it.props.standardUi.isSome and it.props.standardUi.get.bitmap.isSome)
    if not (slider or rating or color):continue
    independent(e)
    if root:fail("Android requires one native range, rating or color sample")
    root=true
    owned.incl(e.handle)
    if slider:
      range(e,0,100,5,"缩放比例")
    elif rating:
      let stars=kids(e.handle)
      if e.role!=UiRole.radioGroup or e.kind!=row or name(e)!="使用体验评分" or stars.len!=5:
        fail("Android Rating requires one named row of five stars")
      let choice=e.props.control.radioValue.get("")
      if choice notin ["","1","2","3","4","5"]:fail("invalid Android Rating choice")
      let n=if choice=="":0 else:parseInt(choice)
      for i,star in stars:
        let value= $(i+1)
        let mark=if i<n:RatingMark.filled else:RatingMark.outline
        if star.kind!=checkbox or star.role!=UiRole.radioGroupItem or
            not star.messageKey("star-" & value) or star.props.control.radioValue.get("")!=value or
            star.props.control.checked.get(false)!=(i+1==n) or name(star)!=value & " 星" or
            star.props.standardUi.get.ratingMark!=mark or kids(star.handle).len!=0 or
            star.props.control.enabled!=stars[0].props.control.enabled:
          fail("invalid Android Rating star choice")
        owned.incl(star.handle)
    else:
      let children=kids(e.handle)
      if e.role!=UiRole.field or e.kind!=column or children.len notin 12..13 or
          children[0].role!=UiRole.label or name(children[0])!="强调色" or
          not children[1].messageKey("hex-edit") or children[1].role!=UiRole.input or
          children[1].kind!=input or children[1].props.control.multiline.get(false) or
          children[1].props.standardUi.get.editKeys!=StructuredKeys.none or
          not children[1].props.control.hasSubmit or not children[1].props.control.hasChange or
          not children[2].messageKey("rgba-preview") or children[2].role!=UiRole.galleryImage or
          kids(children[2].handle).len!=0:
        fail("invalid Android ColorPicker field")
      let preview=children[2]
      let previewName=name(preview)
      let bitmap=preview.props.standardUi.get.bitmap
      if not previewName.startsWith("颜色预览 ") or bitmap.isNone:fail("missing Android color preview")
      let rgba=parseRgba(previewName["颜色预览 ".len..^1])
      let draft=parseRgba(children[1].props.control.value.get(""))
      if rgba.isNone or previewName!="颜色预览 " & formatRgba(rgba.get) or
          (draft.isSome and draft!=rgba) or (draft.isNone)!=(children.len==13) or
          (children.len==13 and children[11].role!=UiRole.fieldError):
        fail("invalid Android color draft/preview relation")
      let image=bitmap.get
      if image.width!=8 or image.height!=8 or image.pixels.len!=256:fail("Android requires exact color pixels")
      let color=rgba.get
      if preview.props.standardUi.get.imageSource.isSome:fail("Android color preview accepts only its bitmap projection")
      for y in 0..<8:
        for x in 0..<8:
          # The shared BMP writes bottom-up; the typed BGRX is top-down.
          let gray=if (x div 2+(7-y) div 2) mod 2==0:232'u8 else:152'u8
          for i,channel in [color.b,color.g,color.r]:
            if ord(image.pixels[4*(y*8+x)+i])!=int(overChecker(channel,color.a,gray)):
              fail("Android color preview differs from shared alpha projection")
      owned.incl(preview.handle)
      for i,label in ["红","绿","蓝","透明度"]:
        let channel=children[4+2*i]
        range(channel,0,255,1,label)
        let value=[color.r,color.g,color.b,color.a][i]
        if not channel.messageKey("channel-" & $i) or channel.props.standardUi.get.readOnly or
            channel.props.standardUi.get.slider.get.value!=int(value) or
            children[3+2*i].role!=UiRole.fieldDescription or name(children[3+2*i])!=label & " " & $value:
          fail("invalid Android ColorPicker channel projection")
        owned.incl(channel.handle)
      let controls=kids(children[^1].handle)
      if children[^1].kind!=row or not children[^1].messageKey("color-actions") or controls.len!=2 or
          not controls[0].messageKey("apply-color") or not controls[1].messageKey("cancel-color") or
          controls[0].role!=UiRole.button or controls[1].role!=UiRole.button or
          name(controls[0])!="应用颜色" or name(controls[1])!="取消更改" or
          (draft.isNone and controls[0].props.control.enabled.get(true)):
        fail("invalid Android ColorPicker commands")
  for e in candidate.entities.values:
    if e.props.standardUi.isNone:continue
    let ui=e.props.standardUi.get
    if (ui.slider.isSome or ui.ratingMark!=RatingMark.none or ui.bitmap.isSome) and e.handle notin owned:
      fail("Android raw bitmap, range or rating is not an approved sample")

proc validateCommand(candidate:PreparedFrame,withActions,withNamedInputs,withCalendar:bool) =
  var root:NodeHandle
  var needsCommand=false
  var p5Bodies:HashSet[NodeHandle]
  for body in candidate.p5Scrolls.values:p5Bodies.incl(body)
  for entity in candidate.entities.values:
    if entity.props.standardUi.isNone:continue
    let style=entity.props.standardUi.get
    let combo=entity.handle==candidate.selectQuery and style.editKeys==StructuredKeys.search
    let named=(withNamedInputs and style.editKeys in {StructuredKeys.number,StructuredKeys.time,StructuredKeys.otp}) or
      (withCalendar and style.editKeys==StructuredKeys.calendar)
    if named:candidate.validateNamedInput(entity,style.editKeys)
    # The shared bit admits validation, not every structured widget.
    if (style.readOnly and entity.handle notin candidate.questionInputs and entity.handle notin candidate.documentReaders and
          entity.handle notin candidate.documentEditors and not named and style.slider.isNone) or
        (not named and not combo and style.editKeys notin {StructuredKeys.none,StructuredKeys.command}):
      fail("Android structured input mode is not implemented")
    if style.editKeys==StructuredKeys.command:
      if not withActions or entity.kind!=input or style.role!=UiRole.input or
          entity.props.control.multiline.get(false) or candidate.commandQuery!=NoHandle:
        fail("Android Command requires one single-line query")
      candidate.commandQuery=entity.handle
      needsCommand=true
    if style.role notin AndroidCommandRoles or candidate.p5Scrolls.hasKey(entity.handle) or
        entity.handle in p5Bodies or entity.handle in [candidate.messageViewport,candidate.messageBody]:continue
    if not withActions:fail("Android Command requires ABI15/16")
    needsCommand=true
    case style.role
    of UiRole.galleryCommand:
      if root!=NoHandle or entity.kind!=column:fail("Android supports one Command")
      root=entity.handle
    of UiRole.scrollArea:
      if candidate.commandViewport!=NoHandle or entity.kind!=column:
        fail("Android Command requires one vertical viewport")
      candidate.commandViewport=entity.handle
    of UiRole.scrollAreaContent:
      if candidate.commandOptions!=NoHandle or entity.kind!=column:
        fail("Android Command requires one result body")
      candidate.commandOptions=entity.handle
    else:
      if entity.kind!=button:fail("Android Command result requires a Button")
      if entity.props.control.enabled.get(true) and entity.props.control.hasClick:
        candidate.commandRunnable=true
  if not needsCommand:return
  if candidate.namedEditor!=NoHandle:fail("Android named edits cannot share a frame with Command")
  if root==NoHandle or candidate.commandQuery==NoHandle or candidate.commandViewport==NoHandle or
      candidate.commandOptions==NoHandle or not candidate.page.hasKey(root):
    fail("Android vertical scroll scope is limited to the independent Command")
  let field=candidate.entities.getOrDefault(candidate.entities.getOrDefault(candidate.commandQuery).parent)
  if field.role!=UiRole.field or field.parent!=root or
      candidate.entities.getOrDefault(candidate.commandViewport).parent!=root or
      candidate.entities.getOrDefault(candidate.commandOptions).parent!=candidate.commandViewport:
    fail("invalid Android Command parent shape")
  var ancestor=root
  while ancestor!=NoHandle:
    let e=candidate.page.getOrDefault(ancestor)
    if e.kind==virtualList or e.row.isSome:fail("Android Command cannot live inside a typed list")
    ancestor=e.parent
  for e in candidate.entities.values:
    if e.role==UiRole.galleryCommandItem and e.parent!=candidate.commandOptions:
      fail("unowned Android Command item")
    if e.parent==candidate.commandViewport and e.handle!=candidate.commandOptions:
      fail("Android Command viewport needs exactly one child")
    if e.parent==candidate.commandOptions and e.role notin {UiRole.galleryCommandItem,UiRole.fieldDescription}:
      fail("Android Command body accepts only results and headings")
    if e.parent!=NoHandle and candidate.entities.getOrDefault(e.parent).parent==candidate.commandOptions:
      fail("Android Command body accepts only leaf results and headings")

proc validateWorkspaces(frame:PreparedFrame,enabled:bool) =
  for e in frame.entities.values:
    if e.workspaceMeta.isNone:continue
    if not enabled or frame.workspaceRoot!=NoHandle or frame.modalRoot!=NoHandle or frame.popupRoot!=NoHandle or
        e.role!=UiRole.galleryWorkspace or e.kind!=column or e.row.isSome or
        not e.messageKey("workspace-board") or not boundedName(e.props.accessibility.label.get(""),160):
      fail("Android needs one named independent workspace board")
    var parent=e.parent
    while parent!=NoHandle:
      let ancestor=frame.page.getOrDefault(parent)
      if ancestor.kind==virtualList or ancestor.row.isSome or ancestor.role in
          {UiRole.scrollArea,UiRole.galleryCarousel,UiRole.galleryCommand}:
        fail("Android workspace cannot nest in a scrolling or transient surface")
      parent=ancestor.parent
    frame.workspaceRoot=e.handle
  for e in frame.entities.values:
    if e.workspacePiece.isSome and (not enabled or frame.workspaceRoot==NoHandle or e.parent!=frame.workspaceRoot):
      fail("orphan Android workspace piece")
  if frame.workspaceRoot==NoHandle:return
  let root=frame.page.getOrDefault(frame.workspaceRoot)
  let meta=root.workspaceMeta.get
  validateWorkspace(meta.layout,meta.panels)
  var kids:seq[MountedEntity]
  for e in frame.page.values:
    if e.parent==root.handle:kids.add(e)
  kids.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  var index=0
  proc piece(part:WorkspacePart,key:string,role:UiRole,kind:NodeKind,id="",split=0):MountedEntity =
    if index>=kids.len:fail("missing Android workspace piece")
    result=kids[index]
    inc index
    if result.props.standardUi.isNone or result.row.isSome or
        not result.messageKey(key) or result.role!=role or result.kind!=kind or
        result.workspacePiece!=some(WorkspacePiece(part:part,id:id,split:split)) or
        not boundedName(result.props.accessibility.label.get(""),160):
      fail("mismatched Android workspace named piece: " & key)
    if part!=WorkspacePart.body:
      for e in frame.page.values:
        if e.parent==result.handle:fail("workspace control must be a leaf")
    elif frame.page.values.toSeq.countIt(it.parent==result.handle)!=1:fail("workspace body must own one content tree")
    frame.workspacePieces[result.handle]=result.workspacePiece.get
  for p in meta.panels:
    let tab=piece(WorkspacePart.tab,"tab-" & p.id,UiRole.button,button,p.id)
    let docked=meta.layout.kind==WorkspaceKind.dock
    let menu=piece(WorkspacePart.commands,"commands-" & p.id,UiRole.galleryMenuTrigger,button,p.id)
    let stretch=if docked:MountedEntity() else:piece(WorkspacePart.stretch,"stretch-" & p.id,UiRole.button,button,p.id)
    let body=piece(WorkspacePart.body,"panel-" & p.id,UiRole.galleryWorkspacePanel,column,p.id)
    let name=body.props.accessibility.label.get("")
    let prefix=if docked:
      (if meta.layout.workspaceVisible(p.id):"当前：" else:"切换：")
      elif p.locked:"锁定：" else:"拖动："
    let suffix=if docked and p.locked:"（锁定）" else:""
    if tab.props.control.hasClick!=docked or
        tab.props.control.enabled.get(true)!=(not meta.disabled and (docked or not p.locked)) or
        tab.props.accessibility.label.get("")!=prefix & name & suffix or
        menu.props.accessibility.label.get("")!=name & "：布局操作" or
        (menu.props.control.enabled.get(true) and (meta.disabled or p.locked)) or
        (not docked and (stretch.props.control.hasClick or
          stretch.props.control.enabled.get(true)!=(not meta.disabled and not p.locked) or
          stretch.props.accessibility.label.get("")!="调整跨度：" & name)):
      fail("invalid Android workspace panel controls")
  if meta.layout.kind==WorkspaceKind.dock:
    for i,n in meta.layout.dock:
      if n.kind==DockKind.group:continue
      let divider=piece(WorkspacePart.divider,"divider-" & $i,UiRole.galleryWorkspaceDivider,tag,split=i)
      if divider.props.standardUi.get.workspaceRatio!=n.ratio or
          divider.props.control.enabled.get(true)==(meta.disabled or splitLocked(meta.layout,meta.panels,i)):
        fail("inconsistent Android workspace divider")
  discard piece(WorkspacePart.status,"workspace-status",UiRole.galleryWorkspaceStatus,text)
  if index!=kids.len:fail("extra Android workspace child")

proc layoutVerticalViewport(s:AndroidState,frame:PreparedFrame,boxes:var seq[LayoutBox],
    viewport,bodyHandle:NodeHandle) =
  if viewport==NoHandle:return
  for index in 0..<boxes.len:
    if boxes[index].handle!=viewport:continue
    var rect=boxes[index].rect
    let clip=boxes[index].clip
    # ScrollView must measure the real visible client, not the requested
    # height behind the keyboard or clipped by the page.
    rect.height=min(rect.height,max(1.0,clip.y+clip.height-rect.y))
    boxes[index].rect=rect
    var scope=initLayoutScope(frame.page,s.platform.measure)
    let plan=planVerticalScroll(rect.width,rect.height,0,0,
      proc(width:float64):tuple[width,height:float64] =
        let intrinsic=scope.measureSubtree(bodyHandle,DipSize(width:width,height:rect.height))
        (intrinsic.width,intrinsic.height))
    if plan.contentOverflowsWidth:fail("Android vertical viewport overflows horizontally")
    let body=DipRect(x:rect.x,y:rect.y,width:rect.width,height:plan.contentHeight)
    # Native scrolling applies the viewport clip; descendants keep their own
    # full vertical boxes or the last options could never become visible.
    var owned:Table[NodeHandle,LayoutBox]
    for box in scope.layoutSubtree(bodyHandle,body,body):owned[box.handle]=box
    for box in boxes.mitems:
      if owned.hasKey(box.handle):box=owned.getOrDefault(box.handle)
    return
  fail("missing Android viewport geometry")

proc messagePlacement(frame:PreparedFrame):AndroidMessagePlacement =
  AndroidMessagePlacement(handle:frame.messageViewport,offset:frame.messageReceipt.offset,
    unread:frame.messageReceipt.unread.len)

proc layoutMessages(s:AndroidState,frame:PreparedFrame,boxes:var seq[LayoutBox]) =
  let viewport=frame.messageViewport
  if viewport==NoHandle:return
  s.layoutVerticalViewport(frame,boxes,viewport,frame.messageBody)
  var byHandle:Table[NodeHandle,DipRect]
  for box in boxes:byHandle[box.handle]=box.rect
  let rect=byHandle.getOrDefault(viewport)
  let body=byHandle.getOrDefault(frame.messageBody)
  var current=MessageReceipt(serial:frame.messageReceipt.serial,reported:0,
    range:max(0.0,body.height-rect.height))
  var rows:seq[MountedEntity]
  for e in frame.page.values:
    if e.parent==frame.messageBody and e.role==UiRole.galleryMessage:rows.add(e)
  rows.sort(proc(a,b:MountedEntity):int=cmp(a.index,b.index))
  for row in rows:
    let bounds=byHandle.getOrDefault(row.handle)
    current.rows.add(MessageBox(id:row.props.standardUi.get.messageId,
      y:bounds.y-body.y,height:bounds.height))
  var previous:MessageReceipt
  if s.accepted!=nil and s.accepted.messageViewport==viewport:previous=s.accepted.messageReceipt
  let jump=current.serial!=0 and current.serial!=previous.serial
  let positioned=placeMessages(previous.rows,current.rows,previous.offset,previous.range,current.range,
    previous.unread,false,jump)
  current.offset=positioned.offset
  current.unread=positioned.unread
  current.reported=previous.reported
  frame.messageReceipt=current

proc layoutWorkspace(s:AndroidState,frame:PreparedFrame,boxes:var seq[LayoutBox]) =
  if frame.workspaceRoot==NoHandle:return
  var facts:Table[NodeHandle,LayoutBox]
  for b in boxes:facts[b.handle]=b
  let board=facts[frame.workspaceRoot]
  let meta=frame.page.getOrDefault(frame.workspaceRoot).workspaceMeta.get
  let height=min(board.rect.height,max(0.0,board.clip.y+board.clip.height-board.rect.y))
  frame.workspacePlan=planWorkspace(meta,board.rect.width,height)
  var scope=initLayoutScope(frame.page,s.platform.measure)
  var placed:Table[NodeHandle,LayoutBox]
  for handle,piece in frame.workspacePieces:
    let area=workspaceBox(frame.workspacePlan,piece)
    let rect=DipRect(x:board.rect.x+area.x,y:board.rect.y+area.y,width:area.w,height:area.h)
    let left=max(rect.x,board.clip.x)
    let top=max(rect.y,board.clip.y)
    let clip=DipRect(x:left,y:top,width:max(0.0,min(rect.x+rect.width,board.clip.x+board.clip.width)-left),
      height:max(0.0,min(rect.y+rect.height,board.clip.y+board.clip.height)-top))
    if area.w<=0 or area.h<=0:
      for descendant in scope.layoutSubtree(handle,rect,clip):
        placed[descendant.handle]=LayoutBox(handle:descendant.handle,rect:rect,clip:clip)
    else:
      for b in scope.layoutSubtree(handle,rect,clip):placed[b.handle]=b
  for b in boxes.mitems:
    if placed.hasKey(b.handle):b=placed.getOrDefault(b.handle)

proc layoutViewports(s:AndroidState,frame:PreparedFrame,boxes:var seq[LayoutBox]) =
  s.layoutVerticalViewport(frame,boxes,frame.commandViewport,frame.commandOptions)
  for viewport,body in frame.p5Scrolls:
    s.layoutVerticalViewport(frame,boxes,viewport,body)
  s.layoutMessages(frame,boxes)
  s.layoutWorkspace(frame,boxes)

proc hasNative(frame:PreparedFrame,handle:NodeHandle):bool =
  frame.page.hasKey(handle) or frame.modal.hasKey(handle) or frame.popupBody.hasKey(handle)

proc nativeCreate(entity:MountedEntity):UpdateOp =
  UpdateOp(kind:opCreate, handle:entity.handle, parent:entity.parent,
    index:entity.index, nodeId:entity.nodeId, nodeKind:entity.kind, props:entity.props,
    list:entity.list,row:entity.row,navigation:entity.navigation,canvas:entity.canvas,select:entity.select)

proc projectionOps(old,next:Table[NodeHandle,MountedEntity],ops:seq[UpdateOp]):seq[UpdateOp] =
  for handle in old.keys:
    if not next.hasKey(handle):result.add(UpdateOp(kind:opRemove,handle:handle))
  for entity in sortedEntities(next):
    if not old.hasKey(entity.handle):
      result.add(nativeCreate(entity))
    else:
      let previous=old.getOrDefault(entity.handle)
      if previous.parent!=entity.parent or previous.index!=entity.index or previous.row!=entity.row:
        result.add(UpdateOp(kind:opMove,handle:entity.handle,parent:entity.parent,index:entity.index,row:entity.row))
  for op in ops:
    if op.kind==opUpdate and old.hasKey(op.handle) and next.hasKey(op.handle):
      result.add(op)

proc dialogBoxes(s:AndroidState,frame:PreparedFrame,size:DipSize):seq[LayoutBox] =
  if frame.modalRoot==NoHandle:return
  let props=frame.entities.getOrDefault(frame.modalRoot).overlay.get
  let inset=if props.dockRight:0.0 else:16.0
  let width=min(overlayWidth(props),max(1.0,size.width-inset))
  let height=max(1.0,size.height-inset)
  var scope=initLayoutScope(frame.modal,s.platform.measure)
  let intrinsic=scope.measureSubtree(frame.modalRoot,DipSize(width:width,height:height))
  # The Sheet fills the usable height; the host scrolls content taller than it.
  let rect=DipRect(width:width,height:max(if props.dockRight:height else:1.0,intrinsic.height))
  scope.layoutSubtree(frame.modalRoot,rect,rect)

proc fullFrame(s: AndroidState, entities: Table[NodeHandle, MountedEntity],
               revision: uint64, boxes: seq[LayoutBox],
               projections:seq[AndroidListProjection] = @[]): AndroidFrame =
  result = AndroidFrame(session:s.session, mount:s.mount, revision:revision,
    boxes:boxes,withControls:s.platform.withControls,withLists:s.platform.withLists,withFontWeight:s.platform.withFontWeight,withFontSize:s.platform.withFontSize,withMultiline:s.platform.withMultiline,withNavigation:s.platform.withNavigation,withActions:s.platform.withActions,
    listProjections:projections)
  for entity in sortedEntities(entities):
    result.ops.add(nativeCreate(entity))

proc placePopover(s:AndroidState,candidate:PreparedFrame,frame:var AndroidFrame,size:DipSize):seq[LayoutBox] =
  if candidate.popupRoot==NoHandle:return
  frame.popover=AndroidPopoverFrame(root:candidate.popupRoot,trigger:candidate.popupTrigger)
  if candidate.popupBody.len==0:return
  let root=candidate.entities.getOrDefault(candidate.popupRoot)
  if root.select.isSome:
    var anchor:LayoutBox
    for b in frame.boxes:
      if b.handle==candidate.popupTrigger:anchor=b;break
    let a=anchor.rect
    let clip=anchor.clip
    if a.x+a.width<=clip.x or a.y+a.height<=clip.y or a.x>=clip.x+clip.width or a.y>=clip.y+clip.height:
      fail("Android Select anchor must be visible")
    let placement=planSelectPlacement(a.x,a.y,a.width,a.height,DefaultSelectItemHeight,
      root.select.get.options.len,PopoverMargin,PopoverMargin,
      size.width-2*PopoverMargin,size.height-2*PopoverMargin)
    frame.popover.x=placement.x;frame.popover.y=placement.y
    let r=DipRect(width:placement.width,height:placement.height)
    return @[LayoutBox(handle:candidate.popupContent,rect:r,clip:r)]
  let props=root.popover.get
  let width=min(popoverWidth(props),size.width-2*PopoverMargin)
  let space=size.height-2*PopoverMargin
  if width<=0 or space<=0:fail("Android Popover work area is too small")
  var scope=initLayoutScope(candidate.popupBody,s.platform.measure)
  let preferred=scope.measureSubtree(candidate.popupContent,DipSize(width:width,height:space))
  let height=max(1.0,preferred.height)
  var anchor:LayoutBox
  for box in frame.boxes:
    if box.handle==candidate.popupTrigger:anchor=box;break
  let a=anchor.rect
  let clip=anchor.clip
  if a.x+a.width<=clip.x or a.y+a.height<=clip.y or a.x>=clip.x+clip.width or a.y>=clip.y+clip.height:
    fail("Android Popover anchor must be visible")
  let pos=planPopoverPlacement(a.x,a.y,a.width,a.height,width,height,0,0,size.width,size.height,
    props.side,props.align,popoverOffset(props))
  frame.popover.x=pos.x;frame.popover.y=pos.y
  let rect=DipRect(width:width,height:height)
  scope.layoutSubtree(candidate.popupContent,rect,rect)

proc checkAndroidFontSize*(op:UpdateOp, negotiated:bool) =
  if op.props.decoration.fontSize.isSome and not supportsFont(
      BackendCapabilities(plainNativeFontSize:negotiated),dfFontSize,op.props,some(op.nodeKind)):
    fail("Android explicit font_size requires a LAV7 stock widget and 1..256 DIP")

proc checkAndroidFonts*(op:UpdateOp, size,weight:bool) =
  op.checkAndroidFontSize(size)
  if op.props.decoration.weight.isSome and not supportsFont(
      BackendCapabilities(plainNativeFontWeight:weight),dfWeight,op.props,some(op.nodeKind)):
    fail("Android explicit weight requires a LAV8 stock widget")

proc validBinding(s:AndroidState,handle:NodeHandle,generation:uint64):bool

proc protectedRows(s:AndroidState,entities:Table[NodeHandle,MountedEntity]):
    Table[NodeHandle,seq[int]] =
  s.protection.snapshotProtectedRows(s.mount,entities,
    proc(handle:NodeHandle,binding:uint64):bool = s.validBinding(handle,binding))

proc syncToastGates(s: AndroidState, entities: Table[NodeHandle, MountedEntity])
proc settleToastState(s: AndroidState, handle: NodeHandle, sequence:uint64)

proc tryPrepareVisual(s: AndroidState, batch: UpdateBatch): bool =
  ## Strict ABI17/18 fast path: one or more pure spinner/skeleton updates on
  ## the accepted page without overlays, rows or structural work. Any sibling
  ## update falls back to the complete validated prepare below.
  if not s.platform.withVisualIncrement or s.accepted == nil or
      not batch.isDelta or batch.ops.len == 0 or batch.finalOrders.len != 0 or
      not s.platform.withGallery or not s.platform.withP2 or
      s.accepted.modalRoot != NoHandle or s.accepted.popupRoot != NoHandle or
      s.accepted.popupBody.len != 0:
    return false
  var updates: seq[UpdateOp]
  var seen = initHashSet[NodeHandle]()
  for op in batch.ops:
    if op.kind != opUpdate or op.handle in seen or
        not s.accepted.page.hasKey(op.handle) or
        not s.accepted.entities.hasKey(op.handle) or
        not s.accepted.replayIndex.hasKey(op.handle):
      return false
    let old = s.accepted.entities.getOrDefault(op.handle)
    if old.handle != op.handle or old.row.isSome or op.row.isSome or
        op.nodeKind != old.kind or op.nodeId != old.nodeId or
        op.parent != old.parent or op.index != old.index:
      return false
    op.checkAndroidFonts(s.platform.withFontSize, s.platform.withFontWeight)
    if op.props.control.multiline.get(false) and
        (not s.platform.withMultiline or op.nodeKind != input):
      fail("Android multiline requires an ABI6 input")
    var next = old
    next.props = op.props
    next.overlay = op.overlay
    next.popover = op.popover
    next.select = op.select
    next.canvas = op.canvas
    next.navigation = op.navigation
    next.list = op.list
    next.row = op.row
    if not pureVisualChange(old, next):
      return false
    let ui = next.props.standardUi.get
    case ui.role
    of UiRole.skeleton:
      if ui.opacityPermille.isNone or ui.opacityPermille.get notin 500..1000:
        return false
    of UiRole.spinner, UiRole.galleryIndeterminateProgress:
      if ui.angleDegrees.isNone or ui.angleDegrees.get notin 0..360:
        return false
    else:
      return false
    updates.add(op)
    seen.incl(op.handle)
  if updates.len == 0: return false
  let candidate = PreparedFrame(visualOnly: true)
  candidate.frame = AndroidFrame(session: s.session, mount: s.mount,
    revision: batch.revision, ops: updates, visual: true,
    withControls: s.platform.withControls, withLists: s.platform.withLists,
    withFontWeight: s.platform.withFontWeight, withFontSize: s.platform.withFontSize,
    withMultiline: s.platform.withMultiline, withNavigation: s.platform.withNavigation,
    withGallery: s.platform.withGallery, withP2: s.platform.withP2,
    withActions: s.platform.withActions)
  s.pending = candidate
  s.platform.stage(candidate.frame)
  true

proc prepare(s: AndroidState, batch: UpdateBatch) =
  if s.disposed or s.geometryFaulted or s.pending != nil:
    fail("Android backend is disposed, faulted or already prepared")
  # A model change invalidates the current popup only. The accepted-open
  # high-water survives, so a later duplicate of this open is still refused.
  if s.menu.isSome:
    s.menu=none(MenuReceipt);s.menuActions = @[]
  s.retired = nil # Destruction is outside the publish window.
  if s.tryPrepareVisual(batch): return
  let candidate = PreparedFrame()
  if s.accepted != nil:
    for handle, entity in s.accepted.entities: candidate.entities[handle] = entity
  for op in batch.ops:
    op.checkAndroidFonts(s.platform.withFontSize,s.platform.withFontWeight)
    if op.props.control.multiline.get(false) and (not s.platform.withMultiline or op.nodeKind!=input):
      fail("Android multiline requires an ABI6 input")
    case op.kind
    of opCreate:
      if candidate.entities.hasKey(op.handle): fail("Android duplicate native handle")
      if not (s.platform.withP8Visuals and op.nodeKind==canvasHost) and
          op.nodeKind notin androidCapabilities(s.platform.editEffects!=nil,
            s.platform.withControls,s.platform.withLists,s.platform.withNavigation).kinds:
        fail("Android node kind is not implemented")
      candidate.entities[op.handle] = MountedEntity(handle:op.handle,parent:op.parent,
        index:op.index,nodeId:op.nodeId,kind:op.nodeKind,props:op.props,list:op.list,row:op.row,navigation:op.navigation,overlay:op.overlay,popover:op.popover,
        select:op.select,canvas:op.canvas)
    of opUpdate:
      if not candidate.entities.hasKey(op.handle): fail("Android update of missing handle")
      let old=candidate.entities[op.handle]
      if old.kind!=op.nodeKind and (op.props.decoration.fontSize.isSome or old.props.decoration.fontSize.isSome or
          op.props.decoration.weight.isSome or old.props.decoration.weight.isSome):
        fail("changing Android font target kind requires a new key")
      if old.props.control.multiline.get(false)!=op.props.control.multiline.get(false):
        fail("changing input multiline mode requires a new key")
      candidate.entities[op.handle].props = op.props
      candidate.entities[op.handle].overlay = op.overlay
      candidate.entities[op.handle].popover = op.popover
      candidate.entities[op.handle].select = op.select
      candidate.entities[op.handle].select = op.select
      candidate.entities[op.handle].canvas = op.canvas
      candidate.entities[op.handle].navigation = op.navigation
      candidate.entities[op.handle].list = op.list
      candidate.entities[op.handle].row = op.row
    of opMove:
      if not candidate.entities.hasKey(op.handle): fail("Android move of missing handle")
      candidate.entities[op.handle].parent = op.parent
      candidate.entities[op.handle].index = op.index
      candidate.entities[op.handle].row = op.row
    of opRemove: candidate.entities.del(op.handle)
  for order in batch.finalOrders:
    for index, handle in order.children:
      if not candidate.entities.hasKey(handle): fail("Android child order references missing handle")
      candidate.entities[handle].parent = order.parent
      candidate.entities[handle].index = index
  if candidate.entities.len > MaxNodes: fail("Android node budget exceeded")
  var imageAvatars=0
  for handle,entity in candidate.entities:
    if entity.props.standardUi.isSome:
      let ui=entity.props.standardUi.get
      let supported = ui.role in AndroidGalleryRoles or
        (s.platform.withP2 and ui.role in AndroidP2Roles) or
        (s.platform.withActions and ui.role in AndroidActionRoles+AndroidDialogRoles+AndroidPopoverRoles+AndroidCommandRoles) or
        (s.platform.withDisclosure and ui.role in AndroidDisclosureRoles) or
        (s.platform.withP5Navigation and ui.role in AndroidP5NavigationRoles) or
        (s.platform.withP5Layouts and ui.role in AndroidP5LayoutRoles) or
        (s.platform.withP6Data and ui.role in {UiRole.galleryData,UiRole.galleryVirtualViewport}) or
        (s.platform.withP7 and ui.role in AndroidP7Roles) or
        (s.platform.withP8Documents and ui.role in {UiRole.galleryDocument,UiRole.galleryDocumentGutter}) or
        (s.platform.withP8Visuals and ui.role in {UiRole.galleryChartCanvas,UiRole.galleryCarousel}) or
        (s.platform.withP8Workspace and ui.role in AndroidWorkspaceRoles) or
        (s.platform.withRangeColor and ui.role==UiRole.gallerySlider) or
        (s.platform.withCalendar and ui.role==UiRole.galleryCalendar) or
        (s.platform.withSelect and ui.role in {UiRole.select,UiRole.selectTrigger})
      if not s.platform.withGallery or not supported:
        fail("Android cannot discard required standard UI semantics")
      if ui.role==UiRole.galleryMenuTrigger and
          (ui.actions.len==0 or entity.kind!=button or
           (not entity.props.control.enabled.get(true) and ui.workspacePiece.isNone)):
        fail("Android menu requires an enabled Button trigger with actions")
      if ui.role==UiRole.galleryToastClose and
          (ui.toast.isNone or entity.kind!=button or not entity.props.control.enabled.get(true)):
        fail("Android notification requires an enabled Button close with a timer")
      if ui.role==UiRole.galleryTooltip and
          (ui.tooltip.len==0 or entity.kind!=button or not entity.props.control.enabled.get(true)):
        fail("Android tooltip requires an enabled Button with help text")
      if ui.bitmap.isSome and not s.platform.withRangeColor:fail("Android P1 avatar requires encoded local image bytes")
      if ui.imageSource.isSome:
        if ui.role notin {UiRole.galleryAvatar,UiRole.galleryImage}:fail("Android P1 image requires an avatar")
        inc imageAvatars
        if imageAvatars>64:fail("Android exceeds the per-mount image avatar budget")
    if (entity.kind==NodeKind.navigation)!=entity.navigation.isSome or
        (entity.props.control.hasBack and entity.kind!=NodeKind.navigation):
      fail("Android navigation metadata does not match its kind")
    if entity.navigation.isSome:
      let reason=entity.navigation.get.invalidReason(MaxNodes)
      if reason.len!=0:fail(reason)
      var children=0
      for child in candidate.entities.values:
        if child.parent==handle:inc children
      if children!=1:fail("Android navigation requires one active page")
  let windowTheme = if s.platform.withGallery:resolveTheme(candidate.entities,s.platform.theme) else:systemTheme
  if s.platform.withActions:
    candidate.projectDialog()
    candidate.projectPopover()
    candidate.projectSelect(s.platform.withSelect)
  else:
    discard sortedEntities(candidate.entities)
    candidate.page=candidate.entities
  candidate.entities.validateDisclosure(s.platform.withDisclosure)
  candidate.validateP5Navigation(s.platform.withP5Navigation)
  candidate.validateP5Layouts(s.platform.withP5Layouts)
  candidate.validateP6Data(s.platform.withP6Data)
  candidate.validateP7(s.platform.withP7)
  candidate.validateDocuments(s.platform.withP8Documents)
  candidate.validateVisuals(s.platform.withP8Visuals)
  candidate.validateWorkspaces(s.platform.withP8Workspace)
  candidate.validateRangeColor(s.platform.withRangeColor)
  candidate.validateCommand(s.platform.withActions,s.platform.withNamedInputs,s.platform.withCalendar)
  candidate.validateCalendar(s.platform.withCalendar)
  let fields=resolveFields(candidate.page)
  let oldPage=if s.accepted==nil:default(Table[NodeHandle,MountedEntity]) else:s.accepted.page
  let sameModal=s.accepted!=nil and candidate.modalRoot!=NoHandle and s.accepted.modalRoot==candidate.modalRoot
  let oldModal=if sameModal:s.accepted.modal else:default(Table[NodeHandle,MountedEntity])
  if sameModal and s.accepted.frame.dialogDockRight!=candidate.entities.getOrDefault(candidate.modalRoot).overlay.get.dockRight:
    fail("changing Android modal presentation requires a new key")
  let projected=batch.ops.len>0 and (candidate.page.len!=candidate.entities.len or
    (s.accepted!=nil and s.accepted.page.len!=s.accepted.entities.len))
  let pageOps=if projected:projectionOps(oldPage,candidate.page,batch.ops) else:batch.ops
  var boxes:seq[LayoutBox]
  var projections:seq[AndroidListProjection]
  try:
    if s.lists!=nil:
      let layout=s.lists.prepareListLayout(candidate.page,s.size,
        s.platform.measure,s.scale,s.fontEpoch,s.protectedRows(candidate.page))
      boxes=layout.boxes
      projections=layout.projections
    else:boxes=layoutTree(candidate.page,s.size,s.platform.measure)
    s.layoutViewports(candidate,boxes)
    candidate.frame = AndroidFrame(session:s.session,mount:s.mount,revision:batch.revision,
      ops:pageOps,boxes:boxes,withControls:s.platform.withControls,
      withLists:s.platform.withLists,withFontWeight:s.platform.withFontWeight,withFontSize:s.platform.withFontSize,withMultiline:s.platform.withMultiline,withNavigation:s.platform.withNavigation,withActions:s.platform.withActions,listProjections:projections)
    candidate.replay = s.fullFrame(candidate.page,batch.revision,boxes,projections)
    for index, op in candidate.replay.ops:
      candidate.replayIndex[op.handle] = index
    for f in [addr candidate.frame,addr candidate.replay]:
      f.withGallery=s.platform.withGallery
      f.withP2=s.platform.withP2
      f.withActions=s.platform.withActions
      f.theme=windowTheme
      f.fields=fields
      f.message=candidate.messagePlacement()
    if candidate.modalRoot!=NoHandle:
      var replay=s.fullFrame(candidate.modal,batch.revision,s.dialogBoxes(candidate,s.size))
      replay.withGallery=true; replay.withP2=true; replay.theme=windowTheme
      replay.fields=resolveFields(candidate.modal)
      candidate.replay.dialog=new AndroidFrame
      candidate.replay.dialog[]=replay
      candidate.frame.dialog=new AndroidFrame
      candidate.frame.dialog[]=replay
      candidate.frame.dialog.ops=projectionOps(oldModal,candidate.modal,batch.ops)
      let modalProps=candidate.entities.getOrDefault(candidate.modalRoot).overlay.get
      candidate.replay.dialogClosable=modalProps.closable
      candidate.frame.dialogClosable=modalProps.closable
      candidate.replay.dialogDockRight=modalProps.dockRight
      candidate.frame.dialogDockRight=modalProps.dockRight
    if candidate.popupRoot!=NoHandle:
      let detailBoxes=s.placePopover(candidate,candidate.frame,s.size)
      candidate.replay.popover=AndroidPopoverFrame(root:candidate.popupRoot,
        trigger:candidate.popupTrigger,x:candidate.frame.popover.x,y:candidate.frame.popover.y)
      if detailBoxes.len>0:
        var detail=s.fullFrame(candidate.popupBody,batch.revision,detailBoxes)
        detail.withGallery=true;detail.withP2=true;detail.theme=windowTheme
        detail.fields=resolveFields(candidate.popupBody)
        candidate.replay.popover.body=new AndroidFrame
        candidate.replay.popover.body[]=detail
        candidate.frame.popover.body=new AndroidFrame
        candidate.frame.popover.body[]=detail
        let old=if s.accepted!=nil and s.accepted.popupRoot==candidate.popupRoot:
          s.accepted.popupBody else:default(Table[NodeHandle,MountedEntity])
        candidate.frame.popover.body.ops=projectionOps(old,candidate.popupBody,batch.ops)
        if candidate.entities.getOrDefault(candidate.popupRoot).select.isSome and
            old.hasKey(candidate.popupContent) and
            old.getOrDefault(candidate.popupContent).select!=candidate.popupBody.getOrDefault(candidate.popupContent).select:
          var update=nativeCreate(candidate.popupBody.getOrDefault(candidate.popupContent))
          update.kind=opUpdate
          candidate.frame.popover.body.ops.add(update)
  except CatchableError:
    if s.lists!=nil:s.lists.discardListLayout()
    raise
  # Retain the candidate even if staging fails: discard owns any partial native
  # preparation, while BackendSession retains this backend until disposal.
  s.syncToastGates(candidate.page)
  s.pending = candidate
  if s.editors!=nil:
    if s.accepted!=nil and s.platform.editorSelection!=nil:
      for handle,entity in s.accepted.entities:
        if entity.kind==input and handle notin s.accepted.documentReaders and
            s.accepted.hasNative(handle) and candidate.hasNative(handle):
          s.editors.observeSelection(handle,s.platform.editorSelection(handle))
    var visible=candidate.page
    for handle,entity in candidate.modal:visible[handle]=entity
    for handle,entity in candidate.popupBody:visible[handle]=entity
    for handle in candidate.documentReaders:visible.del(handle)
    let writes=s.editors.prepareEditors(visible)
    let replayWrites=s.editors.preparedReplayWrites()
    for write in writes:
      if candidate.modal.hasKey(write.handle):candidate.frame.dialog.editorWrites.add(write)
      elif candidate.popupBody.hasKey(write.handle):candidate.frame.popover.body.editorWrites.add(write)
      else:candidate.frame.editorWrites.add(write)
    for write in replayWrites:
      if candidate.modal.hasKey(write.handle):candidate.replay.dialog.editorWrites.add(write)
      elif candidate.popupBody.hasKey(write.handle):candidate.replay.popover.body.editorWrites.add(write)
      else:candidate.replay.editorWrites.add(write)
  s.platform.stage(candidate.frame)

proc galleryVirtualRow(frame:PreparedFrame,handle:NodeHandle):Option[NativeRowBinding] =
  var parent=handle
  while parent!=NoHandle:
    let e=frame.page.getOrDefault(parent)
    if e.row.isSome:
      let row=e.row.get
      if frame.page.getOrDefault(row.listHandle).role==UiRole.galleryVirtualViewport:return e.row
      return
    parent=e.parent

proc visibleGalleryRow(frame:PreparedFrame,row:NativeRowBinding):bool =
  for p in frame.frame.listProjections:
    if p.handle==row.listHandle and p.metadata.sourceGeneration==row.sourceGeneration:
      return row.itemIndex in p.geometry.first..<p.geometry.finish

proc validBinding(s:AndroidState,handle:NodeHandle,generation:uint64):bool =
  if s.accepted==nil or not s.accepted.hasNative(handle):return false
  let e=s.accepted.entities.getOrDefault(handle)
  if e.role==UiRole.galleryCommandItem:
    return generation==s.accepted.frame.revision
  if handle in [s.accepted.commandQuery,s.accepted.namedEditor] and (generation and AndroidCommandSubmitBit)!=0:
    return generation==(s.accepted.frame.revision or AndroidCommandSubmitBit)
  if e.kind in {input,checkbox,toggle}:
    return s.editors!=nil and s.editors.bindingReady(handle) and
      generation==s.editors.bindingGeneration(handle)
  generation==1

proc applyVisualScalar(props: var NormalizedProps, source: ptr UpdateOp) {.inline.} =
  ## Mutate only the authenticated animated scalar. Borrow the staged op and
  ## never copy props/entities, allocate, or touch any other field at accept.
  if source[].props.standardUi.isNone or props.standardUi.isNone or
      props.standardUi.get.role != source[].props.standardUi.get.role:
    return
  case source[].props.standardUi.get.role
  of UiRole.skeleton:
    props.standardUi.get.opacityPermille = source[].props.standardUi.get.opacityPermille
  of UiRole.spinner, UiRole.galleryIndeterminateProgress:
    props.standardUi.get.angleDegrees = source[].props.standardUi.get.angleDegrees
  else:
    discard

proc acceptAndroidFrame(s: AndroidState, revision: uint64) {.raises: [].} =
  # All tables/geometry/replay descriptions were prepared. Do not copy the
  # incoming table or call Java here. Retired state pins old strings/arrays.
  if s.pending != nil and s.pending.visualOnly:
    # Visual increments patch only verified accepted scalars in place;
    # rollback before acceptance still replays the previous accepted frame.
    let pending = s.pending
    s.pending = nil
    for i in 0..<pending.frame.ops.len:
      let op = addr pending.frame.ops[i]
      s.accepted.entities.withValue(op[].handle, entity):
        applyVisualScalar(entity[].props, op)
      s.accepted.page.withValue(op[].handle, pageEntity):
        applyVisualScalar(pageEntity[].props, op)
      let index = s.accepted.replayIndex.getOrDefault(op[].handle, -1)
      if index >= 0 and index < s.accepted.replay.ops.len and
          s.accepted.replay.ops[index].handle == op[].handle:
        applyVisualScalar(s.accepted.replay.ops[index].props, op)
    s.accepted.frame.revision = revision
    s.accepted.replay.revision = revision
    if s.editors != nil: s.editors.acceptVisualRevision(revision)
  elif s.pending != nil:
    swap(s.retired, s.accepted)
    swap(s.accepted, s.pending)
  # Receipts never survive an accepted frame; raises:[] forbids native calls.
  s.menu=none(MenuReceipt);s.menuActions = @[]
  s.dismissQueued=0;s.popoverQueued=0;s.commandQueued=0;s.disclosureQueued=0;s.tabQueued=0;s.splitQueued=0;s.dataQueued=0
  s.historyQueued=0;s.unreadQueued=0;s.documentLinkQueued=0
  s.carouselGate=CarouselGate()
  s.workspaceQueued=0;s.rangeQueued=0;s.calendarQueued=0
  if s.lists!=nil:discard s.lists.publishListLayout()
  if s.editors!=nil: s.editors.acceptEditors(revision)

proc newAndroidAdapter*(platform: AndroidPlatform, size: DipSize,
    scale=1.0,fontEpoch=1'u64): AndroidAdapter =
  checkSize(size)
  if classify(scale) in {fcNan,fcInf,fcNegInf} or scale<=0:
    fail("Android scale must be finite and positive")
  if platform.withControls and platform.editEffects==nil:
    fail("Android checked controls require editor effects")
  if platform.withLists and platform.restoreGeometry==nil:
    fail("Android lists require geometry replay on existing views")
  if platform.measure == nil or platform.stage == nil or platform.apply == nil or
      platform.discardStage == nil or platform.restore == nil or platform.rebind == nil or
      platform.dispose == nil:
    fail("Android platform requires every synchronous callback")
  if (platform.withDisclosure or platform.withP5Navigation or platform.withP5Layouts or platform.withP6Data or platform.withP7 or platform.withP8Documents or platform.withP8Visuals or platform.withP8Workspace or platform.withNamedInputs or platform.withRangeColor or platform.withCalendar or platform.withSelect) and not platform.withActions:
    fail("Android P5 navigation requires the ABI15/16 transport")
  let s = AndroidState(platform:platform,size:size,scale:scale,fontEpoch:fontEpoch)
  if platform.editEffects!=nil: s.editors=newAndroidEditors()
  if platform.withLists:
    s.lists=newAndroidLists()
    s.protection=newAndroidRowProtection()
    s.protectionDelivery=newAndroidProtectionDelivery()
  let protocol=Backend(capabilities:negotiatedAndroidCapabilities(s.editors!=nil,
    platform.withControls,platform.withLists,platform.withNavigation,platform.withMultiline,platform.withFontSize,platform.withFontWeight))
  if platform.withGallery:
    if not platform.withControls or not platform.withFontSize:fail("Gallery requires the controlled LAV7 base")
    protocol.capabilities.standardUi=AndroidGalleryRoles
    if platform.withP2:protocol.capabilities.standardUi=AndroidGalleryRoles+AndroidP2Roles
    if platform.withActions:
      if not platform.withP2:fail("Android actions require the P2 base")
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidActionRoles+AndroidDialogRoles+AndroidPopoverRoles+AndroidCommandRoles
      protocol.capabilities.overlays={overlayDialog}
      protocol.capabilities.popovers={pfNonModal}
      protocol.capabilities.scrollAreas={saVertical}
      # Shared coarse requirements are narrowed again in validateCommand.
      protocol.capabilities.controls=protocol.capabilities.controls+{cfGalleryActions,cfGalleryStructuredInputs}
    if platform.withDisclosure:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidDisclosureRoles
      protocol.capabilities.controls.incl(cfGalleryNavigation)
    if platform.withP5Navigation:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidP5NavigationRoles
      protocol.capabilities.controls.incl(cfGalleryNavigation)
    if platform.withP5Layouts:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidP5LayoutRoles
      protocol.capabilities.controls.incl(cfGalleryNavigation)
    if platform.withP6Data:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+{UiRole.galleryData,UiRole.galleryVirtualViewport}
      protocol.capabilities.controls.incl(cfGalleryData)
    if platform.withP7:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidP7Roles
      protocol.capabilities.controls.incl(cfGalleryMessages)
    if platform.withP8Documents:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+{UiRole.galleryDocument,UiRole.galleryDocumentGutter}
      protocol.capabilities.controls.incl(cfGalleryDocuments)
    if platform.withRangeColor:protocol.capabilities.standardUi.incl(UiRole.gallerySlider)
    if platform.withCalendar:protocol.capabilities.standardUi.incl(UiRole.galleryCalendar)
    if platform.withSelect:
      protocol.capabilities.selects={sfSingle}
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+{UiRole.select,UiRole.selectTrigger}
    if platform.withP8Workspace:
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+AndroidWorkspaceRoles
      protocol.capabilities.controls.incl(cfGalleryWorkspace)
    if platform.withP8Visuals:
      protocol.capabilities.kinds.incl(canvasHost)
      protocol.capabilities.standardUi=protocol.capabilities.standardUi+{UiRole.galleryChartCanvas,UiRole.galleryCarousel}
      protocol.capabilities.controls.incl(cfGalleryVisuals)
    protocol.capabilities.controls=protocol.capabilities.controls+{cfCheckState,cfStandardVectorButton,cfGalleryImageDecode}
  result=AndroidAdapter(protocol:protocol,state:s)
  protocol.prepare = proc(batch: UpdateBatch) = s.prepare(batch)
  protocol.apply = proc(batch: UpdateBatch) =
    if s.pending == nil or s.pending.frame.revision != batch.revision:
      fail("Android apply has no matching preparation")
    s.platform.apply()
  protocol.accepted = proc(entities: Table[NodeHandle, MountedEntity], revision: uint64) {.raises:[].} =
    acceptAndroidFrame(s, revision)
  protocol.acceptedDelta = proc(delta: HostAcceptedDelta) {.raises:[].} =
    acceptAndroidFrame(s, delta.revision)
  protocol.discardPrepared = proc() =
    s.platform.discardStage()
    s.pending = nil
    if s.lists!=nil:s.lists.discardListLayout()
    if s.editors!=nil: s.editors.discardEditors()
  protocol.restore = proc(entities: Table[NodeHandle, MountedEntity]) =
    # Session's authoritative accepted descriptions must match this prepared
    # replay. The initial failed mount can legitimately have no accepted frame.
    var replay = AndroidFrame(session:s.session,mount:s.mount,withFontWeight:s.platform.withFontWeight,withFontSize:s.platform.withFontSize,withMultiline:s.platform.withMultiline,withNavigation:s.platform.withNavigation)
    if s.accepted != nil:
      replay = s.accepted.replay
      replay.message=s.accepted.messagePlacement()
    replay.session=s.session; replay.mount=s.mount
    if replay.dialog!=nil:
      replay.dialog=new AndroidFrame
      replay.dialog[]=s.accepted.replay.dialog[]
      replay.dialog.session=s.session; replay.dialog.mount=s.mount
    if replay.popover!=nil:
      let prior=replay.popover
      replay.popover=AndroidPopoverFrame(root:prior.root,trigger:prior.trigger,x:prior.x,y:prior.y)
      if prior.body!=nil:
        replay.popover.body=new AndroidFrame
        replay.popover.body[]=prior.body[]
        replay.popover.body.session=s.session;replay.popover.body.mount=s.mount
    s.platform.restore(replay)
    if s.editors!=nil: s.editors.replayEditors()
  protocol.rebind = proc(session, mount: uint64) =
    s.platform.rebind(session,mount)
    s.session = session
    s.mount = mount
    # Only a confirmed new session/mount starts a fresh generation space.
    s.menu = none(MenuReceipt);s.menuActions = @[]
    s.menuHighWater = 0
    s.dismissQueued = 0;s.popoverQueued=0;s.commandQueued=0;s.disclosureQueued=0;s.tabQueued=0;s.splitQueued=0;s.dataQueued=0
    s.historyQueued=0;s.unreadQueued=0;s.messageScrollSequence=0;s.documentLinkQueued=0
    s.rangeQueued=0;s.calendarQueued=0
    s.carouselGate=CarouselGate()
  protocol.bindingValid = proc(handle: NodeHandle, generation: uint64): bool =
    if s.accepted!=nil and handle!=NoHandle and handle==s.accepted.carouselRoot:
      return s.carouselGate.held and generation==(AndroidCarouselBit or s.carouselGate.sequence) and
        s.carouselRevision==s.accepted.frame.revision
    if s.accepted!=nil and s.accepted.modalRoot!=NoHandle:
      if handle==s.accepted.modalRoot:
        # Rechecked during event drain, not just at FFI admission.
        return generation==s.accepted.frame.revision
      if not s.accepted.modal.hasKey(handle):return false
    if s.accepted!=nil and handle!=NoHandle and handle==s.accepted.popupRoot:
      return generation==s.accepted.frame.revision
    if s.accepted!=nil and s.accepted.hasNative(handle) and
        (s.accepted.entities.getOrDefault(handle).role in {UiRole.galleryDisclosureTrigger,UiRole.galleryTabStrip,UiRole.galleryDivider,UiRole.galleryData,UiRole.gallerySlider} or
        handle in s.accepted.stepClicks or handle in s.accepted.calendarActions or handle in s.accepted.documentReaders or handle in [s.accepted.messageViewport,s.accepted.messageHistory] or
        (s.accepted.page.getOrDefault(handle).props.standardUi.isSome and
          s.accepted.page.getOrDefault(handle).props.standardUi.get.ratingMark!=RatingMark.none)):
      return generation==s.accepted.frame.revision
    if s.accepted!=nil and s.accepted.page.getOrDefault(handle).kind==button:
      let row=s.accepted.galleryVirtualRow(handle)
      if row.isSome:
        return generation==s.accepted.frame.revision and s.accepted.visibleGalleryRow(row.get)
    s.validBinding(handle,generation)
  protocol.settle = proc(value:EventSettlement) =
    if value.sequence==s.dismissQueued:s.dismissQueued=0
    if value.sequence==s.popoverQueued:s.popoverQueued=0
    if value.sequence==s.tabQueued:s.tabQueued=0
    if value.sequence==s.splitQueued:s.splitQueued=0
    if value.sequence==s.workspaceQueued:s.workspaceQueued=0
    if value.sequence==s.rangeQueued:s.rangeQueued=0
    if value.sequence==s.calendarQueued:s.calendarQueued=0
    if value.sequence==s.dataQueued:s.dataQueued=0
    if value.sequence==s.historyQueued:s.historyQueued=0
    if value.sequence==s.unreadQueued:s.unreadQueued=0
    if value.sequence==s.documentLinkQueued:s.documentLinkQueued=0
    if s.accepted!=nil and value.handle!=NoHandle and value.handle==s.accepted.carouselRoot:
      s.carouselGate.settle(value.sequence)
      return
    if s.accepted!=nil and s.accepted.entities.getOrDefault(value.handle).role==UiRole.galleryDisclosureTrigger:
      if value.sequence==s.disclosureQueued:s.disclosureQueued=0
      return
    if (value.bindingGeneration and AndroidCommandSubmitBit)!=0 and s.accepted!=nil and
        value.handle in [s.accepted.commandQuery,s.accepted.namedEditor]:
      if value.sequence==s.commandQueued:s.commandQueued=0
      return
    if s.editors!=nil and s.validBinding(value.handle,value.bindingGeneration) and
        s.editors.bindingReady(value.handle):
      if s.platform.editorSelection!=nil and s.accepted.entities.getOrDefault(value.handle).kind==input:
        s.editors.observeSelection(value.handle,s.platform.editorSelection(value.handle))
      let selection=if s.accepted!=nil and value.handle in s.accepted.documentEditors:
          s.accepted.page.getOrDefault(value.handle).documentSelection()
        else:none(Selection16)
      s.editors.settleEdit(value.handle,value.sequence,
        proc(handle:NodeHandle,effects:seq[EditEffect]) =
          s.platform.editEffects(AndroidEditorWrite(handle:handle,
            binding:s.editors.bindingGeneration(handle),effects:effects)),selection)
    settleToastState(s,value.handle,value.sequence)
  protocol.dispose = proc() =
    if s.disposed: return
    s.menu=none(MenuReceipt);s.menuActions = @[]
    s.platform.dispose() # Keep every owner if native cleanup throws.
    s.pending = nil
    s.accepted = nil
    s.retired = nil
    s.editors = nil
    s.lists = nil
    s.protection = nil
    s.protectionDelivery = nil
    s.disposed = true

proc menuOwner(s: AndroidState): uint =
  if s.accepted != nil:
    for _, entity in s.accepted.entities:
      if entity.navigation.isSome: return uint(entity.navigation.get.currentEntryId)
  0'u

proc menuReceipt(s: AndroidState, handle: NodeHandle, generation: uint64): MenuReceipt =
  if s.disposed or s.geometryFaulted or s.accepted == nil: return
  let entity = s.accepted.entities.getOrDefault(handle)
  if entity.handle != handle: return
  let ui = entity.props.standardUi
  if ui.isNone or ui.get.role != UiRole.galleryMenuTrigger: return
  if not entity.props.control.enabled.get(true) or ui.get.actions.len == 0: return
  MenuReceipt(trigger: uint(handle.raw), owner: menuOwner(s), cookie: uint(generation),
    binding: 1, revision: s.accepted.frame.revision, usable: true)

# Kotlin only reports facts. These procs own open/commit: an accepted frame,
# the same trigger, an unchanged enabled list and one increasing sequence.
proc openMenu*(adapter: AndroidAdapter, handle: NodeHandle, sequence, revision,
    binding: uint64): bool =
  let s = adapter.state
  if not s.platform.withActions or s.platform.menu == nil: return false
  if s.disposed or s.geometryFaulted or s.accepted == nil or binding != 1: return false
  if revision != s.accepted.frame.revision or sequence == 0 or sequence <= s.menuHighWater:
    return false
  let before = s.menuReceipt(handle,sequence)
  if not before.usable: return false
  let actions = s.accepted.entities.getOrDefault(handle).props.standardUi.get.actions
  # Accepting the open burns this generation for the whole mount, even if the
  # private command later fails. The current receipt stays clearable.
  s.menuHighWater = sequence
  s.menu = some(before)
  s.menuActions = actions
  try:
    # The owner confirms the per-open generation back to Kotlin in this
    # private command; the popup closure must carry it, never re-read state.
    s.platform.menu(handle,sequence)
  except CatchableError:
    s.menu = none(MenuReceipt); s.menuActions = @[]
    raise
  true

proc validateMenuChoice*(adapter: AndroidAdapter, handle: NodeHandle, sequence, revision,
    binding, generation: uint64, id: string): bool =
  let s = adapter.state
  if s.disposed or s.accepted == nil or s.menu.isNone or binding != 1: return false
  # generation identifies exactly one open; event sequence is separate and
  # must be later. A stale popup carrying an older generation never matches.
  if generation == 0 or sequence <= generation: return false
  if s.accepted.frame.revision != revision: return false
  let before = s.menu.get
  if before.cookie != uint(generation): return false
  let after = s.menuReceipt(handle,generation)
  let ui = s.accepted.entities.getOrDefault(handle).props.standardUi
  if ui.isNone or after != before: return false
  let current = ui.get.actions
  if s.menuActions != current: return false
  canCommitMenu(before, after, s.menuActions, current, id)

proc consumeMenu*(adapter: AndroidAdapter) =
  # Only the current receipt is consumed; the mount high-water remains.
  adapter.state.menu = none(MenuReceipt)
  adapter.state.menuActions = @[]

proc clearMenu*(adapter: AndroidAdapter) =
  ## Pause/unbind closes the current popup and drops its receipt. The accepted
  ## open high-water is not rewound; resume does not reopen anything.
  adapter.state.menu = none(MenuReceipt)
  adapter.state.menuActions = @[]

proc syncToastGates(s: AndroidState, entities: Table[NodeHandle, MountedEntity]) =
  var live=initHashSet[NodeHandle]()
  for handle,entity in entities:
    let ui=entity.props.standardUi
    if ui.isSome and ui.get.role==UiRole.galleryToastClose and ui.get.toast.isSome:
      live.incl(handle)
      let toastGeneration=ui.get.toast.get.generation
      let known=if s.toastGates.hasKey(handle): s.toastGates[handle].generation else: 0'u64
      if known!=toastGeneration:
        var fresh:ToastCloseGate
        fresh.resetToast(toastGeneration)
        s.toastGates[handle]=ToastGateState(generation:toastGeneration,gate:fresh)
  var kept:Table[NodeHandle,ToastGateState]
  for handle,state in s.toastGates:
    if handle in live:kept[handle]=state
  s.toastGates=kept

proc validateToast*(adapter: AndroidAdapter, handle: NodeHandle, gen:uint64,
    reason:ToastDismissal, sequence,revision,binding:uint64): bool =
  let s=adapter.state
  if s.disposed or s.accepted==nil or binding!=1: return false
  if gen==0 or revision!=s.accepted.frame.revision: return false
  let entity=s.accepted.entities.getOrDefault(handle)
  let ui=entity.props.standardUi
  if entity.handle!=handle or ui.isNone or ui.get.role!=UiRole.galleryToastClose: return false
  let timer=ui.get.toast
  if timer.isNone or timer.get.generation!=gen: return false
  var state=s.toastGates.mgetOrPut(handle,ToastGateState())
  if state.generation!=gen:
    var fresh:ToastCloseGate
    fresh.resetToast(gen)
    state=ToastGateState(generation:gen,gate:fresh)
  if not state.gate.claimToast(gen,reason): return false
  s.toastGates[handle]=state
  true

proc commitToast*(adapter: AndroidAdapter, handle: NodeHandle, sequence:uint64) =
  adapter.state.toastGates.withValue(handle,state):
    state[].gate.queueToast(sequence)

proc releaseToast*(adapter: AndroidAdapter, handle: NodeHandle) =
  # Enqueue failed: allow an explicit retry, but never re-arm the timeout.
  adapter.state.toastGates.withValue(handle,state):
    state[].gate.queueToast(0)

proc settleToastState(s: AndroidState, handle: NodeHandle, sequence:uint64) =
  s.toastGates.withValue(handle,state):
    state[].gate.settleToast(sequence)

proc settleToast*(adapter: AndroidAdapter, handle: NodeHandle, sequence:uint64) =
  settleToastState(adapter.state,handle,sequence)

proc pauseToasts*(adapter: AndroidAdapter) =
  # Timers are cancelled by the host at this boundary. Mark each generation
  # expired so a stale timeout fact cannot fire; manual requests stay allowed.
  for _,state in adapter.state.toastGates.mpairs:
    discard state.gate.claimToast(state.generation,ToastDismissal.timeout)
    state.gate.queueToast(0)

proc newAndroidBackend*(platform:AndroidPlatform,size:DipSize,
    scale=1.0,fontEpoch=1'u64):Backend =
  newAndroidAdapter(platform,size,scale,fontEpoch).protocol

proc acceptedListLayout*(adapter:AndroidAdapter):AndroidListLayout =
  if not adapter.state.disposed and adapter.state.lists!=nil:
    adapter.state.lists.acceptedListLayout
  else:nil

proc queueProtectionViewports*(adapter:AndroidAdapter,session:BackendSession):
    AndroidProtectionQueueResult =
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil or s.accepted==nil or session==nil or
      not session.ownsBackend(adapter.protocol):return
  s.protection.reconcileProtection(s.mount,s.accepted.entities,
    proc(handle:NodeHandle,binding:uint64):bool = s.validBinding(handle,binding))
  s.protectionDelivery.queueProtectionViewports(s.lists,s.protection,session,
    proc(handle:NodeHandle,binding:uint64):bool = s.validBinding(handle,binding))

proc queueListViewports*(adapter:AndroidAdapter,session:BackendSession):int =
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil or session==nil or
      not session.ownsBackend(adapter.protocol):return 0
  let protected=adapter.queueProtectionViewports(session)
  protected.queued+s.lists.queueListViewports(session)

proc pendingDeliveryWork*(adapter:AndroidAdapter):bool =
  ## Data-only check for the platform scheduler: refused viewport/protection
  ## queues and unprojected list intents need another ordinary turn.
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil:return false
  s.lists.pendingListWork() or
    (s.protectionDelivery!=nil and s.protectionDelivery.protectionRetryNeeded())

proc recordRowProtection*(adapter:AndroidAdapter,handle:NodeHandle,
    mount,sequence,binding:uint64,reasons:set[AndroidProtectionReason]):bool =
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil or s.accepted==nil:return false
  let before=s.protectedRows(s.accepted.entities)
  if not s.protection.recordProtection(AndroidProtectionFact(handle:handle,
      mount:mount,sequence:sequence,binding:binding,reasons:reasons),s.mount,
      s.accepted.entities,
      proc(h:NodeHandle,b:uint64):bool = s.validBinding(h,b)):return false
  let after=s.protectedRows(s.accepted.entities)
  for projection in s.lists.acceptedListLayout.projections:
    if before.getOrDefault(projection.handle)!=after.getOrDefault(projection.handle):
      discard s.lists.requestProtectionProjection(projection.handle)
  true

proc requestListOffset*(adapter:AndroidAdapter,handle:NodeHandle,
    sourceGeneration:uint64,offset:float64):bool =
  let s=adapter.state
  not s.disposed and not s.geometryFaulted and s.lists!=nil and
    s.lists.requestListOffset(handle,sourceGeneration,offset)

proc recordListOffset*(adapter:AndroidAdapter,handle:NodeHandle,
    sourceGeneration,mount,sequence:uint64,offset:float64):bool =
  let s=adapter.state
  not s.disposed and not s.geometryFaulted and s.lists!=nil and
    s.lists.recordListOffset(handle,sourceGeneration,mount,sequence,offset)

proc flushGeometry(adapter:AndroidAdapter,size:DipSize):bool =
  ## One ordinary geometry pass, with no Runtime commit or row materialization.
  ## Geometry rollback reuses existing views and does not change event epochs.
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil or s.accepted==nil or
      s.pending!=nil or (size==s.size and not s.lists.listProjectionNeeded):return false
  let attempt=s.lists.captureListAttempt()
  let previous=s.accepted
  var nativeStarted=false
  try:
    s.retired=nil
    let layout=s.lists.prepareListLayout(previous.page,size,s.platform.measure,
      s.scale,s.fontEpoch,s.protectedRows(previous.page))
    let candidate=PreparedFrame(entities:previous.entities,page:previous.page,modal:previous.modal,modalRoot:previous.modalRoot,
      replayIndex:previous.replayIndex,
      popupRoot:previous.popupRoot,popupTrigger:previous.popupTrigger,popupContent:previous.popupContent,
      popupBody:previous.popupBody,commandQuery:previous.commandQuery,commandViewport:previous.commandViewport,
      commandOptions:previous.commandOptions,commandRunnable:previous.commandRunnable,namedEditor:previous.namedEditor,selectQuery:previous.selectQuery,
      calendarActions:previous.calendarActions,calendarDays:previous.calendarDays,stepClicks:previous.stepClicks,p5Scrolls:previous.p5Scrolls,questionInputs:previous.questionInputs,
      messageViewport:previous.messageViewport,messageBody:previous.messageBody,messageHistory:previous.messageHistory,
      messageReceipt:previous.messageReceipt,documentReaders:previous.documentReaders,documentEditors:previous.documentEditors,
      carouselRoot:previous.carouselRoot,carouselButtons:previous.carouselButtons,
      workspaceRoot:previous.workspaceRoot,workspacePieces:previous.workspacePieces)
    # Geometry is not a model commit: retain its negotiated payload, theme,
    # field links and full replay instead of reconstructing a partial snapshot.
    candidate.frame=previous.frame
    candidate.frame.ops= @[]
    candidate.frame.editorWrites= @[]
    candidate.frame.boxes=layout.boxes
    candidate.frame.listProjections=layout.projections
    candidate.replay=previous.replay
    s.layoutViewports(candidate,candidate.frame.boxes)
    candidate.frame.message=candidate.messagePlacement()
    candidate.replay.message=candidate.frame.message
    candidate.replay.boxes=candidate.frame.boxes
    candidate.replay.listProjections=layout.projections
    for frame in [addr candidate.frame,addr candidate.replay]:
      frame.session=s.session; frame.mount=s.mount
      if frame.popover!=nil:
        let prior=frame.popover
        let boxes=s.placePopover(candidate,frame[],size)
        if prior.body!=nil:
          frame.popover.body=new AndroidFrame
          frame.popover.body[]=prior.body[]
          frame.popover.body.session=s.session;frame.popover.body.mount=s.mount
          frame.popover.body.boxes=boxes
          if frame==addr candidate.frame:
            frame.popover.body.ops= @[];frame.popover.body.editorWrites= @[]
      if frame.dialog!=nil:
        let prior=frame.dialog
        frame.dialog=new AndroidFrame
        frame.dialog[]=prior[]
        frame.dialog.session=s.session; frame.dialog.mount=s.mount
        frame.dialog.boxes=s.dialogBoxes(previous,size)
    if candidate.frame.dialog!=nil:
      candidate.frame.dialog.ops= @[]
      candidate.frame.dialog.editorWrites= @[]
    s.pending=candidate
    nativeStarted=true
    s.platform.stage(candidate.frame)
    s.platform.apply()
    # All objects, arrays and replay descriptions are already prepared.
    discard s.lists.publishListLayout()
    swap(s.retired,s.accepted)
    swap(s.accepted,s.pending)
    s.size=size
    return true
  except CatchableError as primary:
    var cleanup=""
    var unrecovered=false
    if nativeStarted:
      try:s.platform.discardStage()
      except CatchableError as error:
        unrecovered=true
        cleanup.add("; discard: " & error.msg)
      try:
        var geometry=previous.frame
        geometry.ops= @[]
        geometry.editorWrites= @[]
        geometry.message=previous.messagePlacement()
        geometry.session=s.session; geometry.mount=s.mount
        if geometry.dialog!=nil:
          let prior=geometry.dialog
          geometry.dialog=new AndroidFrame
          geometry.dialog[]=prior[]
          geometry.dialog.session=s.session; geometry.dialog.mount=s.mount
          geometry.dialog.ops= @[]; geometry.dialog.editorWrites= @[]
        if geometry.popover!=nil and geometry.popover.body!=nil:
          let prior=geometry.popover
          geometry.popover=AndroidPopoverFrame(root:prior.root,trigger:prior.trigger,x:prior.x,y:prior.y)
          geometry.popover.body=new AndroidFrame
          geometry.popover.body[]=prior.body[]
          geometry.popover.body.session=s.session;geometry.popover.body.mount=s.mount
          geometry.popover.body.ops= @[];geometry.popover.body.editorWrites= @[]
        s.platform.restoreGeometry(geometry)
      except CatchableError as error:
        unrecovered=true
        cleanup.add("; geometry replay: " & error.msg)
    s.lists.discardListLayout()
    attempt.blockListAttempt()
    s.pending=nil
    s.geometryFaulted=unrecovered
    let error=newException(AndroidListGeometryError,primary.msg & cleanup)
    error.recoveryFailed=unrecovered
    raise error
  except Defect:
    # A broken framework/native contract is not a retryable geometry intent.
    # Retain the adapter and accepted frame for explicit disposal by its owner.
    s.geometryFaulted=true
    raise

proc flushListGeometry*(adapter:AndroidAdapter):bool =
  adapter.flushGeometry(adapter.state.size)

proc resizeViewport*(adapter:AndroidAdapter,size:DipSize):bool =
  checkSize(size)
  let s=adapter.state
  if s.disposed or s.geometryFaulted or s.lists==nil or s.accepted==nil or s.pending!=nil:return false
  size==s.size or adapter.flushGeometry(size)

proc admitsTarget*(adapter:AndroidAdapter,handle:NodeHandle):bool

proc canObserveInput*(adapter:AndroidAdapter,handle:NodeHandle,sequence:uint64,
    event:Event,selection:Selection16):bool =
  let s=adapter.state
  if not adapter.admitsTarget(handle):return false
  let entity=s.accepted.entities.getOrDefault(handle)
  if handle in s.accepted.documentReaders or
      ((handle in s.accepted.questionInputs or handle in s.accepted.documentEditors) and entity.props.standardUi.get.readOnly):return false
  if handle==s.accepted.namedEditor and (event.kind!=change or entity.props.standardUi.get.readOnly):return false
  if event.kind==submit and (entity.props.control.multiline.get(false) or handle in [s.accepted.commandQuery,s.accepted.selectQuery]):
    return false
  if entity.kind==checkbox and entity.props.control.radioValue.isSome and not event.checked:return false
  let isCheck=entity.kind in {checkbox,toggle}
  not s.disposed and s.editors!=nil and entity.props.control.enabled.get(true) and event.kind in {change,submit} and
    (not isCheck or event.kind==change) and
    s.editors.canObserveEdit(handle,sequence,ControlValue(text:event.value,checked:event.checked,checkState:event.checkState,
      isCheck:isCheck),event.composition,selection)

proc observeInput*(adapter:AndroidAdapter,handle:NodeHandle,sequence:uint64,
    event:Event,selection:Selection16):bool =
  if not adapter.canObserveInput(handle,sequence,event,selection): return false
  let isCheck=adapter.state.accepted.entities.getOrDefault(handle).kind in {checkbox,toggle}
  adapter.state.editors.observeEdit(handle,sequence,
    ControlValue(text:event.value,checked:event.checked,checkState:event.checkState,isCheck:isCheck),event.composition,selection)

proc hasDialog*(adapter:AndroidAdapter):bool =
  adapter.state.accepted!=nil and adapter.state.accepted.modalRoot!=NoHandle

proc admitsTarget*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  let s=adapter.state
  not s.disposed and s.accepted!=nil and
    (if adapter.hasDialog: s.accepted.modal.hasKey(handle) else: s.accepted.page.hasKey(handle) or s.accepted.popupBody.hasKey(handle))

proc hasPopover*(adapter:AndroidAdapter):bool =
  adapter.state.accepted!=nil and adapter.state.accepted.popupBody.len>0

proc popoverRequest*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,
    cause:uint32):Option[Event] =
  let s=adapter.state
  if s.disposed or s.pending!=nil or s.accepted==nil or s.popoverQueued!=0 or
      adapter.hasDialog or revision==0 or revision!=s.accepted.frame.revision or
      binding!=revision or handle==NoHandle or handle!=s.accepted.popupRoot:
    return
  let entity=s.accepted.entities.getOrDefault(handle)
  if entity.select.isSome:
    let select=entity.select.get
    if cause==0:
      if not s.accepted.page.getOrDefault(s.accepted.popupTrigger).props.control.enabled.get(true) or
          (not select.open and not select.openRequestAllowed):return
      return some(Event(kind:openChange,open:not select.open))
    if select.open and cause in [1'u32,2,4,5,6]:return some(Event(kind:openChange,open:false))
    return
  let props=entity.popover.get
  if cause==0:
    if not s.accepted.page.getOrDefault(s.accepted.popupTrigger).props.control.enabled.get(true):return
    return some(Event(kind:openChange,open:not props.open))
  if cause>uint32(ord(high(PopoverDismiss)))+1 or not props.open or
      not props.dismissAllowed(PopoverDismiss(cause-1)):return
  if PopoverDismiss(cause-1)==pdCloseControl:
    var enabled=false
    for e in s.accepted.popupBody.values:
      if e.role==UiRole.popoverClose and e.props.control.enabled.get(true):enabled=true
    if not enabled:return
  some(Event(kind:openChange,open:false))

proc selectChoice*(adapter:AndroidAdapter,root:NodeHandle,revision:uint64,optionKey:string):Option[Event] =
  let s=adapter.state
  if s.disposed or s.pending!=nil or s.accepted==nil or s.popoverQueued!=0 or
      root==NoHandle or root!=s.accepted.popupRoot or revision==0 or revision!=s.accepted.frame.revision or
      s.accepted.popupBody.len!=1:return
  let e=s.accepted.page.getOrDefault(root)
  if e.select.isNone or not e.select.get.open or not e.props.control.hasChange or
      not s.accepted.page.getOrDefault(s.accepted.popupTrigger).props.control.enabled.get(true):return
  if s.accepted.selectQuery!=NoHandle:
    let query=s.accepted.page.getOrDefault(s.accepted.selectQuery).props.control.value.get("")
    if not s.editors.readyCommandText(s.accepted.selectQuery,query):return
  let value=e.select.get.noticeValue(SelectNotice(kind:SelectNoticeKind.snCommit,optionKey:optionKey,stage:revision))
  if value.len>0:result=some(Event(kind:change,value:value))

proc recordPopover*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.popoverQueued=sequence

proc admitsDismiss*(adapter:AndroidAdapter,handle:NodeHandle,sequence,revision,binding:uint64,
    source:OverlayDismiss):bool =
  let s=adapter.state
  if not adapter.hasDialog or s.disposed or s.pending!=nil or s.dismissQueued!=0 or
      sequence==0 or revision==0 or revision!=s.accepted.frame.revision or
      handle!=s.accepted.modalRoot or binding!=revision:
    return false
  let props=s.accepted.modal.getOrDefault(handle).overlay.get
  source!=cancelControl and (source!=closeControl or props.closable) and props.dismissAllowed(source)

proc recordDismiss*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.dismissQueued=sequence

proc clearDismiss*(adapter:AndroidAdapter) =
  adapter.state.dismissQueued=0;adapter.state.popoverQueued=0;adapter.state.commandQueued=0
  adapter.state.disclosureQueued=0;adapter.state.tabQueued=0;adapter.state.splitQueued=0;adapter.state.dataQueued=0

proc commandSubmit*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.commandQueued!=0 or
      adapter.hasDialog or adapter.hasPopover or handle!=s.accepted.commandQuery or
      revision==0 or revision>=AndroidCommandSubmitBit or revision!=s.accepted.frame.revision or
      not s.accepted.commandRunnable or not s.validBinding(handle,binding):return
  if (binding and AndroidCommandSubmitBit)!=0:return
  let e=s.accepted.entities.getOrDefault(handle)
  let query=e.props.control.value.get("")
  if not e.props.control.enabled.get(true) or not s.editors.readyCommandText(handle,query):return
  some(Event(kind:submit,value:query,structuredKey:some(StructuredKey.enter)))

proc calendarKey*(adapter:AndroidAdapter,handle:NodeHandle,revision:uint64,code:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.calendarQueued!=0 or
      revision==0 or revision!=s.accepted.frame.revision or handle notin s.accepted.calendarDays or
      code>uint32(ord(high(StructuredKey))) or not s.accepted.entities.getOrDefault(handle).props.control.enabled.get(true):return
  if StructuredKey(code) in {StructuredKey.left,StructuredKey.right,StructuredKey.up,StructuredKey.down,
      StructuredKey.first,StructuredKey.last,StructuredKey.pageUp,StructuredKey.pageDown}:
    result=some(Event(kind:click,structuredKey:some(StructuredKey(code))))

proc recordCalendar*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.calendarQueued=sequence

proc clearCalendar*(adapter:AndroidAdapter) =
  adapter.state.calendarQueued=0

proc isRatingStar*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  if not adapter.admitsTarget(handle):return false
  let ui=adapter.state.accepted.page.getOrDefault(handle).props.standardUi
  ui.isSome and ui.get.ratingMark!=RatingMark.none

proc admitsRating*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64):bool =
  let s=adapter.state
  if not adapter.isRatingStar(handle) or s.pending!=nil or revision==0 or
      revision!=s.accepted.frame.revision or not s.validBinding(handle,binding):return false
  let e=s.accepted.page.getOrDefault(handle)
  e.props.control.enabled.get(true) and e.props.control.hasChange and not e.props.control.checked.get(false)

proc rangeRequest*(adapter:AndroidAdapter,handle:NodeHandle,revision:uint64,value:int):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.rangeQueued!=0 or revision==0 or
      revision!=s.accepted.frame.revision:return
  let e=s.accepted.page.getOrDefault(handle)
  if e.role!=UiRole.gallerySlider or not e.props.control.enabled.get(true):return
  let ui=e.props.standardUi.get
  let typed=ui.slider.get
  if not ui.readOnly and typed.value!=value and typed.range.acceptsNumber(value):
    result=some(Event(kind:change,value: $value))

proc recordRange*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.rangeQueued=sequence

proc clearRange*(adapter:AndroidAdapter) =
  adapter.state.rangeQueued=0

proc namedSubmit*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,code:uint32):Option[Event] =
  let s=adapter.state
  if code>uint32(ord(StructuredKey.last)) or not adapter.admitsTarget(handle) or s.pending!=nil or
      s.commandQueued!=0 or handle!=s.accepted.namedEditor or revision==0 or revision>=AndroidCommandSubmitBit or
      revision!=s.accepted.frame.revision or (binding and AndroidCommandSubmitBit)!=0 or
      not s.validBinding(handle,binding):return
  let editor=s.accepted.page.getOrDefault(handle)
  let ui=editor.props.standardUi.get
  let draft=editor.props.control.value.get("")
  if (ui.editKeys notin {StructuredKeys.number,StructuredKeys.time} and
      (ui.editKeys!=StructuredKeys.calendar or code!=uint32(ord(StructuredKey.enter)))) or ui.readOnly or
      not editor.props.control.enabled.get(true) or not s.editors.readyCommandText(handle,draft):return
  some(Event(kind:submit,value:draft,structuredKey:some(StructuredKey(code))))

proc recordCommand*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.commandQueued=sequence

proc admitsClick*(adapter:AndroidAdapter,handle:NodeHandle,revision:uint64=0):bool =
  let s=adapter.state
  if not adapter.admitsTarget(handle):return false
  let e=s.accepted.entities.getOrDefault(handle)
  if e.kind!=button or not e.props.control.enabled.get(true) or not e.props.control.hasClick:return false
  if handle==s.accepted.messageHistory or handle in s.accepted.carouselButtons:return false
  if handle in s.accepted.stepClicks or handle in s.accepted.calendarActions:
    return revision==s.accepted.frame.revision
  let row=s.accepted.galleryVirtualRow(handle)
  if row.isSome:return revision==s.accepted.frame.revision and s.accepted.visibleGalleryRow(row.get)
  if e.role!=UiRole.galleryCommandItem:return true
  let query=s.accepted.entities.getOrDefault(s.accepted.commandQuery).props.control.value.get("")
  revision==s.accepted.frame.revision and s.editors.readyCommandText(s.accepted.commandQuery,query)

proc clearWorkspace*(adapter:AndroidAdapter) =
  adapter.state.workspaceQueued=0

proc workspaceRequest*(adapter:AndroidAdapter,root,source:NodeHandle,revision:uint64,
    code:uint32,x,y:float64):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(root) or s.pending!=nil or root==NoHandle or
      root!=s.accepted.workspaceRoot or revision==0 or revision!=s.accepted.frame.revision or
      not s.accepted.workspacePieces.hasKey(source) or s.workspaceQueued!=0:return
  let e=s.accepted.page.getOrDefault(source)
  let meta=s.accepted.page.getOrDefault(root).workspaceMeta.get
  let piece=s.accepted.workspacePieces.getOrDefault(source)
  if meta.disabled or not e.props.control.enabled.get(true) or
      piece.part notin {WorkspacePart.tab,WorkspacePart.stretch,WorkspacePart.divider}:return
  var action:Option[WorkspaceAction]
  if code==0:
    if x notin 0.0..100_000.0 or y notin 0.0..100_000.0:return
    action=workspaceDrop(meta,s.accepted.workspacePlan,piece,x,y)
  elif piece.part==WorkspacePart.divider and code in 1'u32..4'u32 and x==0 and y==0:
    let ratio=meta.layout.dock[piece.split].ratio
    let proposed=case code
      of 1:ratio-50
      of 2:ratio+50
      of 3:MinDockRatio
      else:MaxDockRatio
    action=some(WorkspaceAction(op:WorkspaceOp.splitRatio,split:piece.split,
      ratio:clamp(proposed,MinDockRatio,MaxDockRatio)))
  if action.isSome and proposeWorkspace(meta.layout,meta.panels,action.get).isSome:
    result=some(Event(kind:change,workspaceAction:action))

proc recordWorkspace*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.workspaceQueued=sequence

proc clearCarousel*(adapter:AndroidAdapter) =
  adapter.state.carouselGate=CarouselGate()

proc carouselRequest*(adapter:AndroidAdapter,root,source:NodeHandle,revision,binding:uint64,code:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(root) or s.pending!=nil or root!=s.accepted.carouselRoot or
      revision==0 or revision!=binding or revision!=s.accepted.frame.revision or code>8:return
  let info=s.accepted.page.getOrDefault(root).props.standardUi.get.carousel.get
  var intent:CarouselIntent
  if code==uint32(ord(CarouselAction.tick)):
    if source!=NoHandle or not canPlayCarousel(info,true,false,false,true):return
    intent=carouselIntent(info,CarouselAction.tick)
  else:
    if source notin s.accepted.carouselButtons:return
    let button=s.accepted.page.getOrDefault(source)
    if not button.props.control.enabled.get(true):return
    if code==8:
      let spec=button.props.standardUi.get.carouselButton.get
      intent=carouselIntent(info,spec.action,spec.target)
    elif CarouselAction(code) in {CarouselAction.previous,CarouselAction.next,CarouselAction.first,CarouselAction.last}:
      intent=carouselIntent(info,CarouselAction(code))
    else:return
  if intent.fromId!="":some(Event(kind:change,carouselIntent:some(intent))) else:none(Event)

proc claimCarousel*(adapter:AndroidAdapter,sequence:uint64,automatic:bool):Option[CarouselGate] =
  let s=adapter.state
  if sequence==0 or sequence>=AndroidCarouselBit:return
  let old=s.carouselGate
  if s.carouselGate.claim(automatic)==CarouselClaim.refused:return
  s.carouselGate.record(sequence)
  s.carouselRevision=s.accepted.frame.revision
  some(old)

proc restoreCarouselClaim*(adapter:AndroidAdapter,previous:CarouselGate) =
  adapter.state.carouselGate=previous

proc isDocumentEditor*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  adapter.state.accepted!=nil and handle in adapter.state.accepted.documentEditors

proc documentEdit*(adapter:AndroidAdapter,handle:NodeHandle,sequence:uint64,text:string,
    phase:CompositionPhase,only:bool,selection:Selection16):Option[Event] =
  if not adapter.isDocumentEditor(handle) or documentText(text)!=text:return
  let range=TextRange(first:min(selection.anchor,selection.caret),last:max(selection.anchor,selection.caret))
  if not validSelection(text,range):return
  let e=adapter.state.accepted.page.getOrDefault(handle)
  if only and (phase!=compositionNone or text!=e.props.control.value.get("")):return
  let event=Event(kind:change,value:text,composition:phase,documentSelection:some(range),documentSelectionOnly:only)
  if adapter.canObserveInput(handle,sequence,event,selection):some(event) else:none(Event)

proc documentLink*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,
    first,last:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.documentLinkQueued!=0 or
      revision==0 or revision!=binding or revision!=s.accepted.frame.revision or
      handle notin s.accepted.documentReaders or s.accepted.popupBody.len!=0 or
      first>=last or last>uint32(MaxDocumentDisplayBytes):return
  let e=s.accepted.page.getOrDefault(handle)
  if not e.props.control.enabled.get(true) or not e.props.control.hasClick:return
  let snap=DocumentSnapshot(text:e.props.control.value.get(""),props:e.props.standardUi.get.document.get)
  let target=documentLinkTarget(snap,some(snap),snap.text,TextRange(first:int(first),last:int(last)))
  if target.len>0:some(Event(kind:click,value:target)) else:none(Event)

proc recordDocumentLink*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.documentLinkQueued=sequence

proc liveMessage(s:AndroidState,revision,binding:uint64):bool =
  not s.disposed and s.pending==nil and s.accepted!=nil and s.accepted.messageViewport!=NoHandle and
    s.accepted.modalRoot==NoHandle and s.accepted.popupBody.len==0 and
    revision!=0 and revision==binding and revision==s.accepted.frame.revision

proc messageScroll*(adapter:AndroidAdapter,handle:NodeHandle,sequence,revision,binding:uint64,
    offset:float64):int32 =
  let s=adapter.state
  if not s.liveMessage(revision,binding) or handle!=s.accepted.messageViewport or
      sequence<=s.messageScrollSequence or classify(offset) in {fcNan,fcInf,fcNegInf} or
      offset<0 or offset>s.accepted.messageReceipt.range+1.0:return -1
  s.messageScrollSequence=sequence
  var r=addr s.accepted.messageReceipt
  r.offset=clamp(offset,0.0,r.range)
  if nearMessageTail(r.offset,r.range):r.unread.setLen(0)
  int32(r.unread.len)

proc messageUnread*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,
    count:uint32):Option[Event] =
  let s=adapter.state
  if not s.liveMessage(revision,binding) or handle!=s.accepted.messageViewport or s.unreadQueued!=0 or
      count!=uint32(s.accepted.messageReceipt.unread.len) or count==uint32(s.accepted.messageReceipt.reported):return
  some(Event(kind:change,unreadMessages:some(int(count))))

proc recordMessageUnread*(adapter:AndroidAdapter,sequence:uint64,count:uint32) =
  adapter.state.unreadQueued=sequence
  adapter.state.accepted.messageReceipt.reported=int(count)

proc messageHistory*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding,generation:uint64):Option[Event] =
  let s=adapter.state
  if not s.liveMessage(revision,binding) or handle==NoHandle or handle!=s.accepted.messageHistory or
      s.historyQueued!=0:return
  let e=s.accepted.page.getOrDefault(handle)
  if e.kind!=button or not e.props.control.enabled.get(true) or not e.props.control.hasClick or
      e.props.standardUi.get.historyGeneration!=some(generation):return
  some(Event(kind:click,historyGeneration:some(generation)))

proc recordMessageHistory*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.historyQueued=sequence

proc dataRequest*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,
    action:DataGesture,index:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.dataQueued!=0 or
      revision==0 or binding!=revision or revision!=s.accepted.frame.revision:return
  let entity=s.accepted.page.getOrDefault(handle)
  if entity.role!=UiRole.galleryData or not entity.props.control.enabled.get(true) or
      not entity.props.control.hasChange:return
  let data=entity.props.standardUi.get.data.get
  if data.kind==GalleryDataKind.tree:
    if index>=uint32(data.tree.len):return
    let entry=data.tree[int(index)]
    if entry.disabled or not treeVisible(data.tree,entry) or
        not (action==DataGesture.select or
          (action==DataGesture.expand and canExpand(data.tree,entry)) or
          (action==DataGesture.collapse and entry.expanded)):return
    return some(Event(kind:change,value:entry.id,dataGesture:some(action)))
  var id:string
  case action
  of DataGesture.sort:
    if data.kind!=GalleryDataKind.report or index>=uint32(data.columns.len) or
        not data.columns[int(index)].sortable:return
    id=data.columns[int(index)].id
  of DataGesture.check,DataGesture.select,DataGesture.activate:
    if index>=uint32(data.rows.len) or data.rows[int(index)].disabled:return
    case data.kind
    of GalleryDataKind.list:
      if action==DataGesture.check or (action==DataGesture.select and not data.selectRows):return
    of GalleryDataKind.report:
      if action!=DataGesture.check:return
    else:return
    id=data.rows[int(index)].id
  else:return
  some(Event(kind:change,value:id,dataGesture:some(action)))

proc recordData*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.dataQueued=sequence

proc splitRequest*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,ratio:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.splitQueued!=0 or
      revision==0 or binding!=revision or revision!=s.accepted.frame.revision:return
  let entity=s.accepted.entities.getOrDefault(handle)
  if entity.role!=UiRole.galleryDivider or not entity.props.control.enabled.get(true) or
      not entity.props.control.hasChange:return
  let spec=entity.props.standardUi.get.split.get
  if ratio<uint32(spec.minimum) or ratio>uint32(spec.maximum) or ratio==uint32(spec.ratio):return
  some(Event(kind:change,value: $ratio))

proc recordSplit*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.splitQueued=sequence

proc tabRequest*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,index:uint32):Option[Event] =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or s.pending!=nil or s.tabQueued!=0 or
      revision==0 or binding!=revision or revision!=s.accepted.frame.revision:return
  let entity=s.accepted.entities.getOrDefault(handle)
  if entity.role!=UiRole.galleryTabStrip or not entity.props.control.enabled.get(true):return
  let ui=entity.props.standardUi.get
  if index>=uint32(ui.navItems.len):return
  let item=ui.navItems[int(index)]
  if item.disabled or item.id==ui.selectedId:return
  some(Event(kind:change,value:item.id))

proc recordTab*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.tabQueued=sequence

proc isDisclosure*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  let s=adapter.state
  s.accepted!=nil and s.accepted.entities.getOrDefault(handle).role==UiRole.galleryDisclosureTrigger

proc admitsDisclosure*(adapter:AndroidAdapter,handle:NodeHandle,revision,binding:uint64,value:bool):bool =
  let s=adapter.state
  if not adapter.admitsTarget(handle) or not adapter.isDisclosure(handle) or
      s.pending!=nil or s.disclosureQueued!=0 or revision==0 or revision!=s.accepted.frame.revision or
      not s.validBinding(handle,binding):return false
  let entity=s.accepted.entities.getOrDefault(handle)
  entity.props.control.enabled.get(true) and entity.props.control.checked.get(false)!=value

proc recordDisclosure*(adapter:AndroidAdapter,sequence:uint64) =
  adapter.state.disclosureQueued=sequence

proc isCheckedControl*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  let s=adapter.state
  not s.disposed and s.platform.withControls and s.accepted!=nil and
    s.accepted.entities.hasKey(handle) and s.accepted.entities.getOrDefault(handle).kind in {checkbox,toggle}

proc isTriState*(adapter:AndroidAdapter,handle:NodeHandle):bool =
  adapter.isCheckedControl(handle) and adapter.state.accepted.entities.getOrDefault(handle).props.control.checkState.isSome

proc flushEditorEffects*(adapter:AndroidAdapter) =
  let s=adapter.state
  if s.disposed or s.editors==nil: return
  s.editors.flushEditorResets(proc(handle:NodeHandle,effects:seq[EditEffect]) =
    s.platform.editEffects(AndroidEditorWrite(handle:handle,
      binding:s.editors.bindingGeneration(handle),effects:effects)))

proc setEditorsActive*(adapter:AndroidAdapter,active:bool) =
  let s=adapter.state
  # Preserve the lifecycle state even before the first dynamic input appears.
  if not s.disposed and s.platform.editorsActive!=nil: s.platform.editorsActive(active)
