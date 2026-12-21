## Buildable fixture for the exact Web list and ScrollArea snippets in docs/nim-api.md.
import leaf
import leaf/app_resources
import leaf/components
import leaf/ui as standard

type Book = object
  id: int
  title: string

component BookList:
  prop books: seq[Book]
  event onOpen: int
  view:
    list books, key = "books", rowHeight = 48, overscan = 2,
         styles = style({"height": "160", "width": "full"}):
      text item.title:
        key: "title-" & $item.id
        styles: {"width": "full"}
      button "打开":
        key: "open-" & $item.id
        variant: "default"
        onOpen(item.id)

type Form = object
  name: string

let FormPage = defineComponent[int, State[Form]]("FormPage",
  proc(ctx: MountContext, p: int): State[Form] = ctx.state(Form()),
  proc(ctx: ComponentContext, p: int, s: State[Form]): UiDescription =
    let m = ctx.value(s)
    let area = standard.scrollArea(
      standard.scrollAreaContent(@[
        text("名称", key = "name-label"),
        input(m.name, key = "name", placeholder = "输入名称",
          onChange = proc(e: Event) =
            discard s.update(proc(old: Form): Form =
              result = old
              result.name = e.value))], key = "form-content"),
      height = 160, key = "form-area")
    hostShell(column(@[], styles = style({"width": "full", "padding": "12",
      "gap": "8"})), @[
      host(text("名称: " & m.name, key = "form-status")), host(area)]))

type Demo = object
  selected: int

let DemoPage = defineComponent[int, State[Demo]]("DocsScrollDemo",
  proc(ctx: MountContext, p: int): State[Demo] = ctx.state(Demo(selected: -1)),
  proc(ctx: ComponentContext, p: int, s: State[Demo]): UiDescription =
    let m = ctx.value(s)
    let onOpen: proc(value: int) {.closure.} = proc(value: int) =
      discard s.update(proc(old: Demo): Demo =
        result = old
        result.selected = value)
    hostShell(column(@[], styles = style({"width": "full", "height": "full",
      "padding": "12", "gap": "8"})), @[
      host(text("已选: " & $m.selected, key = "book-status")),
      component(BookList,
        (books: @[Book(id: 1, title: "A"), Book(id: 2, title: "B")],
          onOpen: onOpen), key = "book-list"),
      component(FormPage, 0, key = "form-page")]))

proc projectDemoApp*(resources: HostResources = nil): Application =
  componentApplication(component(DemoPage, 0), "Leaf Web Scroll Docs", 380, 460)
