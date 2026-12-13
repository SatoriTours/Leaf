## Backend-neutral style syntax validation and typed property conversion.
##
## This module owns the backend-neutral public style vocabulary. It
## parses string `Styles` tables once, into typed values
## that every backend can consume without re-parsing arbitrary strings. It
## contains no platform capability decisions: whether a given decoration can be
## honoured is declared separately by each backend.
import std/[tables, strutils, math, options, base64, json, jsonutils]
import ./core
import ./overlay_protocol
import ./ui_contract
export ui_contract

const MaxStyleNumber* = 1_000_000.0

type
  DimensionKind* = enum
    dkAuto, dkFixed, dkFill

  Dimension* = object
    ## `full` becomes `dkFill` (remaining space inside the parent), never an
    ## infinite extent. `value` is only meaningful for `dkFixed`; it is 0 for
    ## auto/fill so callers can still read a finite number.
    kind*: DimensionKind
    value*: float64

  Align* = enum
    alignStart, alignEnd, alignCenter, alignStretch

  Justify* = enum
    justifyStart, justifyEnd, justifyCenter, justifyBetween, justifyAround, justifyEvenly

  Overflow* = enum
    overflowScroll, overflowHidden, overflowVisible

  FontWeight* = enum
    weightNormal, weightMedium, weightSemibold, weightBold

  Rgba* = object
    r*, g*, b*, a*: uint8

  LayoutProps* = object
    width*, height*: Option[Dimension]
    gap*, padding*, paddingX*, paddingY*: Option[float64]
    flexGrow*, flexShrink*: Option[float64]
    minWidth*, minHeight*, maxWidth*, maxHeight*: Option[float64]
    align*: Option[Align]
    justify*: Option[Justify]
    overflow*: Option[Overflow]

  DecorationProps* = object
    color*, background*, borderColor*: Option[Rgba]
    radius*, borderWidth*, opacity*, fontSize*: Option[float64]
    weight*: Option[FontWeight]

  ControlVariant* = enum
    variantDefault, variantPrimary, variantDanger, variantSuccess, variantWarning,
    variantInfo, variantOutline, variantGhost, variantSecondary, variantSelected

  ButtonIcon* {.pure.} = enum
    ## Ordinals 0..12 stay frozen; new desktop icons append after chevronRight.
    none, notebook, star, archive, plus, dot, restore, close, person, minus,
    chevronDown, info, chevronRight,
    search, settings, trash, edit, save, check, filter, sort, refresh,
    folder, file, sun, moon, copy, download, upload, share, link, lock,
    eye, bell, calendar, clock, home, menu, moreHorizontal,
    chevronUp, chevronLeft, arrowLeft, arrowRight,
    alertTriangle, checkCircle, xCircle, helpCircle,
    tag, bookmark, sidebar, externalLink, leaf

  ReadingRole* {.pure.} = enum
    none, title, heading, paragraph, listItem, quote, messageBody, messageCaption

  ControlProps* = object
    label*: Option[string]
    value*: Option[string]
    placeholder*: Option[string]
    enabled*: Option[bool]
    checked*: Option[bool]
    checkState*: Option[CheckState]
    progress*: Option[float64]
    radioValue*: Option[string]
      ## Declared option value of one radio item, or the accepted value of a
      ## radio group. Absent for every other control.
    variant*: Option[ControlVariant]
    buttonIcon*: ButtonIcon
    buttonLeading*, singleLine*: bool
    readingRole*: ReadingRole
    resetToken*: Option[uint64]
    multiline*: Option[bool]
    hasClick*, hasChange*, hasSubmit*, hasBack*: bool

  AccessibilityProps* = object
    label*, hint*, value*: Option[string]
    enabled*: Option[bool]

  NormalizedProps* = object
    ## Typed, backend-neutral description of one node. Absent `Option` fields
    ## mean "not specified", which stays distinct from an explicit zero; a
    ## removed property therefore restores the platform default.
    layout*: LayoutProps
    decoration*: DecorationProps
    control*: ControlProps
    accessibility*: AccessibilityProps
    standardUi*: Option[StandardUiProps]

proc effectivePaddingX*(layout: LayoutProps, fallback = 0.0): float64 =
  ## Horizontal padding: explicit `px` overrides `padding`; absent falls back.
  layout.paddingX.get(layout.padding.get(fallback))

proc effectivePaddingY*(layout: LayoutProps, fallback = 0.0): float64 =
  ## Vertical padding: explicit `py` overrides `padding`; absent falls back.
  layout.paddingY.get(layout.padding.get(fallback))

proc styleNumber(key, value: string): float64 =
  try:
    result = parseFloat(value)
  except ValueError:
    fail("invalid style number for " & key & ": " & value)
  if classify(result) in {fcNan, fcInf, fcNegInf} or result < 0 or
      result > MaxStyleNumber:
    fail("style number out of bounds for " & key & ": " & value)
  if key == "opacity" and result > 1:
    fail("opacity must be between 0 and 1: " & value)

proc styleDimension(value: string): Dimension =
  if value == "full":
    return Dimension(kind: dkFill)
  if value == "auto":
    return Dimension(kind: dkAuto)
  try:
    let number = parseFloat(value)
    if classify(number) in {fcNan, fcInf, fcNegInf} or number < 0 or
        number > MaxStyleNumber:
      fail("dimension out of bounds: " & value)
    result = Dimension(kind: dkFixed, value: number)
  except ValueError:
    fail("invalid dimension: " & value)

proc styleColor(value: string): Rgba =
  if value.len notin [4, 7, 9] or value[0] != '#':
    fail("invalid style color: " & value)
  for c in value[1..^1]:
    if c notin HexDigits: fail("invalid style color: " & value)
  proc byteAt(text: string, index: int): uint8 =
    uint8(parseHexInt(text[index..index]))
  case value.len
  of 4:
    result = Rgba(r: byteAt(value, 1) * 17, g: byteAt(value, 2) * 17,
      b: byteAt(value, 3) * 17, a: 255)
  of 7:
    result = Rgba(r: byteAt(value, 1) * 16 + byteAt(value, 2),
      g: byteAt(value, 3) * 16 + byteAt(value, 4),
      b: byteAt(value, 5) * 16 + byteAt(value, 6), a: 255)
  of 9:
    result = Rgba(r: byteAt(value, 1) * 16 + byteAt(value, 2),
      g: byteAt(value, 3) * 16 + byteAt(value, 4),
      b: byteAt(value, 5) * 16 + byteAt(value, 6),
      a: byteAt(value, 7) * 16 + byteAt(value, 8))
  else:
    fail("invalid style color: " & value)

proc styleAlign(value: string): Align =
  case value
  of "start": alignStart
  of "end": alignEnd
  of "center": alignCenter
  of "stretch": alignStretch
  else: fail("invalid alignment: " & value)

proc styleJustify(value: string): Justify =
  case value
  of "start": justifyStart
  of "end": justifyEnd
  of "center": justifyCenter
  of "between": justifyBetween
  of "around": justifyAround
  of "evenly": justifyEvenly
  else: fail("invalid justification: " & value)

proc styleOverflow(value: string): Overflow =
  case value
  of "scroll": overflowScroll
  of "hidden": overflowHidden
  of "visible": overflowVisible
  else: fail("invalid overflow: " & value)

proc styleWeight(value: string): FontWeight =
  case value
  of "normal": weightNormal
  of "medium": weightMedium
  of "semibold": weightSemibold
  of "bold": weightBold
  else: fail("invalid font weight: " & value)

proc styleVariant(value: string): ControlVariant =
  case value
  of "default": variantDefault
  of "primary": variantPrimary
  of "danger": variantDanger
  of "success": variantSuccess
  of "warning": variantWarning
  of "info": variantInfo
  of "outline": variantOutline
  of "ghost": variantGhost
  of "selected": variantSelected
  of "secondary": variantSecondary
  else: fail("invalid control variant: " & value)

proc styleChecked(value: string): bool =
  case value
  of "true": true
  of "false": false
  else: fail("checked must be true or false: " & value)

proc styleProgress(value: string): float64 =
  try:
    result = parseFloat(value)
  except ValueError:
    fail("invalid progress value: " & value)
  if classify(result) in {fcNan, fcInf, fcNegInf} or result < 0 or result > 100:
    fail("progress must be finite and between 0 and 100: " & value)

proc validateStyleSyntax*(styles: Styles) =
  ## Reject unknown style keys and out-of-range values. This is the single
  ## source of truth for the legacy vocabulary; platform bridges reuse it.
  for key, value in styles:
    case key
    of "gap", "padding", "px", "py", "min_width", "min_height", "max_width", "max_height",
       "font_size", "border_width", "radius", "flex_grow", "flex_shrink", "opacity":
      discard styleNumber(key, value)
    of "width", "height":
      discard styleDimension(value)
    of "color", "background", "border_color":
      discard styleColor(value)
    of "align":
      discard styleAlign(value)
    of "justify":
      discard styleJustify(value)
    of "weight":
      discard styleWeight(value)
    of "overflow":
      discard styleOverflow(value)
    else:
      fail("unknown style: " & key)

proc layoutFromStyles(styles: Styles): LayoutProps =
  if "width" in styles: result.width = some(styleDimension(styles["width"]))
  if "height" in styles: result.height = some(styleDimension(styles["height"]))
  if "gap" in styles: result.gap = some(styleNumber("gap", styles["gap"]))
  if "padding" in styles: result.padding = some(styleNumber("padding", styles["padding"]))
  if "px" in styles: result.paddingX = some(styleNumber("px", styles["px"]))
  if "py" in styles: result.paddingY = some(styleNumber("py", styles["py"]))
  if "flex_grow" in styles:
    result.flexGrow = some(styleNumber("flex_grow", styles["flex_grow"]))
  if "flex_shrink" in styles:
    result.flexShrink = some(styleNumber("flex_shrink", styles["flex_shrink"]))
  if "min_width" in styles:
    result.minWidth = some(styleNumber("min_width", styles["min_width"]))
  if "min_height" in styles:
    result.minHeight = some(styleNumber("min_height", styles["min_height"]))
  if "max_width" in styles:
    result.maxWidth = some(styleNumber("max_width", styles["max_width"]))
  if "max_height" in styles:
    result.maxHeight = some(styleNumber("max_height", styles["max_height"]))
  if "align" in styles: result.align = some(styleAlign(styles["align"]))
  if "justify" in styles: result.justify = some(styleJustify(styles["justify"]))
  if "overflow" in styles: result.overflow = some(styleOverflow(styles["overflow"]))

proc decorationFromStyles(styles: Styles): DecorationProps =
  if "color" in styles: result.color = some(styleColor(styles["color"]))
  if "background" in styles: result.background = some(styleColor(styles["background"]))
  if "border_color" in styles:
    result.borderColor = some(styleColor(styles["border_color"]))
  if "radius" in styles: result.radius = some(styleNumber("radius", styles["radius"]))
  if "border_width" in styles:
    result.borderWidth = some(styleNumber("border_width", styles["border_width"]))
  if "opacity" in styles: result.opacity = some(styleNumber("opacity", styles["opacity"]))
  if "font_size" in styles:
    result.fontSize = some(styleNumber("font_size", styles["font_size"]))
  if "weight" in styles: result.weight = some(styleWeight(styles["weight"]))

proc attributeAllowed(kind: NodeKind, name: string): bool =
  if name in ["ui_role", "ui_variant", "ui_size", "ui_invalid", "ui_loading", "ui_color_mode", "ui_opacity", "ui_angle", "ui_bitmap", "ui_image_fit", "ui_slider", "ui_edit_keys", "ui_calendar_day", "ui_read_only", "ui_rating_mark", "ui_actions", "ui_tooltip", "ui_toast", "ui_nav_items", "ui_nav_selected", "ui_split", "ui_toolbar_count", "ui_gallery_scrollable", "ui_data", "ui_virtual_jump", "ui_message_id", "ui_message_tail", "ui_history_generation", "ui_document", "ui_chart", "ui_carousel", "ui_carousel_button", "ui_workspace", "ui_workspace_piece", "ui_workspace_ratio", "ui_speech", "ui_speech_action", "ui_offline_speech_action"]: return true
  if name.startsWith("ui_media_"):
    for i in 0..<GalleryMediaChunks:
      if name==mediaKey(i):return true
    return false
  case kind
  of NodeKind.button: name in ["variant", "button_icon", "button_leading"]
  of NodeKind.text: name in ["variant", "single_line", "reading_role", "button_icon"]
  of NodeKind.tag: name == "variant"
  of NodeKind.row: name in ["variant","radio_value"]
  of NodeKind.column: name in ["variant", "radio_value"]
  of NodeKind.checkbox: name in ["checked", "radio_value", "check_state", "button_icon"]
  of NodeKind.toggle: name == "checked"
  of NodeKind.progress: name == "value"
  of NodeKind.input: name in ["input_reset_token", "variant", "multiline"]
  else: false

proc parseResetToken(value: string): uint64 =
  ## Reset tokens are unsigned decimal integers in 0..high(uint64). The raw
  ## attribute grammar is checked digit by digit: `parseBiggestUInt` alone
  ## would also accept `+1`, `1_0` or `1_`, which are not valid decimal text.
  ## They are deliberately not parsed through the float style path either.
  if value.len == 0: fail("invalid input reset token: " & value)
  for c in value:
    if c notin {'0'..'9'}: fail("invalid input reset token: " & value)
  try:
    result = uint64(parseBiggestUInt(value))
  except ValueError:
    fail("invalid input reset token: " & value)

proc controlFrom(node: Node): ControlProps =
  for name, value in node.attributes:
    if not attributeAllowed(node.kind, name):
      fail("attribute " & name & " does not apply to " & node.kind.kindName)
  result.hasClick = node.handler(click) != nil
  result.hasChange = node.handler(change) != nil
  result.hasSubmit = node.handler(submit) != nil
  result.hasBack = node.handler(back) != nil
  if "button_icon" in node.attributes:
    try: result.buttonIcon = parseEnum[ButtonIcon](node.attributes["button_icon"])
    except ValueError: fail("invalid button icon: " & node.attributes["button_icon"])
  case node.kind
  of NodeKind.button:
    result.label = some(node.text)
    result.enabled = some(not node.disabled)
    if "variant" in node.attributes:
      result.variant = some(styleVariant(node.attributes["variant"]))
    if "button_leading" in node.attributes:
      result.buttonLeading = styleChecked(node.attributes["button_leading"])
  of NodeKind.tag:
    result.label = some(node.text)
    if "variant" in node.attributes:
      result.variant = some(styleVariant(node.attributes["variant"]))
  of NodeKind.text, NodeKind.column, NodeKind.row:
    if "single_line" in node.attributes:
      result.singleLine = styleChecked(node.attributes["single_line"])
    if "reading_role" in node.attributes:
      try: result.readingRole = parseEnum[ReadingRole](node.attributes["reading_role"])
      except ValueError: fail("invalid reading role: " & node.attributes["reading_role"])
      if result.singleLine and result.readingRole != ReadingRole.none:
        fail("reading text cannot be single-line")
    if "variant" in node.attributes:
      result.variant = some(styleVariant(node.attributes["variant"]))
    if "radio_value" in node.attributes:
      result.radioValue = some(node.attributes["radio_value"])
  of NodeKind.input:
    result.value = some(node.text)
    if "multiline" in node.attributes:
      result.multiline = some(styleChecked(node.attributes["multiline"]))
    if "variant" in node.attributes:
      result.variant = some(styleVariant(node.attributes["variant"]))
    if node.placeholder.len > 0: result.placeholder = some(node.placeholder)
    result.enabled = some(not node.disabled)
    if "input_reset_token" in node.attributes:
      result.resetToken = some(parseResetToken(node.attributes["input_reset_token"]))
  of NodeKind.checkbox, NodeKind.toggle:
    result.label = some(node.text)
    result.enabled = some(not node.disabled)
    if "checked" in node.attributes:
      result.checked = some(styleChecked(node.attributes["checked"]))
    if "check_state" in node.attributes:
      if "checked" in node.attributes or node.attributes.getOrDefault("ui_role") != "checkbox":
        fail("tri-state requires a typed checkbox without a Boolean checked attribute")
      try: result.checkState = some(parseEnum[CheckState](node.attributes["check_state"]))
      except ValueError: fail("invalid tri-state checkbox value")
    if "radio_value" in node.attributes:
      result.radioValue = some(node.attributes["radio_value"])
  of NodeKind.progress:
    if "value" in node.attributes:
      result.progress = some(styleProgress(node.attributes["value"]))
  else:
    discard

proc accessibilityFrom(node: Node, control: ControlProps): AccessibilityProps =
  result.label = control.label
  result.hint = control.placeholder
  result.enabled = control.enabled
  case node.kind
  of NodeKind.input:
    result.value = control.value
  of NodeKind.checkbox, NodeKind.toggle:
    if control.checkState.isSome:
      result.value = some($control.checkState.get)
    elif control.checked.isSome:
      result.value = some(if control.checked.get: "true" else: "false")
  of NodeKind.progress:
    if control.progress.isSome:
      result.value = some($control.progress.get)
  of NodeKind.text, NodeKind.canvasHost:
    result.label = some(node.text)
  else:
    discard

proc standardUiFrom(node: Node): Option[StandardUiProps] =
  var present, hasMedia:bool
  for key in node.attributes.keys:
    if key.startsWith("ui_"): present = true
    if key.startsWith("ui_media_"): hasMedia = true
  if not present: return
  if "ui_role" notin node.attributes: fail("standard UI metadata requires ui_role")
  if "variant" in node.attributes: fail("standard UI cannot mix legacy variant metadata")
  var props: StandardUiProps
  try:
    props.role = parseEnum[UiRole](node.attributes["ui_role"])
    props.variant = parseEnum[UiVariant](node.attributes.getOrDefault("ui_variant", "default"))
    props.size = parseEnum[UiSize](node.attributes.getOrDefault("ui_size", "normal"))
  except ValueError: fail("invalid standard UI role, variant or size")
  props.invalid = styleChecked(node.attributes.getOrDefault("ui_invalid", "false"))
  props.loading = styleChecked(node.attributes.getOrDefault("ui_loading", "false"))
  if "ui_chart" in node.attributes or props.role==UiRole.galleryChartCanvas:
    let raw=node.attributes.getOrDefault("ui_chart")
    if props.role!=UiRole.galleryChartCanvas or raw.len notin 1..(160*1024):
      fail("invalid chart metadata")
    try:
      let chart=parseJson(raw).jsonTo(ChartData)
      validateChart(chart)
      props.chart=some(chart)
    except CatchableError:fail("invalid chart model")
  if "ui_carousel" in node.attributes or props.role==UiRole.galleryCarousel:
    let raw=node.attributes.getOrDefault("ui_carousel")
    if props.role!=UiRole.galleryCarousel or raw.len notin 1..8192:fail("invalid carousel metadata")
    try:
      let carousel=parseJson(raw).jsonTo(CarouselInfo)
      validateCarousel(carousel)
      props.carousel=some(carousel)
    except CatchableError:fail("invalid carousel model")
  if "ui_carousel_button" in node.attributes:
    let raw=node.attributes["ui_carousel_button"]
    if props.role!=UiRole.button or raw.len notin 1..1024:fail("invalid carousel button metadata")
    try:
      let action=parseJson(raw).jsonTo(CarouselButton)
      if action.action==CarouselAction.tick or
          (action.action==CarouselAction.choose and not readable(action.target,128)) or
          (action.action!=CarouselAction.choose and action.target!=""):
        fail("carousel button requires a valid manual action")
      props.carouselButton=some(action)
    except CatchableError:fail("invalid carousel action")
  if "ui_workspace" in node.attributes or props.role==UiRole.galleryWorkspace:
    let raw=node.attributes.getOrDefault("ui_workspace")
    if props.role!=UiRole.galleryWorkspace or raw.len notin 1..10240:fail("invalid workspace metadata")
    try:
      let doc=parseJson(raw)
      if doc.kind!=JArray or doc.len!=3 or doc[0].kind!=JString or
          doc[1].kind!=JArray or doc[1].len>MaxWorkspacePanels or doc[2].kind!=JBool:
        fail("invalid workspace schema")
      let panels=doc[1].jsonTo(seq[PanelSpec])
      let model=decodeWorkspace(doc[0].getStr,panels)
      props.workspace=some(WorkspaceMeta(layout:model,panels:panels,disabled:doc[2].getBool))
    except CatchableError:fail("invalid workspace layout")
  if "ui_workspace_piece" in node.attributes:
    let raw=node.attributes["ui_workspace_piece"]
    if raw.len notin 1..256:fail("invalid workspace piece")
    try:
      let piece=parseJson(raw).jsonTo(WorkspacePiece)
      let expected=case piece.part
        of WorkspacePart.body:UiRole.galleryWorkspacePanel
        of WorkspacePart.tab,WorkspacePart.stretch:UiRole.button
        of WorkspacePart.commands:UiRole.galleryMenuTrigger
        of WorkspacePart.divider:UiRole.galleryWorkspaceDivider
        of WorkspacePart.status:UiRole.galleryWorkspaceStatus
      if props.role!=expected or not piece.validPiece:fail("invalid workspace piece role")
      props.workspacePiece=some(piece)
    except CatchableError:fail("invalid workspace piece")
  if props.role in {UiRole.galleryWorkspacePanel,UiRole.galleryWorkspaceDivider,UiRole.galleryWorkspaceStatus} and
      props.workspacePiece.isNone:fail("missing workspace piece")
  if props.role==UiRole.galleryWorkspaceDivider:
    try:props.workspaceRatio=parseInt(node.attributes.getOrDefault("ui_workspace_ratio"))
    except ValueError:fail("invalid workspace divider ratio")
    if props.workspaceRatio notin MinDockRatio..MaxDockRatio:fail("invalid workspace divider ratio")
  elif "ui_workspace_ratio" in node.attributes:fail("orphan workspace divider ratio")
  if "ui_speech" in node.attributes or props.role==UiRole.gallerySpeech:
    let raw=node.attributes.getOrDefault("ui_speech")
    if props.role!=UiRole.gallerySpeech or raw.len notin 1..512:
      fail("invalid Speech configuration")
    try:
      let config=parseJson(raw).jsonTo(SpeechConfig)
      if not config.validSpeechConfig:fail("invalid Desktop Speech engine pin")
      props.speech=some(config)
    except CatchableError:fail("invalid Speech configuration")
  if "ui_speech_action" in node.attributes:
    if props.role!=UiRole.button or node.handler(click)!=nil:
      fail("Speech action belongs to its native command button")
    try:props.speechAction=some(parseEnum[SpeechAction](node.attributes["ui_speech_action"]))
    except ValueError:fail("invalid Speech action")
  if "ui_offline_speech_action" in node.attributes:
    if props.role!=UiRole.button or node.handler(click)!=nil:
      fail("Offline Speech action belongs to its native command button")
    try:props.offlineSpeechAction=some(parseEnum[SpeechAction](node.attributes["ui_offline_speech_action"]))
    except ValueError:fail("invalid Offline Speech action")
  if "ui_document" in node.attributes or props.role==UiRole.galleryDocument:
    let raw=node.attributes.getOrDefault("ui_document")
    if props.role!=UiRole.galleryDocument or raw.len==0 or raw.len>MaxStringBytes:
      fail("invalid native document encoding")
    try:
      let document=parseJson(raw).jsonTo(DocumentProps)
      validateDocumentProps(node.text,document)
      if document.mode==DocumentMode.editor:discard documentText(node.text)
      props.document=some(document)
    except CatchableError:fail("invalid native document semantics")
  if "ui_history_generation" in node.attributes:
    if props.role!=UiRole.button:fail("history generation requires a native button")
    try:props.historyGeneration=some(uint64(parseBiggestUInt(node.attributes["ui_history_generation"])))
    except ValueError:fail("invalid history generation")
  if "ui_message_tail" in node.attributes:
    if props.role!=UiRole.scrollArea:fail("message tail command requires a scroll area")
    try:props.messageTail=some(uint64(parseBiggestUInt(node.attributes["ui_message_tail"])))
    except ValueError:fail("invalid message tail serial")
  if "ui_message_id" in node.attributes or props.role==UiRole.galleryMessage:
    props.messageId=node.attributes.getOrDefault("ui_message_id")
    if props.role!=UiRole.galleryMessage or not readable(props.messageId,128):
      fail("invalid native message row id")
  if "ui_virtual_jump" in node.attributes:
    if props.role!=UiRole.galleryVirtualViewport:fail("jump requires Gallery virtual viewport")
    let raw=node.attributes["ui_virtual_jump"].split(':',1)
    if raw.len!=2 or raw[1] notin ["first","last"]:fail("invalid Gallery jump")
    try: props.dataJump=(uint64(parseBiggestUInt(raw[0])),raw[1]=="last")
    except ValueError:fail("invalid Gallery jump serial")
  if "ui_data" in node.attributes or props.role==UiRole.galleryData:
    let raw=node.attributes.getOrDefault("ui_data")
    if props.role!=UiRole.galleryData or raw.len==0 or raw.len>3*MaxDataBytes:
      fail("invalid Gallery data description")
    try:
      let data=parseJson(raw).jsonTo(GalleryData)
      validateData(data)
      props.data=some(data)
    except CatchableError:fail("invalid Gallery data semantics")
  if "ui_gallery_scrollable" in node.attributes:
    if props.role!=UiRole.scrollArea or node.attributes["ui_gallery_scrollable"]!="true":
      fail("Gallery Scrollable marker requires a scroll area")
    props.galleryScrollable=true
  if "ui_toolbar_count" in node.attributes:
    if props.role!=UiRole.scrollArea:fail("toolbar count requires its native viewport")
    try:props.toolbarCount=parseInt(node.attributes["ui_toolbar_count"])
    except ValueError:fail("invalid toolbar count")
    if props.toolbarCount notin 1..MaxGalleryChoices:fail("invalid toolbar count")
  if "ui_nav_items" in node.attributes or "ui_nav_selected" in node.attributes or props.role==UiRole.galleryTabStrip:
    if props.role!=UiRole.galleryTabStrip:fail("navigation items require a Tab strip")
    let raw=node.attributes.getOrDefault("ui_nav_items","")
    if raw.len>64*1024:fail("Tab metadata exceeds budget")
    props.selectedId=node.attributes.getOrDefault("ui_nav_selected","")
    try:
      let data=parseJson(raw)
      if data.kind!=JArray or data.len notin 1..MaxGalleryChoices:fail("invalid Tab entries")
      for x in data:
        if x.kind!=JArray or x.len!=3 or x[0].kind!=JString or x[1].kind!=JString or x[2].kind!=JBool:
          fail("invalid Tab entry")
        props.navItems.add(NavigationChoice(id:x[0].getStr,label:x[1].getStr,disabled:x[2].getBool))
    except JsonParsingError:fail("invalid Tab encoding")
    let issue=choiceReason(props.navItems,props.selectedId,true)
    if issue.len!=0:fail(issue)
  if "ui_split" in node.attributes or props.role in {UiRole.gallerySplit,UiRole.galleryDivider}:
    if props.role notin {UiRole.gallerySplit,UiRole.galleryDivider}:fail("split metadata requires a split role")
    let data=node.attributes.getOrDefault("ui_split","").split(':',5)
    if data.len!=5:fail("invalid split metadata")
    var spec:SplitSpec
    try:
      spec=SplitSpec(ratio:parseInt(data[0]),minimum:parseInt(data[1]),maximum:parseInt(data[2]),
        leftMin:parseInt(data[3]),rightMin:parseInt(data[4]))
    except ValueError:fail("invalid split numbers")
    if not spec.validSplit:fail("invalid split ratio or minimums")
    props.split=some(spec)
  if "ui_actions" in node.attributes:
    if props.role!=UiRole.galleryMenuTrigger:fail("actions require a menu trigger")
    let encoded=node.attributes["ui_actions"]
    if encoded.len>64*1024:fail("menu metadata exceeds budget")
    try:
      let data=parseJson(encoded)
      if data.kind!=JArray or data.len>MaxGalleryActions:fail("invalid menu actions")
      for entry in data:
        if entry.kind!=JArray or entry.len!=3 or entry[0].kind!=JString or
            entry[1].kind!=JString or entry[2].kind!=JBool:fail("invalid menu item")
        props.actions.add(ActionItem(id:entry[0].getStr,label:entry[1].getStr,disabled:entry[2].getBool))
    except JsonParsingError:fail("invalid menu encoding")
    let issue=actionReason(props.actions)
    if issue.len!=0:fail(issue)
  elif props.role==UiRole.galleryMenuTrigger:fail("menu trigger requires actions")
  if "ui_tooltip" in node.attributes:
    props.tooltip=node.attributes["ui_tooltip"]
    if props.role!=UiRole.galleryTooltip or node.disabled or not boundedName(props.tooltip,2048):
      fail("Tooltip requires an enabled trigger and valid help text")
  elif props.role==UiRole.galleryTooltip:fail("Tooltip requires help text")
  if "ui_toast" in node.attributes:
    if props.role!=UiRole.galleryToastClose:fail("timer requires Notification action")
    let spec=node.attributes["ui_toast"].split(':',2)
    if spec.len!=3 or not boundedName(spec[2],128):fail("invalid notification timer")
    var toast:ToastTimer
    try:
      toast=ToastTimer(generation:parseBiggestUInt(spec[0]),milliseconds:parseInt(spec[1]),fallback:spec[2])
    except ValueError:fail("invalid notification timing")
    if toast.generation==0 or (toast.milliseconds!=0 and toast.milliseconds notin 250..MaxToastMs):
      fail("invalid notification lifetime")
    props.toast=some(toast)
  elif props.role==UiRole.galleryToastClose:fail("Notification action requires a lifetime")
  if "ui_read_only" in node.attributes:
    if props.role notin {UiRole.input,UiRole.gallerySlider,UiRole.galleryDocument}:fail("read-only requires standard EDIT or Gallery Slider")
    props.readOnly=styleChecked(node.attributes["ui_read_only"])
  if "ui_rating_mark" in node.attributes:
    if props.role!=UiRole.radioGroupItem:fail("rating mark requires a standard Radio option")
    try:props.ratingMark=parseEnum[RatingMark](node.attributes["ui_rating_mark"])
    except ValueError:fail("invalid rating mark")
    if props.ratingMark==RatingMark.none:fail("rating mark requires outline or fill")
  if "ui_calendar_day" in node.attributes:
    if props.role!=UiRole.button:fail("calendar day requires a standard button")
    props.calendarDay=node.attributes["ui_calendar_day"]
    if props.calendarDay notin ["day","active","blocked","active-blocked"]:fail("invalid calendar day marker")
  if "ui_edit_keys" in node.attributes:
    if props.role!=UiRole.input:fail("structured keys require a single-line standard EDIT")
    try:props.editKeys=parseEnum[StructuredKeys](node.attributes["ui_edit_keys"])
    except ValueError:fail("invalid structured edit keys")
    if props.editKeys==StructuredKeys.none:fail("structured keys require a recognized key mode")
  if "ui_slider" in node.attributes:
    if props.role!=UiRole.gallerySlider:fail("slider value requires a Gallery Slider")
    let values=node.attributes["ui_slider"].split(':',4)
    var r:DecimalRange
    var v:int
    if values.len!=4:fail("invalid Slider range")
    try:
      r=DecimalRange(minimum:parseInt(values[0]),maximum:parseInt(values[1]),step:parseInt(values[2]))
      v=parseInt(values[3])
    except ValueError:fail("invalid Slider range or value")
    if not r.acceptsNumber(v):fail("Slider range or value is not on its lattice")
    props.slider=some((r,v))
  elif props.role==UiRole.gallerySlider:fail("Slider requires range and value")
  if props.role == UiRole.theme:
    if "ui_color_mode" notin node.attributes: fail("standard theme requires ui_color_mode")
    try: props.colorMode = some(parseEnum[UiColorMode](node.attributes["ui_color_mode"]))
    except ValueError: fail("invalid standard color mode")
  elif "ui_color_mode" in node.attributes:
    fail("color mode only applies to a window-root theme")
  if props.role==UiRole.skeleton:
    if "ui_opacity" notin node.attributes:fail("skeleton requires pulse opacity")
    let raw=node.attributes["ui_opacity"]
    var value:int
    try:value=parseInt(raw)
    except ValueError:fail("invalid skeleton opacity")
    if value<500 or value>1000:fail("skeleton opacity must be 500..1000 permille")
    props.opacityPermille=some(value)
    if node.text.len!=0 or node.children.len!=0:fail("skeleton cannot contain text or children")
  elif "ui_opacity" in node.attributes:fail("opacity only applies to skeleton")
  if props.role in {UiRole.spinner,UiRole.galleryIndeterminateProgress}:
    if "ui_angle" notin node.attributes:fail("spinner requires rotation angle")
    let raw=node.attributes["ui_angle"]
    var value:int
    try:value=parseInt(raw)
    except ValueError:fail("invalid spinner angle")
    if value<0 or value>360:fail("spinner angle must be 0..360 degrees")
    props.angleDegrees=some(value)
    if node.text.len==0:fail("spinner requires non-empty label")
    if node.children.len!=0:fail("spinner cannot contain children")
  elif "ui_angle" in node.attributes:fail("angle only applies to spinner")
  if hasMedia:
    var bytes:string
    var ended=false
    for i in 0..<GalleryMediaChunks:
      let key=mediaKey(i)
      if key notin node.attributes:
        ended=true
        continue
      let chunk=node.attributes[key]
      if ended or chunk.len==0 or chunk.len mod 4!=0 or chunk.len>MaxStringBytes:
        fail("invalid gallery image chunk")
      var decoded:string
      try:decoded=decode(chunk)
      except ValueError:fail("invalid gallery image encoding")
      if decoded.len==0 or decoded.len>GalleryMediaChunkBytes or
          bytes.len+decoded.len>GalleryImageInputBytes:
        fail("gallery image exceeds encoded or decoded budget")
      ended=decoded.len<GalleryMediaChunkBytes
      bytes.add(decoded)
    if props.role notin {UiRole.galleryImage,UiRole.galleryAvatar} or "ui_bitmap" in node.attributes or
        ("button_icon" in node.attributes and
          (props.role!=UiRole.galleryAvatar or node.attributes["button_icon"] != $ButtonIcon.person)):
      fail("image source requires a gallery image or avatar")
    props.imageSource=galleryImageSource(bytes)
    if props.imageSource.isNone:fail("invalid gallery image container")
    try:props.imageFit=parseEnum[ImageFit](node.attributes.getOrDefault("ui_image_fit","contain"))
    except ValueError:fail("invalid gallery image fit")
    if props.role==UiRole.galleryAvatar and props.imageFit!=ImageFit.cover:
      fail("image avatar requires cover cropping")
  elif "ui_bitmap" in node.attributes:
    if props.role notin {UiRole.galleryImage,UiRole.galleryAvatar} or "button_icon" in node.attributes:
      fail("bitmap requires a gallery Image or Avatar without a glyph")
    let encoded=node.attributes["ui_bitmap"]
    if encoded.len>GalleryBitmapEncodedLimit: fail("gallery bitmap exceeds encoded budget")
    try:
      props.imageFit=parseEnum[ImageFit](node.attributes.getOrDefault("ui_image_fit","contain"))
      props.bitmap=decodeBitmap(decode(encoded))
    except ValueError: fail("invalid gallery bitmap encoding or fit")
    if props.bitmap.isNone: fail("invalid or unsupported gallery bitmap")
    if props.role==UiRole.galleryAvatar and props.imageFit!=ImageFit.cover:
      fail("image avatar requires cover cropping")
  elif "ui_image_fit" in node.attributes:
    fail("image fit requires a gallery bitmap")
  let expected = case props.role
    of UiRole.galleryVirtualViewport: NodeKind.virtualList
    of UiRole.galleryBubble,UiRole.galleryQuestionnaire: NodeKind.column
    of UiRole.galleryMessage: NodeKind.row
    of UiRole.galleryDocument: NodeKind.input
    of UiRole.galleryDocumentGutter: NodeKind.text
    of UiRole.galleryChartCanvas: NodeKind.canvasHost
    of UiRole.galleryCarousel,UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel,UiRole.gallerySpeech,UiRole.galleryOfflineSpeech: NodeKind.column
    of UiRole.galleryWorkspaceStatus,UiRole.gallerySpeechStatus,UiRole.galleryOfflineSpeechStatus: NodeKind.text
    of UiRole.button: NodeKind.button
    of UiRole.badge,UiRole.kbd,UiRole.skeleton,UiRole.spinner,UiRole.galleryTag,UiRole.galleryIndeterminateProgress,UiRole.gallerySlider,UiRole.galleryTabStrip,UiRole.galleryDivider,UiRole.galleryWorkspaceDivider,UiRole.galleryData: NodeKind.tag
    of UiRole.progress: NodeKind.progress
    of UiRole.separator: NodeKind.separator
    of UiRole.checkbox, UiRole.galleryToggle, UiRole.galleryDisclosureTrigger: NodeKind.checkbox
    of UiRole.switch: NodeKind.toggle
    of UiRole.input, UiRole.textarea: NodeKind.input
    of UiRole.alertTitle, UiRole.alertDescription, UiRole.cardTitle, UiRole.cardDescription, UiRole.label,
        UiRole.fieldDescription, UiRole.fieldError,
        UiRole.dialogTitle, UiRole.dialogDescription,
        UiRole.emptyTitle, UiRole.emptyDescription, UiRole.inputGroupText,
        UiRole.galleryAvatar, UiRole.galleryIcon, UiRole.galleryImage: NodeKind.text
    of UiRole.cardFooter,UiRole.kbdGroup,UiRole.buttonGroup,UiRole.inputGroup,UiRole.inputGroupAddon,
        UiRole.dialogFooter, UiRole.dialogHeader,UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.gallerySplit: NodeKind.row
    of UiRole.dialogClose, UiRole.alertDialogCancel, UiRole.alertDialogAction,
        UiRole.selectTrigger,UiRole.galleryMenuTrigger,UiRole.galleryTooltip,
        UiRole.galleryCommandItem,UiRole.galleryToastClose: NodeKind.button
    of UiRole.select, UiRole.selectContent: NodeKind.column
    of UiRole.selectItem: NodeKind.row
    of UiRole.radioGroup: (if node.kind==NodeKind.row:NodeKind.row else:NodeKind.column)
    of UiRole.radioGroupItem: NodeKind.checkbox
    of UiRole.popover, UiRole.popoverContent: NodeKind.column
    of UiRole.popoverTrigger, UiRole.popoverClose: NodeKind.button
    else: NodeKind.column
  if node.kind != expected: fail("standard UI role does not match native kind")
  if props.document.isSome and (node.attributes.getOrDefault("multiline")!="true" or
      (props.document.get.mode!=DocumentMode.editor and not props.readOnly)):
    fail("native document requires multiline; only Editor can be writable")
  if props.role in {UiRole.galleryAvatar,UiRole.galleryIcon,UiRole.galleryImage,UiRole.galleryTag}:
    if node.text.len == 0 or node.children.len != 0 or node.disabled or
        node.handler(click) != nil or node.handler(change) != nil or node.handler(submit) != nil:
      fail("gallery display requires a non-interactive accessible caption")
    if props.role == UiRole.galleryIcon and node.attributes.getOrDefault("button_icon","none") == "none":
      fail("gallery icon requires a vector glyph")
  if props.role in {UiRole.galleryToggle,UiRole.galleryDisclosureTrigger} and "checked" notin node.attributes:
    fail("gallery Toggle requires a controlled Boolean state")
  if node.kind==NodeKind.checkbox and "button_icon" in node.attributes and props.role!=UiRole.galleryToggle:
    fail("check glyph only applies to the Gallery toolbar toggle")
  if props.role == UiRole.galleryGroupBox and node.text.len == 0:
    fail("gallery GroupBox requires an accessible title")
  if props.role == UiRole.switch and
      (props.variant != UiVariant.default or props.size notin {UiSize.normal,UiSize.sm} or props.loading):
    fail("unsupported standard switch variant, size or loading")
  if props.role == UiRole.alert:
    if node.text.len == 0: fail("alert requires non-empty accessible text")
    if props.variant notin {UiVariant.default,UiVariant.destructive} or
        props.size != UiSize.normal or props.loading:
      fail("unsupported alert variant, size or loading")
  if props.role==UiRole.galleryBubble and (props.variant notin {UiVariant.default,UiVariant.secondary} or
      props.size!=UiSize.normal or props.loading):
    fail("unsupported Gallery bubble appearance")
  if props.role notin {UiRole.button,UiRole.switch,UiRole.badge,UiRole.alert,UiRole.galleryBubble,
      UiRole.alertDialogCancel,UiRole.alertDialogAction,
      UiRole.popoverTrigger,UiRole.popoverClose,UiRole.galleryMenuTrigger,UiRole.galleryTooltip,
      UiRole.galleryCommandItem,UiRole.galleryToastClose} and
      (props.variant != UiVariant.default or props.size != UiSize.normal or props.loading):
    fail("standard UI variant, size or loading does not apply to this role")
  if props.role==UiRole.progress:
    if "value" notin node.attributes:fail("standard progress requires a determinate value")
    let value=styleProgress(node.attributes["value"])
    if value!=floor(value):fail("standard progress requires integer percent")
  if props.role == UiRole.badge and (props.size != UiSize.normal or props.loading):
    fail("unsupported badge size or loading")
  if props.role in {UiRole.alert,UiRole.alertTitle,UiRole.alertDescription,UiRole.inputGroup,UiRole.inputGroupAddon,UiRole.inputGroupText,UiRole.buttonGroup,UiRole.skeleton,UiRole.spinner,UiRole.galleryIndeterminateProgress,UiRole.badge,UiRole.separator,UiRole.progress,UiRole.kbd,UiRole.kbdGroup,UiRole.empty,UiRole.emptyHeader,
      UiRole.emptyTitle,UiRole.emptyDescription,UiRole.emptyContent,UiRole.dialogHeader,UiRole.dialogContent,
      UiRole.dialogFooter,UiRole.dialogTitle,UiRole.dialogDescription,UiRole.selectContent,
      UiRole.popoverContent,UiRole.galleryGroupBox} and
      (node.disabled or node.handler(click) != nil or node.handler(change) != nil or
       node.handler(submit) != nil or node.handler(back) != nil):
    fail("standard display components are noninteractive")
  if props.invalid and props.role notin {UiRole.input, UiRole.textarea, UiRole.checkbox}:
    fail("invalid state does not apply to this standard UI role")
  if props.role in {UiRole.input, UiRole.textarea} and
      (node.attributes.getOrDefault("multiline", "false") == "true") !=
        (props.role == UiRole.textarea):
    fail("standard input/textarea multiline mode does not match its role")
  if props.loading and (not node.disabled or node.handler(click) != nil):
    fail("loading standard button must disable activation")
  if props.role in {UiRole.selectTrigger, UiRole.selectContent, UiRole.selectItem} and
      (node.handler(click) != nil or node.handler(change) != nil or
       node.handler(submit) != nil or node.handler(back) != nil or
       node.handler(openChange) != nil):
    fail("select parts carry no business handler; requests belong to the select root")
  if props.role == UiRole.selectContent and node.disabled:
    fail("select content cannot be disabled; disable the select or one item")
  if props.role == UiRole.selectItem and node.children.len != 0:
    fail("select item cannot contain children")
  if props.role == UiRole.radioGroup:
    # The accepted value is explicit; "" is the real "nothing selected" state
    # and is never replaced by the first option.
    if "radio_value" notin node.attributes:
      fail("radio group requires its accepted value")
  elif props.role == UiRole.radioGroupItem:
    if "radio_value" notin node.attributes:
      fail("radio option requires its value")
    if node.attributes["radio_value"].len == 0:
      fail("radio option value cannot be empty")
    if node.children.len != 0: fail("radio option cannot contain children")
  elif "radio_value" in node.attributes:
    fail("radio option value requires a radio role")
  if props.role in {UiRole.popoverTrigger, UiRole.popoverContent, UiRole.popoverClose} and
      (node.handler(click) != nil or node.handler(change) != nil or
       node.handler(submit) != nil or node.handler(back) != nil or
       node.handler(openChange) != nil):
    fail("popover parts carry no business handler; requests belong to the popover root")
  if props.role == UiRole.popoverContent and node.disabled:
    fail("popover content cannot be disabled; disable the trigger or one control")
  let overlay = node.overlayProps
  let select = node.selectProps
  let popover = node.popoverProps
  case props.role
  of UiRole.dialog:
    if overlay.isNone or overlay.get.kind != overlayDialog:
      fail("dialog role requires a dialog overlay description")
    if node.text.len == 0: fail("dialog requires an accessible title")
  of UiRole.alertDialog:
    if overlay.isNone or overlay.get.kind != overlayAlertDialog:
      fail("alert dialog role requires an alert dialog overlay description")
    if node.text.len == 0: fail("alert dialog requires an accessible title")
  of UiRole.select:
    if select.isNone: fail("select role requires a typed select description")
    if overlay.isSome: fail("select cannot also be a modal overlay")
    if node.text.len == 0: fail("select requires an accessible name")
  of UiRole.selectTrigger:
    if select.isSome: fail("select description belongs to the select root")
    if overlay.isSome: fail("select trigger cannot be a modal overlay")
  of UiRole.selectContent, UiRole.selectItem:
    if select.isSome: fail("select description belongs to the select root")
    if overlay.isSome: fail("select content cannot be a modal overlay")
  of UiRole.popover:
    if popover.isNone: fail("popover role requires a typed popover description")
    if overlay.isSome: fail("popover cannot also be a modal overlay")
    if node.text.len == 0: fail("popover requires an accessible name")
  of UiRole.popoverTrigger, UiRole.popoverContent, UiRole.popoverClose:
    if popover.isSome: fail("popover description belongs to the popover root")
    if overlay.isSome: fail("popover parts cannot be a modal overlay")
  else:
    if overlay.isSome: fail("overlay description requires a dialog or alert dialog role")
    if select.isSome: fail("select description requires the select role")
    if popover.isSome: fail("popover description requires the popover role")
  some(props)

proc normalizeProps*(node: Node): NormalizedProps =
  ## Validate and convert one description. Unknown styles/attributes and
  ## illegal values always raise `UiError`; no raw string survives into the
  ## returned properties.
  validateStyleSyntax(node.styles)
  result.layout = layoutFromStyles(node.styles)
  result.decoration = decorationFromStyles(node.styles)
  result.control = controlFrom(node)
  result.standardUi = standardUiFrom(node)
  # Only typed interactive tags publish enabled; ordinary Tag stays display-only.
  if result.standardUi.isSome and result.standardUi.get.role in
      {UiRole.gallerySlider, UiRole.galleryWorkspaceDivider, UiRole.galleryDivider}:
    result.control.enabled = some(not node.disabled)
  result.accessibility = accessibilityFrom(node, result.control)
  if result.standardUi.isSome and
      (result.standardUi.get.role==UiRole.galleryImage or result.standardUi.get.bitmap.isSome or
        result.standardUi.get.imageSource.isSome):
    for dim in [result.layout.width,result.layout.height]:
      if dim.isNone or dim.get.kind!=dkFixed or dim.get.value<=0 or dim.get.value>GalleryImageMaxDip:
        fail("gallery bitmap requires fixed positive width and height within DIP budget")
  if node.kind == NodeKind.text and "button_icon" in node.attributes and
      (result.standardUi.isNone or result.standardUi.get.role notin {UiRole.galleryAvatar,UiRole.galleryIcon}):
    fail("vector metadata on text requires a gallery display role")
  if result.standardUi.isSome and (result.standardUi.get.role in UiGroupRoles or
      result.standardUi.get.role in {UiRole.spinner, UiRole.galleryIndeterminateProgress, UiRole.dialog, UiRole.alertDialog,
        UiRole.select, UiRole.selectTrigger, UiRole.popover, UiRole.radioGroup,UiRole.galleryTabPanel,
        UiRole.galleryToolbar,UiRole.galleryStatusBar,UiRole.scrollArea,UiRole.galleryStepperRail,UiRole.galleryVirtualViewport,
        UiRole.galleryWorkspace,UiRole.galleryWorkspacePanel}):
    result.control.label = some(node.text)
    result.accessibility.label = some(node.text)

proc validateProps*(root: MountedNode) =
  ## Validate a mounted tree with the same rules, including control-attribute
  ## ownership by node kind.
  discard normalizeProps(root.node)
  for child in root.children:
    validateProps(child)
