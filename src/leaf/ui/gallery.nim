## Opt-in Gallery dimensions; keep standard UI and legacy widget defaults intact.
import std/[tables, unicode]
import ../[core, component_description]
import ../styles
import ../ui as standard
export ButtonIcon

proc button*(label: string, onClick: Callback = nil, key = "",
    variant = UiVariant.default, size = UiSize.normal, disabled = false,
    loading = false, icon = ButtonIcon.none): Node =
  let node = standard.button(label, onClick, key, variant, size, disabled, loading)
  var layout = node.styles
  var attrs = node.attributes
  layout["height"] = $galleryControlHeight(size)
  if size.iconOnly: layout["width"] = $galleryControlHeight(size)
  if icon != ButtonIcon.none: attrs["button_icon"] = $icon
  core.ui(node.kind,key=node.key,text=node.text,disabled=node.disabled,
    onClick=node.handler(click),styles=layout,attributes=attrs)

proc input*(value: string, onChange: Callback = nil, key = "", placeholder = "",
    onSubmit: Callback = nil, disabled = false, invalid = false,
    resetToken: uint64 = 0): Node =
  let node = standard.input(value, onChange, key, placeholder, onSubmit, disabled, invalid, resetToken)
  var layout = node.styles
  layout["height"] = $galleryControlHeight(UiSize.normal)
  core.ui(node.kind,key=node.key,text=node.text,placeholder=node.placeholder,
    disabled=node.disabled,onChange=node.handler(change),onSubmit=node.handler(submit),
    styles=layout,attributes=node.attributes)

proc toggle*(label:string,pressed:bool,onChange:Callback=nil,key="",disabled=false): Node =
  ## Stock BUTTON TogglePattern. Requests follow Event.checked; the model owns the result.
  if label.len==0 or label.isSpace: fail("gallery Toggle requires a name")
  core.ui(NodeKind.checkbox,key=key,text=label,disabled=disabled,
    styles=style({"height": $galleryControlHeight(UiSize.normal)}),
    attributes=style({"ui_role":"galleryToggle","checked": $pressed}),
    onChange=(if disabled:nil else:onChange))

proc tag*(label:string,key=""): Node =
  ## Category label, distinct from the Badge appearance and role.
  if label.len==0 or label.isSpace: fail("gallery Tag requires text")
  core.ui(NodeKind.tag,key=key,text=label,styles=style({"height":"22"}),
    attributes=style({"ui_role":"galleryTag"}))

proc groupBox*(label:string,children:seq[Node],key=""): Node =
  ## Accessible native group with one named declaration and a laid-out heading.
  if label.len==0 or label.isSpace: fail("gallery GroupBox requires a title")
  core.ui(NodeKind.column,key=key,text=label,children= @[standard.cardTitle(label)] & children,
    styles=style({"padding":"12","gap":"8","width":"full"}),
    attributes=style({"ui_role":"galleryGroupBox"}))

proc descriptionList*(entries:openArray[tuple[term,value:string]],key=""): Node =
  ## Stack per pair so both the term and long CJK values can wrap in a narrow window.
  var children:seq[Node]
  for item in entries:
    if item.term.len==0 or item.term.isSpace: fail("description row requires a term")
    children.add(core.ui(NodeKind.column,children= @[
      standard.cardTitle(item.term),standard.fieldDescription(item.value)],
      styles=style({"width":"full","gap":"2"})))
  core.ui(NodeKind.column,key=key,children=children,
    styles=style({"width":"full","gap":"8"}))

proc indeterminateProgress*(label:string,key=""): UiDescription =
  ## No fabricated percent. The rail shares the normal managed animation clock.
  if label.len==0 or label.isSpace: fail("indeterminate progress requires a description")
  hostShell(core.ui(NodeKind.column,key=key,styles=style({"width":"full","gap":"5"})),@[
    standard.progressSpinner(label,key="progress-spinner"), host(standard.fieldDescription(label))])

proc attachment*(name,detail:string,present:bool,onRemove:Callback=nil,onRestore:Callback=nil,key=""): Node =
  ## Supply both callbacks for a recoverable attachment, or neither for display only.
  ## Keeping the parent/key stable keeps the same enabled action in native tab order.
  if (onRemove==nil)!=(onRestore==nil):fail("gallery Attachment requires paired remove and restore callbacks")
  if name.len==0 or name.isSpace: fail("gallery Attachment requires a file name")
  let caption=if present:name else:"附件已移除"
  let description=if present:detail else:name
  let text=core.ui(NodeKind.column,children= @[
    standard.cardTitle(caption),standard.fieldDescription(description)],
    styles=style({"width":"full","gap":"3"}))
  var children= @[text]
  if onRemove!=nil:
    children.add(if present:
      button("移除附件：" & name,onRemove,key="attachment-action",variant=UiVariant.ghost,
        size=UiSize.iconSm,icon=ButtonIcon.close)
    else: button("恢复附件",onRestore,key="attachment-action",variant=UiVariant.outline))
  core.ui(NodeKind.row,key=key,children=children,
    styles=style({"width":"full","gap":"8","align":"center"}))
