## Gallery navigation uses caller-owned state and ordinary Native Host nodes.
import std/[json,tables,strutils]
import ../[core,gallery_navigation_protocol]
import ../ui as standard
import ./[gallery,structured_input]
export gallery_navigation_protocol

type
  NavigationRequest* = proc(id:string) {.closure.}
  TabPage* = object
    item*:NavigationChoice
    panel*:Node
  ToolAction* = object
    id*,label*:string
    icon*:ButtonIcon
    disabled*,toggle*,pressed*:bool
  ToolRequest* = proc(id:string,pressed:bool) {.closure.}
  SplitRequest* = proc(permille:int) {.closure.}
  ScrollAxis* {.pure.}=enum vertical,horizontal,both

proc box(kind:NodeKind,key:string,children:seq[Node],role="",gap=6,text=""):Node =
  core.ui(kind,key=key,text=text,children=children,styles=style({"width":"full","gap": $gap}),
    attributes=(if role.len==0:default(Styles) else:style({"ui_role":role})))

proc collapsible*(title:string,expanded:bool,content:Node,onOpen:Callback,key="",disabled=false):Node =
  checkName(title)
  if content==nil:fail("Collapsible requires content")
  proc toggle(e:Event) =
    if not disabled and onOpen!=nil:onOpen(Event(kind:openChange,open:e.checked))
  let trigger=core.ui(NodeKind.checkbox,key="disclosure-trigger",text=title,disabled=disabled,
    attributes=style({"ui_role":"galleryDisclosureTrigger","checked": $expanded}),
    styles=style({"width":"full","height":"34"}),onChange=toggle)
  var children= @[trigger]
  if expanded:children.add(box(NodeKind.column,"disclosure-body",@[content]))
  box(NodeKind.column,key,children,"galleryDisclosure")

proc accordion*(entries:openArray[TabPage],expandedId:string,onOpen:NavigationRequest,key=""):Node =
  ## One open at a time, or none. Empty request collapses the current section.
  var items:seq[NavigationChoice]
  for entry in entries:items.add(entry.item)
  let reason=choiceReason(items,expandedId,true)
  if reason.len!=0:fail(reason)
  proc request(id:string):Callback =
    result=proc(e:Event)=
      if onOpen!=nil:onOpen(if e.open:id else:"")
  var sections:seq[Node]
  for entry in entries:
    sections.add(collapsible(entry.item.label,entry.item.id==expandedId,entry.panel,
      request(entry.item.id),key=entry.item.id,disabled=entry.item.disabled))
  box(NodeKind.column,key,sections)

proc tabs*(label:string,entries:openArray[TabPage],selectedId:string,
    onSelect:NavigationRequest,key=""):Node =
  checkName(label)
  var items:seq[NavigationChoice]
  var data=newJArray()
  for entry in entries:
    if entry.panel==nil:fail("Tab requires panel")
    items.add(entry.item)
    data.add(%*[entry.item.id,entry.item.label,entry.item.disabled])
  let reason=choiceReason(items,selectedId,true)
  if reason.len!=0:fail(reason)
  proc request(e:Event) =
    let index=choiceIndex(items,e.value)
    if index>=0 and not items[index].disabled and onSelect!=nil:onSelect(e.value)
  let strip=core.ui(NodeKind.tag,key="tab-strip",text=label,onChange=request,
    styles=style({"width":"full","height":"34"}),attributes=style({
      "ui_role":"galleryTabStrip","ui_nav_items": $data,"ui_nav_selected":selectedId}))
  var children= @[strip]
  let index=choiceIndex(items,selectedId)
  if index>=0:
    children.add(box(NodeKind.column,"tab-panel-" & selectedId,@[entries[index].panel],
      "galleryTabPanel",text=items[index].label))
  box(NodeKind.column,key,children)

proc sidebar*(label:string,items:openArray[NavigationChoice],selectedId:string,
    onSelect:NavigationRequest,key=""):Node =
  checkName(label)
  let reason=choiceReason(items,selectedId,true)
  if reason.len!=0:fail(reason)
  var groups:seq[string]
  for item in items:
    if item.group notin groups:groups.add(item.group)
  let itemsCopy= @items
  proc pick(e:Event) =
    let i=choiceIndex(itemsCopy,e.value)
    if i>=0 and not itemsCopy[i].disabled and onSelect!=nil:onSelect(e.value)
  var children:seq[Node]
  for group in groups:
    var choices:seq[Node]
    var current=""
    for item in items:
      if item.group==group:
        choices.add(standard.radioGroupItem(item.id,item.label,key=item.id,disabled=item.disabled))
        if item.id==selectedId:current=item.id
    children.add(standard.radioGroup(choices,current,label=(if group.len==0:label else:group),
      key="sidebar-group-" & $group.len & "-" & group,onChange=pick))
  gallery.groupBox(label,children,key)

proc toolbar*(label:string,tools:openArray[ToolAction],onAction:ToolRequest,key=""):Node =
  checkName(label)
  var items:seq[NavigationChoice]
  for item in tools:items.add(NavigationChoice(id:item.id,label:item.label,disabled:item.disabled))
  let reason=choiceReason(items,"",true)
  if reason.len!=0:fail(reason)
  proc callback(tool:ToolAction):Callback =
    result=proc(e:Event)=
      if not tool.disabled and onAction!=nil:onAction(tool.id,tool.toggle and e.checked)
  var children:seq[Node]
  for tool in tools:
    let action=if tool.toggle:
      gallery.toggle(tool.label,tool.pressed,callback(tool),key=tool.id,disabled=tool.disabled)
      else:gallery.button(tool.label,callback(tool),key=tool.id,disabled=tool.disabled,icon=tool.icon)
    var layout=action.styles
    layout["width"]="full"
    var attrs=action.attributes
    if tool.icon!=ButtonIcon.none:attrs["button_icon"]= $tool.icon
    children.add(core.ui(action.kind,key=action.key,text=action.text,disabled=action.disabled,
      onChange=action.handler(change),onClick=action.handler(click),styles=layout,attributes=attrs))
  let row=box(NodeKind.row,"toolbar-actions",children,"galleryToolbar",text=label)
  let viewport=standard.scrollArea(standard.scrollAreaContent(@[row]),ToolbarViewportDip,key)
  var attrs=viewport.attributes
  attrs["ui_toolbar_count"]= $children.len
  core.ui(NodeKind.column,key=key,text=label,children=viewport.children,
    styles=viewport.styles,attributes=attrs)

proc statusBar*(label,left,center,right:string,key=""):Node =
  checkName(label)
  proc slot(value,key:string):Node =
    core.ui(NodeKind.text,key=key,text=value,attributes=style({"single_line":"true"}),
      styles=style({"width":"full","height":"25"}))
  box(NodeKind.row,key,@[slot(left,"left"),slot(center,"center"),slot(right,"right")],
    "galleryStatusBar",text=label & " · " & left & " · " & center & " · " & right)

proc scrollable*(label:string,children:seq[Node],height:float64,key="",axis=ScrollAxis.vertical):Node =
  checkName(label)
  if axis!=ScrollAxis.vertical:fail("Scrollable supports only the vertical axis")
  let n=standard.scrollArea(standard.scrollAreaContent(children),height,key)
  var attrs=n.attributes
  attrs["ui_gallery_scrollable"]="true"
  core.ui(n.kind,key=key,text=label,children=n.children,styles=n.styles,attributes=attrs)

proc resizable*(label:string,left,right:Node,spec:SplitSpec,onResize:SplitRequest,key="",disabled=false):Node =
  checkName(label)
  if left==nil or right==nil or not spec.validSplit:fail("invalid Resizable panes or size bounds")
  let raw= $spec.ratio & ":" & $spec.minimum & ":" & $spec.maximum & ":" &
    $spec.leftMin & ":" & $spec.rightMin
  proc change(e:Event) =
    if disabled or onResize==nil:return
    var ratio:int
    try:ratio=parseInt(e.value)
    except ValueError:return
    if ratio in spec.minimum..spec.maximum:onResize(ratio)
  let grip=core.ui(NodeKind.tag,key="split-grip",text=label,disabled=disabled,onChange=change,
    styles=style({"width": $SplitGripDip,"height":"full"}),
    attributes=style({"ui_role":"galleryDivider","ui_split":raw}))
  core.ui(NodeKind.row,key=key,children= @[
    box(NodeKind.column,"split-left",@[left]),grip,box(NodeKind.column,"split-right",@[right])],
    styles=style({"width":"full","align":"stretch"}),attributes=style({"ui_role":"gallerySplit","ui_split":raw}))

proc settings*(label:string,sections:openArray[TabPage],selectedId:string,onSelect:NavigationRequest,
    onApply,onCancel,onReset:Callback,key="",error=""):Node =
  checkName(label)
  var items:seq[NavigationChoice]
  for section in sections:
    if section.panel==nil:fail("Settings requires real section content")
    items.add(section.item)
  let reason=choiceReason(items,selectedId)
  if reason.len!=0:fail(reason)
  let index=choiceIndex(items,selectedId)
  var children= @[standard.cardTitle(label),sidebar("设置分组",items,selectedId,onSelect,"settings-navigation"),
    box(NodeKind.column,"settings-" & selectedId,@[sections[index].panel])]
  if error.len>0:children.add(standard.fieldError(error))
  children.add(box(NodeKind.row,"settings-actions",@[
    gallery.button("应用",onApply,key="settings-apply",disabled=onApply==nil),
    gallery.button("取消",onCancel,key="settings-cancel",disabled=onCancel==nil),
    gallery.button("恢复默认",onReset,key="settings-reset",disabled=onReset==nil)]))
  box(NodeKind.column,key,children)

proc stepper*(label:string,steps:openArray[StepChoice],currentId:string,content:Node,
    onSelect:NavigationRequest,key="",allowJump=false,error=""):Node =
  checkName(label)
  if content==nil:fail("Stepper requires step content")
  var items:seq[NavigationChoice]
  for step in steps:items.add(NavigationChoice(id:step.id,label:step.label,disabled:step.disabled))
  let reason=choiceReason(items,currentId)
  if reason.len!=0:fail(reason)
  let current=choiceIndex(items,currentId)
  let model= @steps
  proc request(target:int):Callback =
    result=proc(e:Event)=
      if onSelect!=nil and mayVisit(model,current,target,allowJump):onSelect(model[target].id)
  var choices:seq[Node]
  for i,step in model:
    let state=if i==current:"当前 · " elif step.complete:"已完成 · " else:"待完成 · "
    choices.add(gallery.button(state & step.label,request(i),key="step-" & step.id,
      disabled=not mayVisit(model,current,i,allowJump) or onSelect==nil,
      variant=(if i==current:UiVariant.secondary else:UiVariant.outline)))
  var children= @[standard.cardTitle(label),box(NodeKind.column,"steps",choices,"galleryStepperRail",text=label),content]
  if error.len>0:children.add(standard.fieldError(error))
  children.add(box(NodeKind.row,"step-actions",@[
    gallery.button("上一步",request(current-1),key="step-prev",disabled=onSelect==nil or not mayVisit(model,current,current-1,allowJump)),
    gallery.button("下一步",request(current+1),key="step-next",disabled=onSelect==nil or not mayVisit(model,current,current+1,allowJump))]))
  box(NodeKind.column,key,children)
