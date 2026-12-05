import std/[options,strutils,unittest]
import leaf/gallery_workspace_protocol

let panels = [PanelSpec(id:"notes",minWidth:160,minHeight:100),
              PanelSpec(id:"source",minWidth:180,minHeight:130)]
let grid = WorkspaceLayout(kind:WorkspaceKind.grid,rows:2,cols:3,gap:8,cells: @[
  GridSlot(id:"notes",rowSpan:1,colSpan:1),
  GridSlot(id:"source",col:1,rowSpan:2,colSpan:1)])
let dock = WorkspaceLayout(dock: @[DockNode(tabs: @["notes","source"],active:"notes")])

suite "P8c accepted layout contracts":
  test "Dock edge detach and center merge preserve every panel":
    let split=proposeWorkspace(dock,panels,WorkspaceAction(op:WorkspaceOp.dockBottom,panel:"source",target:"notes"))
    check split.isSome
    if split.isSome:
      check split.get.dock[0].kind==DockKind.vertical
      let merge=proposeWorkspace(split.get,panels,WorkspaceAction(op:WorkspaceOp.dockTab,panel:"notes",target:"source"))
      check merge.isSome and merge.get.dock.len==1 and merge.get.dock[0].active=="notes"

  test "grid move is atomic, never changes the occupant on collision":
    check proposeWorkspace(grid,panels,WorkspaceAction(op:WorkspaceOp.moveCell,panel:"notes",col:1)).isNone
    let moved=proposeWorkspace(grid,panels,WorkspaceAction(op:WorkspaceOp.moveCell,panel:"notes",row:1,col:2))
    check moved.isSome
    if moved.isSome:
      check moved.get.cells[0].col==2 and moved.get.cells[0].row==1 and moved.get.cells[1]==grid.cells[1]
    check grid.cells[0].col==0 and grid.cells[0].row==0

  test "only versioned layout round trips and cyclic layouts reject":
    for model in [dock,grid]:
      let encoded=encodeWorkspace(model)
      check encoded.len>0 and decodeWorkspace(encoded,panels)==model
    var bad=dock
    bad.dock= @[DockNode(kind:DockKind.horizontal,first:0,second:1,ratio:500),dock.dock[0]]
    expect ValueError:validateWorkspace(bad,panels)
    expect ValueError:discard decodeWorkspace("{\"v\":2}",panels)

  test "small or oversized hosts still have finite, non-overlapping slots and valid hit cells":
    let spec=WorkspaceMeta(layout:grid,panels: @panels)
    for (w,h) in [(0.0,0.0),(0.3,1.2),(140.0,90.0),(900.0,700.0),(Inf,NaN),(1e20,1e20)]:
      let plan=planWorkspace(spec,w,h)
      for a in plan.areas:
        check a.outer.x>=0 and a.outer.y>=0
        check a.outer.x+a.outer.w<=plan.content.w+1e-8
        check a.outer.y+a.outer.h<=plan.content.y+plan.content.h+1e-8
        check a.body.w>=0 and a.body.h>=0
      let a=plan.areas[0].outer
      let b=plan.areas[1].outer
      check a.x+a.w<=b.x
    let plan=planWorkspace(spec,900,700)
    let col=plan.cols[2]
    let row=plan.rows[1]
    let move=workspaceDrop(spec,plan,WorkspacePiece(part:WorkspacePart.tab,id:"notes"),
      col.at+col.size/2,row.at+row.size/2)
    require move.isSome
    check move.get.row==1 and move.get.col==2

  test "split clamps to both group minima and compressed rectangles share boundaries":
    let split=proposeWorkspace(dock,panels,WorkspaceAction(op:WorkspaceOp.dockRight,panel:"source",target:"notes")).get
    let spec=WorkspaceMeta(layout:split,panels: @panels)
    let full=planWorkspace(spec,700,340)
    let tiny=planWorkspace(spec,171,166)
    for p in [full,tiny]:
      check p.areas[0].outer.x+p.areas[0].outer.w == p.splits[0].grip.x
      check p.splits[0].grip.x+p.splits[0].grip.w == p.areas[1].outer.x
    check full.areas[0].outer.w>=160 and full.areas[1].outer.w>=180
    check tiny.areas[0].outer.w<160 and tiny.areas[1].outer.w<180
    let grip=workspaceDrop(spec,full,WorkspacePiece(part:WorkspacePart.divider),1,70)
    check grip.get.ratio>=220
    var locked= @panels
    locked[0].locked=true
    check proposeWorkspace(split,locked,WorkspaceAction(op:WorkspaceOp.splitRatio,ratio:400)).isNone
    check proposeWorkspace(dock,locked,WorkspaceAction(op:WorkspaceOp.dockLeft,panel:"notes",target:"source")).isNone

  test "untrusted encoding rejects budgets, floats, impossible slots and hidden duplicate or unknown tabs":
    for raw in [
      "[9,0,[]]", "[1,0,[[0,[\"notes\",\"ghost\"],\"notes\"]]]",
      "[1,0,[[1,0,1,500],[0,[\"notes\",\"source\"],\"notes\"]]]",
      "[1,0,[[0,[\"notes\",\"notes\"],\"notes\"]]]",
      "[1,0,[[0,[\"notes\",\"source\"],\"not-in-group\"]]]",
      "[1,0,[[1,1,2,NaN],[0,[\"notes\"],\"notes\"],[0,[\"source\"],\"source\"]]]",
      "[1,0,[[1,1,2,1e400],[0,[\"notes\"],\"notes\"],[0,[\"source\"],\"source\"]]]",
      "[1,1,2,3,8,[[\"notes\",-1,0,1,1],[\"source\",0,1,1,1]]]",
      "[1,1,2,3,8,[[\"notes\",0,0,1,2],[\"source\",0,1,1,1]]]",
      "[1,1,200000,3,8,[]]","[1,0,[[0,[[]],\"notes\"]]]",
      repeat(' ',MaxWorkspaceBytes+1), "[1,0"]:
      expect ValueError:discard decodeWorkspace(raw,panels)
    check encodeWorkspace(decodeWorkspace(encodeWorkspace(grid),panels))==encodeWorkspace(grid)
