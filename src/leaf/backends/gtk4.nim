## GTK4 desktop host for plain containers, labels, buttons, editors and
## native uniform or measured virtual lists. GTK owns editing/IME and the scroll adjustment.
import std/[tables, options, os, math, strutils, sets, unicode, algorithm]
import ../[core, backend, backend_session, diagnostics, styles, native_theme, native_layout, managed_runtime, height_index, ui_thread, watch_ipc]

import ../[ui_contract,select_protocol,popover_protocol,overlay_protocol,gallery_data_protocol,gallery_message_protocol,gallery_document_protocol,gallery_carousel_protocol]
when defined(leafOfflineSpeechOptIn):
  import ../speech/[offline_host,pulse_capture,vosk_decoder]
from ../ui/avatar import avatarInitials
from ../ui/tokens import UiControlRadius, UiBodyFontSize, UiColorToken, rgb24
import ./gtk4/[icons,chart,workspace]

const Header = currentSourcePath.parentDir / "gtk4/views.h"
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("if pkg-config --exists gtk4-x11; then pkg-config --libs gtk4-x11; else pkg-config --libs gtk4; fi").}
{.push cdecl, header: Header, raises: [].}
proc openWindow(title: cstring, w,h: cint): pointer {.importc: "leaf_gtk_open".}
proc styleWindow(window: pointer, scope,css: cstring) {.importc: "leaf_gtk_style".}
proc root(window: pointer): pointer {.importc: "leaf_gtk_root".}
proc present(window: pointer) {.importc: "gtk_window_present".}
proc destroy(window: pointer) {.importc: "gtk_window_destroy".}
proc closing(window: pointer): cint {.importc: "leaf_gtk_closing".}
proc active(window: pointer): cint {.importc: "leaf_gtk_active".}
proc tickStart(): cuint {.importc: "leaf_gtk_tick_start".}
proc tickStop(id: cuint) {.importc: "leaf_gtk_tick_stop".}
proc step(ctx: pointer, blockThread: cint): cint {.importc: "g_main_context_iteration".}
proc width(v: pointer): cint {.importc: "gtk_widget_get_width".}
proc height(v: pointer): cint {.importc: "gtk_widget_get_height".}
proc mapped(v: pointer): cint {.importc: "gtk_widget_get_mapped".}
proc create(window: pointer, kind: cint, handle,binding: uint64): pointer {.importc: "leaf_gtk_view".}
proc drop(v: pointer) {.importc: "leaf_gtk_drop".}
proc label(v: pointer, s: cstring, primary, secondary, wrap: cint) {.importc: "leaf_gtk_label".}
proc labelCenter(v:pointer,on:cint) {.importc:"leaf_label_center".}
proc separatorStyle(v:pointer,standard,vertical:cint) {.importc:"leaf_gtk_separator".}
proc button(v: pointer, title: cstring, icon: cint, draw: proc(c:pointer, which:cint) {.cdecl,raises:[].}, leading,enabled: cint) {.importc: "leaf_gtk_button".}
type DrawIconProc = proc(c:pointer,which:cint) {.cdecl,raises:[].}
proc check(v:pointer,name:cstring,state,tri,enabled:cint) {.importc:"leaf_gtk_check".}
proc glyph(v:pointer,icon:cint,draw:DrawIconProc,name:cstring) {.importc:"leaf_gtk_glyph".}
proc media(v:pointer,name,fallback:cstring,icon:cint,draw:DrawIconProc,data:cstring,len:cint,format:cstring,cover,bmpw,bmph:cint) {.importc:"leaf_gtk_media".}
proc nameView(v:pointer,name:cstring) {.importc:"leaf_name".}
proc radioDirty(v:pointer):cint {.importc:"leaf_radio_dirty".}
proc radioGroup(v,first:pointer,index,horizontal:cint) {.importc:"leaf_radio_group".}
proc toggleSet(v:pointer,name:cstring,active,enabled:cint) {.importc:"leaf_toggle_set".}
proc fraction(v:pointer,value:cdouble) {.importc:"gtk_progress_bar_set_fraction".}
proc opacity(v:pointer,value:cdouble) {.importc:"gtk_widget_set_opacity".}
proc phase(v:pointer,rail,angle:cint,name:cstring) {.importc:"leaf_phase".}
proc frame(v:pointer,pending:cint):cint {.importc:"leaf_frame".}
proc nowMicros():int64 {.importc:"g_get_monotonic_time".}
proc popupGet(root:pointer,select:cint):pointer {.importc:"leaf_popup_get".}
proc popupPart(v:pointer,action:cint) {.importc:"leaf_popup_part".}
proc popupReset(p:pointer) {.importc:"leaf_popup_reset".}
proc popupItem(p:pointer,key,label:cstring,disabled:cint) {.importc:"leaf_popup_item".}
proc popupPanel(p,v:pointer) {.importc:"leaf_popup_panel".}
proc popupConfigure(p,anchor,query:pointer,name:cstring,opened,w,h,candidate,side,align,gap:cint) {.importc:"leaf_popup_config".}
proc popupSync(p:pointer) {.importc:"leaf_popup_sync".}
proc modalSupported(win:pointer):cint {.importc:"leaf_modal_supported".}
proc modalConfig(win,root:pointer,opened,alert,sheet,w,h:cint,title,scope:cstring):pointer {.importc:"leaf_modal_config".}
proc modalSync(panel,initial:pointer) {.importc:"leaf_modal_sync".}
proc commandPart(v:pointer,root,order:cint) {.importc:"leaf_command_part".}
proc tip(v:pointer,help:cstring) {.importc:"leaf_tip".}
proc toast(v:pointer,generation:uint64,ms:cuint) {.importc:"leaf_toast".}
proc toastSettled(v:pointer) {.importc:"leaf_toast_settled".}
proc menuBegin():pointer {.importc:"leaf_menu_begin".}
proc menuAdd(m,owner:pointer,id,label:cstring,disabled:cint) {.importc:"leaf_menu_add".}
proc menuEnd(m,v:pointer,label:cstring,iconOnly,enabled:cint) {.importc:"leaf_menu_end".}
proc scrollRange(v:pointer):cdouble {.importc:"leaf_scroll_range".}
proc scrollPosition(v:pointer,extent,value:cdouble):cint {.importc:"leaf_scroll_position".}
proc focusInside(v:pointer):cint {.importc:"leaf_focus_inside".}
proc historyButton(v:pointer,enabled:cint,generation:uint64) {.importc:"leaf_history_button".}
proc scrollKeys(v:pointer) {.importc:"leaf_scroll_keys".}
proc navMember(v:pointer,family,index:cint) {.importc:"leaf_nav_member".}
proc tabItem(v:pointer,index:cint,id,title:cstring,selected,enabled:cint) {.importc:"leaf_tab".}
proc tabsEnd(v:pointer,count:cint,name:cstring) {.importc:"leaf_tabs_end".}
proc workGrip(v,owner:pointer,mode:cint) {.importc:"leaf_work_grip".}
proc workVersion(v:pointer) {.importc:"leaf_work_version".}
proc show(v:pointer,enabled:cint) {.importc:"gtk_widget_set_visible".}
proc sensitive(v:pointer,enabled:cint) {.importc:"gtk_widget_set_sensitive".}
proc carouselClock(v:pointer,interval:cint):cint {.importc:"leaf_carousel_clock".}
proc carouselAvailable(v:pointer):cint {.importc:"leaf_carousel_available".}
proc carouselButtonKeys(v:pointer,on:cint) {.importc:"leaf_carousel_button".}
proc docSetup(v:pointer,readonly,mode:cint):pointer {.importc:"leaf_doc_setup".}
proc docClear(v:pointer) {.importc:"leaf_doc_clear".}
proc docSpan(v:pointer,fmt,a,b:cint,accent,muted,danger:cstring) {.importc:"leaf_doc_span".}
proc docSelect(v:pointer,a,b:cint) {.importc:"leaf_doc_select".}
proc docGutter(g,v:pointer) {.importc:"leaf_doc_gutter".}
proc docText(v:pointer):cstring {.importc:"leaf_doc_text".}
proc dataGet(v:pointer):pointer {.importc:"leaf_data_get".}
proc dataBegin(d:pointer,kind,columns,selectable:cint) {.importc:"leaf_data_begin".}
proc dataName(d:pointer,title:cstring) {.importc:"leaf_data_name".}
proc dataColumn(d:pointer,index:cint,id,name:cstring,sortable,sort,numeric:cint) {.importc:"leaf_data_column".}
proc dataRow(d:pointer,id,parent:cstring,enabled,checked,visible:cint):pointer {.importc:"leaf_data_row".}
proc dataCell(d,it:pointer,index:cint,text:cstring) {.importc:"leaf_data_cell".}
proc dataPlaceholder(d,it:pointer) {.importc:"leaf_data_placeholder".}
proc dataMount(d:pointer) {.importc:"leaf_data_mount".}
proc dataOpen(d:pointer,id:cstring) {.importc:"leaf_data_open".}
proc dataMark(d:pointer,id:cstring,on:cint) {.importc:"leaf_data_mark".}
proc dataSetting(d:pointer,on:cint) {.importc:"leaf_data_setting".}
proc rowFocusLater(v:pointer,y:cdouble) {.importc:"leaf_row_focus_later".}
proc virtualJump(v:pointer,last:cint,extent:cdouble):cint {.importc:"leaf_virtual_jump".}
proc splitSet(v:pointer,lo,hi,value,enabled:cint,name:cstring) {.importc:"leaf_split".}
proc scaleSet(v:pointer,title:cstring,lo,hi,step,value,enabled,readonly:cint) {.importc:"leaf_scale_set".}
proc editMode(v:pointer,keys,readonly:cint) {.importc:"leaf_edit_mode".}
proc day(v:pointer,date:cstring) {.importc:"leaf_day".}
proc windowFocus(win,v:pointer) {.importc:"gtk_window_set_focus".}
proc focused(v:pointer):cint {.importc:"gtk_widget_has_focus".}
proc focus(v:pointer):cint {.importc:"gtk_widget_grab_focus".}
proc expand(v:pointer,opened:cint) {.importc:"leaf_gtk_expand".}
proc attach(parent,v:pointer) {.importc:"leaf_gtk_attach".}
proc siblingOrder(v,previous:pointer) {.importc:"leaf_gtk_order".}
proc minHeight(v:pointer):cint {.importc:"leaf_gtk_min_height".}
proc link(v,edit:pointer) {.importc:"leaf_gtk_link".}
proc detail(v:pointer,iconOnly,busy:cint) {.importc:"leaf_gtk_button_detail".}
proc cssClass(v: pointer, name: cstring, active: cint) {.importc: "leaf_gtk_class".}
proc invalid(v:pointer,on:cint) {.importc:"leaf_gtk_invalid".}
proc inputGroupState(v:pointer) {.importc:"leaf_input_group_state".}
proc inputGroupEditor(v:pointer,grouped:cint) {.importc:"leaf_input_group_editor".}
proc inputGroupDescribe(v,prefix,suffix:pointer) {.importc:"leaf_input_group_describe".}
proc entry(v: pointer, s,hint: cstring, enabled: cint, reset: uint64) {.importc: "leaf_gtk_entry".}
proc takeEvent(w: pointer, handle,binding: ptr uint64, value: ptr cstring): cint {.importc: "leaf_gtk_take".}
proc free(value: cstring) {.importc: "g_free".}
proc measure(v: pointer, available: cint, w,h: ptr cint) {.importc: "leaf_gtk_measure".}
proc place(parent,v: pointer, x,y: cdouble, w,h: cint) {.importc: "leaf_gtk_place".}
proc sizeRequest(v: pointer, w,h: cint) {.importc: "gtk_widget_set_size_request".}
proc extent(v: pointer, h: cint) {.importc: "leaf_gtk_extent".}
proc offset(v: pointer): cdouble {.importc: "leaf_gtk_offset".}
{.pop.}

when defined(leafOfflineSpeechOptIn):
  type OfflineSpeechRuntime = object
    node: NodeHandle
    generation: uint64
    permitted, eligible, listening: bool
    phase: SpeechPhase
    locale: SpeechLocale
    config: OfflineSpeechConfig
    session: PulseSession
    timer: cuint

type
  Viewport = tuple[generation: uint64, first, finish: int]
  MessageViewport = object
    rows:seq[MessageBox]
    unread:seq[string]
    serial:uint64
    target,extent,range:float64
    reported:int
    pending:bool
  GtkHost = ref object
    window,root: pointer
    baseTheme,currentTheme: NativeTheme
    serial: uint64
    binding: Table[NodeHandle,uint64]
    geometry: Table[NodeHandle,tuple[generation:uint64,width:float64,index:HeightIndex]]
    content, layoutSize: DipSize
    live: Table[NodeHandle, pointer]
    activeModal:NodeHandle
    modalPanel,modalInitial:pointer
    popups:Table[NodeHandle,pointer]
    selectModel:Table[NodeHandle,SelectProps]
    accepted, pending: Table[NodeHandle, MountedEntity]
    layoutNeeded: bool
    messages:Table[NodeHandle,MessageViewport]
    documents:Table[NodeHandle,DocumentSnapshot]
    dataModel:Table[NodeHandle,GalleryData]
    jumpSerial:Table[NodeHandle,uint64]
    rowFocus:tuple[list:NodeHandle,key:string,index:int,generation:uint64,y:float64]
    requested: Table[NodeHandle, Viewport]
    when defined(leafOfflineSpeechOptIn):
      offlineSpeech: Option[OfflineSpeechRuntime]

proc units(x: float64): cint =
  if x > high(cint).float: fail("GTK allocation exceeds toolkit bounds")
  cint(ceil(max(0.0, x)))

proc widgetKind(kind:NodeKind, props:NormalizedProps): int =
  let role=props.standardUi
  case kind
  of NodeKind.text:
    if role.isSome and role.get.role in {UiRole.galleryIcon,UiRole.galleryDocumentGutter}: 9
    elif role.isSome and role.get.role==UiRole.galleryAvatar: 10
    elif role.isSome and role.get.role==UiRole.galleryImage: 16
    else: 1
  of input: (if props.control.multiline.get(false): 6 else: 2)
  of NodeKind.button: (if role.isSome and role.get.role==UiRole.galleryMenuTrigger:22 else:4)
  of separator: (if role.isSome and role.get.role==UiRole.separator:30 else:5)
  of NodeKind.canvasHost:9
  of virtualList: 3
  of tag:
    case role.get(default(StandardUiProps)).role
    of UiRole.galleryData:27
    of UiRole.galleryTabStrip:24
    of UiRole.galleryWorkspaceDivider:28
    of UiRole.galleryDivider:23
    of UiRole.gallerySlider:21
    of UiRole.skeleton:14
    of UiRole.spinner:15
    of UiRole.galleryIndeterminateProgress:19
    else:1
  of progress:13
  of checkbox:
    if role.isSome and role.get.role==UiRole.radioGroupItem:11
    elif role.isSome and role.get.role==UiRole.galleryToggle:12
    elif role.isSome and role.get.role==UiRole.galleryDisclosureTrigger:20
    else:7
  of toggle: 8
  of column,row:
    if role.isSome and role.get.role==UiRole.scrollArea:3
    elif role.isSome and role.get.role==UiRole.galleryTabPanel:25
    elif role.isSome and role.get.role==UiRole.galleryToolbar:26
    elif role.isSome and role.get.role==UiRole.radioGroup:17
    elif role.isSome and role.get.role==UiRole.alert:18
    elif role.isSome and role.get.role==UiRole.inputGroup:29
    else:0
  else: raise newException(UiError,"unsupported GTK control: " & $kind)

when defined(leafProtocolProbes):
  var gtkFullPrepares*, gtkLayouts*: int

proc needsLayout(old,next: MountedEntity): bool =
  # Compare after masking updates that only change native state or painting.
  if old==next:return false
  if old.parent!=next.parent or old.index!=next.index or old.row!=next.row or
      old.list!=next.list or old.select!=next.select or old.popover!=next.popover or
      old.overlay!=next.overlay or old.canvas!=next.canvas or
      old.props.layout!=next.props.layout or old.props.decoration!=next.props.decoration:
    return true
  var c=old.props.control
  let n=next.props.control
  var u=old.props.standardUi.get(default(StandardUiProps))
  let nu=next.props.standardUi.get(default(StandardUiProps))
  c.hasClick=n.hasClick;c.hasChange=n.hasChange;c.hasSubmit=n.hasSubmit;c.hasBack=n.hasBack
  if u.workspacePiece.isNone and nu.workspacePiece.isNone and u.calendarDay.len==0 and nu.calendarDay.len==0 and
      old.kind in {input,NodeKind.button,checkbox,toggle}:
    c.enabled=n.enabled
  if old.kind==NodeKind.progress:c.progress=n.progress
  if old.kind in {checkbox,toggle} and u.role notin {UiRole.galleryDisclosureTrigger} and
      nu.role notin {UiRole.galleryDisclosureTrigger}:
    c.checked=n.checked;c.checkState=n.checkState
  if old.kind==input and not c.multiline.get(false):
    c.value=n.value;c.resetToken=n.resetToken
    u.invalid=nu.invalid
  if old.kind==checkbox:u.invalid=nu.invalid
  if u.role in UiAnimatedRoles:
    u.angleDegrees=nu.angleDegrees;u.opacityPermille=nu.opacityPermille
  let nameOnly=u.role in {UiRole.inputGroup,UiRole.buttonGroup} and u.role==nu.role
  if nameOnly:c.label=n.label
  c!=n or u!=nu or old.props.standardUi.isSome!=next.props.standardUi.isSome or
    (not nameOnly and old.props.accessibility.label!=next.props.accessibility.label) or
    old.props.accessibility.hint!=next.props.accessibility.hint

proc prepare(s: GtkHost, batch: UpdateBatch) =
  if not batch.isDelta: fail("GTK requires a managed application")
  s.layoutNeeded=false
  var edits: Table[NodeHandle,MountedEntity]
  for op in batch.ops:
    if op.kind!=opUpdate:s.layoutNeeded=true
    case op.kind
    of opCreate, opUpdate:
      let c = op.props.control
      if op.nodeKind==NodeKind.canvasHost:
        if op.props.standardUi.isNone or op.props.standardUi.get.role!=UiRole.galleryChartCanvas or op.canvas.isNone:
          fail("GTK canvas requires a typed chart: " & op.nodeId)
        checkChart(op.canvas.get)
      let doc=op.props.standardUi.get(default(StandardUiProps)).document
      if (c.hasClick and op.nodeKind != NodeKind.button and (doc.isNone or doc.get.mode!=DocumentMode.text)) or
          (c.hasSubmit and (op.nodeKind != input or c.multiline.get(false))) or
          c.hasBack or (c.hasChange and op.nodeKind notin {input,checkbox,toggle} and
            op.select.isNone and not (op.props.standardUi.isSome and op.props.standardUi.get.messageTail.isSome) and not (op.props.standardUi.isSome and op.props.standardUi.get.role in {UiRole.gallerySlider,UiRole.galleryDivider,UiRole.galleryTabStrip,UiRole.galleryData,UiRole.galleryCarousel,UiRole.galleryWorkspace,UiRole.galleryOfflineSpeech})):
        fail("GTK does not implement this event: " & op.nodeId)
      if op.handle in s.accepted:
        let old = s.accepted[op.handle]
        if old.kind != op.nodeKind or widgetKind(old.kind,old.props) != widgetKind(op.nodeKind,op.props):
          fail("changing GTK widget kind requires a new key")
      if op.nodeKind == virtualList:
        if op.list.isNone: fail("GTK virtual list missing its source")
        discard units(op.list.get.estimate * op.list.get.itemCount.float)
      let next = MountedEntity(handle: op.handle, parent: op.parent,
        index: op.index, nodeId: op.nodeId, kind: op.nodeKind, props: op.props,
        canvas:op.canvas,list: op.list, row: op.row, select:op.select, popover:op.popover, overlay:op.overlay)
      if op.kind==opUpdate and needsLayout(s.accepted[op.handle],next):s.layoutNeeded=true
      edits[op.handle]=next
    of opRemove: discard
    of opMove:
      var next=edits.getOrDefault(op.handle,s.accepted.getOrDefault(op.handle))
      next.parent=op.parent
      next.index=op.index
      next.row=op.row
      edits[op.handle]=next

  if not s.layoutNeeded:
    s.pending=move(edits)
    return
  when defined(leafProtocolProbes): inc gtkFullPrepares
  s.pending=s.accepted
  for op in batch.ops:
    if op.kind==opRemove:s.pending.del(op.handle)
  for handle,e in edits:s.pending[handle]=e

  checkWorkspaceTree(s.pending)
  # Raw typed sidecars are validated before any GTK mutation. Check the
  # small mounted shape here too: popup children are not generic inline rows.
  var modalCount=0
  for e in s.pending.values:
    if e.overlay.isSome and e.overlay.get.open:inc modalCount
  if modalCount>1:fail("GTK supports a single modal layer")
  var shapes:Table[NodeHandle,tuple[trigger,panel,edit:int]]
  for e in s.pending.values:
    let parent=s.pending.getOrDefault(e.parent)
    if parent.select.isSome or parent.popover.isSome:
      var shape=shapes.getOrDefault(e.parent)
      let u=e.props.standardUi.get(default(StandardUiProps))
      if u.role in {UiRole.selectTrigger,UiRole.popoverTrigger}:inc shape.trigger
      if u.role==UiRole.popoverContent:inc shape.panel
      if e.kind==input and u.editKeys==StructuredKeys.search:inc shape.edit
      shapes[e.parent]=shape
  for e in s.pending.values:
    if e.select.isNone and e.popover.isNone:continue
    let shape=shapes.getOrDefault(e.handle)
    if shape.trigger!=1 or shape.panel!=ord(e.popover.isSome) or
        shape.edit!=ord(e.select.isSome and e.select.get.editable):
      fail("GTK popup has no unique anchor, panel or query: " & e.nodeId)

proc paintDocument(s:GtkHost,e:MountedEntity,snap:DocumentSnapshot,force=false)
proc applyTheme(win:pointer,theme:NativeTheme)

proc layout(s: GtkHost, nodes: Table[NodeHandle, MountedEntity]) =
  if nodes.len == 0: return
  when defined(leafProtocolProbes): inc gtkLayouts
  var theme=s.baseTheme
  var firstRadio:Table[NodeHandle,pointer]
  var editors:Table[(NodeHandle,int),pointer]
  var groupLast:Table[NodeHandle,int]
  var addons:Table[NodeHandle,seq[tuple[index:int,view:pointer]]]
  for e in nodes.values:
    if e.parent==NoHandle and e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.theme:
      theme=s.baseTheme.withColorMode(e.props.standardUi.get.colorMode.get)
    if e.index==0 and e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.radioGroupItem:
      firstRadio[e.parent]=s.live[e.handle]
    let parent=nodes.getOrDefault(e.parent)
    let parentRole=parent.props.standardUi.get(default(StandardUiProps)).role
    if parentRole==UiRole.buttonGroup:
      groupLast[e.parent]=max(groupLast.getOrDefault(e.parent),e.index)
    if parentRole==UiRole.inputGroupAddon and e.props.standardUi.get(default(StandardUiProps)).role==UiRole.inputGroupText:
      addons.mgetOrPut(parent.parent,@[]).add((parent.index,s.live[e.handle]))
    if e.kind==input:
      editors[(e.parent,e.index)]=s.live[e.handle]
      if parentRole==UiRole.inputGroup:
        editors[(parent.parent,parent.index)]=s.live[e.handle]
      # NumberInput's field label precedes a stepper row, not the editor
      # itself. Resolve only that row's unique number editor by identity.
      if parent.kind==row and e.props.standardUi.isSome and
          e.props.standardUi.get.editKeys==StructuredKeys.number and
          nodes.getOrDefault(parent.parent).props.standardUi.get(default(StandardUiProps)).role==UiRole.field:
        let slot=(parent.parent,parent.index)
        editors[slot]=(if slot in editors:nil else:s.live[e.handle])
  for e in nodes.values:
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.radioGroupItem:
      radioGroup(s.live[e.handle],firstRadio[e.parent],e.index.cint,cint(nodes[e.parent].kind==row))
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.galleryDocumentGutter and
        (e.parent,e.index+1) in editors:
      docGutter(s.live[e.handle],editors[(e.parent,e.index+1)])
    let par=nodes.getOrDefault(e.parent).props.standardUi.get(default(StandardUiProps)).role
    if e.kind==NodeKind.button and widgetKind(e.kind,e.props)==4:
      let grouped=par==UiRole.buttonGroup
      cssClass(s.live[e.handle],"leaf-joined-start",cint(grouped and e.index>0))
      cssClass(s.live[e.handle],"leaf-joined-end",cint(grouped and e.index<groupLast.getOrDefault(e.parent)))
    if par in {UiRole.galleryToolbar,UiRole.galleryStepperRail}:
      navMember(s.live[e.handle],(if par==UiRole.galleryToolbar:2 else:3),e.index.cint)
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.label:
      link(s.live[e.handle],editors.getOrDefault((e.parent,e.index+1)))
  if theme!=s.currentTheme:
    applyTheme(s.window,theme)
    s.currentTheme=theme
    for h,snap in s.documents.pairs:
      if h in nodes:s.paintDocument(nodes[h],snap,true)
  # GTK can allocate a control taller than a declared DIP height. Use its
  # real minimum in both ancestor measurement and placement; otherwise the
  # next row overlaps it and an overflow-hidden section clips its last child.
  var fitted=nodes
  var modalRoots:seq[NodeHandle]
  var scrollRoots:HashSet[NodeHandle]
  var anchors,panels,queries:Table[NodeHandle,NodeHandle]
  for e in nodes.values:
    if e.overlay.isSome:modalRoots.add(e.handle)
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.scrollArea:scrollRoots.incl(e.handle)
    if e.select.isSome or e.popover.isSome:
      s.popups[e.handle]=popupGet(s.live[e.handle],cint(e.select.isSome))
    if e.props.standardUi.isNone:continue
    case e.props.standardUi.get.role
    of UiRole.selectTrigger,UiRole.popoverTrigger:anchors[e.parent]=e.handle
    of UiRole.popoverContent:panels[e.parent]=e.handle
    of UiRole.input:
      if e.props.standardUi.get.editKeys==StructuredKeys.search:queries[e.parent]=e.handle
    else:discard
  for e in nodes.values:
    if e.overlay.isSome:continue
    if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.popoverContent:
      popupPanel(s.popups[e.parent],s.live[e.handle])
    else:
      attach(if e.parent==NoHandle:s.root else:s.live[e.parent],s.live[e.handle])
      if e.kind==input and not e.props.control.multiline.get(false):
        let grouped=nodes.getOrDefault(e.parent).props.standardUi.get(default(StandardUiProps)).role==UiRole.inputGroup
        inputGroupEditor(s.live[e.handle],cint(grouped))
        var prefix,suffix:pointer
        if grouped:
          for addon in addons.getOrDefault(e.parent):
            if addon.index<e.index:prefix=addon.view
            else:suffix=addon.view
        inputGroupDescribe(s.live[e.handle],prefix,suffix)
  # A fill-width label starts with zero flex basis. In a shrink-to-content
  # row that never receives horizontal space, GTK can allocate only a single
  # glyph. Carry the fill request through auto-width column ancestors, up to
  # the first explicit width; keep fixed siblings and horizontal flex intact.
  for e in nodes.values:
    if e.kind != NodeKind.text or e.props.layout.width.isNone or e.props.layout.width.get.kind != dkFill:continue
    var h=e.parent
    if h notin nodes or nodes[h].kind != row or nodes[h].parent notin nodes or nodes[nodes[h].parent].kind != column:continue
    while h in nodes and (fitted[h].props.layout.width.isNone or fitted[h].props.layout.width.get.kind==dkAuto):
      fitted[h].props.layout.width=some(Dimension(kind:dkFill))
      h=nodes[h].parent
      if h notin nodes or nodes[h].kind != column:break
  for handle,e in fitted.mpairs:
    if e.kind in {NodeKind.text,input,NodeKind.button,checkbox,toggle,progress} and e.props.layout.height.isSome:
      let floor=minHeight(s.live[handle]).float
      if floor>e.props.layout.minHeight.get(0.0):e.props.layout.minHeight=some(floor)
  let intrinsic: MeasureProc = proc(e: MountedEntity, available: DipSize): DipSize =
    if e.kind != virtualList:
      var w,h: cint
      measure(s.live[e.handle], units(available.width), addr w, addr h)
      # Natural size only. The layout engine applies explicit dimensions afterwards.
      if (s.currentTheme.isPinePaper or s.currentTheme.isShadcn) and e.kind == NodeKind.button and
          e.props.standardUi.isNone and e.props.control.variant.get(variantDefault) == variantPrimary:
        w = max(w, NativeButtonWidth.cint)
        h = max(h, NativeButtonHeight.cint)
      result = DipSize(width: min(w.float, available.width), height: h.float)
  var pageNodes=fitted
  var scrollContent:Table[NodeHandle,NodeHandle]
  for e in nodes.values:
    if e.parent in scrollRoots:scrollContent[e.parent]=e.handle;pageNodes.del(e.handle)
  for modal in modalRoots:pageNodes.del(modal)
  for panel in panels.values:pageNodes.del(panel)
  # Every viewport owns its local coordinate space. A detached root is
  # measured only when arranging that viewport, even inside another subtree.
  for h in scrollContent.values:fitted[h].parent=NoHandle
  for h in modalRoots:fitted[h].parent=NoHandle
  for h in panels.values:fitted[h].parent=NoHandle
  var scope=initLayoutScope(fitted,intrinsic)
  var rects: Table[NodeHandle,DipRect]
  var previous: Table[NodeHandle,pointer]
  var lists, areas: seq[NodeHandle]
  proc arrange(box: LayoutBox) =
    let e = nodes[box.handle]
    let parent = if e.parent == NoHandle: s.root else: s.live[e.parent]
    # A direct row uses its GtkScrolledWindow's local content coordinates.
    let origin = if e.row.isSome: DipRect() else: rects.getOrDefault(e.parent)
    place(parent, s.live[e.handle], box.rect.x-origin.x, box.rect.y-origin.y,
      units(box.rect.width), units(box.rect.height))
    siblingOrder(s.live[e.handle],previous.getOrDefault(e.parent))
    previous[e.parent]=s.live[e.handle]
    if e.workspacePiece.isSome:
      let p=e.workspacePiece.get
      let visible=box.rect.width>0 and box.rect.height>0
      show(s.live[e.handle],cint(visible))
      if p.part in {WorkspacePart.tab,WorkspacePart.stretch,WorkspacePart.divider}:
        let meta=nodes[e.parent].workspaceMeta.get
        var locked=meta.disabled or not e.props.control.enabled.get(true)
        for panel in meta.panels:
          if panel.id==p.id:locked=locked or panel.locked;break
        let mode=if locked:0 elif p.part==WorkspacePart.divider:3 elif meta.layout.kind==WorkspaceKind.grid:2 else:1
        workGrip(s.live[e.handle],parent,mode.cint)
    rects[e.handle] = box.rect
    if e.kind == virtualList: lists.add(e.handle)
    if e.handle in scrollContent:areas.add(e.handle)
  var page = s.content
  for e in nodes.values:
    if e.parent != NoHandle: continue
    # Keep the shared layout's actual fixed/minimum extents reachable. Fill
    # dimensions use their flexible bases; wrapping labels use viewport width.
    let preferred = scope.measureSubtree(e.handle,s.content)
    sizeRequest(s.root,units(preferred.width),units(preferred.height))
    page = DipSize(width:max(page.width,preferred.width),height:max(page.height,preferred.height))
    break
  for box in layoutTree(pageNodes, page, intrinsic): arrange(box)
  # LayoutScope owns the intrinsic closure. Keep it out of that closure's frame.
  proc arrangeScroll(root:NodeHandle, scope:var LayoutScope) =
    let h=scrollContent[root]
    let viewport=rects[root]
    let preferred=scope.measureSubtree(h,DipSize(width:viewport.width,height:MaxListDimension))
    let slot=DipRect(width:viewport.width,height:max(viewport.height,preferred.height))
    extent(s.live[root],units(slot.height))
    let tail=nodes[root].props.standardUi.get.messageTail
    var lines:seq[MessageBox]
    for box in scope.layoutSubtree(h,slot,slot):
      let item=nodes[box.handle]
      if tail.isSome and item.parent==h and item.props.standardUi.isSome and item.props.standardUi.get.role==UiRole.galleryMessage:
        lines.add(MessageBox(id:item.props.standardUi.get.messageId,y:box.rect.y,height:box.rect.height))
      if box.handle==h:
        place(s.live[root],s.live[h],0,0,units(slot.width),units(slot.height));rects[h]=slot
      else:arrange(box)
    if tail.isSome:
      let fresh=root notin s.messages
      let old=s.messages.getOrDefault(root)
      let native=s.live[root]
      let prior=if old.pending:old.target else:offset(native)
      let range=max(0.0,slot.height-viewport.height)
      let position=placeMessages(old.rows,lines,prior,old.range,range,old.unread,focusInside(native)!=0,
        tail.get!=0 and old.serial!=tail.get)
      s.messages[root]=MessageViewport(rows:lines,unread:position.unread,serial:tail.get,
        range:range,extent:slot.height,target:position.offset,reported:(if fresh: -1 else:old.reported),
        pending:old.pending or fresh or old.rows!=lines or old.range!=range or position.offset!=prior)
  s.activeModal=NoHandle;s.modalPanel=nil;s.modalInitial=nil
  for h in modalRoots:
    if not nodes[h].overlay.get.open:
      discard modalConfig(s.window,s.live[h],0,0,0,0,0,"","")
  for h in modalRoots:
    let overlay=nodes[h].overlay.get
    if not overlay.open:continue
    let w=min(s.content.width,overlay.overlayWidth)
    let preferred=scope.measureSubtree(h,DipSize(width:w,height:MaxListDimension))
    let paneHeight=if overlay.dockRight:s.content.height else:min(s.content.height,preferred.height)
    let slot=DipRect(width:w,height:max(paneHeight,preferred.height))
    s.activeModal=h
    s.modalPanel=modalConfig(s.window,s.live[h],1,cint(overlay.kind==overlayAlertDialog),cint(overlay.dockRight),
      units(w),units(paneHeight),nodes[h].props.accessibility.label.get("").cstring,("leaf-" & $cast[uint](s.window)).cstring)
    rects[h]=slot;sizeRequest(s.live[h],units(slot.width),units(slot.height))
    var firstAction:pointer
    for box in scope.layoutSubtree(h,slot,slot):
      if box.handle==h:continue
      arrange(box)
      let child=nodes[box.handle]
      if not child.props.control.enabled.get(true):continue
      let role=child.props.standardUi.get(default(StandardUiProps)).role
      if role==UiRole.alertDialogCancel:s.modalInitial=s.live[box.handle]
      if child.kind in {input,checkbox,toggle,NodeKind.button}:
        if firstAction==nil:firstAction=s.live[box.handle]
        if s.modalInitial==nil and child.kind==input:s.modalInitial=s.live[box.handle]
    if s.modalInitial==nil:s.modalInitial=firstAction
  for owner,anchor in anchors:
    let e=nodes[owner]
    let native=s.popups[owner]
    if e.select.isSome:
      let model=e.select.get
      let fresh=owner notin s.selectModel
      let old=s.selectModel.getOrDefault(owner)
      if fresh or old.options!=model.options:
        popupReset(native)
        for item in model.options: popupItem(native,item.key.cstring,item.label.cstring,cint(item.disabled))
      let candidate=if fresh or old!=model:model.initialCandidate else: -2
      let query=if owner in queries:s.live[queries[owner]] else:nil
      let title=if model.editable:model.label else:model.accessibleName
      popupConfigure(native,s.live[anchor],query,title.cstring,cint(model.open),units(model.selectWidth),
        cint(min(SelectPopupMaxRows,model.options.len)*32),candidate.cint,0,0,4)
      s.selectModel[owner]=model
    elif e.popover.isSome:
      let model=e.popover.get
      let panel=panels[owner]
      let width=model.popoverWidth
      let measured=scope.measureSubtree(panel,DipSize(width:width,height:MaxListDimension))
      let slot=DipRect(width:width,height:max(1.0,measured.height))
      sizeRequest(s.live[panel],units(width),units(slot.height))
      rects[panel]=slot
      for box in scope.layoutSubtree(panel,slot,slot):
        if box.handle!=panel:arrange(box)
      popupConfigure(native,s.live[anchor],nil,model.name.cstring,cint(model.open),units(width),
        units(min(slot.height,max(80.0,s.content.height-48))),-2,cint(model.side),cint(model.align),units(model.popoverOffset))
  var rows: Table[NodeHandle,seq[MountedEntity]]
  for e in nodes.values:
    if e.row.isSome: rows.mgetOrPut(e.parent,@[]).add(e)
  for visibleRows in rows.mvalues:
    visibleRows.sort(proc(a,b:MountedEntity):int = cmp(a.row.get.itemIndex,b.row.get.itemIndex))
  var i, j = 0
  while i < lists.len or j < areas.len:
    while j < areas.len:
      arrangeScroll(areas[j],scope)
      inc j
    if i == lists.len:break
    let handle = lists[i]
    inc i
    let list = nodes[handle].list.get
    let w = rects[handle].width
    let visibleRows = rows.getOrDefault(handle)
    if list.heightMode == HostHeightMode.variable:
      if handle notin s.geometry or s.geometry[handle].generation != list.sourceGeneration or
          s.geometry[handle].width != w:
        s.geometry[handle] = (list.sourceGeneration,w,initHeightIndex(list.itemCount,list.estimate))
      for e in visibleRows:
        let size = scope.measureSubtree(e.handle,DipSize(width:w,height:MaxListDimension))
        s.geometry[handle].index.measure(e.row.get.itemIndex,clamp(ceil(size.height),1.0,MaxListDimension))
      extent(s.live[handle],units(s.geometry[handle].index.total))
    else: extent(s.live[handle],units(list.rowHeight*list.itemCount.float))
    for e in visibleRows:
      let index = e.row.get.itemIndex
      let slot = if list.heightMode == HostHeightMode.uniform:
          DipRect(y:list.rowHeight * index.float,width:w,height:list.rowHeight)
        else:
          DipRect(y:s.geometry[handle].index.prefix(index),width:w,
            height:s.geometry[handle].index.height(index))
      for box in scope.layoutUniformRow(e.handle,slot,slot): arrange(box)
  s.layoutSize=s.content

proc writeEditor(v: pointer,c: ControlProps) =
  entry(v,c.value.get("").cstring,c.placeholder.get("").cstring,cint(c.enabled.get(true)),c.resetToken.get(0))

proc paintData(s:GtkHost,e:MountedEntity,model:GalleryData,title:string) =
  let old=s.dataModel.getOrDefault(e.handle)
  let d=dataGet(s.live[e.handle])
  dataName(d,title.cstring)
  let fresh=e.handle notin s.dataModel or old.rows!=model.rows or old.tree!=model.tree or
    old.columns!=model.columns or old.kind!=model.kind or old.sort!=model.sort or old.selectRows!=model.selectRows
  dataSetting(d,1)
  if fresh:
    dataBegin(d,ord(model.kind).cint,max(1,model.columns.len).cint,cint(model.selectRows))
    for i,col in model.columns:
      let sort=if model.sort.column!=col.id:0 elif model.sort.descending: -1 else:1
      dataColumn(d,i.cint,col.id.cstring,col.label.cstring,cint(col.sortable),sort.cint,cint(col.numeric))
    var openBranches:seq[string]
    if model.kind==GalleryDataKind.tree:
      dataColumn(d,0,"","",0,0,0)
      var children:Table[string,seq[int]]
      for i,n in model.tree:children.mgetOrPut(n.parent,@[]).add(i)
      proc branch(parent:string,visible:bool) =
        for index in children.getOrDefault(parent):
          let n=model.tree[index]
          let it=dataRow(d,n.id.cstring,n.parent.cstring,cint(not n.disabled),0,cint(visible))
          let caption=n.label & (case n.load
            of TreeLoad.loading:" · 加载中"
            of TreeLoad.failed:" · 加载失败"
            else:"")
          dataCell(d,it,0,caption.cstring)
          if visible and n.expanded:openBranches.add(n.id)
          if n.id in children:branch(n.id,visible and n.expanded)
          elif n.load in {TreeLoad.unloaded,TreeLoad.failed}:dataPlaceholder(d,it)
      branch("",true)
    else:
      let selected=model.selected.toHashSet
      for row in model.rows:
        let it=dataRow(d,row.id.cstring,"",cint(not row.disabled),cint(row.id in selected),1)
        for i,cell in row.cells:dataCell(d,it,i.cint,cell.cstring)
    dataMount(d)
    for id in openBranches:dataOpen(d,id.cstring)
  elif old.selected!=model.selected:
    let keep=model.selected.toHashSet
    for id in old.selected:
      if id notin keep:dataMark(d,id.cstring,0)
  if fresh or old.selected!=model.selected:
    for id in model.selected:dataMark(d,id.cstring,1)
  dataSetting(d,0);s.dataModel[e.handle]=model

proc paintDocument(s:GtkHost,e:MountedEntity,snap:DocumentSnapshot,force:bool) =
  let v=s.live[e.handle]
  discard docSetup(v,cint(e.props.standardUi.get.readOnly),ord(snap.props.mode).cint)
  let previous=s.documents.getOrDefault(e.handle)
  let repaint=force or e.handle notin s.documents or previous.text!=snap.text or previous.props.spans!=snap.props.spans
  if not repaint and snap.props.selection.isNone:
    s.documents[e.handle]=snap
    return
  # Protocol spans index LF-normalized UTF-16; GtkTextIter offsets count
  # Unicode characters. Build a single map, not one UTF-8 scan per span.
  var coords= @[0]
  var chars=0
  for rune in snap.text.runes:
    if rune.int>0xffff:coords.add(-1)
    inc chars;coords.add(chars)
  let p=s.currentTheme.palette
  let accent="#" & p.accent.toHex(6)
  let muted="#" & p.muted.toHex(6)
  let danger="#" & p.danger.toHex(6)
  if snap.props.selection.isSome:
    let r=snap.props.selection.get
    docSelect(v,coords[r.first].cint,coords[r.last].cint)
  if repaint:
    docClear(v)
    for span in snap.props.spans:
      docSpan(v,ord(span.format).cint,coords[span.first].cint,coords[span.last].cint,accent.cstring,muted.cstring,danger.cstring)
  s.documents[e.handle]=snap

proc write(s: GtkHost, e: MountedEntity) =
  let freshWidget=e.handle notin s.live
  if freshWidget:
    let kind=widgetKind(e.kind,e.props)
    inc s.serial
    s.binding[e.handle] = s.serial
    s.live[e.handle] = create(s.window,cint(kind),e.handle.raw,s.serial)
  let v = s.live[e.handle]
  let c = e.props.control
  let variant = c.variant.get(variantDefault)
  let ui=e.props.standardUi
  let standard=ui.isSome
  let u=ui.get(default(StandardUiProps))
  let title=e.props.accessibility.label.get("")
  if u.role==UiRole.galleryCommand:commandPart(v,1,0)
  if u.editKeys==StructuredKeys.command or u.role==UiRole.galleryCommandItem:commandPart(v,0,(if e.kind==input: -1 else:e.index).cint)
  case e.kind
  of NodeKind.canvasHost:
    drawChart(v,e.canvas.get);nameView(v,u.chart.get.title.cstring)
  of NodeKind.text:
    if u.role==UiRole.galleryDocumentGutter:nameView(v,title.cstring)
    elif u.role==UiRole.galleryIcon:
      glyph(v,cint(c.buttonIcon),drawIcon,title.cstring)
    elif u.role in {UiRole.galleryAvatar,UiRole.galleryImage}:
      let source=u.imageSource.get(default(GalleryImageSource))
      let bitmap=u.bitmap.get(default(GalleryBitmap))
      let bytes=if u.bitmap.isSome:bitmap.pixels else:source.bytes
      let fallback=if u.role==UiRole.galleryAvatar:avatarInitials(title)
        elif u.imageSource.isSome:title & " · 图片不可用" else:title
      media(v,title.cstring,fallback.cstring,cint(c.buttonIcon),drawIcon,
        bytes.cstring,cint(bytes.len),($source.format).cstring,cint(u.imageFit==ImageFit.cover),
        bitmap.width.cint,bitmap.height.cint)
    else:
      label(v,title.cstring,cint(variant==variantPrimary or u.role==UiRole.alertTitle or c.readingRole in {ReadingRole.title,ReadingRole.heading}),
        cint(variant==variantSecondary or u.role in {UiRole.fieldDescription,UiRole.cardDescription,UiRole.emptyDescription,UiRole.inputGroupText}),cint(not c.singleLine))
      let emptyText=u.role in {UiRole.emptyTitle,UiRole.emptyDescription}
      labelCenter(v,cint(emptyText))
      cssClass(v,"leaf-empty-title",cint(u.role==UiRole.emptyTitle))
      cssClass(v,"leaf-empty-description",cint(u.role==UiRole.emptyDescription))
      cssClass(v,"leaf-card-title",cint(u.role==UiRole.cardTitle))
      cssClass(v,"leaf-error",cint(u.role==UiRole.fieldError))
      cssClass(v,"leaf-reading-title",cint(c.readingRole == ReadingRole.title))
      cssClass(v,"leaf-reading-heading",cint(c.readingRole == ReadingRole.heading))
      cssClass(v,"leaf-reading-body",cint(c.readingRole in {ReadingRole.paragraph, ReadingRole.listItem, ReadingRole.quote}))
      cssClass(v,"leaf-quote",cint(c.readingRole == ReadingRole.quote))
  of checkbox,toggle:
    let state=c.checkState.get(if c.checked.get(false):CheckState.on else:CheckState.off)
    if u.role==UiRole.galleryDisclosureTrigger:
      let opened=state==CheckState.on
      button(v,title.cstring,cint(if opened:ButtonIcon.chevronDown else:ButtonIcon.chevronRight),
        drawIcon,1,cint(c.enabled.get(true)))
      expand(v,cint(opened))
    elif u.role==UiRole.galleryToggle:
      toggleSet(v,title.cstring,cint(state==CheckState.on),cint(c.enabled.get(true)))
    else:check(v,title.cstring,cint(state),cint(c.checkState.isSome),cint(c.enabled.get(true)))
    if u.ratingMark!=RatingMark.none:
      let star=if u.ratingMark==RatingMark.filled:"★" else:"☆"
      check(v,star.cstring,cint(state),0,cint(c.enabled.get(true)))
      nameView(v,title.cstring)
      cssClass(v,"leaf-star",1)
    if e.kind==checkbox: invalid(v,cint(u.invalid))
  of virtualList:
    if u.role==UiRole.galleryVirtualViewport:nameView(v,title.cstring)
  of progress:fraction(v,c.progress.get(0.0)/100)
  of separator:
    let isStandard=u.role==UiRole.separator
    let w=e.props.layout.width.get(default(Dimension))
    separatorStyle(v,cint(isStandard),cint(isStandard and w.kind==dkFixed and w.value==1.0))
  of tag:
    case u.role
    of UiRole.galleryData:s.paintData(e,u.data.get,title)
    of UiRole.galleryTabStrip:
      for index,item in u.navItems:
        tabItem(v,index.cint,item.id.cstring,item.label.cstring,cint(item.id==u.selectedId),cint(not item.disabled and c.enabled.get(true)))
      tabsEnd(v,u.navItems.len.cint,title.cstring)
    of UiRole.galleryWorkspaceDivider:
      nameView(v,title.cstring);sensitive(v,cint(c.enabled.get(true)));cssClass(v,"leaf-work-grip",1)
    of UiRole.galleryDivider:
      let split=u.split.get
      splitSet(v,split.minimum.cint,split.maximum.cint,split.ratio.cint,cint(c.enabled.get(true)),title.cstring)
    of UiRole.gallerySlider:
      let r=u.slider.get
      scaleSet(v,title.cstring,cint(r.range.minimum),cint(r.range.maximum),cint(r.range.step),
        cint(r.value),cint(c.enabled.get(true)),cint(u.readOnly))
    of UiRole.skeleton:
      cssClass(v,"leaf-skeleton",1);opacity(v,u.opacityPermille.get(1000).float/1000)
    of UiRole.spinner,UiRole.galleryIndeterminateProgress:
      cssClass(v,"leaf-rail",cint(u.role==UiRole.galleryIndeterminateProgress))
      phase(v,cint(u.role==UiRole.galleryIndeterminateProgress),cint(u.angleDegrees.get(0)),title.cstring)
    else:
      label(v,title.cstring,0,0,0)
      cssClass(v,"leaf-badge",cint(standard and u.role==UiRole.badge))
      cssClass(v,"leaf-outline",cint(u.variant==UiVariant.outline))
      cssClass(v,"leaf-tag",cint(standard and u.role==UiRole.galleryTag))
      cssClass(v,"leaf-kbd",cint(standard and u.role==UiRole.kbd))
  of input:
    if u.document.isSome:
      let raw=docText(v)
      let changed= $raw!=c.value.get("")
      free(raw)
      writeEditor(v,c)
      s.paintDocument(e,DocumentSnapshot(text:c.value.get(""),props:u.document.get),changed)
    else:
      if e.handle in s.documents:
        docClear(v)
        discard docSetup(v,0,-1)
        s.documents.del(e.handle)
      writeEditor(v,c)
    if not c.multiline.get(false):editMode(v,cint(u.editKeys),cint(u.readOnly))
    cssClass(v,"leaf-ghost",cint(variant==variantGhost))
    invalid(v,cint(u.invalid))
    if not c.multiline.get(false):inputGroupState(v)
  of NodeKind.button:
    historyButton(v,cint(u.historyGeneration.isSome),u.historyGeneration.get(0))
    if u.role==UiRole.galleryMenuTrigger:
      let m=menuBegin()
      for item in u.actions:menuAdd(m,v,item.id.cstring,item.label.cstring,cint(item.disabled))
      menuEnd(m,v,title.cstring,cint(u.size.iconOnly),cint(c.enabled.get(true)))
      return
    cssClass(v,"suggested-action",cint(if standard:u.variant==UiVariant.default else:variant==variantPrimary))
    cssClass(v,"flat",cint(if standard:u.variant in {UiVariant.ghost,UiVariant.link} else:variant==variantGhost))
    cssClass(v,"leaf-secondary",cint(if standard:u.variant==UiVariant.secondary else:variant==variantSecondary))
    cssClass(v,"destructive-action",cint(standard and u.variant==UiVariant.destructive))
    # Editable select triggers need an indicator independently of their AT name.
    let icon=if u.role==UiRole.selectTrigger and title.len==0:ButtonIcon.chevronDown else:c.buttonIcon
    button(v,title.cstring,cint(icon),drawIcon,cint(c.buttonLeading),cint(c.enabled.get(true)))
    carouselButtonKeys(v,cint(u.carouselButton.isSome))
    detail(v,cint(standard and u.size.iconOnly),cint(u.loading))
    let popupAction=case u.role
      of UiRole.selectTrigger,UiRole.popoverTrigger:1
      of UiRole.popoverClose:2
      else:0
    popupPart(v,popupAction.cint)
    if u.role==UiRole.galleryTooltip:tip(v,u.tooltip.cstring)
    if u.toast.isSome:toast(v,u.toast.get.generation,cuint(u.toast.get.milliseconds))
    if u.calendarDay.len!=0:day(v,c.placeholder.get("").cstring)
  of column,row:
    if u.workspace.isSome and (freshWidget or e.handle notin s.accepted or s.accepted[e.handle].workspaceMeta!=u.workspace):workVersion(v)
    if u.role in {UiRole.inputGroup,UiRole.buttonGroup,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.radioGroup,UiRole.alert,UiRole.galleryGroupBox,UiRole.select,UiRole.popover,
        UiRole.galleryTabPanel,UiRole.galleryToolbar,UiRole.galleryStepperRail,UiRole.galleryStatusBar} or (u.role==UiRole.scrollArea and (u.galleryScrollable or u.toolbarCount>0 or u.messageTail.isSome)):nameView(v,title.cstring)
    if u.role==UiRole.scrollArea and (u.galleryScrollable or u.messageTail.isSome):scrollKeys(v)
    cssClass(v,"leaf-bubble",cint(u.role==UiRole.galleryBubble))
    cssClass(v,"leaf-card",cint(u.role==UiRole.card))
    cssClass(v,"leaf-input-group",cint(u.role==UiRole.inputGroup))
    cssClass(v,"leaf-group",cint(u.role in {UiRole.galleryGroupBox,UiRole.alert}))
    cssClass(v,"leaf-danger",cint(u.role==UiRole.alert and u.variant==UiVariant.destructive))
    cssClass(v,"leaf-panel",cint(variant==variantSecondary))
    cssClass(v,"leaf-surface",cint(variant==variantPrimary or u.role==UiRole.card))
    cssClass(v,"leaf-selected",cint(variant==variantSelected))
  else: discard

when defined(leafOfflineSpeechOptIn):
  when defined(leafOfflineSpeechTrace):
    proc offlineTrace(msg: string) =
      try:
        let f=open("/run/leaf/trace.log", fmAppend)
        f.writeLine(msg)
        f.close()
      except CatchableError: discard

  proc offlineNode(s: GtkHost): Option[NodeHandle] =
    for h,e in s.accepted:
      if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.galleryOfflineSpeech:
        return some(h)
    none(NodeHandle)

  proc offlineTimerStop(r: var OfflineSpeechRuntime) =
    let id=r.timer
    r.timer=0
    if id!=0:
      when defined(leafOfflineSpeechTrace): offlineTrace("TIMER_REMOVE id=" & $id)
      tickStop(id)

  proc offlineShutdown(s: GtkHost) =
    if s.offlineSpeech.isSome:
      var r=s.offlineSpeech.get
      offlineTimerStop(r)
      if r.session!=nil: discard r.session.cancel()
    s.offlineSpeech=none(OfflineSpeechRuntime)

  proc offlineNotice(r: OfflineSpeechRuntime, phase: SpeechPhase,
                     fact = none(SpeechFact), failure = SpeechFailure()): SpeechNotice =
    SpeechNotice(state: SpeechState(phase:phase, permitted:r.permitted,
      generation:r.generation, failure:failure), locale:r.locale, result:fact)

  proc offlineEmit(s: GtkHost, session: BackendSession, sequence: var uint64,
                   note: SpeechNotice) =
    if s.offlineSpeech.isNone: return
    let node=s.offlineSpeech.get.node
    if node notin s.accepted: return
    inc sequence
    let accepted=session.enqueue(EventEnvelope(session:session.sessionId,
      mountGeneration:session.mountGeneration, sequence:sequence, handle:node,
      bindingGeneration:s.binding[node],
      observedRevision:session.runtime.acceptedRevision, source:sourceUser,
      event:Event(kind:change, speechNotice:some(note))))
    when defined(leafOfflineSpeechTrace):
      offlineTrace("EMIT phase=" & $note.state.phase & " accepted=" & $accepted &
        " hasResult=" & $note.result.isSome)

  proc syncOfflineSpeech(s: GtkHost, session: BackendSession) =
    let node=offlineNode(s)
    if node.isNone:
      offlineShutdown(s)
      return
    if s.offlineSpeech.isSome and s.offlineSpeech.get.node!=node.get:
      offlineShutdown(s)
    if s.offlineSpeech.isNone:
      let cfg=offlineSpeechConfig()
      var r=OfflineSpeechRuntime(node:node.get, phase:SpeechPhase.unavailable)
      if cfg.isSome:
        r.config=cfg.get
        r.locale=cfg.get.locale
      s.offlineSpeech=some(r)
  proc offlineTerminate(s: GtkHost, session: BackendSession, sequence: var uint64,
                        phase: SpeechPhase, problem: SpeechProblem) =
    if s.offlineSpeech.isNone: return
    var r=s.offlineSpeech.get
    if r.session!=nil:
      discard r.session.cancel()
      r.session=nil
    r.listening=false
    r.phase=phase
    s.offlineSpeech=some(r)
    s.offlineEmit(session,sequence,offlineNotice(r,phase,failure = SpeechFailure(problem:problem)))

  proc pollOfflineSpeech(s: GtkHost, session: BackendSession, sequence: var uint64) =
    if s.offlineSpeech.isNone: return
    let node=s.offlineSpeech.get.node
    if node notin s.accepted:
      offlineShutdown(s); return
    if active(s.window)==0:
      var r=s.offlineSpeech.get
      if r.session!=nil: discard r.session.cancel()
      r.session=nil
      r.listening=false
      r.permitted=false
      r.phase=SpeechPhase.unauthorized
      offlineTimerStop(r)
      s.offlineSpeech=some(r)
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.unauthorized))
      return
    if s.offlineSpeech.get.session==nil: return
    var r=s.offlineSpeech.get
    let events=r.session.poll()
    for e in events:
      case e.kind
      of PulseEventKind.started:
        r.listening=true
        r.phase=SpeechPhase.listening
        s.offlineSpeech=some(r)
        when defined(leafOfflineSpeechTrace):
          offlineTrace("PULSE_STARTED gen=" & $r.generation)
          writeFile("/run/leaf/accepted-ready-" & $r.generation,"1" & chr(10))
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.listening))
      of PulseEventKind.partial:
        s.offlineSpeech=some(r)
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.listening,
          fact = some(e.fact)))
      of PulseEventKind.final:
        s.offlineSpeech=some(r)
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.listening,
          fact = some(e.fact)))
      of PulseEventKind.error:
        when defined(leafOfflineSpeechTrace): offlineTrace("POLL_ERROR " & $e.problem)
        discard r.session.cancel()
        r.session=nil
        r.listening=false
        r.permitted=false
        offlineTimerStop(r)
        r.phase=SpeechPhase.error
        s.offlineSpeech=some(r)
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.nativeFailure)))
        return
      else: discard

  proc handleOfflineSpeech(s: GtkHost, action: SpeechAction,
                           session: BackendSession, sequence: var uint64) =
    if s.offlineSpeech.isNone or s.offlineSpeech.get.node notin s.accepted: return
    var r=s.offlineSpeech.get
    if action==SpeechAction.allow and active(s.window)==0:
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.unauthorized,
        failure = SpeechFailure(problem:SpeechProblem.apartment)))
      return
    if r.config.libraryPath.len==0:
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.unavailable,
        failure = SpeechFailure(problem:SpeechProblem.engineMissing)))
      return
    case action
    of SpeechAction.allow:
      r.permitted=true
      r.phase=SpeechPhase.ready
      s.offlineSpeech=some(r)
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.ready))
    of SpeechAction.revoke:
      r.permitted=false
      if r.session!=nil:
        discard r.session.cancel()
        r.session=nil
      r.listening=false
      r.permitted=false
      offlineTimerStop(r)
      r.phase=SpeechPhase.unauthorized
      s.offlineSpeech=some(r)
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.unauthorized))
    of SpeechAction.start:
      if not r.permitted or r.session!=nil or active(s.window)==0:
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.apartment)))
        return
      var decoder: VoskDecoder
      if openVoskDecoder(VoskConfig(libraryPath:r.config.libraryPath,
          modelPath:r.config.modelPath, sampleRate:16000,
          gate:VoskGate(confirmed:r.config.trusted)), decoder)!=VoskProblem.none:
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.nativeFailure)))
        return
      let source=openPulseSource(r.config.server,r.config.sourceName)
      let pulse=newPulseSession(source,voskSink(decoder))
      if pulse==nil:
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.nativeFailure)))
        return
      if pulse.allow()!=PulseProblem.none or pulse.setEligible(true)!=PulseProblem.none:
        discard pulse.cancel()
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.nativeFailure)))
        return
      let submitted=pulse.start()
      if submitted.kind==PulseEventKind.error:
        discard pulse.cancel()
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.nativeFailure)))
        return
      if r.generation==high(uint64):
        discard pulse.cancel()
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.budget)))
        return
      inc r.generation
      r.session=pulse
      r.phase=SpeechPhase.starting
      r.listening=false
      s.offlineSpeech=some(r)
      if r.timer==0:
        r.timer=tickStart()
        when defined(leafOfflineSpeechTrace): offlineTrace("TIMER_INSTALL id=" & $r.timer)
        s.offlineSpeech=some(r)
      s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.starting))
    of SpeechAction.stop:
      when defined(leafOfflineSpeechTrace): offlineTrace("STOP_ENTER")
      if r.session==nil:
        s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.error,
          failure = SpeechFailure(problem:SpeechProblem.busy)))
        return
      let stopped=r.session.stop()
      var failed=false
      for e in stopped:
        when defined(leafOfflineSpeechTrace):
          offlineTrace("STOP_EVENT kind=" & $e.kind & " problem=" & $e.problem &
            " valid=" & $e.fact.validSpeechFact & " len=" & $e.fact.text.len)
        if e.kind==PulseEventKind.error:
          failed=true
        elif e.kind==PulseEventKind.final and not failed and e.fact.validSpeechFact:
          s.offlineEmit(session,sequence,offlineNotice(r,SpeechPhase.listening,
            fact = some(e.fact)))
        elif e.kind==PulseEventKind.final and not e.fact.validSpeechFact:
          failed=true
      r.session=nil
      r.listening=false
      offlineTimerStop(r)
      r.phase=if failed:SpeechPhase.error else:SpeechPhase.stopped
      s.offlineSpeech=some(r)
      let failure = if failed: SpeechFailure(problem:SpeechProblem.nativeFailure)
                    else: SpeechFailure()
      s.offlineEmit(session,sequence,offlineNotice(r,r.phase,failure=failure))
    of SpeechAction.cancel, SpeechAction.cleanup:
      if r.session!=nil:
        discard r.session.cancel()
        r.session=nil
      r.permitted=false
      r.listening=false
      offlineTimerStop(r)
      r.phase=if action==SpeechAction.cancel:SpeechPhase.cancelled else:SpeechPhase.unavailable
      s.offlineSpeech=some(r)
      s.offlineEmit(session,sequence,offlineNotice(r,r.phase))

proc clear(s: GtkHost) {.raises: [].} =
  when defined(leafOfflineSpeechOptIn): offlineShutdown(s)
  for v in s.live.values: drop(v)
  s.live.clear()
  s.activeModal=NoHandle;s.modalPanel=nil;s.modalInitial=nil
  s.popups.clear()
  s.selectModel.clear()
  reset(s.rowFocus)
  s.binding.clear()
  s.geometry.clear()
  s.documents.clear();s.messages.clear();s.requested.clear();s.jumpSerial.clear();s.dataModel.clear()

proc makeBackend(s: GtkHost): Backend =
  var caps = BackendCapabilities(kinds: {column,row,NodeKind.text,input,NodeKind.button,separator,virtualList,checkbox,toggle,tag,progress,NodeKind.canvasHost},
    standardUi:{UiRole.card,UiRole.cardHeader,UiRole.cardTitle,UiRole.cardDescription,UiRole.cardContent,UiRole.cardFooter,
      UiRole.separator,UiRole.empty,UiRole.emptyHeader,UiRole.emptyTitle,UiRole.emptyDescription,UiRole.emptyContent,
      UiRole.inputGroup,UiRole.inputGroupAddon,UiRole.inputGroupText,UiRole.buttonGroup,
      UiRole.theme,UiRole.button,UiRole.field,UiRole.label,UiRole.fieldDescription,UiRole.fieldError,UiRole.input,UiRole.checkbox,UiRole.switch,UiRole.galleryAvatar,UiRole.galleryIcon,
      UiRole.textarea,UiRole.radioGroup,UiRole.radioGroupItem,UiRole.galleryToggle,UiRole.badge,UiRole.galleryTag,UiRole.kbd,UiRole.kbdGroup,
      UiRole.alert,UiRole.alertTitle,UiRole.alertDescription,UiRole.galleryGroupBox,UiRole.progress,UiRole.skeleton,UiRole.spinner,
      UiRole.galleryIndeterminateProgress,UiRole.galleryImage,UiRole.galleryDisclosure,UiRole.galleryDisclosureTrigger,UiRole.gallerySlider,UiRole.galleryCalendar,UiRole.galleryMenuTrigger,UiRole.galleryTooltip,UiRole.galleryCommand,UiRole.galleryCommandItem,UiRole.scrollArea,UiRole.scrollAreaContent,UiRole.galleryDocument,UiRole.galleryDocumentGutter,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.galleryWorkspaceStatus,UiRole.galleryWorkspaceDivider,UiRole.galleryChartCanvas,UiRole.galleryCarousel,UiRole.galleryBubble,UiRole.galleryMessage,UiRole.galleryQuestionnaire,UiRole.galleryData,UiRole.galleryVirtualViewport,UiRole.galleryToastClose,UiRole.galleryTabStrip,UiRole.galleryTabPanel,UiRole.galleryToolbar,UiRole.galleryStepperRail,UiRole.galleryStatusBar,UiRole.gallerySplit,UiRole.galleryDivider,UiRole.select,UiRole.selectTrigger,
      UiRole.popover,UiRole.popoverTrigger,UiRole.popoverContent,UiRole.popoverClose},
    controls: {cfInputReset,cfInputMultiline,cfCheckState,cfStandardVectorButton,cfGalleryImageDecode,cfGalleryNavigation,cfGalleryStructuredInputs,cfGalleryActions,cfGalleryData,cfGalleryMessages,cfGalleryDocuments,cfGalleryVisuals,cfGalleryWorkspace},
    layouts: {low(LayoutFeature)..high(LayoutFeature)}, alignments: {low(Align)..high(Align)},
    justifications: {low(Justify)..high(Justify)}, overflows: {overflowHidden},
    variants: {variantDefault}, untitledContainersOnly:true,
    selects:{sfSingle},popovers:{pfNonModal},scrollAreas:{saVertical},
    namedMessageViewport:true,titledContainerRoles:{UiRole.inputGroup,UiRole.buttonGroup,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.scrollArea,UiRole.galleryTabPanel,UiRole.galleryToolbar,UiRole.galleryStepperRail,UiRole.galleryStatusBar,UiRole.radioGroup,UiRole.alert,UiRole.galleryGroupBox,UiRole.select,UiRole.popover})
  when defined(leafOfflineSpeechOptIn):
    caps.standardUi=caps.standardUi+{UiRole.galleryOfflineSpeech,UiRole.galleryOfflineSpeechStatus}
    caps.controls=caps.controls+{cfGalleryOfflineSpeech}
    caps.titledContainerRoles=caps.titledContainerRoles+{UiRole.galleryOfflineSpeech}
  if modalSupported(s.window)!=0:
    caps.standardUi=caps.standardUi+{UiRole.dialog,UiRole.dialogHeader,UiRole.dialogTitle,
      UiRole.dialogDescription,UiRole.dialogContent,UiRole.dialogFooter,UiRole.dialogClose,
      UiRole.alertDialog,UiRole.alertDialogCancel,UiRole.alertDialogAction}
    caps.titledContainerRoles=caps.titledContainerRoles+{UiRole.dialog,UiRole.alertDialog}
    caps.overlays={overlayDialog,overlayAlertDialog}
  caps.kindVariants[NodeKind.text] = {variantPrimary,variantSecondary}
  for kind in [column,row]: caps.kindVariants[kind] = {variantPrimary,variantSecondary,variantSelected}
  caps.kindVariants[NodeKind.button] = {variantPrimary,variantGhost,variantSecondary}
  if s.currentTheme.isShadcn:
    caps.kindVariants[NodeKind.input] = {variantGhost}
  result = Backend(capabilities: caps,
    prepare: proc(b: UpdateBatch) = s.prepare(b),
    apply: proc(b: UpdateBatch) =
      if not s.layoutNeeded:
        for handle,e in s.pending:
          if e!=s.accepted[handle]:s.write(e)
        return
      var toastFallback=""
      var restoreCalendar=NoHandle
      for e in s.accepted.values:
        if e.props.standardUi.isSome and e.props.standardUi.get.calendarDay.len>0 and focused(s.live[e.handle])!=0:
          var parent=e.parent
          while parent!=NoHandle:
            let anc=s.accepted[parent]
            if anc.props.standardUi.isSome and anc.props.standardUi.get.role==UiRole.galleryCalendar:
              restoreCalendar=parent;break
            parent=anc.parent
          break
      # A controlled row rebuild can replace even a still-visible keyed button.
      # Unparenting that focused widget lets GtkViewport choose the first
      # overscan button and scroll to it. Clear that incidental focus *before*
      # removal, then restore only the same key in the same visible slot.
      for op in b.ops:
        if op.kind!=opRemove:continue
        let old=s.accepted[op.handle]
        if old.kind!=NodeKind.button or old.row.isNone or focused(s.live[op.handle])==0:continue
        let r=old.row.get
        let next=s.pending.getOrDefault(r.listHandle)
        let u=next.props.standardUi.get(default(StandardUiProps))
        if next.list.isNone or u.role!=UiRole.galleryVirtualViewport or
            next.list.get.sourceGeneration==r.sourceGeneration or
            u.dataJump.serial!=s.jumpSerial.getOrDefault(r.listHandle):continue
        let v=s.live[r.listHandle]
        let y=r.itemIndex.float*next.list.get.rowHeight-offset(v)
        if y+next.list.get.rowHeight<=0 or y>=height(v).float:continue
        s.rowFocus=(r.listHandle,r.itemKey,r.itemIndex,next.list.get.sourceGeneration,y)
        windowFocus(s.window,nil)
        break
      for op in b.ops:
        case op.kind
        of opCreate, opUpdate: s.write(s.pending[op.handle])
        of opRemove:
          let removed=s.accepted[op.handle].props.standardUi
          if removed.isSome and removed.get.toast.isSome and focused(s.live[op.handle])!=0:
            toastFallback=removed.get.toast.get.fallback
          drop(s.live[op.handle])
          s.live.del(op.handle)
          s.popups.del(op.handle)
          s.selectModel.del(op.handle)
          s.binding.del(op.handle)
          s.geometry.del(op.handle)
          s.documents.del(op.handle);s.messages.del(op.handle);s.requested.del(op.handle);s.jumpSerial.del(op.handle);s.dataModel.del(op.handle)
        of opMove: discard
      s.layout(s.pending)
      if s.rowFocus.list!=NoHandle:
        let saved=s.rowFocus
        let list=s.pending.getOrDefault(saved.list)
        if list.list.isNone or list.list.get.sourceGeneration!=saved.generation:reset(s.rowFocus)
        else:
          for op in b.ops:
            if op.kind!=opCreate or op.row.isNone or op.row.get.listHandle!=saved.list:continue
            if op.nodeKind==NodeKind.button and op.row.get.itemKey==saved.key and op.row.get.itemIndex==saved.index and
                op.props.control.enabled.get(true):
              rowFocusLater(s.live[op.handle],saved.y);break
          for op in b.ops:
            if op.row.isSome and op.row.get.listHandle==saved.list and op.kind==opCreate:
              reset(s.rowFocus);break
      if toastFallback.len>0:
        let suffix="/k:" & $toastFallback.len & ":" & toastFallback
        for e in s.pending.values:
          if e.nodeId.endsWith(suffix) and e.kind==NodeKind.button and e.props.control.enabled.get(true):
            discard focus(s.live[e.handle]);break
      if restoreCalendar!=NoHandle:
        for e in s.pending.values:
          if e.props.standardUi.isSome and e.props.standardUi.get.calendarDay=="active":
            var parent=e.parent
            while parent!=NoHandle and parent!=restoreCalendar:parent=s.pending[parent].parent
            if parent==restoreCalendar:discard focus(s.live[e.handle]);break,
    acceptedDelta: proc(d: HostAcceptedDelta) {.raises: [].} =
      if s.layoutNeeded:s.accepted=move(s.pending)
      else:
        for handle,e in s.pending:s.accepted[handle]=e
        reset(s.pending),
    discardPrepared: proc() = reset(s.pending),
    restore: proc(nodes: Table[NodeHandle, MountedEntity]) =
      s.clear()
      for e in nodes.values: s.write(e)
      s.layout(nodes),
    bindingValid: proc(handle: NodeHandle, identity: uint64): bool =
      if identity==0 or s.binding.getOrDefault(handle)!=identity:return false
      var id=handle
      while id!=NoHandle:
        let e=s.accepted.getOrDefault(id)
        if e.overlay.isSome:return e.overlay.get.open and s.activeModal==id
        id=e.parent
      s.activeModal==NoHandle,
    settle: proc(edit: EventSettlement) =
      if edit.props.standardUi.isSome and edit.props.standardUi.get.toast.isSome:toastSettled(s.live[edit.handle])
      if s.accepted.getOrDefault(edit.handle).kind == input:
        if edit.props.standardUi.isSome and edit.props.standardUi.get.document.isSome:
          s.write(s.accepted[edit.handle])
        else:writeEditor(s.live[edit.handle],edit.props.control)
      elif edit.props.standardUi.isSome and edit.props.standardUi.get.role==UiRole.gallerySlider:
        s.write(s.accepted[edit.handle]),
    dispose: proc() = s.clear())

proc collect(s: GtkHost, session: BackendSession, sequence: var uint64) =
  if radioDirty(s.window)!=0:
    # Native activation may have unchecked the old peer. Restore using the
    # last committed model even when the application declines the request.
    for e in s.accepted.values:
      if e.props.standardUi.isSome and e.props.standardUi.get.role==UiRole.radioGroupItem:s.write(e)
  # A collect/drain turn admits at most one intent per root. All native
  # buttons/keys are examined before expired timeouts; nested editors keep
  # their normal arrows, and replay never advances a rejected selection.
  var manuallyRequested:HashSet[NodeHandle]
  while true:
    var handle,binding: uint64
    var raw: cstring
    let kind = takeEvent(s.window,addr handle,addr binding,addr raw)
    if kind == 0: break
    if kind < 0: fail("GTK input queue capacity exceeded")
    var value = if raw == nil: "" else: $raw
    free(raw)
    inc sequence
    let current=s.accepted.getOrDefault(NodeHandle(handle))
    if kind==51 and (current.props.standardUi.isNone or actionAt(current.props.standardUi.get.actions,value).isNone):continue
    if kind==50 and (current.select.isNone or not current.select.get.usable(current.select.get.optionIndex(value))):continue
    let ui=current.props.standardUi
    when defined(leafOfflineSpeechOptIn):
      if kind==3 and ui.isSome and ui.get.offlineSpeechAction.isSome:
        if s.offlineSpeech.isSome:
          var ancestor=current.parent
          var owner=NoHandle
          while ancestor!=NoHandle and ancestor in s.accepted:
            let a=s.accepted[ancestor]
            if a.props.standardUi.isSome and a.props.standardUi.get.role==UiRole.galleryOfflineSpeech:
              owner=ancestor
              break
            ancestor=a.parent
          if owner==s.offlineSpeech.get.node:
            when defined(leafOfflineSpeechTrace):
              offlineTrace("ACTION " & $ui.get.offlineSpeechAction.get & " node=" & $owner)
            s.handleOfflineSpeech(ui.get.offlineSpeechAction.get,session,sequence)
        continue
    if kind in {3,74,75,76,77} and ui.isSome and ui.get.carouselButton.isSome:
      var h=current.parent
      while h in s.accepted and s.accepted[h].props.standardUi.get(default(StandardUiProps)).carousel.isNone:
        h=s.accepted[h].parent
      if h notin s.accepted or h in manuallyRequested or s.binding.getOrDefault(current.handle)!=binding or
          not current.props.control.enabled.get(true):continue
      let btn=ui.get.carouselButton.get
      let action=if kind==3:btn.action else:CarouselAction(kind-74)
      let info=s.accepted[h].props.standardUi.get.carousel.get
      let intent=carouselIntent(info,action,btn.target)
      if intent.fromId!="":
        manuallyRequested.incl(h)
        discard carouselClock(s.live[h],0)
        discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
          sequence:sequence,handle:h,bindingGeneration:s.binding[h],observedRevision:session.runtime.acceptedRevision,
          source:sourceUser,event:Event(kind:change,carouselIntent:some(intent))))
      continue
    if kind in 80..86:
      let p=current.workspacePiece
      let owner=s.accepted.getOrDefault(current.parent)
      if p.isNone or owner.workspaceMeta.isNone or not current.props.control.enabled.get(true) or
          s.binding.getOrDefault(current.handle)!=binding:continue
      let meta=owner.workspaceMeta.get
      if meta.disabled:continue
      var proposal=none(WorkspaceAction)
      if kind==86:
        let v=s.live[owner.handle]
        let plan=planWorkspace(meta,width(v).float,height(v).float)
        let pos=value.split(':')
        if pos.len==2:proposal=workspaceDrop(meta,plan,p.get,parseInt(pos[0]).float,parseInt(pos[1]).float)
      else:proposal=keyAction(meta,p.get,kind)
      if proposal.isSome and proposeWorkspace(meta.layout,meta.panels,proposal.get).isSome:
        discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
          sequence:sequence,handle:owner.handle,bindingGeneration:s.binding[owner.handle],
          observedRevision:session.runtime.acceptedRevision,source:sourceUser,event:Event(kind:change,workspaceAction:proposal)))
      continue
    var selection=none(TextRange)
    if kind in {78,79}:
      if ui.isNone or ui.get.document.isNone or ui.get.document.get.mode!=DocumentMode.editor or ui.get.readOnly:continue
      let a=value.find(':');let z=value.find(':',a+1)
      let first=parseInt(value[0..<a]);let last=parseInt(value[a+1..<z])
      value=value[z+1..^1]
      var r:TextRange
      var chars=0
      for cp in value.runes:
        if chars>=last:break
        let n=if cp.int>0xffff:2 else:1
        if chars<first:r.first+=n
        r.last+=n
        inc chars
      selection=some(r)
    if kind==73:
      if ui.isNone or ui.get.document.isNone or current.handle notin s.documents:continue
      let raw=docText(s.live[current.handle])
      let actual= $raw
      free(raw)
      let index=parseInt(value)
      var chars,unit=0
      for r in actual.runes:
        if chars==index:break
        inc chars;unit+=(if r.int>0xffff:2 else:1)
      let snap=DocumentSnapshot(text:current.props.control.value.get(""),props:ui.get.document.get)
      value=documentLinkTarget(snap,some(s.documents[current.handle]),actual,TextRange(first:unit,last:unit))
      if value.len==0:continue
    if kind==3 and ui.isSome and ui.get.role in {UiRole.dialogClose,UiRole.alertDialogCancel}:
      var ancestor=current.parent
      while ancestor!=NoHandle and s.accepted[ancestor].overlay.isNone:ancestor=s.accepted[ancestor].parent
      if ancestor!=NoHandle:
        if ui.get.role==UiRole.alertDialogCancel:
          discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
            sequence:sequence,handle:NodeHandle(handle),bindingGeneration:binding,
            observedRevision:session.runtime.acceptedRevision,source:sourceUser,event:Event(kind:click)))
          inc sequence
        discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
          sequence:sequence,handle:ancestor,bindingGeneration:s.binding[ancestor],
          observedRevision:session.runtime.acceptedRevision,source:sourceUser,event:Event(kind:dismiss)))
      continue
    if kind==1 and ui.isSome and ui.get.slider.isSome:
      let r=ui.get.slider.get.range
      value= $r.rangePosition(parseInt(value))
    let event = Event(documentSelection:selection,documentSelectionOnly:kind==79,historyGeneration:(if kind==72:some(uint64(parseBiggestUInt(value))) else:none(uint64)),dataGesture:(if kind in 60..65:some(DataGesture(kind-60)) else:none(DataGesture)),structuredKey:(if kind in 16..25:some(StructuredKey(kind-16))
      elif kind in 32..41:some(StructuredKey(kind-32)) else:none(StructuredKey)),kind:(case kind
      of 1,4..8,50,60..65,78,79: change
      of 48,49:openChange
      of 52:dismiss
      of 2,16..25: submit
      else: click),value:value,open:kind==48,checked:kind in {5,7},
      checkState:(if kind in 6..8:some(CheckState(kind-6)) else:none(CheckState)))
    discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
      sequence:sequence,handle:NodeHandle(handle),bindingGeneration:binding,
      observedRevision:session.runtime.acceptedRevision,source:sourceUser,event:event))
  for handle,e in s.accepted:
    let v = s.live[handle]
    let carousel=e.props.standardUi.get(default(StandardUiProps)).carousel
    if carousel.isSome:
      let info=carousel.get
      let available=handle notin manuallyRequested and s.activeModal==NoHandle and carouselAvailable(v)!=0
      let interval=if canPlayCarousel(info,available,false,false,true):info.interval else:0
      if carouselClock(v,interval.cint)!=0:
        inc sequence
        discard session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
          sequence:sequence,handle:handle,bindingGeneration:s.binding[handle],observedRevision:session.runtime.acceptedRevision,
          source:sourceUser,event:Event(kind:change,carouselIntent:some(carouselIntent(info,CarouselAction.tick)))))
    if handle in s.messages:
      var m=addr s.messages[handle]
      if m.pending and scrollPosition(v,m.extent,m.target)!=0:m.pending=false
      if not m.pending:
        if m.unread.len>0 and nearMessageTail(offset(v),scrollRange(v)):m.unread.setLen(0)
        if m.reported!=m.unread.len:
          inc sequence
          if session.enqueue(EventEnvelope(session:session.sessionId,mountGeneration:session.mountGeneration,
              sequence:sequence,handle:handle,bindingGeneration:s.binding[handle],
              observedRevision:session.runtime.acceptedRevision,source:sourceUser,
              event:Event(kind:change,unreadMessages:some(m.unread.len)))):
            m.reported=m.unread.len
    if e.kind == virtualList and mapped(v) != 0 and height(v) > 0:
      let list = e.list.get
      let ui=e.props.standardUi
      if ui.isSome and ui.get.role==UiRole.galleryVirtualViewport:
        let jump=ui.get.dataJump
        if jump.serial!=s.jumpSerial.getOrDefault(handle) and
            virtualJump(v,cint(jump.last),list.itemCount.float*list.rowHeight)!=0:
          s.jumpSerial[handle]=jump.serial
      let top = max(0.0,offset(v))
      var first,finish: int
      if list.heightMode == HostHeightMode.variable:
        let range = s.geometry[handle].index.visible(top,height(v).float,0)
        first=range.first; finish=range.finish
      else:
        first=int(min(list.itemCount.float,floor(top/list.rowHeight)))
        finish=int(min(list.itemCount.float,ceil((top+height(v).float)/list.rowHeight)))
      let key: Viewport = (list.sourceGeneration,first,finish)
      if s.requested.getOrDefault(handle) != key and session.queueRows(RowViewportRequest(
          sessionId: session.sessionId, mountGeneration: session.mountGeneration,
          listHandle: handle, sourceGeneration: key.generation, first: first, finish: finish)):
        s.requested[handle] = key

const compositionCss = """
.S .leaf-card { border-radius: 12px; box-shadow: inset 0 0 0 1px EDGE; }
.S .leaf-card-title { font-size: 16px; font-weight: 600; }
.S .leaf-empty-title { font-size: 18px; font-weight: 500; }
.S .leaf-empty-description.dim-label { font-size: 14px; }
.S separator.leaf-separator { min-height: 1px; min-width: 1px; background: EDGE; }
.S .leaf-input-group { border-radius: 8px; background-color: ENTRY;
  box-shadow: inset 0 0 0 1px LINE; }
.S .leaf-input-group:focus-within { outline: 2px solid FOCUS; outline-offset: -2px; }
.S .leaf-input-group.leaf-group-invalid { box-shadow: inset 0 0 0 1px DANGER; }
.S .leaf-input-group.leaf-group-disabled { background-color: PANEL; }
.S .leaf-input-group.leaf-group-disabled label,
.S .leaf-input-group.leaf-group-disabled entry text { color: MUTED; }
.S .leaf-input-group entry, .S .leaf-input-group entry text,
.S .leaf-input-group entry:focus-within:not(.leaf-invalid) {
  background: transparent; border-color: transparent; outline: none; box-shadow: none; }
.S .leaf-input-group entry { min-width: 0; min-height: 0; padding: 0 4px; }
.S button.leaf-joined-start { border-top-left-radius: 0; border-bottom-left-radius: 0;
  border-left-width: 0; }
.S button.leaf-joined-end { border-top-right-radius: 0; border-bottom-right-radius: 0;
  border-right-color: EDGE; }
"""

# GTK only snapshots outlines when its input-mode heuristic allows them.
# Modal Tab is captured, so paint the ring with the widget's focused style.
const modalFocusCss = """
.S.leaf-modal-window :focus, .S.leaf-modal-window entry:focus-within {
  outline: none; box-shadow: inset 0 0 0 2px currentColor; }
.S.leaf-modal-window entry text:focus,
.S.leaf-modal-window .leaf-input-group entry:focus-within { outline: none; box-shadow: none; }
"""

proc applyTheme(win: pointer, theme: NativeTheme) =
  let scope = "leaf-" & $cast[uint](win)
  if theme == systemTheme:
    # Let GTK render suggested-action, flat, focus and insensitive states.
    # A low-emphasis secondary surface is the only nonstandard GTK role.
    let rules = """.S button.leaf-secondary:not(:disabled) {
      background-image: none; background-color: alpha(currentColor, 0.08); }
.S button.leaf-secondary:hover:not(:disabled) { background-color: alpha(currentColor, 0.18); }
""" & compositionCss & modalFocusCss
    let css = rules.multiReplace((".S","." & scope),("EDGE","alpha(currentColor, 0.18)"),
      ("LINE","alpha(currentColor, 0.35)"),("FOCUS","@theme_selected_bg_color"),
      ("ENTRY","@theme_base_color"),("DANGER","@error_color"),
      ("PANEL","@theme_bg_color"),("MUTED","alpha(currentColor, 0.55)"))
    styleWindow(win,scope.cstring,css.cstring)
    return
  let p = theme.palette
  var rules = """window.S { background-color: CANVAS; color: INK; }
.S .leaf-scrim { background: rgba(0,0,0,0.42); }
window.S.leaf-modal-window { background: SURFACE; }
.S.leaf-modal-window { background-color: SURFACE; }
.S .leaf-panel { background-color: PANEL; }
.S .leaf-surface { background-color: SURFACE; }
.S .leaf-selected { background-color: SOFT; }
.S label, .S entry, .S entry text, .S textview, .S textview text,
.S button { color: INK; }
.S entry, .S textview, .S textview text, .S button { background-image: none; background-color: SURFACE; }
.S entry, .S button { border-color: LINE; }
.S .dim-label, .S entry placeholder { color: MUTED; opacity: 1; }
.S button { min-width: 0; min-height: 0; padding: 2px 5px; }
.S button label { color: inherit; }
.S button.suggested-action { background-color: ACCENT; border-color: ACCENT; color: ONACC; }
.S button.leaf-secondary { background-color: SOFT; border-color: transparent; box-shadow: none; }
.S button.flat { background-color: transparent; border-color: transparent; box-shadow: none; }
.S button:hover:not(:disabled) { background-color: SOFT; border-color: ACCENT; }
.S button.suggested-action:hover:not(:disabled) { background-color: HOT; border-color: HOT; }
.S button.flat:hover:not(:disabled), .S button.leaf-secondary:hover:not(:disabled) {
  background-color: mix(SOFT, INK, 0.12); }
.S button:disabled { background-color: PANEL; color: MUTED; border-color: LINE; box-shadow: none; }
.S .leaf-bubble { border-radius: 6px; background: SURFACE; border: 1px solid LINE; }
.S .leaf-group { border: 1px solid LINE; border-radius: 4px; }
.S .leaf-danger { border-color: DANGER; }
.S .leaf-danger label { color: DANGER; }
.S .leaf-badge, .S .leaf-tag, .S .leaf-kbd { padding: 0 5px; border-radius: 3px; }
.S .leaf-badge { background: ACCENT; color: ONACC; border-radius: 10px; }
.S .leaf-badge.leaf-outline { background: transparent; border: 1px solid LINE; color: INK; }
.S .leaf-tag, .S .leaf-skeleton, .S .leaf-rail { background: SOFT; }
.S .leaf-kbd { font-family: monospace; background: PANEL; border: 1px solid LINE; }
.S button.toggle:checked { background: ACCENT; color: ONACC; }
.S .leaf-rail, .S progressbar progress { color: ACCENT; }
.S progressbar progress { background: ACCENT; }
.S progressbar trough { background: SOFT; }
.S .leaf-avatar { border-radius: 999px; background-color: SOFT; color: INK; }
.S .title-3 { font-weight: bold; }
.S .leaf-error { color: DANGER; }
.S entry.leaf-invalid, .S checkbutton.leaf-invalid check { border-color: DANGER; }
.S button.destructive-action:not(:disabled) { background-color: DANGER; color: white; }
.S button.leaf-day { padding-left: 0; padding-right: 0; }
.S popover contents, .S popover list, .S popover row { background-color: SURFACE; color: INK; }
.S popover row:selected { background-color: ACCENT; color: ONACC; }
.S popover row:selected label { color: ONACC; }
.S popover row:disabled label { color: MUTED; }
.S checkbutton.leaf-star radio { min-width: 0; min-height: 0; margin: 0; padding: 0; opacity: 0; }
.S .leaf-star label { color: ACCENT; }
.S scale highlight { background-color: ACCENT; }
.S checkbutton, .S drawingarea { color: INK; }
.S button drawingarea { color: inherit; }
.S switch:checked, .S check:checked, .S check:indeterminate { background-color: ACCENT; color: ONACC; }
.S button.flat:disabled { background-color: transparent; border-color: transparent; }
.S button:focus-visible { outline: 2px solid ACCENT; outline-offset: -3px; }
.S button.suggested-action:focus-visible { outline-color: ONACC; }
.S entry:focus-within { outline-color: ACCENT; }
.S entry text selection, .S textview text selection { background-color: ACCENT; color: ONACC; }
.S .leaf-work-grip { background: LINE; }
.S .leaf-work-grip:focus-visible { background: ACCENT; }
.S separator, .S scrollbar slider { background-color: LINE; }
.S scrollbar, .S scrollbar trough { background-color: PANEL; }
"""
  if theme.isPinePaper or theme.isShadcn:
    rules.add """
.S button, .S entry, .S .leaf-selected { border-radius: RADIUSpx; }
.S separator { background-color: EDGE; }
.S button.leaf-secondary:not(:disabled) { background-color: SURFACE; border-color: EDGE; }
.S button.leaf-secondary:hover:not(:disabled) { background-color: HOVER; border-color: HOVEREDGE; }
.S button.leaf-secondary:active:not(:disabled) { background-color: PRESS; border-color: LINE; }
.S button.suggested-action:active:not(:disabled) { background-color: DOWN; border-color: DOWN; }
.S button.flat:hover:not(:disabled) { background-color: alpha(ACCENT, 0.08); }
.S button.flat:active:not(:disabled) { background-color: alpha(ACCENT, 0.15); }
.S .leaf-selected button.flat:not(:disabled) { color: SELECTEDINK; font-weight: SELECTEDWEIGHT; }
.S entry:focus-within:not(.leaf-invalid) { border-color: ACCENT; }
.S .leaf-reading-title { font-size: 2em; }
.S .leaf-reading-heading { font-size: 1.25em; }
.S .leaf-reading-body { font-size: 1.14em; line-height: 1.3; }
.S .leaf-quote { color: MUTED; border-left: 2px solid LINE; padding-left: 10px; }
"""
    let hover = theme.buttonColors(hot=true)
    let radius = if theme.isShadcn: UiControlRadius.int else: PineControlRadius.int
    rules = rules.multiReplace(("RADIUS", $radius), ("EDGE", "#" & p.line.toHex(6)),
      ("SELECTEDWEIGHT", if theme.isShadcn: "500" else: "600"),
      ("HOVEREDGE", "#" & hover.border.toHex(6)), ("HOVER", "#" & hover.fill.toHex(6)),
      ("PRESS", "#" & theme.buttonColors(pressed=true).fill.toHex(6)),
      ("DOWN", "#" & theme.buttonColors(primary=true, pressed=true).fill.toHex(6)),
      ("SELECTEDINK", "#" & theme.ghostButtonColors(p.accentSoft).text.toHex(6)))
  if theme.isShadcn:
    rules.add """
window.S { font-size: BODYpx; }
.S .dim-label { font-size: 13px; }
.S button, .S entry { border-width: 1px; box-shadow: none; }
.S button { font-weight: 500; }
.S button:not(.flat):not(.suggested-action):not(.destructive-action):hover:not(:disabled) {
  background-color: SOFT; border-color: LINE; }
.S button.flat:hover:not(:disabled) { background-color: SOFT; border-color: transparent; }
.S button.flat:active:not(:disabled) { background-color: mix(SOFT, INK, 0.05); }
.S entry.leaf-ghost:not(.leaf-invalid):not(:disabled):not(:focus-within):not(:hover),
.S entry.leaf-ghost:not(.leaf-invalid):not(:disabled):not(:focus-within):not(:hover) text {
  background-color: transparent; border-color: transparent; }
.S entry:focus-within:not(.leaf-invalid) { border-color: RING; outline: 3px solid alpha(RING, 0.5); }
.S checkbutton check, .S checkbutton radio {
  background-image: none; box-shadow: none; border: 1px solid LINE; background-color: SURFACE; }
.S checkbutton check { border-radius: 4px; }
.S checkbutton check:checked, .S checkbutton check:indeterminate, .S checkbutton radio:checked {
  background-color: ACCENT; color: ONACC; border-color: ACCENT; }
.S checkbutton.leaf-invalid check { border-color: DANGER; }
.S checkbutton:focus-visible check, .S checkbutton:focus-visible radio {
  outline: 3px solid alpha(RING, 0.5); }
.S checkbutton:focus-visible { outline: none; }
.S switch, .S switch slider { background-image: none; border-color: LINE; box-shadow: none; }
.S switch { background-color: SOFT; }
.S switch slider { background-color: SURFACE; }
.S switch:checked { background-color: ACCENT; border-color: ACCENT; }
.S switch:checked slider { background-color: ONACC; border-color: ACCENT; }
.S switch:focus-visible { outline: 3px solid alpha(RING, 0.5); }
"""
    rules = rules.multiReplace(("BODY", $UiBodyFontSize.int),
      ("RING", "#" & rgb24(theme.uiPalette[UiColorToken.ring]).toHex(6)))
  rules.add compositionCss.multiReplace(("EDGE","#" & p.line.toHex(6)),
    ("FOCUS","#" & p.accent.toHex(6)),("ENTRY","#" & p.surface.toHex(6)))
  rules.add modalFocusCss
  let css = rules.multiReplace((".S", "." & scope), ("CANVAS", "#" & p.canvas.toHex(6)),
    ("INK", "#" & p.ink.toHex(6)), ("MUTED", "#" & p.muted.toHex(6)),
    ("PANEL", "#" & p.panel.toHex(6)), ("SURFACE", "#" & p.surface.toHex(6)),
    ("SOFT", "#" & p.accentSoft.toHex(6)), ("LINE", "#" & p.controlLine.toHex(6)),
    ("ACCENT", "#" & p.accent.toHex(6)), ("ONACC", "#" & p.onAccent.toHex(6)),
    ("HOT", "#" & p.accentHover.toHex(6)), ("DANGER","#" & p.danger.toHex(6)))
  styleWindow(win,scope.cstring,css.cstring)

proc runGtk*(app: Application, diagnostics: Diagnostics = nil,
             cleanupOwner: ptr Runtime = nil): int =
  let win = openWindow(app.title.cstring,cint(app.width),cint(app.height))
  if win == nil: fail("GTK4 could not open a display")
  defer: destroy(win)
  win.applyTheme(app.nativeTheme)
  let guarded = guardUiApplication(app, proc(): uint64 {.raises: [].} = uint64(getThreadId()))
  var rt: Runtime
  try:
    rt = newRuntime(guarded, diagnostics = diagnostics)
    defer:
      try: rt.closeRuntime()
      except CatchableError as err:
        let failure = newException(RuntimeCleanupError,err.msg)
        failure.cleanupRuntime = rt
        failure.parent = err
        raise failure
    if not rt.managed: fail("GTK requires a managed application")
    let s = GtkHost(baseTheme:app.nativeTheme,currentTheme:app.nativeTheme,window:win, root: root(win),content: DipSize(width: app.width.float,height: app.height.float))
    let session = attachBackend(rt,makeBackend(s),HostContext(sessionId: rt.runtimeIdentity,
      mountGeneration: 1, contentWidth: s.content.width, contentHeight: s.content.height, scale: 1))
    when defined(leafOfflineSpeechOptIn): syncOfflineSpeech(s,session)
    defer:
      when defined(leafOfflineSpeechOptIn): offlineShutdown(s)
      session.requestClose()
      session.dispose()
    var readyFile = getEnv("LEAF_WATCH_READY")
    let token = getEnv("LEAF_WATCH_TOKEN")
    present(win)
    var sequence: uint64
    while closing(win) == 0 and not rt.runtimeClosedInternal:
      discard step(nil,1)
      when defined(leafOfflineSpeechOptIn): pollOfflineSpeech(s,session,sequence)
      if closing(win) != 0: break
      let size = DipSize(width: width(win).float,height: height(win).float)
      if size.width > 0 and size.height > 0 and size != s.content:
        s.content = size
      s.collect(session,sequence)
      session.drainEvents()
      if s.content!=s.layoutSize and not session.closing:s.layout(s.accepted)
      when defined(leafOfflineSpeechOptIn): syncOfflineSpeech(s,session)
      discard session.drainRowRequests()
      reset(s.rowFocus) # a later user scroll must never resurrect a departed row
      if s.modalPanel!=nil:modalSync(s.modalPanel,s.modalInitial)
      for p in s.popups.values:popupSync(p)
      let due=frame(win,cint(rt.animationPumpPending()))
      if due!=0:discard rt.pumpAnimations(nowMicros().float/1000,due>0)
      if session.faulted: fail("GTK could not restore its accepted tree")
      if readyFile.len > 0 and token.len > 0 and not session.closing and
          not rt.runtimeClosedInternal and closing(win) == 0 and mapped(s.root) != 0 and s.accepted.len > 0:
        writeReady(readyFile, token, getCurrentProcessId())
        readyFile = ""
  except RuntimeCleanupError as err:
    if cleanupOwner != nil: cleanupOwner[] = err.cleanupRuntime
    raise
  0
