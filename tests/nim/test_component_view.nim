import std/unittest
import leaf/[core,widgets,components,component_description,view]
let Child=defineComponent[int,int]("Child",
  proc(ctx:MountContext,props:int):int=props,
  proc(ctx:ComponentContext,props,model:int):UiDescription=host(text($props)))
proc ordinary():Node=text("ordinary")
proc wrap(content: Node): Node = row(@[content])
proc wrap(content: UiDescription): UiDescription = hostShell(column(@[]), @[content])
proc legacy(children: seq[Node]): Node = row(children)
proc legacySlot(content: Node): Node = column(@[content])
proc mixed(children: seq[Node]): Node = row(children)
proc mixed(children: seq[UiDescription]): UiDescription = hostShell(column(@[]), children)

suite "mixed componentView DSL":
  test "the same nested slots select Node or description overloads":
    let nodes: seq[Node] = views:
      mixed:
        wrap:
          content:
            row:
              gap: 2
              ordinary()
    check nodes[0].kind == NodeKind.row
    check nodes[0].children[0].kind == NodeKind.row
    let root = componentView:
      mixed:
        wrap:
          content:
            row:
              gap: 2
              component(Child, 4)
    check root.hostNode.kind == NodeKind.column
    check root.children[0].hostNode.kind == NodeKind.column
    check root.children[0].children[0].children[0].kind == DescriptionKind.component

  test "Node-only children and slots fall back without double evaluation":
    var calls = 0
    proc once(): Node =
      inc calls
      ordinary()
    let root = componentView:
      legacySlot:
        content:
          legacy:
            for i in 0..1:
              wrap:
                content:
                  column:
                    once()
    check root.children[0].children.len == 2
    check root.children[0].children[0].hostNode.kind == NodeKind.row
    check calls == 2

  test "both entry points reject duplicate layout and nested properties":
    check not compiles(block:
      discard view:
        wrap:
          content:
            column:
              gap: 2
              gap: 4)
    check not compiles(block:
      discard componentView:
        wrap:
          content:
            column:
              gap: 2
              gap: 4)
    check not compiles(block:
      discard componentView:
        legacy:
          text("x", key="a"):
            key: "b")
    check not compiles(block:
      discard componentView:
        row:
          children: @[ordinary()]
          ordinary())

  test "layouts hold host and explicit component children with Nim control flow":
    let root=componentView:
      column:
        key:"root"
        styles:{"gap":"2"}
        text("host",key="text")
        if true:
          component(Child,1,key="child")
        for i in 0..<3:
          text($i)
        case 2
        of 2:
          row:
            ordinary()
        else:
          text("other")
    check root.kind==DescriptionKind.host
    check root.children.len==6
    check root.children[1].kind==DescriptionKind.component
    check root.children[5].children[0].kind==DescriptionKind.host
    check root.hostNode.key=="root"
  test "legacy view and empty column constructor keep their types":
    check not compiles(block:
      discard view:
        component(Child, 1))
    check not compiles(block:
      discard views:
        component(Child, 1))
    let legacy=view:
      column:
        text("legacy")
    check legacy.kind==NodeKind.column
    check column(@[]).kind==NodeKind.column
    let nested=componentView:
      host(legacy)
    check nested.children.len==1
  test "event and style properties keep the existing syntax":
    var clicks=0
    let root=componentView:
      button("run"):
        key:"button"
        onClick(e):
          inc clicks
    root.hostNode.handler(click)(Event(kind:click))
    check clicks==1
