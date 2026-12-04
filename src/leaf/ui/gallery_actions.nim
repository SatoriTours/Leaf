## Controlled local Gallery commands, notifications, and native affordances.
import std/[json,options,tables,sets]
import ../[core,gallery_action_protocol]
import ../ui as standard
import ./[gallery,structured_input]
export gallery_action_protocol

type
  ActionRequest* = proc(id:string) {.closure.}
  ToastRequest* = proc(id:string,generation:uint64,reason:ToastDismissal) {.closure.}

proc actionButton(label,key:string,role:UiRole,callback:Callback,attrs:Styles,
    disabled=false,icon=ButtonIcon.none,iconOnly=false):Node =
  let n=gallery.button(label,callback,key,size=(if iconOnly:UiSize.icon else:UiSize.normal),
    variant=UiVariant.outline,disabled=disabled,icon=icon)
  var combined=n.attributes
  combined["ui_role"]= $role
  for k,v in attrs:combined[k]=v
  core.ui(NodeKind.button,key=key,text=label,disabled=disabled,styles=n.styles,
    attributes=combined,onClick=n.handler(click))

proc menu*(label:string,items:openArray[ActionItem],onAction:ActionRequest,
    key="",disabled=false,compact=false):Node =
  ## Native transient command menu. Dismissal without a choice is not an event.
  checkName(label)
  let reason=actionReason(items)
  if reason.len!=0:fail(reason)
  let available= @items
  var jsonItems=newJArray()
  var enabled=false
  for item in available:
    if item.group.len!=0:fail("menu supports a flat list of commands")
    jsonItems.add(%*[item.id,item.label,item.disabled])
    enabled=enabled or not item.disabled
  proc request(e:Event) =
    if not disabled and onAction!=nil and actionAt(available,e.value).isSome:onAction(e.value)
  actionButton(label,key,UiRole.galleryMenuTrigger,request,style({"ui_actions": $jsonItems}),
    disabled=disabled or not enabled or onAction==nil,icon=ButtonIcon.chevronDown,iconOnly=compact)

proc dropdownButton*(label,menuLabel:string,onPrimary:Callback,items:openArray[ActionItem],
    onAction:ActionRequest,key="",disabled=false):Node =
  checkName(label)
  core.ui(NodeKind.row,key=key,children= @[
    gallery.button(label,onPrimary,key="primary-action",disabled=disabled or onPrimary==nil),
    menu(menuLabel,items,onAction,key="menu-action",disabled=disabled,compact=true)],
    styles=style({"gap":"2","width":"full"}))

proc tooltip*(label,help:string,key=""):Node =
  checkName(label)
  if not boundedName(help,2048):fail("Tooltip requires help text")
  actionButton(label,key,UiRole.galleryTooltip,nil,style({"ui_tooltip":help}),
    icon=ButtonIcon.info,iconOnly=true)

proc command*(label,query:string,items:openArray[ActionItem],onQuery:Callback,onAction:ActionRequest,
    key="",disabled=false,viewportHeight=160.0):Node =
  checkName(label)
  if not (viewportHeight>=72 and viewportHeight<=224):fail("Command viewport must fit 72..224 DIP")
  let reason=actionReason(items)
  if reason.len!=0:fail(reason)
  let catalog= @items
  let matches=matchingActions(catalog,query)
  proc send(id:string):Callback =
    result=proc(e:Event)=
      if not disabled and onAction!=nil:onAction(id)
  proc queryChange(e:Event) =
    if not disabled and onQuery!=nil and e.composition in {compositionNone,compositionEnd}:onQuery(e)
  proc submitQuery(e:Event) =
    if disabled or onAction==nil or e.composition notin {compositionNone,compositionEnd}:return
    for item in matchingActions(catalog,e.value):
      if not item.disabled:
        onAction(item.id);break
  var children= @[standard.label(label),structuredEdit(query,StructuredKeys.command,queryChange,submitQuery,
    key="command-query",placeholder="查找命令",disabled=disabled)]
  var choices:seq[Node]
  if matches.len==0:choices.add(standard.fieldDescription("没有匹配命令"))
  var groups:seq[string]
  for item in matches:
    if item.group notin groups:groups.add(item.group)
  for group in groups:
    if group.len>0:choices.add(standard.fieldDescription(group))
    for item in matches:
      if item.group==group:
        let choice=actionButton(item.label,"command-" & item.id,UiRole.galleryCommandItem,send(item.id),
          default(Styles),disabled=disabled or item.disabled or onAction==nil)
        var layout=choice.styles
        layout["width"]="full"
        choices.add(core.ui(choice.kind,key=choice.key,text=choice.text,disabled=choice.disabled,
          styles=layout,attributes=choice.attributes,onClick=choice.handler(click)))
  let viewport=standard.scrollArea(standard.scrollAreaContent(choices,key="command-options"),
    viewportHeight,key="command-viewport")
  let content=standard.field(children)
  core.ui(NodeKind.column,key=key,children= @[content,viewport],
    styles=style({"width":"full","gap":"6"}),attributes=style({"ui_role":"galleryCommand"}))

proc notifications*(items:openArray[ToastItem],fallbackKey:string,onDismiss:ToastRequest,key=""):Node =
  ## Stable ID/generation. Same generation does not rearm a timed-out item.
  if items.len>MaxGalleryToasts or not boundedName(fallbackKey,128) or onDismiss==nil:
    fail("Notification requires a bounded stack, focus fallback and dismiss handler")
  var seen:HashSet[string]
  var children:seq[Node]
  proc dismiss(item:ToastItem):Callback =
    result=proc(e:Event)=
      onDismiss(item.id,item.generation,(if e.value=="timeout":ToastDismissal.timeout else:ToastDismissal.manual))
  for item in items:
    if not validToast(item) or item.id in seen:fail("invalid or duplicate notification")
    seen.incl(item.id)
    let generation= $item.id.len & "-" & item.id & "-" & $item.generation
    children.add(core.ui(NodeKind.row,key=generation,children= @[
      standard.alert(@[standard.alertTitle(item.text)]),
      actionButton("关闭通知","toast-close",UiRole.galleryToastClose,dismiss(item),style({
        "ui_toast": $item.generation & ":" & $item.milliseconds & ":" & fallbackKey}),
        icon=ButtonIcon.close,iconOnly=true)],styles=style({"width":"full","gap":"6"})))
  core.ui(NodeKind.column,key=key,children=children,styles=style({"width":"full","gap":"6"}))
