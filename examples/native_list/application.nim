## Shared real application used by the desktop entry and integration tests.
## The database is borrowed; main owns it until run() has closed the Runtime.
import std/strutils
import leaf/[core, widgets, components, native_theme]
from leaf/ui_contract import UiRole
import ./store

type
  RowProps = object
    storage: ListStore
    id: int
  Draft = object
    item: ListItem
    status: string

let ItemRow = defineComponent[RowProps, State[Draft]]("NativeListItem",
  proc(ctx: MountContext, props: RowProps): State[Draft] =
    ctx.state(Draft(item: props.storage.loadItem(props.id))),
  proc(ctx: ComponentContext, props: RowProps, state: State[Draft]): UiDescription =
    let current = ctx.value(state)
    let suffix = $props.id
    let failed = current.status.startsWith("保存失败")
    let pending = current.status == "未保存" or failed
    let themed = ctx.applicationTheme != systemTheme
    let setDone: Callback = proc(event: Event) =
      discard state.update(proc(value: Draft): Draft =
        result = value
        result.item.done = event.checked
        result.status = "未保存")
    let completion = if themed:
        # The standard checkbox role with a full-height clickable caption.
        core.ui(NodeKind.checkbox, text = "完成", key = "done-" & suffix,
          attributes = style({"ui_role": $UiRole.checkbox, "checked": $current.item.done}),
          styles = style({"height": "36", "width": "60"}), onChange = setDone)
      else:
        checkbox("完成", current.item.done, key = "done-" & suffix, onChange = setDone,
          styles = style({"height": "36", "width": "60"}))
    let save = button("保存", key = "save-" & suffix,
      variant = (if pending: "primary" else: "ghost"),
      styles = style({"width": "68", "height": "36"}),
      onClick = proc(event: Event) =
        var status = "已保存"
        try:
          props.storage.saveItem(current.item)
        except DatabaseError as error:
          status = "保存失败：" & error.msg
        let outcome = status
        discard state.update(proc(value: Draft): Draft =
          result = value
          result.status = outcome))
    let fields = row(@[
      text("#" & align(suffix, 4, '0'), key = "title-" & suffix, singleLine = true,
        variant = "secondary", styles = style({"width": "56", "height": "20", "font_size": "13"})),
      input(current.item.note, key = "edit-" & suffix, placeholder = "添加备注",
        variant = (if themed: "ghost" else: "default"),
        styles = style({"width": "full", "height": "36"}),
        onChange = proc(event: Event) =
          discard state.update(proc(value: Draft): Draft =
            result = value
            result.item.note = event.value
            result.status = "未保存")),
      text(current.status, key = "status-" & suffix, singleLine = true,
        variant = (if failed: "danger" else: "secondary"),
        styles = style({"width": (if failed: "144" else: "60"), "height": "20", "font_size": "13"})),
      completion, save],
      key = "fields-" & suffix,
      styles = style({"width": "full", "height": "59", "px": "12", "gap": "12", "align": "center"}))
    host(column(@[
      fields,
      separator(key = "divider-" & suffix, styles = style({"width": "full", "height": "1"}))],
      key = "item-" & suffix, styles = style({"height": "60", "width": "full"}))))

proc nativeListApp*(storage: ListStore): Application =
  var keys: seq[string]
  for id in 0 ..< ListItemCount: keys.add($id)
  let rows = componentList("items", keys,
    proc(index: int): UiDescription = component(ItemRow,
      RowProps(storage: storage, id: index)),
    rowHeight = 60, overscan = 1,
    styles = style({"height": "480", "width": "full"}))
  let root = hostShell(column(@[], key = "root",
    styles = style({"padding": "24", "width": "full"})), @[
      host(column(@[
        text("记录簿", key = "heading", variant = "primary",
          styles = style({"font_size": "26", "height": "36", "weight": "semibold"})),
        text("共 10,000 条记录。滚动或关闭窗口前，请先保存更改。", key = "help",
          variant = "secondary", styles = style({"width": "full", "height": "40"}))],
        styles = style({"width": "full", "height": "91", "gap": "4"}))),
      host(separator(key = "rule", styles = style({"width": "full", "height": "1"}))),
      rows])
  app(root, title = "Leaf Native List", width = 1000, height = 620)
