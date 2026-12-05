## Actual public dock()/gridLayout() shapes, including an inactive body.
import std/[options,tables,unittest]
import leaf/[core,styles,backend]
import leaf/ui/gallery_workspace
import leaf/backends/gtk4/workspace

proc candidate():Table[NodeHandle,MountedEntity] =
  let panels= @[WorkspacePanel(id:"a",label:"甲窗口",content:ui(NodeKind.text,text="a")),
    WorkspacePanel(id:"b",label:"乙窗口",content:ui(NodeKind.text,text="b"))]
  let docked=WorkspaceLayout(dock: @[DockNode(tabs: @["a","b"],active:"b")])
  let grid=WorkspaceLayout(kind:WorkspaceKind.grid,rows:1,cols:2,cells: @[
    GridSlot(id:"a",rowSpan:1,colSpan:1),GridSlot(id:"b",col:1,rowSpan:1,colSpan:1)])
  let accept:WorkspaceRequest=proc(p:WorkspaceChange)=discard
  var tree:Table[NodeHandle,MountedEntity]
  proc add(node:Node,parent:NodeHandle,index:int) =
    let h=NodeHandle(tree.len+1)
    tree[h]=MountedEntity(handle:h,parent:parent,index:index,kind:node.kind,props:normalizeProps(node))
    for i,c in node.children:add(c,h,i)
  add(ui(column,children= @[dock("一",panels,docked,accept),gridLayout("二",panels,grid,accept)]),NoHandle,0)
  tree

suite "GTK validates the complete workspace before widget mutation":
  test "legitimate hidden panels and independent grids":
    checkWorkspaceTree(candidate())
  test "orphan, cross-root, duplicate, unknown, missing body/content and extra direct child fail closed":
    let valid=candidate()
    var b,other,child:NodeHandle
    for h,e in valid:
      if e.workspaceMeta.isSome and e.workspaceMeta.get.layout.kind==WorkspaceKind.grid:other=h
      if e.workspacePiece.isSome and e.workspacePiece.get==WorkspacePiece(id:"a",part:WorkspacePart.body) and
          valid[e.parent].workspaceMeta.get.layout.kind==WorkspaceKind.dock:b=h
    for h,e in valid:
      if e.parent==b:child=h
    for defect in 0..6:
      var tree=valid
      case defect
      of 0:tree[b].parent=NoHandle
      of 1:tree[b].parent=other
      of 2:tree[b].props.standardUi.get.workspacePiece.get.id="b"
      of 3:tree[b].props.standardUi.get.workspacePiece.get.id="unknown"
      of 4:tree.del(b)
      of 5:tree.del(child)
      else:tree[child].parent=tree[b].parent
      expect UiError:checkWorkspaceTree(tree)
      checkWorkspaceTree(valid) # rejection does not mutate the accepted input
