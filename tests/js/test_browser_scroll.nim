## Instrumented browser fixture: virtual lists, ScrollArea, rejection and unmount.
import std/[dom, strutils]
import leaf
import leaf/components
import leaf/ui as standard
import leaf/[backend, backend_session, core]
import leaf/backends/browser_dom

type Item = object
  id: int
  title: string

proc makeItems(n: int, prefix = "Row "): seq[Item] =
  result = newSeq[Item](n)
  for i in 0 ..< n: result[i] = Item(id: i, title: prefix & $i)

component ItemList:
  prop shown: seq[Item]
  event onSelect: int
  view:
    list shown, key = "items", rowHeight = 40, overscan = 2,
         styles = style({"height": "160", "width": "full"}):
      text item.title:
        key: "title-" & $item.id
        styles: {"width": "full"}
      button "选":
        key: "pick-" & $item.id
        variant: "default"
        styles: {"width": "56", "height": "28"}
        onSelect(item.id)

type RootModel = object
  query: string
  selected: int
  note: string
  showList: bool

let RootPage = defineComponent[int, State[RootModel]]("RootScrollPage",
  proc(ctx: MountContext, p: int): State[RootModel] =
    ctx.state(RootModel(selected: -1, showList: true)),
  proc(ctx: ComponentContext, p: int, s: State[RootModel]): UiDescription =
    let m = ctx.value(s)
    let query = m.query
    let selected = m.selected
    let showList = m.showList
    proc changeQuery(value: string) =
      discard s.update(proc(old: RootModel): RootModel =
        result = old
        result.query = value)
    proc selectItem(value: int) =
      discard s.update(proc(old: RootModel): RootModel =
        result = old
        result.selected = value)
    proc changeNote(value: string) =
      discard s.update(proc(old: RootModel): RootModel =
        result = old
        result.note = value)
    proc toggleList() =
      discard s.update(proc(old: RootModel): RootModel =
        result = old
        result.showList = not old.showList)
    var items: seq[Item]
    for item in makeItems(5000):
      if query.len == 0 or query in item.title: items.add(item)
    var children: seq[UiDescription] = @[
      host(input(query, key = "search", placeholder = "筛选",
        onChange = proc(e: core.Event) = changeQuery(e.value))),
      host(text("已选: " & (if selected < 0: "无" else: $selected) &
        " · 数量: " & $items.len, key = "status"))]
    if showList:
      let onPick: proc(value: int) {.closure.} = proc(value: int) = selectItem(value)
      children.add(component(ItemList,
        (shown: items, onSelect: onPick), key = "item-list"))
    else:
      children.add(host(text("列表已卸载", key = "list-off")))
    children.add(host(row(@[
      input(m.note, key = "note", placeholder = "行内编辑",
        onChange = proc(e: core.Event) = changeNote(e.value),
        styles = style({"width": "full", "height": "32"})),
      button("切换列表", key = "toggle", variant = "default",
        onClick = proc(e: core.Event) = toggleList())],
      styles = style({"width": "full", "height": "36", "gap": "8"}))))
    hostShell(column(@[], styles = style({"width": "full", "height": "full",
      "padding": "8", "gap": "8"})), children))

let rootMount = mountDom(document.getElementById("leaf-root"),
  componentApplication(component(RootPage, 0), "Root scroll", 340, 360))

# Variable-height list: fixed per-row height styles, estimated before measurement.
proc variableApp(): Application =
  var keys: seq[string]
  for i in 0 ..< 300: keys.add($i)
  let list = virtualList("variable", keys, proc(index: int): core.Node =
    let h = 30 + (index mod 3) * 20
    row(@[text("V" & $index, key = "v-" & $index,
      styles = style({"width": "full", "height": "20"}))],
      styles = style({"width": "full", "height": $h, "gap": "2"})),
    rowHeight = 0.0, estimatedHeight = 32.0, overscan = 1,
    styles = style({"height": "180", "width": "full"}))
  componentApplication(host(column(@[list], styles = style({"width": "full"}))),
    "Variable list", 300, 220)

let otherMount = mountDom(document.getElementById("other"), variableApp())

# Finite non-virtualized ScrollArea with an editable field at the end.
type ExtraModel = object
  note: string
  status: string

let ExtraPage = defineComponent[int, State[ExtraModel]]("ExtraScroll",
  proc(ctx: MountContext, p: int): State[ExtraModel] = ctx.state(ExtraModel()),
  proc(ctx: ComponentContext, p: int, s: State[ExtraModel]): UiDescription =
    let m = ctx.value(s)
    var fields: seq[core.Node]
    for i in 0 ..< 14:
      fields.add(row(@[text("滚动字段 " & $(i + 1)), text("内容 " & $(i + 1))],
        styles = style({"height": "28", "width": "full", "gap": "8"})))
    fields.add(input(m.note, key = "area-note", placeholder = "末端输入",
      onChange = proc(e: core.Event) =
        discard s.update(proc(old: ExtraModel): ExtraModel =
          result = old
          result.note = e.value),
      styles = style({"width": "full", "height": "32"})))
    fields.add(button("末端按钮", key = "area-last", variant = "default",
      onClick = proc(e: core.Event) =
        discard s.update(proc(old: ExtraModel): ExtraModel =
          result = old
          result.status = "末端已点击")))
    let area = standard.scrollArea(
      standard.scrollAreaContent(fields, key = "area-content"), 110, key = "area")
    hostShell(column(@[], styles = style({"width": "full", "gap": "6", "padding": "6"})), @[
      host(text("笔记: " & m.note, key = "area-status")),
      host(text(m.status, key = "area-click")), host(area)]))

let extraMount = mountDom(document.getElementById("extra"),
  componentApplication(component(ExtraPage, 0), "Extra scroll", 280, 240))

# Bounded layout tree (max_width) containing both ScrollArea and a fixed list.
proc boundedApp(): Application =
  var keys: seq[string]
  for i in 0 ..< 200: keys.add($i)
  let boundedList = virtualList("bounded-list", keys, proc(index: int): core.Node =
    text("B" & $index, key = "b-" & $index,
      styles = style({"width": "full", "height": "30"})),
    rowHeight = 30.0, estimatedHeight = 30.0, overscan = 1,
    styles = style({"width": "full", "height": "90"}))
  var contents: seq[core.Node]
  for i in 0 ..< 10:
    contents.add(text("有界滚动 " & $i, key = "bs-" & $i,
      styles = style({"width": "full", "height": "24"})))
  let area = standard.scrollArea(standard.scrollAreaContent(contents, key = "bc"), 96,
    key = "ba")
  let root = column(@[boundedList, area],
    styles = style({"width": "full", "max_width": "240", "gap": "6"}))
  componentApplication(host(root), "Bounded scroll", 280, 260)

let boundedMount = mountDom(document.getElementById("bounded"), boundedApp())
# Bounded layout variable-height list: max_width triggers shared bounded projection.
proc boundedVariableApp(): Application =
  var keys: seq[string]
  for i in 0 ..< 300: keys.add($i)
  let list = virtualList("bounded-variable", keys, proc(index: int): core.Node =
    let h = 30 + (index mod 3) * 20
    row(@[text("V" & $index, key = "bv-" & $index,
      styles = style({"width": "full", "height": "20"}))],
      styles = style({"width": "full", "height": $h, "gap": "2"})),
    rowHeight = 0.0, estimatedHeight = 32.0, overscan = 1,
    styles = style({"height": "180", "width": "full", "max_width": "240"}))
  componentApplication(host(column(@[list], styles = style({"width": "full"}))),
    "Bounded variable list", 300, 220)

let boundedVariableMount = mountDom(document.getElementById("bounded-variable"),
  boundedVariableApp())

proc listStatsText(m: DomMount, key: string): string =
  let stats = m.runtime.listStats(key)
  $stats.activeRows & "/" & $stats.warmRows & "/" & $stats.instances & "/" &
    $stats.activeInstances & "/" & $stats.eventBindings

proc rootStats(): cstring {.exportc.} = cstring(listStatsText(rootMount, "items"))
proc variableStats(): cstring {.exportc.} =
  cstring(listStatsText(otherMount, "variable"))
proc boundedListStats(): cstring {.exportc.} =
  cstring(listStatsText(boundedMount, "bounded-list"))
proc boundedVariableStats(): cstring {.exportc.} =
  cstring(listStatsText(boundedVariableMount, "bounded-variable"))
proc rootPendingRows(): int {.exportc.} = rootMount.session.pendingRowRequests()
proc rootRevision(): cstring {.exportc.} =
  cstring($rootMount.runtime.acceptedRevision)
proc closeRoot() {.exportc.} = rootMount.close()
proc closeOther() {.exportc.} = otherMount.close()
proc closeExtra() {.exportc.} = extraMount.close()
proc closeBounded() {.exportc.} = boundedMount.close()
proc closeBoundedVariable() {.exportc.} = boundedVariableMount.close()

proc rawScrollArea(children: seq[core.Node], height = "80", key = "raw-area"): core.Node =
  core.ui(NodeKind.column, key = key, children = children,
    styles = style({"height": height, "width": "full"}),
    attributes = style({"ui_role": "scrollArea"}))

proc rawContent(children: seq[core.Node], key = "raw-content"): core.Node =
  core.ui(NodeKind.column, key = key, children = children,
    styles = style({"width": "full"}),
    attributes = style({"ui_role": "scrollAreaContent"}))

proc requireRejectDesc(hostRoot: Element, desc: UiDescription, expected: string) =
  let before = hostRoot.childNodes.len
  for mode in [strict, compatible]:
    var reason = ""
    try:
      discard mountDom(hostRoot, componentApplication(desc, "Rejected"), mode)
    except UiError as e:
      reason = e.msg
    if expected notin reason:
      raise newException(UiError, "expected '" & expected & "' but got: " & reason)
    if hostRoot.childNodes.len != before:
      raise newException(UiError, "rejected mount touched the host")

proc requireReject(hostRoot: Element, node: core.Node, expected: string) =
  requireRejectDesc(hostRoot, host(node), expected)

proc requireRejectRows(hostRoot: Element, desc: UiDescription, listKey, expected: string) =
  var reason = ""
  let mounted = mountDom(hostRoot, componentApplication(desc, "Rejected rows"))
  try:
    let found = mounted.runtime.find(listKey)
    let handle = mounted.session.handleFor(found.id)
    let generation = found.node.listSource.generation
    try:
      discard mounted.session.requestRows(handle, generation, 0, 1)
    except UiError as e:
      reason = e.msg
  finally:
    mounted.close()
  if expected notin reason:
    raise newException(UiError, "expected '" & expected & "' but got: " & reason)
  if hostRoot.childNodes.len != 0:
    raise newException(UiError, "rejected row mount left host children")

proc checkScrollCapsImpl() =
  let parking = document.getElementById("parking")
  let plain = text("行", key = "plain")
  # Standalone content, missing/extra content, non-fixed height, non-column.
  requireReject(parking, rawContent(@[plain]), "scroll content")
  requireReject(parking, rawScrollArea(@[]), "scroll area")
  requireReject(parking, rawScrollArea(@[plain]), "scroll content")
  requireReject(parking, rawScrollArea(@[rawContent(@[plain], "c1"),
    rawContent(@[text("二", key = "two")], "c2")]), "scroll area")
  requireReject(parking, rawScrollArea(@[rawContent(@[plain])], height = "auto"),
    "explicit finite height")
  requireReject(parking, core.ui(NodeKind.row, key = "raw-row",
    children = @[rawContent(@[plain])], styles = style({"height": "80", "width": "full"}),
    attributes = style({"ui_role": "scrollArea"})), "standard UI role does not match native kind")
  # Nested scroll areas and virtual list inside scroll content are refused.
  let inner = rawScrollArea(@[rawContent(@[plain], "inner-c")], key = "inner")
  requireReject(parking, rawScrollArea(@[rawContent(@[inner], "outer-c")]),
    "nested scroll areas")
  let scrollList = virtualList("in-scroll", @["a", "b"], proc(i: int): core.Node =
    text("L" & $i, key = "l-" & $i), rowHeight = 24.0,
    styles = style({"height": "48", "width": "full"}))
  requireReject(parking, rawScrollArea(@[rawContent(@[scrollList])]),
    "virtual list inside scroll content")
  # ScrollArea inside a virtual list row and nested virtual list are refused.
  let rowScroll = defineComponent[int, int]("RowScroll",
    proc(ctx: MountContext, p: int): int = p,
    proc(ctx: ComponentContext, p, m: int): UiDescription =
      host(rawScrollArea(@[rawContent(@[text("x")])])))
  let rowList = componentList("scroll-row-list", @["a", "b"],
    proc(index: int): UiDescription = component(rowScroll, index),
    rowHeight = 80.0, styles = style({"height": "160", "width": "full"}))
  requireRejectRows(parking, hostShell(column(@[]), @[rowList]),
    "scroll-row-list", "scroll area inside virtual")
  let nestedList = virtualList("outer-list", @["a", "b"], proc(index: int): core.Node =
    virtualList("inner-list", @["x"], proc(i: int): core.Node = text("x"),
      rowHeight = 20.0, styles = style({"height": "20", "width": "full"})),
    rowHeight = 40.0, styles = style({"height": "80", "width": "full"}))
  requireRejectRows(parking, host(nestedList), "outer-list", "nested virtual list")

proc checkScrollCaps(): cstring {.exportc.} =
  try:
    checkScrollCapsImpl()
    cstring("PASS")
  except CatchableError as e:
    cstring("FAIL: " & e.msg)
