## Gallery structured input components use controlled native EDIT and controls.
import std/[options, tables, unicode]
import ../core
import ../ui as standard
import ./gallery

export standard.structured_input_protocol

type
  NumberRequest* = proc(value:Option[int]) {.closure.}
  IntegerRequest* = proc(value:int) {.closure.}

proc checkName*(label:string) =
  if label.len==0 or unicode.isSpace(label):fail("structured input requires an accessible label")

proc structuredEdit*(value:string,keys:StructuredKeys,onChange,onSubmit:Callback,
    key="",placeholder="",disabled=false,invalid=false,resetToken=0'u64,width="full",readOnly=false):Node =
  var attrs=style({"ui_role":"input","ui_invalid": $invalid})
  if keys!=StructuredKeys.none:attrs["ui_edit_keys"]= $keys
  if readOnly:attrs["ui_read_only"]="true"
  if resetToken!=0:attrs["input_reset_token"]= $resetToken
  core.ui(NodeKind.input,key=key,text=value,placeholder=placeholder,onChange=onChange,onSubmit=onSubmit,
    disabled=disabled,styles=style({"width":width,"height":"34"}),attributes=attrs)

proc numberInput*(label,draft:string,r:DecimalRange,accepted:Option[int],
    onDraft:Callback=nil,onCommit:NumberRequest=nil,key="",disabled=false,resetToken=0'u64):Node =
  ## Values use scaled integer units. The caller owns both accepted value and EDIT draft.
  checkName(label)
  if not r.validRange or (accepted.isSome and not r.acceptsNumber(accepted.get)):
    fail("NumberInput requires a valid range and an on-grid accepted value")
  let parsed=r.parseNumberDraft(draft)
  proc request(e:Event) =
    if disabled or onCommit==nil or e.composition notin {compositionNone, compositionEnd}:return
    let input=r.parseNumberDraft(e.value)
    case e.structuredKey.get(StructuredKey.enter)
    of StructuredKey.enter:
      if input.kind==NumberDraftKind.empty:onCommit(none(int))
      elif input.kind==NumberDraftKind.value:onCommit(some(input.units))
    of StructuredKey.up, StructuredKey.down:
      onCommit(some(r.moveNumber((if input.kind==NumberDraftKind.value:some(input.units) else:accepted),
        (if e.structuredKey.get==StructuredKey.up:1 else: -1))))
    of StructuredKey.first:onCommit(some(r.minimum))
    of StructuredKey.last:onCommit(some(r.maximum))
    else:discard
  proc step(direction:StructuredKey):Callback =
    result=proc(e:Event)=request(Event(kind:submit,value:draft,structuredKey:some(direction)))
  let input=structuredEdit(draft,StructuredKeys.number,onDraft,request,
    key="value",disabled=disabled,invalid=parsed.kind==NumberDraftKind.invalid,resetToken=resetToken)
  let base=if parsed.kind==NumberDraftKind.value:some(parsed.units) else:accepted
  let contents=core.ui(NodeKind.row,children= @[
    gallery.button("减少" & label,step(StructuredKey.down),key="decrement",size=UiSize.icon,
      icon=ButtonIcon.minus,variant=UiVariant.outline,disabled=disabled or onCommit==nil or base==some(r.minimum)),
    input,
    gallery.button("增加" & label,step(StructuredKey.up),key="increment",size=UiSize.icon,
      icon=ButtonIcon.plus,variant=UiVariant.outline,disabled=disabled or onCommit==nil or base==some(r.maximum))],
    styles=style({"gap":"4","width":"full","align":"center"}))
  var children= @[standard.label(label),contents]
  if parsed.kind==NumberDraftKind.invalid:
    children.add(standard.fieldError("请输入范围内的有效步进值。"))
  standard.field(children,key=key)

proc slider*(label:string,minimum,maximum,step,value:int,onChange:Callback=nil,key="",disabled=false,readOnly=false):Node =
  ## Changes carry exact integer values in Event.value. Native Win32 trackbar.
  checkName(label)
  let r=DecimalRange(minimum:minimum,maximum:maximum,step:step)
  if not r.acceptsNumber(value):fail("Slider requires an on-grid value")
  proc request(e:Event) =
    if not (readOnly or disabled) and onChange!=nil:onChange(e)
  core.ui(NodeKind.tag,key=key,text=label,onChange=request,disabled=disabled,
    styles=style({"width":"full","height":"34"}),attributes=style({
      "ui_role":"gallerySlider","ui_slider": $minimum & ":" & $maximum & ":" & $step & ":" & $value,
      "ui_read_only": $readOnly}))

proc rating*(label:string,value:int,onChange:Callback=nil,key="",disabled=false,readOnly=false):Node =
  ## Five whole stars, 0 meaning unset. Read-only is display mode: like
  ## disabled, it removes the rating group's interactive keyboard tab stop.
  checkName(label)
  if value notin 0..5:fail("Rating requires 0..5 whole stars")
  var options:seq[Node]
  for i in 1..5:
    options.add(core.ui(NodeKind.checkbox,key="star-" & $i,text= $i & " 星",
      attributes=style({"ui_role":"radioGroupItem","radio_value": $i,"checked":"false",
        "ui_rating_mark": (if i<=value:"filled" else:"outline")})))
  standard.horizontalRadioGroup(options,(if value==0:"" else: $value),label=label,key=key,
    disabled=disabled or readOnly,onChange=(if readOnly:nil else:onChange))

proc combobox*(label,query,value:string,choices:openArray[SelectOption],open:bool,
    onQuery:Callback=nil,onChange:Callback=nil,onOpenChange:Callback=nil,
    key="",placeholder="搜索选项",width=240.0,disabled=false,resetToken=0'u64,
    showAll=false):Node =
  ## Controlled editable single select. Query and accepted option key are
  ## independent: filtering a selection out does not clear its accepted key.
  checkName(label)
  let full=SelectProps(editable:true,label:label,placeholder:placeholder,value:value,
    options:if choices.len==0:editableOptions(choices,"") else: @choices,width:width)
  let reason=invalidSelectReason(full)
  if reason.len!=0:fail(reason)
  let matches=editableOptions(choices,if showAll:"" else:query)
  var props=SelectProps(editable:true,label:label,placeholder:placeholder,options:matches,
    width:width,open:open and not disabled,value:value)
  if not props.usable(props.selectedIndex):props.value=""
  proc queryRequest(e:Event) =
    if not disabled and onQuery!=nil and e.composition in {compositionNone,compositionEnd}:
      onQuery(e)
  proc clearRequest(e:Event) =
    if not disabled and onChange!=nil:onChange(Event(kind:change,value:""))
  let root=core.ui(NodeKind.column,key="search-select",text=label,children= @[
    structuredEdit(query,StructuredKeys.search,queryRequest,nil,key="query",
      placeholder=placeholder,disabled=disabled,resetToken=resetToken),
    standard.selectTrigger("显示或隐藏选项",disabled=disabled,key="show-options"),
    gallery.button("清空选择",clearRequest,key="clear-choice",disabled=disabled or onChange==nil)],
    attributes=style({"ui_role":"select"}),styles=style({"width": $props.selectWidth,"gap":"4"}),
    onChange=onChange,onOpenChange=onOpenChange,select=some(props))
  standard.field(@[standard.label(label),root],key=key)
