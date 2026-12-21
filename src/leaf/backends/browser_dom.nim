## A JS-only, owned DOM subtree. HostSession owns diffing, capability policy,
## transaction publication and event eligibility; this module owns elements.
when not defined(js): {.error: "browser_dom requires nim js".}
import std/[dom, options, tables, algorithm, strutils, math]
import ../[core, backend, backend_session, styles, native_edit, native_layout, height_index, scroll_area_protocol]

type
  Live = ref object
    slot, el: Element # Allocation/clip box, and the native semantic element.
    parent: NodeHandle
    check: InputElement
    caption: Element
    kind: NodeKind
    layout: LayoutProps
    binding: uint64
    listeners: seq[tuple[name:cstring, cb:proc(e:dom.Event)]]
    multiline, composing, ending: bool
    scrollViewport, scrollContent, scrollRole: bool
    list: Option[HostListProps]
    listContent: Element
    row: Option[NativeRowBinding]
    listIndex: HeightIndex
    listIndexValid: bool
    listIndexGeneration: uint64
    listIndexWidth: float64
    listIndexMode: HostHeightMode
    listRequested: tuple[valid: bool, generation: uint64, first, finish: int]
    unwatchList: proc()
    draftCurrent: bool # Trusted edit since composition start / latest accepted value change.
    afterChange: proc(sequence:uint64) # Single-line Submit waiting for this binding's Change settlement.
    beforeComposition: string
    edit: EditorState
  LayoutFrame = ref object
    count: int
    entities: Table[NodeHandle, MountedEntity]
    viewport: DipSize
    boxes: seq[LayoutBox]
    listHeights: Table[NodeHandle, HeightIndex]
    listTotals: Table[NodeHandle, float64]
    listWidths: Table[NodeHandle, float64]
  DomMount* = ref object
    host, surface: Element
    owner: BackendSession
    backend: Backend
    nodes: Table[NodeHandle, Live]
    mount, nextBinding, sequence: uint64
    scheduled: bool
    lastCheckFocus: NodeHandle
    limit: DipSize
    prepared, accepted: LayoutFrame
    bounded, closed, layoutQueued, fontsDirty: bool
    layoutEpoch: uint64
    unwatch: proc()
    rowWakeQueued: bool
    scrollRoleCount, listCount: int
    listDirty: bool
    scrollbarWidth: float64
    scrollbarKnown: bool

var nextSession: uint64
proc session*(m: DomMount): BackendSession = m.owner
proc runtime*(m: DomMount): Runtime = m.owner.runtime

const booleanKinds = {NodeKind.checkbox,NodeKind.toggle}
const caps = BackendCapabilities(kinds: {column,row,text,button,input,progress,separator,virtualList}+booleanKinds, controls: {cfInputMultiline},
  layouts: {lfGap,lfPadding,lfWidth,lfHeight,lfAlign,lfJustify,lfMinMax},
  alignments: {alignStart..alignStretch}, justifications: {justifyStart..justifyEvenly},
  variants: {variantDefault}, plainBooleansOnly: true, untitledContainersOnly: true,
  standardUi: {UiRole.scrollArea,UiRole.scrollAreaContent}, scrollAreas: {saVertical},
  decorations: {dfFontSize,dfWeight,dfColor})

proc validate(op: UpdateOp) =
  # Core/typed adapter already validated required capabilities and removed
  # compatible-only decorations. Reject remaining behaviours we cannot host.
  let p = op.props
  let c = p.control
  if op.nodeKind notin caps.kinds or
      (p.standardUi.isSome and
        p.standardUi.get.role notin {UiRole.scrollArea,UiRole.scrollAreaContent}) or
      (p.standardUi.isSome and op.nodeKind != column) or
      op.navigation.isSome or op.overlay.isSome or
      op.canvas.isSome or op.select.isSome or op.popover.isSome or
      (c.hasChange and op.nodeKind notin booleanKinds+{input}) or
      (c.hasSubmit and op.nodeKind != input) or c.hasBack or
      (c.hasClick and op.nodeKind != button) or c.singleLine or
      c.readingRole != ReadingRole.none or c.radioValue.isSome or
      c.buttonLeading or c.buttonIcon != ButtonIcon.none or
      (c.variant.isSome and op.nodeKind in {progress,separator}):
    fail("unsupported DOM control behaviour: " & op.nodeId)
  if c.progress.isSome:
    let v = c.progress.get
    if op.nodeKind != progress or classify(v) in {fcNan,fcInf,fcNegInf} or v < 0.0 or v > 100.0:
      fail("invalid DOM progress value: " & op.nodeId)
  if op.nodeKind == input and not c.multiline.get(false) and
      c.value.get("").find({'\r','\n'}) >= 0:
    fail("HTML single-line input cannot represent a line break: " & op.nodeId)
  if op.nodeKind notin {column,row} and
      (p.layout.align.isSome or p.layout.justify.isSome or p.layout.gap.isSome):
    fail("DOM flex layout requires a container: " & op.nodeId)
  if op.nodeKind == virtualList:
    if op.list.isNone: fail("virtual list requires metadata: " & op.nodeId)
    let reason = invalidReason(op.list.get, MaxListItems)
    if reason.len != 0: fail("invalid DOM list metadata: " & reason & ": " & op.nodeId)
  elif op.list.isSome:
    fail("list metadata requires a virtual list: " & op.nodeId)

proc css(el: Element, key, value: cstring) {.importjs: "#.style.setProperty(#,#)".}
proc hasAttr(el: Element, name: cstring): bool {.importjs: "#.hasAttribute(#)".}
proc progValue(el: Element): float64 {.importjs: "#.value".}
proc `progValue=`(el: Element, v: float64) {.importjs: "#.value = #".}
proc detach(el: Element) {.importjs: "#.remove()".}
proc microtask(cb: proc()) {.importjs: "queueMicrotask(#)".}
proc trusted(e: dom.Event): bool {.importjs: "#.isTrusted".}
proc px(v: float): string = $v & "px"
proc clientHeight(el: Element): float {.importjs: "#.clientHeight".}
proc clientWidth(el: Element): float {.importjs: "#.clientWidth".}
proc scrollTop(el: Element): float {.importjs: "#.scrollTop".}
proc `scrollTop=`(el: Element, v: float) {.importjs: "#.scrollTop = #".}
proc rectHeight(el: Element): float {.importjs: "#.getBoundingClientRect().height".}
proc isConnected(el: Element): bool {.importjs: "#.isConnected".}
proc observeResize(el: Element, cb: proc()): proc() =
  {.emit: """
    const View=`el`.ownerDocument.defaultView;
    if (!View.ResizeObserver) { `result`=()=>{}; }
    else {
      const ro=new View.ResizeObserver(()=>`cb`());
      ro.observe(`el`);
      `result`=()=>ro.disconnect();
    }
  """.}
proc scrollbarWidth(doc: Document): float =
  {.emit: """
    const parent=`doc`.body || `doc`.documentElement;
    if (!parent) { `result`=0.0; }
    else {
      const probe=`doc`.createElement('div');
      probe.style.cssText='position:fixed;left:0;top:0;width:100px;height:100px;overflow-y:scroll;scrollbar-gutter:stable;visibility:hidden;pointer-events:none';
      parent.appendChild(probe);
      `result`=probe.offsetWidth-probe.clientWidth;
      probe.remove();
    }
  """.}
proc scheduleRowTurn(m: DomMount)
proc syncListRequests(m: DomMount)

# Both element types implement the text value/selection IDL, unlike Element.
proc field(el: Element): InputElement = cast[InputElement](el)
proc selection(el: Element): Selection16 =
  let f=el.field
  if f.selectionDirection=="backward":
    Selection16(anchor:f.selectionEnd,caret:f.selectionStart)
  else: Selection16(anchor:f.selectionStart,caret:f.selectionEnd)

proc reconcile(live:Live, sequence:uint64) =
  if sequence!=live.edit.latestObserved:return
  if live.check!=nil:
    for effect in live.edit.settleEditor(sequence):
      if effect.kind==setChecked and live.check.checked!=effect.value.checked:
        live.check.checked=effect.value.checked
      live.edit.native=effect.value
    return
  if live.composing or live.ending:
    # Business already settled this observation. Keep the native draft until
    # confirmation, including when a cancelled IME produces no new event.
    live.edit.lastSettled=sequence
    return
  let f=live.el.field
  live.edit.selection=selection(live.el)
  for effect in live.edit.settleEditor(sequence):
    if effect.kind==setText and $f.value!=effect.value.text:
      f.value=cstring(effect.value.text)
      let a=effect.selection.anchor;let c=effect.selection.caret
      f.setSelectionRange(min(a,c),max(a,c),if a>c:"backward".cstring else:"forward")
    live.edit.native=effect.value
  if live.edit.phase==compositionEnd:live.edit.phase=compositionNone

proc eventElement(live:Live):Element =
  if live.check!=nil: Element(live.check) else:live.el

proc disarm(live: Live) =
  for listener in live.listeners:live.eventElement.removeEventListener(listener.name,listener.cb)
  live.listeners.setLen(0)
  live.afterChange=nil
  live.ending=false
  live.composing=false

proc isComposing(e:dom.Event):bool {.importjs:"#.isComposing".}
proc code229(e:dom.Event):bool {.importjs:"(#.keyCode === 229)".}
proc keyName(e:dom.Event):cstring {.importjs:"#.key".}
proc inputType(e:dom.Event):cstring {.importjs:"#.inputType".}
proc noInputData(e:dom.Event):bool {.importjs:"(#.data === null)".}
proc nextTask(cb:proc()) {.importjs:"setTimeout(#, 0)".}

template domBoundary(body: untyped) =
  # DOMException/JS Error are not Nim CatchableError; the session's restore
  # contract needs a catchable failure even after a partial visible write.
  try: body
  except CatchableError: raise
  except:
    if getCurrentException() != nil: raise
    fail("browser DOM operation failed: " & getCurrentExceptionMsg())

proc arm(m: DomMount, h: NodeHandle, live: Live) =
  if live.kind == virtualList:
    live.disarm()
    inc m.nextBinding
    live.binding = m.nextBinding
    let generation = m.mount
    let binding = live.binding
    proc current(): bool =
      not m.closed and not m.owner.faulted and live.binding == binding and
        m.mount == generation and m.nodes.getOrDefault(h) == live
    proc onScroll(e: dom.Event) =
      if not current(): return
      m.scheduleRowTurn()
    live.listeners.add(("scroll".cstring, onScroll))
    live.el.addEventListener("scroll".cstring, onScroll)
    return
  if live.kind notin booleanKinds+{button,input}: return
  live.disarm()
  inc m.nextBinding
  live.binding = m.nextBinding
  let generation = m.mount
  let sid = m.owner.sessionId
  let binding = live.binding
  proc current():bool =
    not m.owner.faulted and live.binding==binding and m.mount==generation and m.nodes.getOrDefault(h)==live
  let target=live.eventElement
  proc on(name:cstring,cb:proc(e:dom.Event)) =
    live.listeners.add((name,cb))
    target.addEventListener(name,cb)
  proc listen(name:cstring, body:proc(e:dom.Event)) =
    on(name,proc(e:dom.Event) =
      if e.trusted and current() and (name=="focusout" or not target.disabled):body(e))
  proc post(kind:core.EventKind,value="",phase=compositionNone,checked=false) =
    inc m.sequence
    if m.owner.enqueue(EventEnvelope(session:sid,mountGeneration:generation,
        handle:h,bindingGeneration:binding,sequence:m.sequence,
        observedRevision:m.runtime.acceptedRevision,source:sourceUser,
        event:core.Event(kind:kind,value:value,composition:phase,checked:checked))):
      if live.kind==input:
        live.edit.observeEditor(ControlValue(text:value),phase,live.el.selection,m.sequence)
      elif live.check!=nil:
        live.edit.observeEditor(ControlValue(isCheck:true,checked:checked),compositionNone,Selection16(),m.sequence)
      if not m.scheduled:
        m.scheduled=true
        microtask(proc() =
          m.scheduled=false
          m.owner.drainEvents())
  if live.kind==button:
    listen("click",proc(e:dom.Event)=post(click))
    return
  if live.check!=nil:
    var activation:dom.Event
    var observed:bool
    on("click",proc(e:dom.Event) =
      if not current():return
      # A script click (even one we never receive) can cause trusted change.
      # Require the native activation too; ancestors can cancel it after us.
      activation=if e.trusted:e else:nil
      observed=live.check.checked
      if not e.trusted and e.cancelable:e.preventDefault())
    listen("change",proc(e:dom.Event) =
      let genuine=activation!=nil and not activation.defaultPrevented and observed==live.check.checked
      activation=nil
      if not genuine:
        try:
          domBoundary:
            if live.check.checked!=live.edit.native.checked:live.check.checked=live.edit.native.checked
        except CatchableError as error:
          m.owner.faultBackendEffects(m.backend,"DOM checkbox restore failed: " & error.msg)
      else:post(change,checked=observed))
    listen("focus",proc(e:dom.Event)=m.lastCheckFocus=h)
    return
  var compositionSerial=0'u64
  proc finish() =
    if not current() or not live.ending:return
    live.ending=false
    live.edit.phase=compositionEnd
    if live.draftCurrent and (live.edit.native.text!=live.beforeComposition or
        live.edit.native!=live.edit.accepted):
      post(change,live.edit.native.text,compositionEnd)
    elif live.edit.lastSettled==live.edit.latestObserved:
      live.edit.native=ControlValue(text: $live.el.field.value)
      # Cancellation without a Change has no queued event to settle this
      # deferred model write. Use the same fault policy as ordinary settlement.
      try:
        domBoundary:live.reconcile(live.edit.latestObserved)
      except CatchableError as error:
        m.owner.faultBackendEffects(m.backend,"DOM composition settle failed: " & error.msg)
  proc terminal() =
    if live.composing:
      live.composing=false
      live.ending=true
    finish()
  listen("compositionstart",proc(e:dom.Event) =
    terminal()
    inc compositionSerial
    live.beforeComposition = $live.el.field.value
    live.edit.native=ControlValue(text:live.beforeComposition)
    live.composing=true
    live.draftCurrent=false
    live.edit.phase=compositionStart)
  listen("compositionupdate",proc(e:dom.Event) =
    if live.composing:live.edit.phase=compositionUpdate)
  listen("compositionend",proc(e:dom.Event) =
    if live.composing:
      live.composing=false
      live.ending=true
      # Engines can deliver the last input either side of compositionend.
      # Let the browser finish before sampling; never synthesize an Enter.
      live.edit.native=ControlValue(text: $live.el.field.value)
      let serial=compositionSerial
      nextTask(proc() =
        if serial==compositionSerial:finish()))
  listen("beforeinput",proc(e:dom.Event) =
    if live.composing and not e.isComposing and e.inputType notin ["insertFromComposition".cstring,"insertCompositionText","insertLineBreak"]:
      terminal())
  listen("input",proc(e:dom.Event) =
    let value= $live.el.field.value
    if e.isComposing:
      # Removing the preedit can leave the *selection* deleted in the DOM.
      # This is not an ordinary deleteContentBackward or a committed edit.
      live.draftCurrent=not (e.inputType=="insertCompositionText" and e.noInputData)
      live.edit.native=ControlValue(text:value)
    elif live.composing or live.ending:
      live.draftCurrent=true
      live.edit.native=ControlValue(text:value)
      terminal()
    else:post(change,value))
  # Chromium can give CDP IME commits an untrusted compositionend after the
  # last trusted composing input. It cannot itself authorize a Change. A
  # genuine non-composing key/focus boundary can confirm the sampled draft.
  var imeEnterDown=false
  listen("focusout",proc(e:dom.Event) =
    imeEnterDown=false
    terminal())
  listen("keyup",proc(e:dom.Event) =
    if e.keyName=="Enter":imeEnterDown=false
    if not e.isComposing and not e.code229:terminal())
  listen("keydown",proc(e:dom.Event) =
    let enter=e.keyName=="Enter"
    if e.isComposing or e.code229:
      if enter:imeEnterDown=true
      return
    terminal()
    if not live.multiline and enter and not imeEnterDown:
      e.preventDefault()
      let serial=compositionSerial
      proc submitCurrent() =
        if current() and not live.el.disabled and serial==compositionSerial:
          post(submit,$live.el.field.value)
      if live.edit.latestObserved==live.edit.lastSettled:
        submitCurrent()
      else:
        # This real keydown can both reveal completion and request Submit.
        # Read the value only after Change (including rejection) has settled.
        let changeSequence=live.edit.latestObserved
        live.afterChange=proc(sequence:uint64) =
          if sequence==changeSequence:
            live.afterChange=nil
            if live.edit.latestObserved==sequence:submitCurrent())

func hasBounds(l: LayoutProps): bool =
  l.minWidth.isSome or l.maxWidth.isSome or l.minHeight.isSome or l.maxHeight.isSome

proc padding(el: Element, l: LayoutProps, zero = false) =
  for i, axis in [l.paddingX, l.paddingY]:
    let value = if zero: "0"
                elif axis.isSome or l.padding.isSome: px(axis.get(l.padding.get(0)))
                else: ""
    el.css(if i == 0: "padding-inline".cstring else: "padding-block", cstring(value))

proc flexDimensions(live: Live, horizontal: bool) =
  let l = live.layout
  let main = if horizontal: l.width else: l.height
  let fill = main.get(Dimension()).kind == dkFill
  live.el.css("flex", if fill: "1 1 0px".cstring else: "0 0 auto")
  for i, d in [l.width,l.height]:
    let value = case d.get(Dimension()).kind
      of dkAuto:
        if live.kind == separator:
          if i == 0: "var(--leaf-hr-w,20ch)" else: "var(--leaf-hr-h,1px)"
        elif live.kind == progress: ""
        else: "auto"
      of dkFixed: px(d.get.value)
      of dkFill: (if (i == 0) == horizontal: "0px" else: "100%")
    live.el.css(if i == 0: "width".cstring else: "height", cstring(value))
  if live.kind == separator:
    let autoHeight = l.height.get(Dimension()).kind == dkAuto
    live.el.css("min-height", if autoHeight: "1px".cstring else: "0")

proc dimensions(m: DomMount, live: Live) =
  let el = live.el
  let group = live.kind in {column,row}
  let isList = live.kind == virtualList
  let listParent = live.parent != NoHandle and m.nodes.hasKey(live.parent) and
    m.nodes[live.parent].kind == virtualList
  if m.bounded:
    if live.scrollContent:
      live.slot.css("position", "relative")
      live.slot.css("left", "0px")
      live.slot.css("top", "0px")
      live.slot.css("flex", "0 0 auto")
      live.slot.css("min-height", "0")
    else:
      live.slot.css("display", "flex")
  elif listParent:
    live.slot.css("position", "absolute")
    live.slot.css("display", "flex")
    live.slot.css("flex-direction", "column")
    live.slot.css("overflow", "hidden")
    live.slot.css("left", "0px")
    live.slot.css("width", "100%")
  else:
    live.slot.css("display", "contents")
  if not m.bounded:
    if group:
      el.css("position", "")
      if live.scrollViewport:
        el.css("overflow-x", "hidden")
        el.css("overflow-y", "auto")
      else:
        el.css("overflow", "hidden")
      el.padding(live.layout)
    elif isList:
      el.css("position", "relative")
      el.css("display", "block")
      el.css("overflow-x", "hidden")
      el.css("overflow-y", "auto")
    if listParent:
      let variable = m.nodes[live.parent].list.isSome and
        m.nodes[live.parent].list.get.heightMode == HostHeightMode.variable
      live.flexDimensions(false)
      el.css("width", "100%")
      el.css("min-width", "0")
      if not variable:
        el.css("height", "100%")
        el.css("flex", "0 0 auto")
    else:
      live.flexDimensions(live.parent != NoHandle and m.nodes[live.parent].kind == row)
  elif group:
    # Children are placed relative to the padded content origin and clipped
    # there, not permitted to paint or hit-test into the padding.
    el.padding(live.layout, zero = true)
    el.css("position", "absolute")
    if live.scrollViewport:
      el.css("overflow-x", "hidden")
      el.css("overflow-y", "auto")
    else:
      el.css("overflow", "clip")
    el.css("left", cstring(px(live.layout.effectivePaddingX)))
    el.css("top", cstring(px(live.layout.effectivePaddingY)))
  else:
    el.css("flex", "none")
    el.css("width", "100%")
    el.css("height", "100%")
    # A stretched auto separator still paints only the centered 1px rule.
    # If chrome is larger than its allocation, the slot clips it.
    if live.kind == separator:
      el.css("min-height", if live.layout.height.get(Dimension()).kind == dkAuto: "1px".cstring else: "0")

proc properties(live: Live, op: UpdateOp, revision:uint64) =
  let el = live.el
  let p = op.props
  live.layout = p.layout
  live.row = op.row
  let role = if p.standardUi.isSome: some(p.standardUi.get.role) else: none(UiRole)
  live.scrollViewport = role == some(UiRole.scrollArea)
  live.scrollContent = role == some(UiRole.scrollAreaContent)
  live.scrollRole = live.scrollViewport or live.scrollContent
  el.css("box-sizing","border-box")
  el.css("overflow","hidden")
  el.css("min-width","0")
  el.css("min-height","0")
  if op.nodeKind in {column,row}:
    let align = p.layout.align.get(alignStart)
    el.css("display","flex")
    el.css("flex-direction", if op.nodeKind == row: "row".cstring else: "column")
    el.css("align-items", ["flex-start".cstring,"flex-end","center","stretch"][ord(align)])
    el.css("justify-content", ["flex-start".cstring,"flex-end","center","space-between","space-around","space-evenly"][ord(p.layout.justify.get(justifyStart))])
    el.css("gap",cstring(px(p.layout.gap.get(0))))
    el.css("--leaf-hr-w", if op.nodeKind == column and align == alignStretch: "auto".cstring else: "20ch")
    el.css("--leaf-hr-h", if op.nodeKind == row and align == alignStretch: "auto".cstring else: "1px")
  elif live.check!=nil:
    let value=ControlValue(isCheck:true,checked:p.control.checked.get)
    if op.kind==opCreate:
      live.edit=newEditorState(value)
      live.check.checked=value.checked
    else:
      live.edit.acceptModel(value,revision)
      if live.edit.lastSettled==live.edit.latestObserved:live.reconcile(live.edit.latestObserved)
    let label=cstring(p.control.label.get(""))
    if live.caption.textContent!=label:live.caption.textContent=label
    let disabled=not p.control.enabled.get(true)
    if live.check.disabled!=disabled:live.check.disabled=disabled
  elif op.nodeKind==input:
    let f=el.field
    let model=p.control.value.get("")
    let value=ControlValue(text:(if live.multiline:model.replace("\r\n","\n").replace("\r","\n") else:model))
    if op.kind==opCreate:
      live.edit=newEditorState(value)
      f.value=cstring(value.text)
      if live.multiline:
        el.css("resize","none")
    else:
      if value!=live.edit.accepted:
        live.draftCurrent=false # An older native draft must not overwrite this model.
      live.edit.acceptModel(value,revision)
      if live.edit.lastSettled==live.edit.latestObserved:live.reconcile(live.edit.latestObserved)
    if live.multiline:el.css("overflow-y","auto")
    let hint=cstring(p.control.placeholder.get(""))
    if f.placeholder!=hint:f.placeholder=hint
    let disabled=not p.control.enabled.get(true)
    if el.disabled!=disabled:el.disabled=disabled
  elif op.nodeKind == progress:
    let value = p.control.progress.get(0.0)
    if op.kind == opCreate or not el.hasAttr("max"): el.setAttribute("max", "100")
    if op.kind == opCreate or not el.hasAttr("value") or el.progValue != value:
      el.progValue = value
  elif op.nodeKind == virtualList:
    if op.list.isNone: fail("virtual list requires metadata: " & op.nodeId)
    let meta = op.list.get
    let old = live.list
    live.list = some(meta)
    el.css("display", "block")
    el.css("position", "relative")
    el.css("overflow-x", "hidden")
    el.css("overflow-y", "auto")
    el.css("overscroll-behavior", "contain")
    el.css("scrollbar-gutter", "stable")
    if old.isNone or old.get.sourceGeneration != meta.sourceGeneration or
        old.get.itemCount != meta.itemCount or old.get.heightMode != meta.heightMode or
        old.get.rowHeight != meta.rowHeight or old.get.estimate != meta.estimate:
      live.listIndexValid = false
      live.listRequested = (false, 0'u64, 0, 0)
  elif op.nodeKind == separator:
    let line = if p.decoration.color.isSome: "currentColor" else: "rgba(128,128,128,0.45)"
    let autoHeight = p.layout.height.get(Dimension()).kind == dkAuto
    el.css("margin", "0")
    el.css("border", "0")
    el.css("background-color", if autoHeight: "transparent".cstring else: cstring(line))
    el.css("background-image", if autoHeight: cstring("linear-gradient(" & line & "," & line & ")") else: "none")
    el.css("background-size", if autoHeight: "100% 1px".cstring else: "")
    el.css("background-repeat", if autoHeight: "no-repeat".cstring else: "")
    el.css("background-position", if autoHeight: "0 50%".cstring else: "")
  else:
    let label = cstring(p.accessibility.label.get(""))
    if el.textContent != label: el.textContent = label
    if op.nodeKind == button: el.disabled = not p.control.enabled.get(true)
  # Removing authored padding restores the UA's ordinary button padding.
  el.padding(p.layout)
  if p.standardUi.isSome:
    case p.standardUi.get.role
    of UiRole.scrollArea:
      # Keep the content subtree mounted; the browser owns wheel, touch and
      # keyboard scrolling while the fixed height comes from Leaf layout.
      el.css("overflow-y", "auto")
      el.css("overflow-x", "hidden")
      el.css("overscroll-behavior", "contain")
      el.css("scrollbar-gutter", "stable")
      el.css("flex-shrink", "0")
    of UiRole.scrollAreaContent:
      # A flex child must not shrink to the viewport, otherwise no scroll range
      # is created even when its children are taller than the viewport.
      el.css("flex", "0 0 auto")
      el.css("min-height", "max-content")
      el.css("align-self", "stretch")
    else: discard
  let d = p.decoration
  el.css("font-size",cstring(if d.fontSize.isSome: px(d.fontSize.get) else: ""))
  el.css("font-weight",if d.weight.isNone: "".cstring else:
    ["400".cstring,"500","600","700"][ord(d.weight.get)])
  var color = ""
  if d.color.isSome:
    let c = d.color.get
    color = "rgba(" & $c.r & "," & $c.g & "," & $c.b & "," & $(float(c.a)/255.0) & ")"
  el.css("color",cstring(color))

proc makeLive(doc: Document, op: UpdateOp, revision: uint64): Live =
  let tag = case op.nodeKind
    of column,row,virtualList: "div"
    of text: "span"
    of button: "button"
    of NodeKind.checkbox,NodeKind.toggle: "label"
    of input: (if op.props.control.multiline.get(false):"textarea" else:"input")
    of progress: "progress"
    of separator: "hr"
    else: raise newException(UiError,"unsupported DOM node")
  let live = Live(el: doc.createElement(cstring(tag)), kind: op.nodeKind,
    parent: op.parent, multiline: op.props.control.multiline.get(false),
    scrollViewport: op.props.standardUi.isSome and
      op.props.standardUi.get.role == UiRole.scrollArea,
    scrollContent: op.props.standardUi.isSome and
      op.props.standardUi.get.role == UiRole.scrollAreaContent,
    scrollRole: op.props.standardUi.isSome and
      op.props.standardUi.get.role in {UiRole.scrollArea, UiRole.scrollAreaContent})
  if live.kind == button: live.el.setAttribute("type","button")
  if live.kind == virtualList:
    live.el.setAttribute("data-leaf-list", "")
    live.listContent = doc.createElement("div")
    live.listContent.setAttribute("data-leaf-list-content", "")
    live.listContent.css("position", "relative")
    live.listContent.css("width", "100%")
    live.listContent.css("min-width", "0")
    live.el.appendChild(live.listContent)
  if op.props.standardUi.isSome and
      op.props.standardUi.get.role == UiRole.scrollArea:
    live.el.setAttribute("data-leaf-scroll-area", "")
  if live.kind in booleanKinds:
    live.check=doc.createElement("input").field
    live.check.setAttribute("type","checkbox")
    if live.kind==NodeKind.toggle:live.check.setAttribute("role","switch")
    live.caption=doc.createElement("span")
    live.el.appendChild(live.check)
    live.el.appendChild(live.caption)
  live.properties(op,revision)
  result = live

proc underList(m: DomMount, h: NodeHandle): bool =
  var cur = h
  var depth = 0
  while cur != NoHandle and depth <= MaxDepth:
    let live = m.nodes.getOrDefault(cur)
    if live == nil: break
    if live.kind == virtualList: return true
    cur = live.parent
    inc depth
  false

proc create(m: DomMount, op: UpdateOp, revision: uint64, listen = true) =
  let doc = m.host.ownerDocument
  let live = makeLive(doc,op,revision)
  live.slot = doc.createElement("div")
  live.slot.setAttribute("data-leaf-slot","")
  live.slot.css("position", "absolute")
  live.slot.css("overflow", "clip")
  live.slot.appendChild(live.el)
  m.nodes[op.handle] = live
  if live.scrollRole: inc m.scrollRoleCount
  if live.kind == virtualList: inc m.listCount
  if live.kind == virtualList or live.row.isSome or
      (m.listCount > 0 and m.underList(op.handle)):
    m.listDirty = true
  if op.nodeKind == virtualList:
    let handle = op.handle
    live.unwatchList = observeResize(live.el, proc() =
      if m.closed or m.owner == nil or m.owner.faulted: return
      if m.nodes.getOrDefault(handle) != live: return
      m.scheduleRowTurn())
  if listen: m.arm(op.handle,live)

proc parent(m: DomMount, h: NodeHandle): Element =
  if h == NoHandle: return m.surface
  let live = m.nodes[h]
  if live.kind == virtualList and live.listContent != nil: return live.listContent
  live.el

proc sizeIn(m: DomMount, op: UpdateOp) =
  let live = m.nodes[op.handle]
  live.parent = op.parent
  m.dimensions(live)

proc remove(m: DomMount, h: NodeHandle) =
  let live = m.nodes[h]
  if live.scrollRole: dec m.scrollRoleCount
  if live.kind == virtualList: dec m.listCount
  if live.kind == virtualList or live.row.isSome or
      (m.listCount > 0 and m.underList(h)):
    m.listDirty = true
  live.disarm()
  if live.unwatchList != nil:
    live.unwatchList()
    live.unwatchList = nil
  live.slot.detach()
  m.nodes.del(h)

proc clear(m: DomMount) =
  for live in m.nodes.values:
    live.disarm()
    if live.unwatchList != nil:
      live.unwatchList()
      live.unwatchList = nil
    live.slot.detach()
  m.nodes.clear()
  m.scrollRoleCount = 0
  m.listCount = 0
  m.listDirty = false

proc refocusCheck(m:DomMount,h:NodeHandle) =
  # Moving a retained label with insertBefore can drop focus to the body.
  # Don't steal focus from another control or revive a disabled/removed one.
  let doc = m.host.ownerDocument
  if h!=NoHandle and doc.activeElement==doc.body:
    let live=m.nodes.getOrDefault(h)
    if live!=nil and live.check!=nil and not live.check.disabled:live.check.focus()

proc hostContentSize(host: Element, heightLimit: float): DipSize =
  var w, h: float
  {.emit: """
    const st=`host`.ownerDocument.defaultView.getComputedStyle(`host`);
    const used=`host`.computedStyleMap();
    if (!`host`.isConnected || !`host`.getClientRects().length ||
        st.display==='inline' ||
        st.writingMode!=='horizontal-tb' || st.direction!=='ltr') {
      `w`=NaN; `h`=NaN;
    } else {
      // CSS serialization can round down a fraction of a layout unit.
      // Measure the ordinary untransformed host's border box instead.
      const r=`host`.getBoundingClientRect();
      const content=(extent,edges)=>Math.max(0,extent-edges.reduce((n,k)=>n+parseFloat(st[k]),0));
      `w`=content(r.width,['paddingLeft','paddingRight','borderLeftWidth','borderRightWidth']);
      `h`=String(used.get('height'))==='auto'?`heightLimit`:
        content(r.height,['paddingTop','paddingBottom','borderTopWidth','borderBottomWidth']);
    }
  """.}
  if not (w >= 0 and w < Inf and h >= 0 and h < Inf):
    fail("bounded DOM layout needs a connected, measurable horizontal LTR host")
  DipSize(width: w, height: h)

proc viewport(m: DomMount): DipSize =
  let host = m.host.hostContentSize(m.limit.height)
  if m.bounded and m.surface.parentNode != nil:
    let r = m.surface.getBoundingClientRect()
    DipSize(width: r.right-r.left, height: r.bottom-r.top)
  else:
    DipSize(width: min(m.limit.width, host.width), height: min(m.limit.height, host.height))

proc measurementRoot(rack: Element): Element =
  {.emit: """
    `rack`.inert=true;
    `rack`.setAttribute('aria-hidden','true');
    `rack`.style.cssText='position:fixed;left:0;top:0;width:64px;height:64px;contain:strict;visibility:hidden;overflow:clip;pointer-events:none';
    const shadow=`rack`.attachShadow({mode:'closed'});
    `result`=`rack`.ownerDocument.createElement('div');
    shadow.append(`result`);
  """.}

proc inheritLeafFont(group: Element, frame: LayoutFrame, parent: NodeHandle) =
  # UA control fonts must keep their own defaults. Apply the nearest authored
  # values to the probe's parent, not to the native probe itself.
  var sizeSet, weightSet: bool
  var h = parent
  while h != NoHandle and not (sizeSet and weightSet):
    let ancestor = frame.entities[h]
    let d = ancestor.props.decoration
    if not sizeSet and d.fontSize.isSome:
      group.css("font-size", cstring(px(d.fontSize.get)))
      sizeSet = true
    if not weightSet and d.weight.isSome:
      group.css("font-weight", ["400".cstring,"500","600","700"][ord(d.weight.get)])
      weightSet = true
    h = ancestor.parent

proc measureLayout(m: DomMount, frame: LayoutFrame, area: DipSize): seq[LayoutBox] =
  # The shared pass caches by effective constraint. Recreate probes on every
  # pass so model, viewport and font changes cannot reuse stale browser metrics.
  let doc = m.host.ownerDocument
  var rack, root: Element
  var probes: Table[NodeHandle, Element]
  var scale: DipSize
  proc measure(e: MountedEntity, a: DipSize): DipSize =
    if e.kind == virtualList:
      return DipSize(width: a.width, height: 0.0)
    var leaf = probes.getOrDefault(e.handle)
    if leaf == nil:
      if rack == nil:
        rack = doc.createElement("div")
        root = rack.measurementRoot()
        m.host.appendChild(rack)
        let ruler = rack.getBoundingClientRect()
        scale = DipSize(width: (ruler.right-ruler.left)/64, height: (ruler.bottom-ruler.top)/64)
        if not (scale.width > 0 and scale.height > 0):
          fail("bounded layout cannot measure its DOM probes")
      leaf = makeLive(doc,e.toUpdateOp(opCreate),0).el
      let group = doc.createElement("div")
      group.inheritLeafFont(frame,e.parent)
      leaf.css("display","block")
      case e.kind
      of separator:
        leaf.css("width","20ch")
        leaf.css("height","1px")
      of progress: discard # Keep the native UA intrinsic width and height.
      else: leaf.css("width","fit-content")
      group.appendChild(leaf)
      root.appendChild(group)
      probes[e.handle] = leaf
    leaf.parentElement.css("width", cstring(px(a.width)))
    leaf.css("max-width", cstring(px(a.width)))
    let r = leaf.getBoundingClientRect()
    DipSize(width: (r.right-r.left)/scale.width, height: (r.bottom-r.top)/scale.height)
  try:
    result = layoutTree(frame.entities,area,measure)
    frame.listHeights.clear()
    frame.listTotals.clear()
    frame.listWidths.clear()
    var boxesByHandle: Table[NodeHandle, LayoutBox]
    for box in result: boxesByHandle[box.handle] = box
    var lists: seq[tuple[handle: NodeHandle, entity: MountedEntity]]
    for e in frame.entities.values:
      if e.kind == virtualList and e.list.isSome: lists.add((e.handle, e))
    if lists.len > 0:
      if not m.scrollbarKnown:
        m.scrollbarWidth = scrollbarWidth(doc)
        m.scrollbarKnown = true
      var rowScope = initLayoutScope(frame.entities, measure)
      for entry in lists:
        if entry.handle notin boxesByHandle: continue
        let e = entry.entity
        let meta = e.list.get
        let box = boxesByHandle[entry.handle]
        let padX = e.props.layout.effectivePaddingX()
        let contentWidth = max(0.0, box.rect.width - 2.0 * padX - m.scrollbarWidth)
        frame.listWidths[entry.handle] = contentWidth
        var index: HeightIndex
        var total = 0.0
        if meta.heightMode == HostHeightMode.uniform:
          total = meta.rowHeight * float(meta.itemCount)
        else:
          let oldLive = m.nodes.getOrDefault(entry.handle)
          let oldValid = oldLive != nil and oldLive.listIndexValid and
            oldLive.listIndexGeneration == meta.sourceGeneration and
            oldLive.listIndexMode == HostHeightMode.variable and
            oldLive.listIndex.len == meta.itemCount and
            abs(oldLive.listIndexWidth - contentWidth) < 0.01
          if oldValid: index = cloneHeightIndex(oldLive.listIndex)
          else: index = initHeightIndex(meta.itemCount, meta.estimate)
          for child in frame.entities.values:
            if child.row.isSome and child.row.get.listHandle == entry.handle:
              let binding = child.row.get
              if binding.sourceGeneration == meta.sourceGeneration and
                  binding.itemIndex >= 0 and binding.itemIndex < meta.itemCount:
                let measured = rowScope.measureSubtree(child.handle,
                  DipSize(width: contentWidth, height: MaxListDimension))
                if classify(measured.height) notin {fcNan, fcInf, fcNegInf}:
                  let h = clamp(ceil(measured.height), 1.0, MaxListDimension)
                  if abs(index.height(binding.itemIndex) - h) > 0.001:
                    index.measure(binding.itemIndex, h)
          total = index.total
        frame.listHeights[entry.handle] = index
        frame.listTotals[entry.handle] = total
        for child in frame.entities.values:
          if child.row.isSome and child.row.get.listHandle == entry.handle:
            let binding = child.row.get
            if binding.sourceGeneration != meta.sourceGeneration or
                binding.itemIndex < 0 or binding.itemIndex >= meta.itemCount: continue
            var rowTop, rowH: float
            if meta.heightMode == HostHeightMode.uniform:
              rowTop = meta.rowHeight * float(binding.itemIndex)
              rowH = meta.rowHeight
            else:
              rowTop = index.prefix(binding.itemIndex)
              rowH = index.height(binding.itemIndex)
            let rowRect = DipRect(x: 0.0, y: rowTop, width: contentWidth, height: rowH)
            for rbox in rowScope.layoutSubtree(child.handle, rowRect, rowRect):
              result.add(rbox)
  finally:
    if rack != nil: rack.detach()

proc candidateEntities(m: DomMount, batch: UpdateBatch): Table[NodeHandle, MountedEntity] =
  result = m.owner.acceptedEntities()
  for op in batch.ops:
    case op.kind
    of opCreate, opUpdate:
      result[op.handle] = MountedEntity(handle: op.handle, nodeId: op.nodeId,
        parent: op.parent, index: op.index, kind: op.nodeKind, props: op.props,
        list: op.list, row: op.row)
    of opMove:
      if result.hasKey(op.handle):
        var e = result[op.handle]
        e.parent = op.parent
        e.index = op.index
        result[op.handle] = e
    of opRemove: result.del(op.handle)
  for order in batch.finalOrders:
    for i, h in order.children:
      if result.hasKey(h):
        var e = result[h]
        e.parent = order.parent
        e.index = i
        result[h] = e

proc entityRole(e: MountedEntity): Option[UiRole] =
  if e.props.standardUi.isSome: some(e.props.standardUi.get.role) else: none(UiRole)

proc validateStructure(entities: Table[NodeHandle, MountedEntity]) =
  var children: Table[NodeHandle, seq[NodeHandle]]
  for e in entities.values: children.mgetOrPut(e.parent, @[]).add(e.handle)
  for e in entities.values:
    if e.kind == virtualList:
      if e.list.isNone: fail("virtual list requires metadata: " & e.nodeId)
      var p = e.parent
      var depth = 0
      while p != NoHandle and depth <= MaxDepth:
        let parent = entities.getOrDefault(p)
        if parent.handle == NoHandle: break
        if parent.kind == virtualList or parent.row.isSome:
          fail("nested virtual list inside a virtual row is not supported: " & e.nodeId)
        p = parent.parent
        inc depth
    let role = entityRole(e)
    if role.isSome:
      case role.get
      of UiRole.scrollArea:
        if e.kind != NodeKind.column: fail("scroll area must be a column: " & e.nodeId)
        if e.props.layout.height.isNone or e.props.layout.height.get.kind != dkFixed:
          fail("scroll area requires an explicit finite height: " & e.nodeId)
        let reason = scrollAreaHeightReason(e.props.layout.height.get.value)
        if reason.len != 0: fail(reason & ": " & e.nodeId)
        var p = e.parent
        var depth = 0
        var insideList = false
        var insideScroll = false
        while p != NoHandle and depth <= MaxDepth:
          let parent = entities.getOrDefault(p)
          if parent.handle == NoHandle: break
          if parent.kind == virtualList or parent.row.isSome: insideList = true
          if entityRole(parent).isSome and entityRole(parent).get in {UiRole.scrollArea, UiRole.scrollAreaContent}:
            insideScroll = true
          p = parent.parent
          inc depth
        if insideList: fail("scroll area inside virtual list rows is not supported: " & e.nodeId)
        if insideScroll: fail("nested scroll areas are not supported: " & e.nodeId)
        let kids = children.getOrDefault(e.handle)
        if kids.len != 1: fail("scroll area requires one scroll content child: " & e.nodeId)
        let kid = entities.getOrDefault(kids[0])
        if kid.handle == NoHandle or kid.kind != NodeKind.column or
            entityRole(kid) != some(UiRole.scrollAreaContent):
          fail("scroll area requires one scroll content child: " & e.nodeId)
        if children.getOrDefault(kid.handle).len == 0:
          fail("scroll content must not be empty: " & e.nodeId)
      of UiRole.scrollAreaContent:
        let parent = if e.parent == NoHandle: MountedEntity() else: entities.getOrDefault(e.parent)
        if e.parent == NoHandle or parent.handle == NoHandle or
            entityRole(parent) != some(UiRole.scrollArea):
          fail("scroll content must be the single child of a scroll area: " & e.nodeId)
        if children.getOrDefault(e.parent).len != 1:
          fail("scroll area requires one scroll content child: " & e.nodeId)
        if children.getOrDefault(e.handle).len == 0:
          fail("scroll content must not be empty: " & e.nodeId)
        var p = parent.parent
        var depth = 0
        while p != NoHandle and depth <= MaxDepth:
          let anc = entities.getOrDefault(p)
          if anc.handle == NoHandle: break
          if entityRole(anc).isSome and entityRole(anc).get in {UiRole.scrollArea, UiRole.scrollAreaContent}:
            fail("nested scroll areas are not supported: " & e.nodeId)
          p = anc.parent
          inc depth
      else: discard
  for e in entities.values:
    if entityRole(e) == some(UiRole.scrollArea):
      var stack = children.getOrDefault(e.handle)
      var steps = 0
      while stack.len > 0:
        let h = stack.pop()
        let kid = entities.getOrDefault(h)
        if kid.handle != NoHandle and kid.kind == virtualList:
          fail("virtual list inside scroll content is not supported: " & kid.nodeId)
        for c in children.getOrDefault(h): stack.add(c)
        inc steps
        if steps > MaxNodes: break

proc prepareLayout(m: DomMount, batch: UpdateBatch,
                    entities: Table[NodeHandle, MountedEntity]): LayoutFrame =
  var count = if m.accepted == nil: 0 else: m.accepted.count
  for op in batch.ops:
    if op.kind in {opUpdate,opRemove} and m.nodes[op.handle].layout.hasBounds: dec count
    if op.kind in {opCreate,opUpdate} and op.props.layout.hasBounds: inc count
  if count == 0: return nil
  result = LayoutFrame(count: count, entities: entities, viewport: m.viewport())
  result.boxes = m.measureLayout(result,result.viewport)

proc project(m: DomMount, boxes: seq[LayoutBox]) =
  # For ordinary hidden overflow, nested clipping by surface, slots and group
  # content gives the same intersection used by the shared layout's clip.
  var origins: Table[NodeHandle, tuple[x,y:float]]
  for box in boxes:
    let live = m.nodes.getOrDefault(box.handle)
    if live == nil: continue
    let r = box.rect
    let parent = origins.getOrDefault(live.parent)
    live.slot.css("left", cstring(px(r.x-parent.x)))
    live.slot.css("top", cstring(px(r.y-parent.y)))
    live.slot.css("width", cstring(px(r.width)))
    live.slot.css("height", cstring(px(r.height)))
    if live.kind == virtualList:
      origins[box.handle] = (0.0, 0.0)
    elif live.kind in {column,row}:
      let x = live.layout.effectivePaddingX
      let y = live.layout.effectivePaddingY
      origins[box.handle] = (r.x+x,r.y+y)
      live.el.css("width", cstring(px(max(0,r.width-2*x))))
      live.el.css("height", cstring(px(max(0,r.height-2*y))))

proc ensureListIndex(live: Live, width: float64) =
  if live.list.isNone: return
  let meta = live.list.get
  if meta.heightMode == HostHeightMode.uniform:
    if not live.listIndexValid or live.listIndexGeneration != meta.sourceGeneration or
        live.listIndexMode != meta.heightMode:
      live.listIndex = HeightIndex()
      live.listIndexValid = true
      live.listIndexGeneration = meta.sourceGeneration
      live.listIndexMode = meta.heightMode
      live.listIndexWidth = width
    return
  if live.listIndexValid and live.listIndexGeneration == meta.sourceGeneration and
      live.listIndexMode == meta.heightMode and live.listIndex.len == meta.itemCount and
      abs(live.listIndexWidth - width) < 0.01:
    return
  live.listIndex = initHeightIndex(meta.itemCount, meta.estimate)
  live.listIndexValid = true
  live.listIndexGeneration = meta.sourceGeneration
  live.listIndexMode = meta.heightMode
  live.listIndexWidth = width

proc listTotalHeight(live: Live): float =
  if live.list.isNone: return 0.0
  let meta = live.list.get
  if meta.heightMode == HostHeightMode.uniform:
    return meta.rowHeight * float(meta.itemCount)
  if live.listIndexValid and live.listIndex.len == meta.itemCount:
    return live.listIndex.total
  meta.estimate * float(meta.itemCount)

proc placeListRow(live: Live, top, height: float) =
  live.slot.css("left", "0px")
  live.slot.css("top", cstring(px(top)))
  live.slot.css("width", "100%")
  live.slot.css("height", cstring(px(max(1.0, height))))

proc setListContentHeight(live: Live, total: float) =
  if live.listContent == nil: return
  live.listContent.css("height", cstring(px(max(0.0, total))))
  let viewport = max(0.0, clientHeight(live.el))
  let limit = max(0.0, total - viewport)
  if scrollTop(live.el) > limit: live.el.scrollTop = limit
  if scrollTop(live.el) < 0.0: live.el.scrollTop = 0.0

proc positionUnboundedLists(m: DomMount) =
  if m.bounded: return
  var wake = false
  var handles: seq[NodeHandle]
  for h in m.nodes.keys: handles.add(h)
  for h in handles:
    let live = m.nodes.getOrDefault(h)
    if live == nil or live.kind != virtualList or live.list.isNone: continue
    let meta = live.list.get
    let width = max(0.0, clientWidth(live.el))
    ensureListIndex(live, width)
    var changed = false
    if meta.heightMode == HostHeightMode.variable and live.listIndexValid:
      var rowHandles: seq[NodeHandle]
      for rh in m.nodes.keys: rowHandles.add(rh)
      for rh in rowHandles:
        let rowLive = m.nodes.getOrDefault(rh)
        if rowLive == nil or rowLive.parent != h or rowLive.row.isNone: continue
        let binding = rowLive.row.get
        if binding.sourceGeneration != meta.sourceGeneration or
            binding.itemIndex < 0 or binding.itemIndex >= meta.itemCount: continue
        if not isConnected(rowLive.el): continue
        let measured = clamp(ceil(rectHeight(rowLive.el)), 1.0, MaxListDimension)
        if abs(live.listIndex.height(binding.itemIndex) - measured) > 0.001:
          live.listIndex.measure(binding.itemIndex, measured)
          changed = true
    var rowHandles: seq[NodeHandle]
    for rh in m.nodes.keys: rowHandles.add(rh)
    for rh in rowHandles:
      let rowLive = m.nodes.getOrDefault(rh)
      if rowLive == nil or rowLive.parent != h or rowLive.row.isNone: continue
      let binding = rowLive.row.get
      if binding.sourceGeneration != meta.sourceGeneration or
          binding.itemIndex < 0 or binding.itemIndex >= meta.itemCount: continue
      var top, rowH: float
      if meta.heightMode == HostHeightMode.uniform:
        top = meta.rowHeight * float(binding.itemIndex)
        rowH = meta.rowHeight
      elif live.listIndexValid and live.listIndex.len == meta.itemCount:
        top = live.listIndex.prefix(binding.itemIndex)
        rowH = live.listIndex.height(binding.itemIndex)
      else:
        top = meta.estimate * float(binding.itemIndex)
        rowH = meta.estimate
      placeListRow(rowLive, top, rowH)
    let total = if meta.heightMode == HostHeightMode.variable and
        live.listIndexValid and live.listIndex.len == meta.itemCount:
      live.listIndex.total
    else:
      listTotalHeight(live)
    setListContentHeight(live, total)
    if changed: wake = true
  if wake: m.scheduleRowTurn()

proc applyListGeometry(m: DomMount, frame: LayoutFrame) =
  if frame == nil: return
  for handle, index in frame.listHeights:
    let live = m.nodes.getOrDefault(handle)
    if live == nil or live.kind != virtualList or live.list.isNone: continue
    let meta = live.list.get
    if meta.heightMode == HostHeightMode.variable:
      live.listIndex = cloneHeightIndex(index)
    else:
      live.listIndex = HeightIndex()
    live.listIndexValid = true
    live.listIndexGeneration = meta.sourceGeneration
    live.listIndexMode = meta.heightMode
    live.listIndexWidth = frame.listWidths.getOrDefault(handle)
    setListContentHeight(live, frame.listTotals.getOrDefault(handle))
  if frame.listHeights.len > 0: m.scheduleRowTurn()

proc syncListRequests(m: DomMount) =
  if m == nil or m.closed or m.owner == nil: return
  if m.owner.faulted or m.owner.closing or m.owner.disposed: return
  var queued = false
  var handles: seq[NodeHandle]
  for h in m.nodes.keys: handles.add(h)
  for h in handles:
    let live = m.nodes.getOrDefault(h)
    if live == nil or live.kind != virtualList or live.list.isNone: continue
    let meta = live.list.get
    let viewport = max(0.0, clientHeight(live.el))
    let width = if m.bounded and live.listIndexValid:
      live.listIndexWidth
    else:
      max(0.0, clientWidth(live.el))
    ensureListIndex(live, width)
    var first = 0
    var finish = 0
    if meta.itemCount > 0 and viewport > 0.0:
      let offset = max(0.0, scrollTop(live.el))
      if meta.heightMode == HostHeightMode.uniform:
        first = int(floor(offset / meta.rowHeight))
        finish = int(ceil((offset + viewport) / meta.rowHeight))
        if first < 0: first = 0
        if first > meta.itemCount: first = meta.itemCount
        if finish < first: finish = first
        if finish > meta.itemCount: finish = meta.itemCount
      elif live.listIndexValid and live.listIndex.len == meta.itemCount:
        let range = live.listIndex.visible(offset, viewport, 0)
        first = range.first
        finish = range.finish
    if live.listRequested.valid and
        live.listRequested.generation == meta.sourceGeneration and
        live.listRequested.first == first and live.listRequested.finish == finish:
      continue
    let request = RowViewportRequest(sessionId: m.owner.sessionId,
      mountGeneration: m.owner.mountGeneration, listHandle: h,
      sourceGeneration: meta.sourceGeneration, first: first, finish: finish,
      protected: @[])
    if m.owner.queueRows(request):
      live.listRequested = (true, meta.sourceGeneration, first, finish)
      queued = true
  if queued:
    try:
      discard m.owner.drainRowRequests()
    except CatchableError as error:
      if not m.closed and m.owner != nil and m.owner.ownsBackend(m.backend):
        m.owner.faultBackendEffects(m.backend, "DOM list viewport failed: " & error.msg)
      else: raise

proc scheduleRowTurn(m: DomMount) =
  if m == nil or m.closed or m.rowWakeQueued: return
  if m.owner == nil or m.owner.faulted or m.owner.closing or m.owner.disposed: return
  m.rowWakeQueued = true
  microtask(proc() =
    m.rowWakeQueued = false
    if m.closed or m.owner == nil: return
    if m.owner.faulted or m.owner.closing or m.owner.disposed: return
    domBoundary:
      m.syncListRequests())

proc watchLayout(host, surface: Element, notify: proc(font: bool)): proc() =
  {.emit: """
    const doc=`host`.ownerDocument, view=doc.defaultView;
    // Projection does not resize the independently allocated viewport.
    const resize = new view.ResizeObserver(()=>`notify`(false));
    const fonts = doc.fonts, font = ()=>`notify`(true);
    const inherited = ()=>{
      const st=view.getComputedStyle(`host`);
      return [st.fontFamily, st.fontSize, st.fontWeight, st.fontStyle, st.fontStretch,
        st.lineHeight, st.letterSpacing, st.wordSpacing, st.fontVariationSettings,
        st.fontFeatureSettings, st.direction, st.writingMode, st.whiteSpace,
        st.textTransform, st.wordBreak, st.overflowWrap].join('|');
    };
    let signature = inherited();
    const attrs = new view.MutationObserver(records=>{
      const next=inherited(), changed=next!==signature;
      signature=next;
      if(changed || records.some(r=>r.attributeName==='lang')) font();
    });
    const stop = ()=>{
      resize.disconnect(); attrs.disconnect();
      fonts.removeEventListener('loadingdone',font);
      fonts.removeEventListener('loadingerror',font);
    };
    try {
      resize.observe(`surface`);
      fonts.addEventListener('loadingdone',font);
      fonts.addEventListener('loadingerror',font);
      for(let el=`host`;el;el=el.parentElement)
        attrs.observe(el,{attributes:true,attributeFilter:['style','class','lang','dir']});
    } catch(e) { stop(); throw e; }
    `result`=stop;
  """.}

proc stopWatching(m: DomMount) =
  inc m.layoutEpoch
  m.layoutQueued = false
  m.fontsDirty = false
  if m.unwatch != nil:
    m.unwatch()
    m.unwatch = nil

proc queueLayout(m: DomMount, font: bool, epoch: uint64) =
  if m.closed or m.layoutEpoch != epoch or m.owner.faulted: return
  m.fontsDirty = m.fontsDirty or font
  if m.layoutQueued: return
  m.layoutQueued = true
  microtask(proc() =
    if m.closed or m.layoutEpoch != epoch: return
    m.layoutQueued = false
    let force = m.fontsDirty
    m.fontsDirty = false
    let frame = m.accepted
    if frame == nil or m.owner.faulted: return
    var projecting = false
    try:
      domBoundary:
        let area = m.viewport()
        if not force and area == frame.viewport: return
        let boxes = m.measureLayout(frame,area)
        if m.closed or m.layoutEpoch != epoch or m.accepted != frame: return
        projecting = true
        m.project(boxes)
        frame.boxes = boxes
        frame.viewport = area
        m.applyListGeometry(frame)
    except CatchableError as error:
      var reason = error.msg
      if projecting:
        try:
          domBoundary: m.project(frame.boxes)
        except CatchableError as replay:
          reason.add("; restore: " & replay.msg)
      m.stopWatching()
      m.owner.faultBackendEffects(m.backend,"DOM environment layout failed: " & reason))

proc invalidateDomFonts*(m: DomMount) =
  ## Notify this bounded mount after a font change with no FontFaceSet event,
  ## for example adding/removing an already-loaded FontFace or editing CSSOM.
  if m != nil and m.bounded: m.queueLayout(true,m.layoutEpoch)

proc setLayoutMode(m: DomMount, on: bool) =
  m.stopWatching()
  m.bounded = on
  m.surface.css("position", if on: "relative".cstring else: "")
  m.surface.css("overflow", if on: "clip".cstring else: "")
  m.surface.css("max-height", if on: "100%".cstring else: "")
  if on:
    let epoch = m.layoutEpoch
    m.unwatch = watchLayout(m.host,m.surface,proc(font: bool) = m.queueLayout(font,epoch))

proc layoutBoundCount(m: DomMount, batch: UpdateBatch): int =
  result = if m.accepted == nil: 0 else: m.accepted.count
  for op in batch.ops:
    if op.kind in {opUpdate, opRemove} and m.nodes[op.handle].layout.hasBounds: dec result
    if op.kind in {opCreate, opUpdate} and op.props.layout.hasBounds: inc result

proc touchesScrollOrList(m: DomMount, batch: UpdateBatch): bool =
  for op in batch.ops:
    if op.kind in {opCreate, opUpdate}:
      if op.nodeKind == virtualList: return true
      if op.props.standardUi.isSome and
          op.props.standardUi.get.role in {UiRole.scrollArea, UiRole.scrollAreaContent}:
        return true
    if op.kind != opUpdate:
      if m.scrollRoleCount > 0 or m.listCount > 0: return true
    else:
      let live = m.nodes.getOrDefault(op.handle)
      if live != nil and (live.kind == virtualList or live.scrollRole): return true
  false

proc driver(m: DomMount): Backend =
  result = Backend(capabilities:caps)
  result.prepare = proc(batch: UpdateBatch) =
    if not batch.isDelta: fail("DOM host requires a managed typed batch")
    for op in batch.ops:
      if op.kind in {opCreate,opUpdate}: validate(op)
      if op.kind==opUpdate and op.nodeKind==input and
          m.nodes[op.handle].multiline!=op.props.control.multiline.get(false):
        fail("changing input multiline mode requires a new key")
    let bounds = m.layoutBoundCount(batch)
    let needValidate = m.touchesScrollOrList(batch)
    var entities: Table[NodeHandle, MountedEntity]
    if bounds > 0 or needValidate:
      entities = m.candidateEntities(batch)
    if needValidate: validateStructure(entities)
    domBoundary:
      if bounds > 0:
        m.prepared = m.prepareLayout(batch, entities)
      else:
        m.prepared = nil
  result.discardPrepared = proc() = m.prepared = nil
  result.acceptedDelta = proc(delta: HostAcceptedDelta) {.raises:[].} =
    m.accepted = m.prepared
    m.prepared = nil
  var restoreFocus=NoHandle
  result.apply = proc(batch: UpdateBatch) =
    let focused=m.nodes.getOrDefault(m.lastCheckFocus)
    restoreFocus=if focused!=nil and focused.check!=nil and Element(focused.check)==m.host.ownerDocument.activeElement:
      m.lastCheckFocus else:NoHandle
    domBoundary:
      let changed = m.bounded != (m.prepared != nil)
      if changed: m.setLayoutMode(m.prepared != nil)
      for op in batch.ops:
        case op.kind
        of opCreate:
          m.create(op,batch.revision)
          m.sizeIn(op)
          if op.parent == NoHandle: m.surface.appendChild(m.nodes[op.handle].slot)
        of opUpdate:
          let live = m.nodes[op.handle]
          let oldScroll = live.scrollRole
          live.properties(op,batch.revision)
          if oldScroll != live.scrollRole:
            if live.scrollRole: inc m.scrollRoleCount else: dec m.scrollRoleCount
          if live.kind == virtualList or op.row.isSome or
              (m.listCount > 0 and m.underList(op.handle)):
            m.listDirty = true
          m.sizeIn(op)
        of opMove:
          if op.row.isSome: m.listDirty = true
          m.sizeIn(op)
          let slot = m.nodes[op.handle].slot
          if op.parent == NoHandle and slot.parentNode != m.surface: m.surface.appendChild(slot)
          # Non-root placement comes from the authoritative child orders below.
        of opRemove: m.remove(op.handle)
      if changed:
        for live in m.nodes.values: m.dimensions(live)
      for order in batch.finalOrders:
        let parent = m.parent(order.parent)
        var before: dom.Node
        for i in countdown(order.children.high,0):
          let el = m.nodes[order.children[i]].slot
          if el.parentNode != parent or el.nextSibling != before:
            parent.insertBefore(el,before)
          before = el
      if m.prepared != nil: m.project(m.prepared.boxes)
      if m.surface.parentNode == nil: m.host.appendChild(m.surface)
      if m.prepared != nil:
        if m.prepared.listHeights.len > 0:
          m.applyListGeometry(m.prepared)
      elif m.listCount > 0 and m.listDirty:
        m.positionUnboundedLists()
        m.scheduleRowTurn()
      m.listDirty = false
      m.refocusCheck(restoreFocus)
      restoreFocus=NoHandle
  result.restore = proc(entities: Table[NodeHandle,MountedEntity]) =
    domBoundary:
      m.clear()
      m.setLayoutMode(m.accepted != nil)
      var order: seq[MountedEntity]
      for entity in entities.values:
        m.create(entity.toUpdateOp(opCreate),m.runtime.acceptedRevision,listen=false) # rebind installs the new generation
        order.add(entity)
      order.sort(proc(a,b: MountedEntity): int = cmp(a.index,b.index))
      for e in order:
        m.sizeIn(e.toUpdateOp(opCreate))
        m.parent(e.parent).appendChild(m.nodes[e.handle].slot)
      if m.accepted != nil:
        m.project(m.accepted.boxes)
        if m.accepted.listHeights.len > 0:
          m.applyListGeometry(m.accepted)
      elif m.listCount > 0:
        m.positionUnboundedLists()
      if m.listCount > 0: m.scheduleRowTurn()
      m.listDirty = false
      m.refocusCheck(restoreFocus)
      restoreFocus=NoHandle
  result.rebind = proc(id, generation: uint64) =
    domBoundary:
      m.mount = generation
      for h,live in m.nodes: m.arm(h,live)
  result.bindingValid = proc(h: NodeHandle, generation: uint64): bool =
    let live = m.nodes.getOrDefault(h)
    live != nil and live.listeners.len!=0 and live.binding == generation
  result.settle = proc(s:EventSettlement) =
    let live=m.nodes[s.handle]
    if live.kind==input or live.check!=nil:
      domBoundary:
        live.reconcile(s.sequence)
        if live.afterChange!=nil:live.afterChange(s.sequence)
  result.dispose = proc() =
    m.closed = true
    m.rowWakeQueued = false
    domBoundary:
      m.stopWatching()
      m.accepted = nil
      m.prepared = nil
      m.clear()
      m.surface.detach()

proc mountDom*(root: Element, app: Application, mode = strict): DomMount =
  if root == nil: fail("missing DOM mount element")
  let rt = newRuntime(app)
  try:
    # This host drives native inputs, not a lifecycle/animation frame loop.
    rt.configureTaskPumpInternal(false)
    let cfg = rt.applicationConfig
    let m = DomMount(host: root, surface: root.ownerDocument.createElement("div"),
      limit: DipSize(width: float(cfg.width), height: float(cfg.height)))
    m.surface.css("display","flex")
    m.surface.css("flex-direction","column")
    m.surface.css("align-items","flex-start")
    m.surface.css("width",cstring(px(float(cfg.width))))
    m.surface.css("max-width","100%")
    m.surface.css("height",cstring(px(float(cfg.height))))
    inc nextSession
    m.backend=m.driver
    discard attachBackendObserved(rt,m.backend,HostContext(sessionId:nextSession,
      mountGeneration:1,scale:1,contentWidth:float(cfg.width),contentHeight:float(cfg.height)),
      mode,proc(s: BackendSession) {.raises:[].} = m.owner = s)
    result = m
  except CatchableError:
    rt.closeRuntime()
    raise

proc close*(m: DomMount) =
  if m == nil: return
  m.owner.dispose()
  m.runtime.closeRuntime()
