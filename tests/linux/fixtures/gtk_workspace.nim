## X11 negative control: omit a typed panel body on a candidate only. The
## existing window must retain its original editor and accept a later Grid.
import leaf
import leaf/components
import leaf/ui as standard
import leaf/ui/gallery_workspace
let page=defineComponent[int,State[int]]("WorkspaceRollback",
  proc(c:MountContext,p:int):State[int]=c.state(0),
  proc(c:ComponentContext,p:int,m:State[int]):UiDescription =
    let mode=c.value(m)
    let panels= @[WorkspacePanel(id:"one",label:"保留的面板",
      content:ui(input,key="draft",text="已接受内容"))]
    let accept:WorkspaceRequest=proc(p:WorkspaceChange)=discard
    var board=if mode==2:
        gridLayout("网格",panels,WorkspaceLayout(kind:WorkspaceKind.grid,rows:1,cols:1,
          cells: @[GridSlot(id:"one",rowSpan:1,colSpan:1)]),accept,key="workspace",height=200)
      else:dock("停靠",panels,WorkspaceLayout(dock: @[DockNode(tabs: @["one"],active:"one")]),
        accept,key="workspace",height=200)
    if mode==1:
      var missing:seq[Node]
      for child in board.children:
        if child.key!="panel-one":missing.add(child)
      board=ui(column,key=board.key,text=board.text,children=missing,styles=board.styles,
        attributes=board.attributes,onChange=board.handler(change))
    proc setMode(n:int):Callback =
      result=proc(e:Event)=discard m.update(proc(old:int):int=n)
    host(column(@[standard.button("坏候选",setMode(1)),standard.button("合法网格",setMode(2)),
      text("已接受模式：" & $mode),board])))
when isMainModule:quit run(componentApplication(component(page,0),"Workspace rollback",520,360).withNativeTheme(galleryLight))
