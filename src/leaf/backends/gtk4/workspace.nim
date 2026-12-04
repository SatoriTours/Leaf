import std/[options,sets,tables]
import ../../[core,styles,backend,gallery_workspace_protocol]

proc checkWorkspaceTree*(nodes:Table[NodeHandle,MountedEntity]) =
  var roots:seq[NodeHandle]
  for h,e in nodes:
    if e.workspaceMeta.isSome:roots.add(h)
    if e.workspacePiece.isSome and nodes.getOrDefault(e.parent).workspaceMeta.isNone:
      fail("workspace part requires its direct owner: " & e.nodeId)
  if roots.len==0:return
  var children:Table[NodeHandle,seq[NodeHandle]]
  for h,e in nodes:children.mgetOrPut(e.parent,@[]).add(h)
  for h in roots:
    let meta=nodes[h].workspaceMeta.get
    var needed:HashSet[WorkspacePiece]
    needed.incl(WorkspacePiece(part:WorkspacePart.status))
    for p in meta.panels:
      for part in [WorkspacePart.tab,WorkspacePart.commands,WorkspacePart.body]:
        needed.incl(WorkspacePiece(part:part,id:p.id))
      if meta.layout.kind==WorkspaceKind.grid:needed.incl(WorkspacePiece(part:WorkspacePart.stretch,id:p.id))
    for i,n in meta.layout.dock:
      if n.kind!=DockKind.group:needed.incl(WorkspacePiece(part:WorkspacePart.divider,split:i))
    var count=0
    proc budget(id:NodeHandle,depth:int) =
      if nodes[id].row.isSome:return
      inc count
      if depth>MaxWorkspaceContentDepth or count>MaxWorkspaceContentNodes:fail("workspace content exceeds its budget")
      for c in children.getOrDefault(id):budget(c,depth+1)
    for c in children.getOrDefault(h):
      let e=nodes[c]
      if e.workspacePiece.isNone or e.workspacePiece.get notin needed:fail("unexpected or repeated workspace part: " & e.nodeId)
      let p=e.workspacePiece.get
      needed.excl(p)
      let role=e.props.standardUi.get.role
      let enabled=e.props.control.enabled.get(true)
      var locked=false
      for panel in meta.panels:
        if panel.id==p.id:locked=panel.locked;break
      case p.part
      of WorkspacePart.body:
        if role!=UiRole.galleryWorkspacePanel or e.kind!=column or children.getOrDefault(c).len!=1:
          fail("workspace body requires one persistent content root")
        budget(children[c][0],1)
      of WorkspacePart.divider:
        if role!=UiRole.galleryWorkspaceDivider or e.kind!=tag or
            e.props.standardUi.get.workspaceRatio!=meta.layout.dock[p.split].ratio or
            enabled==(meta.disabled or splitLocked(meta.layout,meta.panels,p.split)):fail("invalid workspace divider")
      of WorkspacePart.status:
        if role!=UiRole.galleryWorkspaceStatus or e.kind!=NodeKind.text:fail("invalid workspace status")
      of WorkspacePart.tab,WorkspacePart.commands,WorkspacePart.stretch:
        let commands=p.part==WorkspacePart.commands
        var noActions=commands
        if commands:
          for action in e.props.standardUi.get.actions:
            if not action.disabled:noActions=false;break
        if role!=(if commands:UiRole.galleryMenuTrigger else:UiRole.button) or e.kind!=NodeKind.button or
            enabled==(meta.disabled or noActions or (locked and (p.part!=WorkspacePart.tab or meta.layout.kind==WorkspaceKind.grid))):
          fail("workspace affordance disagrees with its panel")
      if p.part!=WorkspacePart.body and children.getOrDefault(c).len!=0:fail("workspace chrome cannot own content")
    if needed.len!=0:fail("missing workspace part")

func keyAction*(meta:WorkspaceMeta,p:WorkspacePiece,key:int):Option[WorkspaceAction] =
  let dx=ord(key==81)-ord(key==80)
  let dy=ord(key==83)-ord(key==82)
  if p.part==WorkspacePart.divider:
    let ratio=meta.layout.dock[p.split].ratio
    return some(WorkspaceAction(op:WorkspaceOp.splitRatio,split:p.split,
      ratio:(if key==84:MinDockRatio elif key==85:MaxDockRatio else:clamp(ratio+25*(dx+dy),MinDockRatio,MaxDockRatio))))
  if meta.layout.kind!=WorkspaceKind.grid or key>=84:return
  for cell in meta.layout.cells:
    if cell.id!=p.id:continue
    if p.part==WorkspacePart.tab:
      return some(WorkspaceAction(op:WorkspaceOp.moveCell,panel:p.id,row:cell.row+dy,col:cell.col+dx))
    if p.part==WorkspacePart.stretch:
      return some(WorkspaceAction(op:WorkspaceOp.resizeCell,panel:p.id,rowSpan:cell.rowSpan+dy,colSpan:cell.colSpan+dx))
