## Native Dock and GridLayout. Panels are keyed siblings for their entire
## mounted lifetime; only the typed workspace solver assigns their rectangles.
import std/[json,jsonutils,options,tables]
import ../[core,styles,gallery_workspace_protocol,gallery_message_protocol]
import ./gallery_actions
export gallery_workspace_protocol

type
  WorkspacePanel* = object
    id*,label*:string
    content*:Node
    locked*:bool
    minWidth*,minHeight*:int ## Zero requests the standard 140×100 DIP minimum.
  WorkspaceChange* = object
    action*:WorkspaceAction
    base*,layout*:WorkspaceLayout
  WorkspaceRequest* = proc(proposal:WorkspaceChange) {.closure.}

proc workspace(label:string,panels:openArray[WorkspacePanel],layout:WorkspaceLayout,
    request:WorkspaceRequest,key:string,height:int,disabled:bool):Node =
  if not readable(label,160) or key=="" or height notin 100..1800 or panels.len>MaxWorkspacePanels:
    fail("invalid native workspace surface")
  var meta=WorkspaceMeta(layout:layout,disabled:disabled or request==nil)
  var count=0
  proc budget(node:Node,depth:int) =
    inc count
    if node==nil or depth>MaxWorkspaceContentDepth or count>MaxWorkspaceContentNodes:fail("workspace panel content exceeds static mounting budget")
    for child in node.children:budget(child,depth+1)
  for p in panels:
    if not readable(p.label,120):fail("workspace panel requires a spoken name")
    budget(p.content,1)
    meta.panels.add(PanelSpec(id:p.id,locked:p.locked,
      minWidth:(if p.minWidth==0:140 else:p.minWidth),
      minHeight:(if p.minHeight==0:100 else:p.minHeight)))
  validateWorkspace(layout,meta.panels)
  proc emit(action:WorkspaceAction) =
    if meta.disabled:return
    let next=proposeWorkspace(layout,meta.panels,action)
    if next.isSome:request(WorkspaceChange(action:action,base:layout,layout:next.get))
  proc receive(event:Event) =
    if event.kind==change and event.workspaceAction.isSome:emit(event.workspaceAction.get)
  proc piece(part:WorkspacePart,id="",split=0):string =
    $(WorkspacePiece(part:part,id:id,split:split).toJson())
  proc activate(id:string):Callback =
    result=proc(event:Event) =
      if event.kind==click:emit(WorkspaceAction(op:WorkspaceOp.activate,panel:id))
  proc invoke(actions:seq[WorkspaceAction]):ActionRequest =
    result=proc(id:string) =
      for i,action in actions:
        if id== $i:
          emit(action)
          break
  var children:seq[Node]
  for p in panels:
    let active=layout.workspaceVisible(p.id)
    let docked=layout.kind==WorkspaceKind.dock
    let name=(if docked:(if active:"当前：" else:"切换：")
              elif p.locked:"锁定：" else:"拖动：") & p.label & (if docked and p.locked:"（锁定）" else:"")
    children.add(core.ui(NodeKind.button,key="tab-" & p.id,text=name,
      onClick=(if docked:activate(p.id) else:nil),disabled=meta.disabled or (not docked and p.locked),
      attributes=style({"ui_role":"button","ui_workspace_piece":piece(WorkspacePart.tab,p.id),
        "ui_variant":(if active:"outline" else:"secondary")})))
    var items:seq[ActionItem]
    var actions:seq[WorkspaceAction]
    proc append(action:WorkspaceAction,label:string) =
      let allowed=not meta.disabled and proposeWorkspace(layout,meta.panels,action).isSome
      items.add(ActionItem(id: $actions.len,label:label,disabled:not allowed))
      actions.add(action)
    if docked:
      for target in panels:
        if target.id==p.id:continue
        for (op,motion) in [(WorkspaceOp.dockLeft,"停靠左侧"),(WorkspaceOp.dockRight,"停靠右侧"),
            (WorkspaceOp.dockTop,"停靠上方"),(WorkspaceOp.dockBottom,"停靠下方"),
            (WorkspaceOp.dockTab,"并入标签组")]:
          append(WorkspaceAction(op:op,panel:p.id,target:target.id),motion & " · " & target.label)
    else:
      for slot in layout.cells:
        if slot.id!=p.id:continue
        for (dr,dc,name) in [(-1,0,"上"),(1,0,"下"),(0,-1,"左"),(0,1,"右")]:
          append(WorkspaceAction(op:WorkspaceOp.moveCell,panel:p.id,row:slot.row+dr,col:slot.col+dc),"向" & name & "移动一格")
        for (dr,dc,name) in [(-1,0,"减少一行"),(1,0,"增加一行"),(0,-1,"减少一列"),(0,1,"增加一列")]:
          append(WorkspaceAction(op:WorkspaceOp.resizeCell,panel:p.id,
            rowSpan:slot.rowSpan+dr,colSpan:slot.colSpan+dc),name)
    let origin=gallery_actions.menu(p.label & "：布局操作",items,invoke(actions),
      key="commands-" & p.id,disabled=meta.disabled or p.locked,compact=true)
    var attrs=origin.attributes
    attrs["ui_workspace_piece"]=piece(WorkspacePart.commands,p.id)
    children.add(core.ui(NodeKind.button,key=origin.key,text=origin.text,disabled=origin.disabled,
      styles=origin.styles,attributes=attrs,onClick=origin.handler(click)))
    if not docked:
      children.add(core.ui(NodeKind.button,key="stretch-" & p.id,text="调整跨度：" & p.label,
        disabled=meta.disabled or p.locked,attributes=style({"ui_role":"button",
          "ui_workspace_piece":piece(WorkspacePart.stretch,p.id),"ui_variant":"outline",
          "ui_size":"icon","button_icon":"plus"})))
    children.add(core.ui(NodeKind.column,key="panel-" & p.id,text=p.label,children= @[p.content],
      styles=style({"align":"stretch","overflow":"hidden"}),
      attributes=style({"ui_role":"galleryWorkspacePanel","ui_workspace_piece":piece(WorkspacePart.body,p.id)})))
  if layout.kind==WorkspaceKind.dock:
    for i,n in layout.dock:
      if n.kind==DockKind.group:continue
      children.add(core.ui(NodeKind.tag,key="divider-" & $i,
        text=(if n.kind==DockKind.horizontal:"左右分隔" else:"上下分隔") & " " & $(i+1),
        disabled=meta.disabled or splitLocked(layout,meta.panels,i),
        attributes=style({"ui_role":"galleryWorkspaceDivider",
          "ui_workspace_piece":piece(WorkspacePart.divider,split=i),"ui_workspace_ratio": $n.ratio})))
  children.add(core.ui(NodeKind.text,key="workspace-status",text="拖动标题，或打开布局操作菜单。",
    attributes=style({"ui_role":"galleryWorkspaceStatus","ui_workspace_piece":piece(WorkspacePart.status)})))
  core.ui(NodeKind.column,key=key,text=label,children=children,onChange=receive,
    styles=style({"width":"full","height": $height,"overflow":"hidden"}),
    attributes=style({"ui_role":"galleryWorkspace",
      "ui_workspace": $(%* [encodeWorkspace(layout),meta.panels.toJson(),meta.disabled])}))

proc dock*(label:string,panels:openArray[WorkspacePanel],layout:WorkspaceLayout,
    request:WorkspaceRequest,key="dock",height=440,disabled=false):Node =
  if layout.kind!=WorkspaceKind.dock:fail("Dock requires a Dock layout")
  workspace(label,panels,layout,request,key,height,disabled)

proc gridLayout*(label:string,panels:openArray[WorkspacePanel],layout:WorkspaceLayout,
    request:WorkspaceRequest,key="grid-layout",height=440,disabled=false):Node =
  if layout.kind!=WorkspaceKind.grid:fail("GridLayout requires a grid layout")
  workspace(label,panels,layout,request,key,height,disabled)
