## Internal LAV1/LAV2/LAV3/LAV4/LAV5/LAV6/LAV7/LAV8 incremental Views transport, little endian. Every string is
## explicit-length UTF-8; Android copies borrowed bytes within the callback.
## No business tree, callback, pointer or Nim reference is serialized.
## Both headers: magic, u64 session/mount/revision, u32 op/box counts. V2 adds
## value/placeholder strings to each op and a tail of per-handle editor writes:
## u32 count; each u64 handle/binding,u32 effects; each effect u32 kind,string,
## u32 checked/anchor/caret/force. V1 remains byte-compatible for basic clients.
## V3 retains V2 and adds u32 checked/f64 progress after each op's value/hint.
## V4 retains V3, then each op adds optional typed list and row descriptions.
## After editor writes: u32 list count; each u64 handle/source/token,
## f64 offset/total/viewportHeight,u32 first/finish/protectedCount,protected u32s.
## V5 retains V4, adds hasBack/hasNavigation after each list/row sidecar,
## then u64 router/history/current/previous, u32 depth, u64 binding.
## V6 retains V5, appending one u32 multiline (0 or 1) to input create/update ops only.
## V7 appends one f64 DIP size (0 = theme size) to text/button/input create/update only.
## V8 adds a u32 immediately after each V7 size: 0 = theme or 400/500/600/700.
import ../../[structured_input_protocol,gallery_navigation_protocol, gallery_data_protocol, gallery_document_protocol, gallery_carousel_protocol]
import std/[options,tables,sets]
import ../../[native_theme,ui_contract,styles,graphics]
import ../../ui/[avatar,icon_paths]
import ../../[core, backend, native_layout, native_edit]
import ../../[gallery_action_protocol,select_protocol]
import ./backend as android_backend
import ./list_geometry

const MaxAndroidWireBytes* = 64 * 1024 * 1024
proc u32(outcome: var string, value: uint32) =
  for shift in [0,8,16,24]: outcome.add(char((value shr shift) and 255))
proc u64(outcome: var string, value: uint64) =
  for shift in [0,8,16,24,32,40,48,56]: outcome.add(char((value shr shift) and 255))
proc number(outcome: var string, value: float64) = outcome.u64(cast[uint64](value))
proc utf8(outcome: var string, value: string) =
  if value.len > MaxStringBytes: fail("Android string budget exceeded")
  outcome.u32(uint32(value.len))
  outcome.add(value)

# LAV9 builds on LAV7 (API 26+); LAVA also includes LAV8 weight (API 28+).
# LAVF (ABI15) adds the bounded menu-trigger payload on API 26-27; LAVG (ABI16)
# is the same private slice with the complementary LAV8 weight on API 28+.
# ABI1-12 bytes are unchanged; a host below ABI15 never receives role 30.
# Gallery records exist only on create/update. Stable private role codes avoid
# exposing the shared enum ordinal as a Kotlin ABI.
const galleryRoles=[UiRole.theme,UiRole.cardTitle,UiRole.button,UiRole.input,UiRole.field,
  UiRole.fieldDescription,UiRole.fieldError,UiRole.label,UiRole.checkbox,UiRole.switch,
  UiRole.galleryAvatar,UiRole.galleryIcon,
  UiRole.textarea,UiRole.radioGroup,UiRole.radioGroupItem,UiRole.galleryToggle,UiRole.badge,UiRole.galleryTag,UiRole.kbd,UiRole.kbdGroup,UiRole.alert,UiRole.alertTitle,UiRole.alertDescription,UiRole.galleryGroupBox,UiRole.progress,UiRole.skeleton,UiRole.spinner,UiRole.galleryIndeterminateProgress,UiRole.galleryImage,
  UiRole.galleryMenuTrigger,UiRole.galleryToastClose,UiRole.galleryTooltip,
  UiRole.dialog,UiRole.dialogHeader,UiRole.dialogTitle,UiRole.dialogDescription,UiRole.dialogContent,UiRole.dialogFooter,UiRole.dialogClose,
  UiRole.popover,UiRole.popoverTrigger,UiRole.popoverContent,UiRole.popoverClose,
  UiRole.galleryCommand,UiRole.galleryCommandItem,UiRole.scrollArea,UiRole.scrollAreaContent,
  UiRole.galleryDisclosure,UiRole.galleryDisclosureTrigger,
  UiRole.galleryStepperRail,UiRole.galleryTabStrip,UiRole.galleryTabPanel,
  UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.gallerySplit,UiRole.galleryDivider,UiRole.galleryData,UiRole.galleryVirtualViewport,UiRole.galleryBubble,UiRole.galleryMessage,UiRole.galleryQuestionnaire,UiRole.galleryDocument,UiRole.galleryDocumentGutter,UiRole.galleryCarousel,UiRole.galleryChartCanvas,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.galleryWorkspaceDivider,UiRole.galleryWorkspaceStatus,UiRole.gallerySlider,UiRole.galleryCalendar,UiRole.select,UiRole.selectTrigger,UiRole.selectContent]
proc galleryRecord(outcome:var string,op:UpdateOp,p2,actions:bool) =
  let props=op.props
  if props.standardUi.isNone:
    if props.control.checkState.isSome:fail("Android tri-state requires standard checkbox")
    case props.control.readingRole
    of ReadingRole.messageBody,ReadingRole.messageCaption:
      if not actions or op.nodeKind!=NodeKind.text:fail("Android Message reading requires private text")
      for value in [if props.control.readingRole==ReadingRole.messageBody:68'u32 else:69,0,0,0,0,0,0]:
        outcome.u32(value)
    else:outcome.u32(0)
    return
  let ui=props.standardUi.get
  let role=galleryRoles.find(ui.role)
  const kinds=[column,text,button,input,column,text,text,text,checkbox,toggle,text,text,
    input,column,checkbox,checkbox,tag,tag,tag,row,column,text,text,column,progress,tag,tag,tag,text,button,button,button,column,row,text,text,column,row,button,column,button,column,button,column,button,column,column,column,checkbox,column,tag,column,row,row,row,tag,tag,virtualList,column,row,column,input,text,column,canvasHost,column,column,tag,text,tag,column,column,button,column]
  let commandQuery=ui.editKeys==StructuredKeys.command
  let layoutCode=case ui.role
    of UiRole.scrollArea:
      if ui.messageTail.isSome:70 elif ui.galleryScrollable:54 elif ui.toolbarCount>0:55 else:0
    of UiRole.button:(if ui.historyGeneration.isSome:71 elif ui.carouselButton.isSome:77 elif ui.workspacePiece.isSome:(if ui.workspacePiece.get.part==WorkspacePart.tab:81 else:82) elif ui.calendarDay.len!=0:94 else:0)
    of UiRole.galleryToolbar:56
    of UiRole.galleryStatusBar:57
    of UiRole.gallerySplit:58
    of UiRole.galleryDivider:59
    of UiRole.galleryData:
      if ui.data.isNone:fail("missing Android GalleryData")
      case ui.data.get.kind
      of GalleryDataKind.list:60
      of GalleryDataKind.report:61
      of GalleryDataKind.tree:62
    of UiRole.galleryVirtualViewport:63
    of UiRole.galleryBubble:64
    of UiRole.galleryMessage:65
    of UiRole.galleryQuestionnaire:66
    of UiRole.galleryDocument:
      if ui.document.isNone:fail("missing Android document description")
      case ui.document.get.mode
      of DocumentMode.text:72
      of DocumentMode.diff:73
      of DocumentMode.editor:74
    of UiRole.galleryDocumentGutter:75
    of UiRole.galleryCarousel:76
    of UiRole.gallerySlider:89
    of UiRole.galleryCalendar:93
    of UiRole.select:96
    of UiRole.selectTrigger:97
    of UiRole.selectContent:99
    of UiRole.radioGroupItem:(if ui.ratingMark!=RatingMark.none:91 else:0)
    of UiRole.galleryImage:(if ui.bitmap.isSome:92 else:0)
    of UiRole.galleryChartCanvas:78
    of UiRole.galleryWorkspace:79
    of UiRole.galleryWorkspacePanel:80
    of UiRole.galleryWorkspaceDivider:83
    of UiRole.galleryWorkspaceStatus:84
    of UiRole.galleryMenuTrigger:(if ui.workspacePiece.isSome:85 else:0)
    of UiRole.input:
      case ui.editKeys
      of StructuredKeys.number:86
      of StructuredKeys.time:87
      of StructuredKeys.otp:88
      of StructuredKeys.calendar:95
      of StructuredKeys.search:98
      else:(if ui.readOnly:67 else:0)
    else:0
  if (ui.role in AndroidActionRoles+AndroidDialogRoles+AndroidPopoverRoles+AndroidCommandRoles+AndroidDisclosureRoles+AndroidP5NavigationRoles or
      commandQuery or layoutCode!=0) and not actions:
    fail("Android action roles require ABI15")
  if ui.role!=UiRole.galleryMenuTrigger and ui.actions.len!=0:
    fail("Android actions require a menu trigger")
  if ui.role==UiRole.galleryToastClose and ui.toast.isNone:
    fail("Android notification close requires a timer identity")
  if ui.role==UiRole.galleryTooltip and not boundedName(ui.tooltip,2048):
    fail("Android tooltip requires bounded help text")
  if ui.role!=UiRole.galleryToastClose and ui.toast.isSome:
    fail("Android notification timer requires its close role")
  if role<0 or (not p2 and ui.role notin AndroidGalleryRoles) or
      (op.nodeKind!=kinds[role] and not (ui.role==UiRole.radioGroup and op.nodeKind==row)):fail("unsupported Android standard UI role/kind")
  if (ui.imageSource.isSome or ui.bitmap.isSome) and ui.role notin {UiRole.galleryAvatar,UiRole.galleryImage}:
    fail("Android P1 image requires an avatar")
  if props.control.checkState.isSome and ui.role!=UiRole.checkbox:
    fail("Android tri-state requires standard checkbox")
  if commandQuery and (ui.role!=UiRole.input or op.nodeKind!=input):
    fail("invalid Android Command query role")
  # Role 48 carries the single Command edit mode, without extending any
  # existing role's byte layout (including older LAVF/G ordinary edits).
  # Role 48 is reserved for Command query. P5 roles start at 49.
  outcome.u32(if commandQuery:48'u32 elif layoutCode!=0:uint32(layoutCode)
              elif ui.role in AndroidDisclosureRoles+AndroidP5NavigationRoles:uint32(role+2)
              else:uint32(role+1))
  outcome.u32(uint32(ord(ui.variant)))
  outcome.u32(uint32(ord(ui.size)))
  outcome.u32(uint32(ui.invalid))
  outcome.u32(uint32(ui.loading))
  outcome.u32(if props.control.checkState.isSome:uint32(1+ord(props.control.checkState.get)) else:0)
  let glyph=iconPrimitives(props.control.buttonIcon)
  outcome.u32(uint32(glyph.len))
  for shape in glyph:
    outcome.u32(uint32(ord(shape.kind)));outcome.u32(uint32(shape.filled))
    case shape.kind
    of ipPolyline,ipPolygon:
      outcome.u32(uint32(shape.points.len))
      for point in shape.points:
        outcome.number(point.x);outcome.number(point.y)
    of ipRect:
      for v in [shape.x,shape.y,shape.w,shape.h,shape.rx]:outcome.number(v)
    of ipCircle:
      for v in [shape.cx,shape.cy,shape.r]:outcome.number(v)
  if ui.role==UiRole.skeleton:outcome.u32(uint32(ui.opacityPermille.get))
  if ui.role in {UiRole.spinner,UiRole.galleryIndeterminateProgress}:outcome.u32(uint32(ui.angleDegrees.get))
  if ui.role==UiRole.galleryImage and layoutCode!=92:outcome.u32(uint32(ord(ui.imageFit)))
  if ui.role in {UiRole.galleryImage,UiRole.galleryAvatar} and layoutCode!=92:
    if ui.role==UiRole.galleryAvatar:outcome.utf8(if props.control.buttonIcon==ButtonIcon.none:
      avatarInitials(props.accessibility.label.get("")) else:"")
    if ui.bitmap.isSome:fail("Android avatar requires a bounded encoded image source, not raw BGRX")
    let bytes=if ui.imageSource.isSome:ui.imageSource.get.bytes else:""
    if bytes.len>GalleryImageInputBytes:fail("Android avatar exceeds source budget")
    outcome.u32(uint32(bytes.len))
    outcome.add(bytes)
  if ui.role==UiRole.galleryMenuTrigger:
    if ui.actions.len notin 1..MaxGalleryActions:fail("Android menu requires 1..64 actions")
    let issue=actionReason(ui.actions)
    if issue.len!=0:fail(issue)
    outcome.u32(uint32(ui.actions.len))
    for item in ui.actions:
      outcome.utf8(item.id);outcome.utf8(item.label)
      outcome.u32(if item.disabled:1'u32 else:0'u32)
  if ui.role==UiRole.galleryToastClose:
    let toast=ui.toast.get
    outcome.u64(toast.generation)
    outcome.u32(uint32(toast.milliseconds))
    outcome.utf8(toast.fallback)
  if ui.role==UiRole.galleryTooltip:
    outcome.utf8(ui.tooltip)
  if ui.role==UiRole.galleryTabStrip:
    let issue=choiceReason(ui.navItems,ui.selectedId,true)
    if issue.len!=0:fail(issue)
    outcome.u32(uint32(ui.navItems.len))
    for item in ui.navItems:
      outcome.utf8(item.id);outcome.utf8(item.label);outcome.u32(uint32(item.disabled))
    outcome.utf8(ui.selectedId)
  if layoutCode==55:outcome.u32(uint32(ui.toolbarCount))
  if layoutCode in {58,59}:
    if ui.split.isNone or not ui.split.get.validSplit:fail("invalid Android split wire")
    let split=ui.split.get
    for value in [split.ratio,split.minimum,split.maximum,split.leftMin,split.rightMin]:
      outcome.u32(uint32(value))
  if layoutCode in {60,61}:
    let data=ui.data.get
    validateData(data)
    outcome.u32(uint32(data.columns.len))
    for col in data.columns:
      outcome.utf8(col.id);outcome.utf8(col.label)
      outcome.u32(uint32(col.numeric));outcome.u32(uint32(col.sortable))
    outcome.u32(uint32(data.rows.len))
    var selected=toHashSet(data.selected)
    for r in data.rows:
      outcome.utf8(r.id)
      outcome.u32(uint32(r.disabled));outcome.u32(uint32(r.id in selected))
      for text in r.cells:outcome.utf8(text)
    outcome.u32(uint32(data.selectRows))
    outcome.utf8(data.sort.column)
    outcome.u32(uint32(data.sort.descending))
  if layoutCode==62:
    let data=ui.data.get
    validateData(data)
    var children:Table[string,seq[int]]
    for index,entry in data.tree:children.mgetOrPut(entry.parent,@[]).add(index)
    var visible:seq[tuple[index,depth:int]]
    proc append(parent:string,depth:int) =
      for index in children.getOrDefault(parent):
        visible.add((index,depth))
        if data.tree[index].expanded:append(data.tree[index].id,depth+1)
    append("",0)
    outcome.u32(uint32(visible.len))
    for (index,depth) in visible:
      let entry=data.tree[index]
      let branch=if entry.expanded:2 elif entry.load==TreeLoad.loading:3
        elif entry.load==TreeLoad.failed:4
        elif entry.load==TreeLoad.unloaded or
            (entry.load==TreeLoad.loaded and children.hasKey(entry.id)):1 else:0
      outcome.u32(uint32(index));outcome.u32(uint32(depth));outcome.u32(uint32(branch))
      outcome.utf8(entry.id);outcome.utf8(entry.parent);outcome.utf8(entry.label)
      outcome.u32(uint32(entry.disabled));outcome.u32(uint32(entry.id in data.selected))
  if layoutCode==65:outcome.utf8(ui.messageId)
  if layoutCode==71:outcome.u64(ui.historyGeneration.get)
  if layoutCode in {72,73,74}:
    let doc=ui.document.get
    validateDocumentProps(props.control.value.get(""),doc)
    outcome.u32(uint32(ui.readOnly))
    outcome.u32(uint32(doc.selection.isSome))
    if doc.selection.isSome:
      outcome.u32(uint32(doc.selection.get.first))
      outcome.u32(uint32(doc.selection.get.last))
    outcome.u32(uint32(doc.spans.len))
    for span in doc.spans:
      outcome.u32(uint32(span.first));outcome.u32(uint32(span.last))
      outcome.u32(uint32(ord(span.format)));outcome.utf8(span.target)
  if layoutCode==76:
    let info=ui.carousel.get
    validateCarousel(info)
    outcome.u32(uint32(info.ids.len))
    for id in info.ids:outcome.utf8(id)
    outcome.utf8(info.active)
    for v in [info.playing,info.loop,info.disabled]:outcome.u32(uint32(v))
    outcome.u32(uint32(info.interval))
  if layoutCode==77:
    let b=ui.carouselButton.get
    outcome.u32(uint32(ord(b.action)))
    outcome.utf8(b.target)
  if layoutCode==96:
    let props=op.select.get
    outcome.u32(uint32(props.editable));outcome.u32(uint32(props.open))
  if layoutCode==99:
    let props=op.select.get
    outcome.u32(uint32(props.editable))
    outcome.u32(uint32(props.selectedIndex+1))
    outcome.u32(uint32(props.initialCandidate+1))
    outcome.u32(uint32(props.options.len))
    for i,option in props.options:
      outcome.utf8(option.key);outcome.utf8(option.label);outcome.u32(uint32(option.disabled))
      outcome.u32(uint32(props.stepCandidate(i,-1)+1));outcome.u32(uint32(props.stepCandidate(i,1)+1))
  if layoutCode==94:
    outcome.u32(uint32(["day","active","blocked","active-blocked"].find(ui.calendarDay)))
  if layoutCode==89:
    let typed=ui.slider.get
    for v in [typed.range.minimum,typed.range.maximum,typed.range.step,typed.value]:outcome.u32(uint32(v))
    outcome.u32(uint32(ui.readOnly))
  if layoutCode==91:outcome.u32(uint32(ord(ui.ratingMark)))
  if layoutCode==92:
    let bitmap=ui.bitmap.get
    if bitmap.width!=8 or bitmap.height!=8 or bitmap.pixels.len!=256:fail("invalid Android color pixels")
    for i in countup(0,252,4):
      outcome.u32(0xff000000'u32 or (uint32(ord(bitmap.pixels[i+2])) shl 16) or
        (uint32(ord(bitmap.pixels[i+1])) shl 8) or uint32(ord(bitmap.pixels[i])))
  if layoutCode==87:outcome.u32(uint32(ui.readOnly))
  if layoutCode==79:
    let meta=ui.workspace.get
    outcome.u32(uint32(ord(meta.layout.kind)))
    outcome.u32(uint32(meta.disabled))
    outcome.u32(uint32(meta.panels.len))
    for panel in meta.panels:
      outcome.utf8(panel.id)
      outcome.u32(uint32(panel.locked))
      outcome.u32(uint32(meta.layout.workspaceVisible(panel.id)))
    var splits:seq[int]
    for i,node in meta.layout.dock:
      if node.kind!=DockKind.group:splits.add(i)
    outcome.u32(uint32(splits.len))
    for i in splits:
      outcome.u32(uint32(i));outcome.u32(uint32(ord(meta.layout.dock[i].kind)))
  if layoutCode in {80,81,82,85}:outcome.utf8(ui.workspacePiece.get.id)
  if layoutCode==83:outcome.u32(uint32(ui.workspacePiece.get.split))
  if layoutCode==78:
    if op.canvas.isNone or op.canvas.get.isNil:fail("missing Gallery chart frame")
    let frame=op.canvas.get
    let design=frame.viewBox.get
    proc argb(c:Color):uint32 =
      for component in [c.a,c.r,c.g,c.b]:result=(result shl 8) or uint32(component*255.0+0.5)
    template point(p:Vec2) =
      outcome.number(p.x);outcome.number(p.y)
    point(design)
    outcome.u32(argb(frame.background))
    if frame.commandCount>4096:fail("Gallery chart command budget")
    outcome.u32(uint32(frame.commandCount))
    for item in frame.commands:
      outcome.u32(uint32(ord(item.kind)))
      let ink=item.paint
      for brush in [ink.fill,ink.stroke]:
        outcome.u32(uint32(brush.isSome))
        if brush.isSome:outcome.u32(argb(brush.get))
      outcome.number(ink.strokeWidth)
      case item.kind
      of DrawKind.rectangle:
        point(item.position);point(item.size);outcome.number(item.radius)
      of DrawKind.circle:
        point(item.center);outcome.number(item.radius)
      of DrawKind.line:
        point(item.start);point(item.finish)
      of DrawKind.path:
        let path=item.path
        var steps:seq[PathSegment]
        for step in path.segments:steps.add(step)
        outcome.u32(uint32(steps.len))
        for step in steps:
          outcome.u32(uint32(ord(step.kind)))
          case step.kind
          of PathSegmentKind.moveTo,PathSegmentKind.lineTo:point(step.first)
          of PathSegmentKind.closePath:discard
          else:fail("Gallery chart only supports its shared polyline paths")
      of DrawKind.text:
        point(item.position);outcome.number(item.fontSize);outcome.utf8(item.text)
      else:fail("Gallery chart cannot contain arbitrary Canvas commands")

proc encodePlane(frame: AndroidFrame): string =
  if frame.ops.len > MaxNodes * 4 + 64 or frame.boxes.len > MaxNodes:
    fail("Android frame operation budget exceeded")
  if frame.withP2 and not frame.withGallery:fail("P2 requires Gallery frames")
  let sizes=frame.withFontSize or frame.withFontWeight or frame.withGallery
  let multiline=frame.withMultiline or sizes
  let navigation=frame.withNavigation or multiline
  for op in frame.ops:
    if not frame.withGallery and (op.props.standardUi.isSome or op.props.control.checkState.isSome):
      fail("Android standard roles require negotiated Gallery frames")
    op.checkAndroidFonts(sizes,frame.withFontWeight)
    if op.props.control.multiline.get(false) and (not multiline or op.nodeKind!=NodeKind.input):
      fail("Android multiline requires a LAV6 input")
    if not navigation and (op.nodeKind==NodeKind.navigation or
        op.navigation.isSome or op.props.control.hasBack):
      fail("Android navigation requires LAV5")
    if navigation:
      if (op.nodeKind==NodeKind.navigation)!=op.navigation.isSome or
          (op.props.control.hasBack and op.nodeKind!=NodeKind.navigation):
        fail("Android navigation metadata does not match its kind")
      if op.navigation.isSome:
        let reason=op.navigation.get.invalidReason(MaxNodes)
        if reason.len!=0:fail(reason)
  if frame.withActions and (not frame.withGallery or not frame.withP2):
    fail("Android actions require the Gallery P2 base")
  let lists=frame.withLists or navigation
  if not lists:
    if frame.listProjections.len!=0:fail("Android list projection requires LAV4")
    for op in frame.ops:
      if op.list.isSome or op.row.isSome:fail("Android typed list metadata requires LAV4")
  let controls=frame.withControls or lists
  var editors=frame.editorWrites.len>0 or controls
  for op in frame.ops:
    if op.nodeKind==input: editors=true
  if frame.message.handle!=NoHandle and not frame.withActions:fail("MessageScroller requires ABI15/16")
  result.u32(if frame.message.handle!=NoHandle:(if frame.withFontWeight:0x4956414c'u32 else:0x4856414c'u32)
    elif frame.withActions and frame.withFontWeight:0x4756414c'u32 elif frame.withActions:0x4656414c'u32 elif frame.withP2 and frame.withFontWeight:0x4356414c'u32 elif frame.withP2:0x4256414c'u32 elif frame.withGallery and frame.withFontWeight:0x4156414c'u32 elif frame.withGallery:0x3956414c'u32 elif frame.withFontWeight: 0x3856414c'u32 elif sizes: 0x3756414c'u32 elif multiline: 0x3656414c'u32 elif navigation: 0x3556414c'u32 elif lists: 0x3456414c'u32 elif controls: 0x3356414c'u32
    elif editors: 0x3256414c'u32 else: 0x3156414c'u32)
  result.u64(frame.session); result.u64(frame.mount); result.u64(frame.revision)
  result.u32(uint32(frame.ops.len)); result.u32(uint32(frame.boxes.len))
  for op in frame.ops:
    result.u32(uint32(ord(op.kind)))
    result.u64(op.handle.raw); result.u64(op.parent.raw)
    result.u32(uint32(op.index)); result.u32(uint32(ord(op.nodeKind)))
    result.u32(if op.props.control.enabled.get(true): 1 else: 0)
    result.u32(if op.props.control.hasClick: 1 else: 0)
    result.utf8(op.nodeId)
    result.utf8(op.props.control.label.get(op.props.accessibility.label.get("")))
    if editors:
      result.utf8(op.props.control.value.get(""))
      result.utf8(op.props.control.placeholder.get(""))
    if controls:
      result.u32(if op.props.control.checked.get(false): 1 else: 0)
      result.number(op.props.control.progress.get(0.0))
    if lists:
      result.u32(if op.list.isSome:1 else:0)
      if op.list.isSome:
        let meta=op.list.get
        let reason=meta.invalidReason(MaxListItems)
        if reason.len!=0:fail(reason)
        result.u64(meta.sourceGeneration)
        result.u32(uint32(meta.itemCount));result.u32(uint32(ord(meta.heightMode)))
        result.number(meta.rowHeight);result.number(meta.estimate)
        result.u32(uint32(meta.overscan))
      result.u32(if op.row.isSome:1 else:0)
      if op.row.isSome:
        let row=op.row.get
        result.u64(row.listHandle.raw);result.u64(row.sourceGeneration)
        result.u32(uint32(row.itemIndex));result.utf8(row.itemKey)
    if navigation:
      result.u32(if op.props.control.hasBack:1 else:0)
      result.u32(if op.navigation.isSome:1 else:0)
      if op.navigation.isSome:
        let nav=op.navigation.get
        result.u64(nav.routerId);result.u64(nav.historyRevision)
        result.u64(nav.currentEntryId);result.u64(nav.previousEntryId)
        result.u32(uint32(nav.depth));result.u64(1) # Native binding in this mount.
    if multiline and op.nodeKind==NodeKind.input and op.kind in {opCreate,opUpdate}:
      result.u32(uint32(op.props.control.multiline.get(false)))
    if sizes and op.nodeKind in {NodeKind.text,button,input} and op.kind in {opCreate,opUpdate}:
      result.number(op.props.decoration.fontSize.get(0.0))
      if frame.withFontWeight:
        let weight=op.props.decoration.weight
        result.u32(if weight.isSome: [400'u32,500,600,700][ord(weight.get)] else: 0'u32)
    if frame.withGallery and op.kind in {opCreate,opUpdate}:result.galleryRecord(op,frame.withP2,frame.withActions)
    if result.len > MaxAndroidWireBytes: fail("Android wire budget exceeded")
  for box in frame.boxes:
    result.u64(box.handle.raw)
    for value in [box.rect.x,box.rect.y,box.rect.width,box.rect.height,
        box.clip.x,box.clip.y,box.clip.width,box.clip.height]: result.number(value)
  if editors:
    if frame.editorWrites.len>MaxNodes: fail("Android editor write budget exceeded")
    result.u32(uint32(frame.editorWrites.len))
    for write in frame.editorWrites:
      if write.effects.len>3: fail("Android editor effect budget exceeded")
      result.u64(write.handle.raw); result.u64(write.binding)
      result.u32(uint32(write.effects.len))
      for effect in write.effects:
        result.u32(uint32(ord(effect.kind)))
        result.utf8(effect.value.text)
        if effect.value.checkState.isSome and not frame.withGallery:fail("tri-state effect requires Gallery")
        result.u32(if effect.value.checkState.isSome:uint32(2+ord(effect.value.checkState.get))
          elif effect.value.checked:1 else:0)
        result.u32(uint32(effect.selection.anchor)); result.u32(uint32(effect.selection.caret))
        result.u32(if effect.force: 1 else: 0)
      if result.len>MaxAndroidWireBytes: fail("Android wire budget exceeded")
  if lists:
    if frame.listProjections.len>MaxNodes:fail("Android list projection budget exceeded")
    result.u32(uint32(frame.listProjections.len))
    for projection in frame.listProjections:
      if projection.geometry==nil or projection.protected.len>MaxNodes:
        fail("Android list projection is invalid")
      result.u64(projection.handle.raw);result.u64(projection.metadata.sourceGeneration)
      result.u64(projection.token)
      result.number(projection.geometry.offset);result.number(projection.geometry.total)
      result.number(projection.viewport.height)
      result.u32(uint32(projection.geometry.first));result.u32(uint32(projection.geometry.finish))
      result.u32(uint32(projection.protected.len))
      for index in projection.protected:result.u32(uint32(index))
      if result.len>MaxAndroidWireBytes:fail("Android wire budget exceeded")
  if frame.withGallery:
    let p=(if frame.theme==systemTheme:galleryLight else:frame.theme).palette
    for rgb in [p.canvas,p.surface,p.ink,p.muted,p.accent,p.onAccent,p.danger,p.line,p.panel,p.accentSoft]:
      result.u32(0xff000000'u32 or rgb)
    result.u32(uint32(frame.fields.len))
    for h,link in frame.fields:
      result.u64(h.raw);result.u64(link.label.raw);result.u32(uint32(link.invalid));result.utf8(link.help)
      if result.len>MaxAndroidWireBytes:fail("Android field help exceeds frame budget")
  if frame.message.handle!=NoHandle:
    result.u64(frame.message.handle.raw)
    result.number(frame.message.offset)
    result.u32(uint32(frame.message.unread))
  if result.len > MaxAndroidWireBytes: fail("Android wire budget exceeded")

proc encodeVisualFrame(frame: AndroidFrame): string =
  ## ABI17/18 visual increment: accepted identity and animated scalars only.
  ## Every other payload family must be absent so mixed updates cannot use it.
  if not frame.withGallery or not frame.withP2 or frame.dialog != nil or
      frame.popover != nil or frame.boxes.len != 0 or frame.editorWrites.len != 0 or
      frame.listProjections.len != 0 or frame.fields.len != 0 or
      frame.message.handle != NoHandle or frame.ops.len notin 1..MaxNodes:
    fail("invalid Android visual increment frame")
  result.u32(0x4a56414c'u32) # LAVJ
  result.u64(frame.session); result.u64(frame.mount); result.u64(frame.revision)
  result.u32(uint32(frame.ops.len))
  for op in frame.ops:
    if op.kind != opUpdate or op.props.standardUi.isNone:
      fail("Android visual increment requires standard update ops")
    let ui=op.props.standardUi.get
    var sample:int
    case ui.role
    of UiRole.skeleton:
      if ui.opacityPermille.isNone: fail("Android skeleton opacity is missing")
      sample=ui.opacityPermille.get
      if sample<500 or sample>1000: fail("Android skeleton opacity must be 500..1000")
    of UiRole.spinner, UiRole.galleryIndeterminateProgress:
      if ui.angleDegrees.isNone: fail("Android spinner angle is missing")
      sample=ui.angleDegrees.get
      if sample<0 or sample>360: fail("Android spinner angle must be 0..360")
    else:
      fail("Android visual increment role is not animated")
    result.u64(op.handle.raw)
    result.u32(uint32(sample))
  if result.len > MaxAndroidWireBytes: fail("Android wire budget exceeded")

proc encodeAndroidFrame*(frame: AndroidFrame): string =
  if frame.visual: return encodeVisualFrame(frame)
  let page=encodePlane(frame)
  if frame.popover!=nil:
    let pop=frame.popover
    if not frame.withActions or frame.dialog!=nil or pop.root==NoHandle or pop.trigger==NoHandle:
      fail("invalid Android Popover envelope")
    var detail=""
    if pop.body!=nil:
      let body=pop.body[]
      if not body.withActions or body.withFontWeight!=frame.withFontWeight or body.session!=frame.session or
          body.mount!=frame.mount or body.revision!=frame.revision:
        fail("Android Popover planes must share the private ABI and accepted identity")
      detail=encodePlane(body)
    if page.len+detail.len+44>MaxAndroidWireBytes:fail("Android Popover frame exceeds wire budget")
    result="LAPO"
    result.u32(uint32(page.len));result.u32(uint32(detail.len))
    result.u64(pop.root.raw);result.u64(pop.trigger.raw)
    result.number(pop.x);result.number(pop.y)
    result.add(page);result.add(detail)
    return
  if frame.dialog==nil:return page
  let modal=frame.dialog[]
  if not frame.withActions or not modal.withActions or modal.dialog!=nil or
      frame.withFontWeight!=modal.withFontWeight or frame.session!=modal.session or
      frame.mount!=modal.mount or frame.revision!=modal.revision:
    fail("Android Dialog planes must share the private ABI and accepted identity")
  let detail=encodePlane(modal)
  if page.len+detail.len+16>MaxAndroidWireBytes:fail("Android Dialog frame exceeds wire budget")
  result="LADM"
  result.u32(uint32(page.len))
  result.u32(uint32(detail.len))
  # Bit 0 is the original Dialog X flag; bit 1 opts into the right-edge Sheet.
  result.u32(uint32(frame.dialogClosable) or (uint32(frame.dialogDockRight) shl 1))
  result.add(page)
  result.add(detail)

proc encodeNegotiatedAndroidMeasure*(entity: MountedEntity,withControls=false,withLists=false,withNavigation=false,withMultiline=false,withFontSize=false,withFontWeight:bool): string =
  encodeAndroidFrame(AndroidFrame(withFontWeight:withFontWeight,withFontSize:withFontSize,withMultiline:withMultiline,withControls:withControls,withLists:withLists,withNavigation:withNavigation,
    ops: @[UpdateOp(kind:opCreate,handle:entity.handle,parent:entity.parent,
      index:entity.index,nodeId:entity.nodeId,nodeKind:entity.kind,props:entity.props,
      list:entity.list,row:entity.row,navigation:entity.navigation)]))

proc encodeAndroidMeasure*(entity: MountedEntity,withControls=false,withLists=false,withNavigation=false,withMultiline=false,withFontSize=false): string =
  encodeNegotiatedAndroidMeasure(entity,withControls,withLists,withNavigation,withMultiline,withFontSize,false)
