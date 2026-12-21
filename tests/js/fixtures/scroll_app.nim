## Public web fixture: fixed-height list DSL rows + finite ScrollArea.
import std/strutils
import leaf
import leaf/components
import leaf/app_resources
import leaf/ui as standard

type Book = object
  id: int
  title: string
  author: string

proc allBooks(): seq[Book] =
  result = newSeq[Book](5000)
  for i in 0 ..< 5000:
    result[i] = Book(id: i, title: "书 " & $i, author: "作者 " & $(i mod 7))

proc matchingBooks(query: string): seq[Book] =
  for book in allBooks():
    if query.len == 0 or query in book.title: result.add(book)

component BookList:
  prop shown: seq[Book]
  event onSelect: int
  view:
    list shown, key = "books", rowHeight = 56, overscan = 2,
         styles = style({"height": "full", "width": "full"}):
      text item.title:
        key: "title-" & $item.id
        styles: {"width": "full"}
      button "打开":
        key: "open-" & $item.id
        variant: "default"
        styles: {"width": "72", "height": "32"}
        onSelect(item.id)

type Model = object
  query: string
  selected: int
  note: string

let Page = defineComponent[int, State[Model]]("WebScrollPage",
  proc(ctx: MountContext, p: int): State[Model] =
    ctx.state(Model(selected: -1)),
  proc(ctx: ComponentContext, p: int, s: State[Model]): UiDescription =
    let m = ctx.value(s)
    let query = m.query
    let selected = m.selected
    let note = m.note
    let shown = matchingBooks(query)
    proc setQuery(value: string) =
      discard s.update(proc(old: Model): Model =
        result = old
        result.query = value)
    proc selectBook(value: int) =
      discard s.update(proc(old: Model): Model =
        result = old
        result.selected = value)
    proc setNote(value: string) =
      discard s.update(proc(old: Model): Model =
        result = old
        result.note = value)
    let onPick: proc(value: int) {.closure.} = proc(value: int) = selectBook(value)
    let listView = component(BookList,
      (shown: shown, onSelect: onPick), key = "books-list")
    var fields: seq[Node]
    for i in 0 ..< 12:
      fields.add(row(@[
        text("字段 " & $(i + 1) & "：有限内容"),
        input("", key = "field-" & $i,
          styles = style({"width": "80", "height": "28"}))],
        styles = style({"height": "32", "width": "full", "gap": "8"})))
    fields.add(input(note, key = "note", placeholder = "滚动到底部编辑",
      onChange = proc(e: Event) = setNote(e.value),
      styles = style({"width": "full", "height": "32"})))
    fields.add(button("末尾按钮", key = "last", variant = "default",
      onClick = proc(e: Event) = selectBook(9999)))
    let area = standard.scrollArea(
      standard.scrollAreaContent(fields, key = "content"), 150, key = "area")
    hostShell(column(@[], styles = style({"padding": "12", "gap": "8", "width": "full", "height": "full"})), @[
      host(text("Leaf 列表与滚动区", key = "title")),
      host(input(query, key = "search", placeholder = "搜索书名",
        onChange = proc(e: Event) = setQuery(e.value),
        styles = style({"width": "full", "height": "32"}))),
      host(text("已选: " & (if selected < 0: "无" else: $selected) &
        " · 数量: " & $shown.len, key = "status")),
      listView,
      host(text("笔记: " & note, key = "note-status")),
      host(area)]))

proc projectDemoApp*(resources: HostResources = nil): Application =
  componentApplication(component(Page, 0), "Leaf 滚动测试", 420, 620)
