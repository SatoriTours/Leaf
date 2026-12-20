## Shared real application used by the desktop entry and integration tests.
## The database is borrowed; main owns it until run() has closed the Runtime.
import std/strutils
import leaf/[core, widgets, components, native_theme]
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
    host(column(@[
      row(@[
        text("记录 " & suffix, key = "title-" & suffix, singleLine = true,
          styles = style({"width": "96", "height": "20", "weight": "semibold"})),
        text(current.status, key = "status-" & suffix, singleLine = true,
          variant = (if failed: "danger" else: "secondary"),
          styles = style({"width": "full", "height": "20"}))],
        key = "label-" & suffix, styles = style({"width": "full", "gap": "8"})),
      row(@[
        input(current.item.note, key = "edit-" & suffix,
          placeholder = "输入中文或 emoji，点击保存后才写入 SQLite",
          styles = style({"width": "full", "height": "40"}),
          onChange = proc(event: Event) =
            discard state.update(proc(value: Draft): Draft =
              result = value
              result.item.note = event.value
              result.status = "未保存")),
        checkbox("完成", current.item.done, key = "done-" & suffix,
          onChange = proc(event: Event) =
            discard state.update(proc(value: Draft): Draft =
              result = value
              result.item.done = event.checked
              result.status = "未保存")),
        button("保存 " & suffix, key = "save-" & suffix,
          variant = (if ctx.applicationTheme.isPinePaper and not pending: "secondary" else: "primary"),
          styles = style({"width": "96", "height": "32"}),
          onClick = proc(event: Event) =
            var status = "已保存"
            try:
              props.storage.saveItem(current.item)
            except DatabaseError as error:
              status = "保存失败：" & error.msg
            let outcome = status
            discard state.update(proc(value: Draft): Draft =
              result = value
              result.status = outcome))],
        key = "fields-" & suffix,
        styles = style({"width": "full", "height": "40", "gap": "12", "align": "center"})),
      text("保存后写入 SQLite。\n滚动不写数据库。",
        key = "description-" & suffix, variant = "secondary",
        styles = style({"width": "full", "height": "32"}))], key = "item-" & suffix,
      styles = style({"height": "96", "width": "full", "gap": "2"}))))

proc nativeListApp*(storage: ListStore): Application =
  var keys: seq[string]
  for id in 0 ..< ListItemCount: keys.add($id)
  let rows = componentList("items", keys,
    proc(index: int): UiDescription = component(ItemRow,
      RowProps(storage: storage, id: index)),
    rowHeight = 96, overscan = 1,
    styles = style({"height": "480", "width": "full"}))
  let root = hostShell(column(@[], key = "root",
    styles = style({"padding": "20", "gap": "10", "width": "full"})), @[
      host(text("10k 原生复合行 · SQLite 保存与重开", key = "heading", variant = "primary",
        styles = style({"font_size": "22", "weight": "semibold"}))),
      host(text("未保存草稿仅在行 State 中保留；行被淘汰或关闭后会丢弃。",
        key = "help", variant = "secondary")), rows])
  app(root, title = "Leaf Native List", width = 1000, height = 620).withNativeTheme(leafLight)
