## Typed, in-memory workspace layout. No HWND or content identity lives here.
import std/[options,sets,json,math]

type
  WorkspaceKind* {.pure.}=enum dock, grid
  DockKind* {.pure.}=enum group, horizontal, vertical
  DockNode* = object
    kind*:DockKind
    tabs*:seq[string]
    active*:string
    first*,second*,ratio*:int
  GridSlot* = object
    id*:string
    row*,col*,rowSpan*,colSpan*:int
  WorkspaceLayout* = object
    kind*:WorkspaceKind
    dock*:seq[DockNode] ## Root at index 0; children use checked indices.
    rows*,cols*,gap*:int
    cells*:seq[GridSlot]
  PanelSpec* = object
    id*:string
    locked*:bool
    minWidth*,minHeight*:int
  WorkspaceOp* {.pure.}=enum activate, dockLeft, dockRight, dockTop, dockBottom, dockTab,
    moveCell, resizeCell, splitRatio
  WorkspaceAction* = object
    op*:WorkspaceOp
    panel*,target*:string
    row*,col*,rowSpan*,colSpan*,split*,ratio*:int

const
  MaxWorkspacePanels* = 8
  MaxWorkspaceTracks* = 8
  MaxWorkspaceDepth* = 8
  MaxWorkspaceShape* = 2*MaxWorkspacePanels-1
  MaxWorkspaceBytes* = 8192
  MaxWorkspaceContentNodes* = 512
  MaxWorkspaceContentDepth* = 20
  WorkspaceHeader* = 34.0
  WorkspaceStatus* = 24.0
  WorkspaceGrip* = 8.0
  MinDockRatio* = 100
  MaxDockRatio* = 900

proc invalid(message:string) {.noreturn.} =
  raise newException(ValueError,message)

func workspaceId*(id:string):bool =
  if id.len notin 1..48:return false
  for c in id:
    if c notin {'a'..'z','A'..'Z','0'..'9','-','_'}:return false
  true

func validPanel(p:PanelSpec):bool =
  workspaceId(p.id) and p.minWidth in 72..800 and p.minHeight in 48..800

proc validateWorkspace*(layout:WorkspaceLayout,panels:openArray[PanelSpec]) =
  if panels.len>MaxWorkspacePanels:invalid("too many workspace panels")
  var known,placed:HashSet[string]
  for p in panels:
    if not p.validPanel or p.id in known:invalid("invalid or duplicate workspace panel")
    known.incl(p.id)
  proc place(id:string) =
    if id notin known or id in placed:invalid("unknown or duplicate workspace slot")
    placed.incl(id)
  if layout.kind==WorkspaceKind.dock:
    if layout.rows!=0 or layout.cols!=0 or layout.gap!=0 or layout.cells.len!=0 or
        layout.dock.len>MaxWorkspaceShape or (layout.dock.len==0)!=(panels.len==0):
      invalid("invalid Dock shape")
    var seen:HashSet[int]
    proc visit(index,depth:int) =
      if index notin 0..<layout.dock.len or index in seen or depth>MaxWorkspaceDepth:
        invalid("Dock has an invalid child, cycle, sharing or excessive depth")
      seen.incl(index)
      let n=layout.dock[index]
      case n.kind
      of DockKind.group:
        if n.tabs.len notin 1..MaxWorkspacePanels or n.active notin n.tabs or
            n.first!=0 or n.second!=0 or n.ratio!=0:invalid("invalid Dock tab group")
        for id in n.tabs:place(id)
      else:
        if n.tabs.len!=0 or n.active!="" or n.ratio notin MinDockRatio..MaxDockRatio:
          invalid("invalid Dock separator ratio")
        visit(n.first,depth+1)
        visit(n.second,depth+1)
    if layout.dock.len>0:visit(0,1)
    if seen.len!=layout.dock.len:invalid("unreachable Dock nodes")
  else:
    if layout.dock.len!=0 or layout.rows notin 1..MaxWorkspaceTracks or
        layout.cols notin 1..MaxWorkspaceTracks or layout.gap notin 0..24 or
        layout.cells.len>MaxWorkspacePanels:invalid("invalid grid dimensions")
    var occupied:array[MaxWorkspaceTracks,array[MaxWorkspaceTracks,bool]]
    for cell in layout.cells:
      place(cell.id)
      if cell.row notin 0..<layout.rows or cell.col notin 0..<layout.cols or
          cell.rowSpan notin 1..(layout.rows-cell.row) or cell.colSpan notin 1..(layout.cols-cell.col):
        invalid("grid slot outside its tracks")
      for y in cell.row..<cell.row+cell.rowSpan:
        for x in cell.col..<cell.col+cell.colSpan:
          if occupied[y][x]:invalid("overlapping workspace slots")
          occupied[y][x]=true
  if placed.len!=known.len:invalid("missing workspace panel")

func panelIndex(panels:openArray[PanelSpec],id:string):int =
  for i,p in panels:
    if p.id==id:return i
  -1

func groupOf(nodes:seq[DockNode],id:string):int =
  for i,n in nodes:
    if n.kind==DockKind.group and id in n.tabs:return i
  -1

proc splitLocked*(layout:WorkspaceLayout,panels:openArray[PanelSpec],index:int):bool =
  # The public input is bounded; never recurse into unvalidated user data.
  validateWorkspace(layout,panels)
  if layout.kind!=WorkspaceKind.dock or index notin 0..<layout.dock.len or
      layout.dock[index].kind==DockKind.group:return true
  var todo= @[index]
  while todo.len>0:
    let node=layout.dock[todo.pop()]
    if node.kind==DockKind.group:
      for id in node.tabs:
        if panels[panelIndex(panels,id)].locked:return true
    else:
      todo.add(node.first)
      todo.add(node.second)

proc proposeWorkspace*(layout:WorkspaceLayout,panels:openArray[PanelSpec],
    action:WorkspaceAction):Option[WorkspaceLayout] =
  validateWorkspace(layout,panels)
  var next=layout
  if layout.kind==WorkspaceKind.grid:
    if action.op notin {WorkspaceOp.moveCell,WorkspaceOp.resizeCell}:return
    let p=panels.panelIndex(action.panel)
    if p<0 or panels[p].locked:return
    for cell in next.cells.mitems:
      if cell.id!=action.panel:continue
      if action.op==WorkspaceOp.moveCell:
        cell.row=action.row
        cell.col=action.col
      else:
        cell.rowSpan=action.rowSpan
        cell.colSpan=action.colSpan
      break
  elif action.op==WorkspaceOp.splitRatio:
    if splitLocked(layout,panels,action.split) or action.ratio notin MinDockRatio..MaxDockRatio:return
    next.dock[action.split].ratio=action.ratio
  else:
    let p=panels.panelIndex(action.panel)
    if p<0:return
    let source=groupOf(next.dock,action.panel)
    if action.op==WorkspaceOp.activate:
      next.dock[source].active=action.panel
    elif action.op in {WorkspaceOp.dockLeft,WorkspaceOp.dockRight,WorkspaceOp.dockTop,
                       WorkspaceOp.dockBottom,WorkspaceOp.dockTab}:
      if panels[p].locked or action.target==action.panel:return
      let target=groupOf(next.dock,action.target)
      if target<0:return
      if source==target and action.op==WorkspaceOp.dockTab:
        next.dock[target].active=action.panel
      else:
        let at=next.dock[source].tabs.find(action.panel)
        next.dock[source].tabs.delete(at)
        if next.dock[source].active==action.panel:
          next.dock[source].active=if next.dock[source].tabs.len==0:"" else:next.dock[source].tabs[min(at,next.dock[source].tabs.high)]
        if action.op==WorkspaceOp.dockTab:
          next.dock[target].tabs.add(action.panel)
          next.dock[target].active=action.panel
        else:
          let old=next.dock.len
          next.dock.add(next.dock[target])
          next.dock.add(DockNode(tabs: @[action.panel],active:action.panel))
          let before=action.op in {WorkspaceOp.dockLeft,WorkspaceOp.dockTop}
          let axis=if action.op in {WorkspaceOp.dockLeft,WorkspaceOp.dockRight}:DockKind.horizontal else:DockKind.vertical
          next.dock[target]=DockNode(kind:axis,first:old+ord(before),second:old+ord(not before),ratio:500)
        let pool=next.dock
        var compact:seq[DockNode]
        proc empty(i:int):bool =
          let n=pool[i]
          if n.kind==DockKind.group:n.tabs.len==0
          else:empty(n.first) and empty(n.second)
        proc rebuild(i:int):int =
          var n=pool[i]
          if n.kind!=DockKind.group:
            if empty(n.first):return rebuild(n.second)
            if empty(n.second):return rebuild(n.first)
          result=compact.len
          compact.add(n)
          if n.kind!=DockKind.group:
            n.first=rebuild(n.first)
            n.second=rebuild(n.second)
            compact[result]=n
        discard rebuild(0)
        next.dock=compact
    else:return
  if next==layout:return
  try:validateWorkspace(next,panels)
  except ValueError:return
  some(next)

proc encodeWorkspace*(layout:WorkspaceLayout):string =
  ## Version 1 is a positional, deterministic JSON layout value, not a file
  ## format. Panel specs/labels and all content are supplied separately.
  var payload=newJArray()
  var panels:seq[PanelSpec]
  if layout.kind==WorkspaceKind.dock:
    if layout.dock.len>MaxWorkspaceShape:invalid("too many Dock nodes")
    for n in layout.dock:
      if n.kind==DockKind.group:
        if n.tabs.len>MaxWorkspacePanels or not workspaceId(n.active):invalid("invalid Dock group")
        for id in n.tabs:
          if not workspaceId(id):invalid("invalid Dock key")
          panels.add(PanelSpec(id:id,minWidth:72,minHeight:48))
        payload.add(%* [ord(n.kind),n.tabs,n.active])
      else:payload.add(%* [ord(n.kind),n.first,n.second,n.ratio])
    result= $(%* [1,ord(layout.kind),payload])
  else:
    if layout.cells.len>MaxWorkspacePanels:invalid("too many grid cells")
    for cell in layout.cells:
      if not workspaceId(cell.id):invalid("invalid grid key")
      panels.add(PanelSpec(id:cell.id,minWidth:72,minHeight:48))
      payload.add(%* [cell.id,cell.row,cell.col,cell.rowSpan,cell.colSpan])
    result= $(%* [1,ord(layout.kind),layout.rows,layout.cols,layout.gap,payload])
  validateWorkspace(layout,panels)
  if result.len>MaxWorkspaceBytes:invalid("workspace encoding exceeds budget")

proc decodeWorkspace*(encoded:string,panels:openArray[PanelSpec]):WorkspaceLayout =
  if encoded.len notin 1..MaxWorkspaceBytes:invalid("workspace encoding exceeds budget")
  # Bound the parser's nesting before DOM allocation. Objects and floats are
  # not part of this grammar; strict shape validation follows parsing.
  var depth=0
  var quoted,escape=false
  for c in encoded:
    if quoted:
      if escape:escape=false
      elif c=='\\':escape=true
      elif c=='"':quoted=false
    elif c=='"':quoted=true
    elif c=='[':
      inc depth
      if depth>4:invalid("workspace encoding nesting exceeds budget")
    elif c==']':dec depth
    elif c notin {'0'..'9','-',',',' ','\t','\r','\n'}:invalid("unsupported workspace encoding")
  var root:JsonNode
  try:root=parseJson(encoded)
  except CatchableError:invalid("malformed workspace encoding")
  proc integer(n:JsonNode):int =
    if n.kind!=JInt or n.getBiggestInt notin -100_000..100_000:invalid("invalid workspace integer")
    n.getInt
  proc name(n:JsonNode):string =
    if n.kind!=JString or not workspaceId(n.getStr):invalid("invalid workspace key")
    n.getStr
  if root.kind!=JArray or root.len<2 or integer(root[0])!=1:invalid("unsupported workspace version")
  case integer(root[1])
  of 0:
    if root.len!=3 or root[2].kind!=JArray or root[2].len>MaxWorkspaceShape:invalid("invalid Dock encoding")
    for n in root[2]:
      if n.kind!=JArray or n.len notin 3..4:invalid("invalid Dock node")
      let kind=integer(n[0])
      if kind==0:
        if n.len!=3 or n[1].kind!=JArray or n[1].len>MaxWorkspacePanels:invalid("invalid Dock tabs")
        var node=DockNode(active:name(n[2]))
        for item in n[1]:node.tabs.add(name(item))
        result.dock.add(node)
      elif kind in 1..2 and n.len==4:
        result.dock.add(DockNode(kind:DockKind(kind),first:integer(n[1]),second:integer(n[2]),ratio:integer(n[3])))
      else:invalid("invalid Dock branch")
  of 1:
    if root.len!=6 or root[5].kind!=JArray or root[5].len>MaxWorkspacePanels:invalid("invalid grid encoding")
    result=WorkspaceLayout(kind:WorkspaceKind.grid,rows:integer(root[2]),cols:integer(root[3]),gap:integer(root[4]))
    for cell in root[5]:
      if cell.kind!=JArray or cell.len!=5:invalid("invalid grid cell")
      result.cells.add(GridSlot(id:name(cell[0]),row:integer(cell[1]),col:integer(cell[2]),
        rowSpan:integer(cell[3]),colSpan:integer(cell[4])))
  else:invalid("unsupported workspace kind")
  validateWorkspace(result,panels)

proc workspaceVisible*(layout:WorkspaceLayout,id:string):bool =
  if layout.kind==WorkspaceKind.grid:
    for cell in layout.cells:
      if cell.id==id:return true
  elif layout.dock.len>0:
    let i=groupOf(layout.dock,id)
    return i>=0 and layout.dock[i].active==id
  false

type
  WorkspaceMeta* = object
    layout*:WorkspaceLayout
    panels*:seq[PanelSpec]
    disabled*:bool
  WorkspacePart* {.pure.}=enum body, tab, commands, stretch, divider, status
  WorkspacePiece* = object
    part*:WorkspacePart
    id*:string
    split*:int
  WorkspaceRect* = object
    x*,y*,w*,h*:float64
  WorkspaceArea* = object
    id*:string
    outer*,body*,tab*,commands*,stretch*:WorkspaceRect
    visible*:bool
  WorkspaceSplit* = object
    index*:int
    axis*:DockKind
    outer*,grip*:WorkspaceRect
    available*,minimum*,maximum*:float64
  WorkspaceTrack* = object
    at*,size*:float64
  WorkspacePlan* = object
    areas*:seq[WorkspaceArea]
    splits*:seq[WorkspaceSplit]
    rows*,cols*:seq[WorkspaceTrack]
    content*,status*:WorkspaceRect

func rect(x,y,w,h:float64):WorkspaceRect = WorkspaceRect(x:x,y:y,w:w,h:h)
func validExtent(v:float64):float64 =
  if classify(v) in {fcNan,fcInf,fcNegInf}:return 0
  clamp(v,0.0,100_000.0)

func has*(r:WorkspaceRect,x,y:float64):bool =
  x>=r.x and y>=r.y and x<r.x+r.w and y<r.y+r.h

proc tracks(requirements:openArray[float64],space,gap:float64):seq[WorkspaceTrack] =
  var total=0.0
  for n in requirements:total+=n
  let available=max(0.0,space-gap*float64(requirements.len-1))
  let scale=if total>available:available/total else:1.0
  let extra=max(0.0,available-total)/float64(requirements.len)
  var x=0.0
  for req in requirements:
    let size=req*scale+extra
    result.add(WorkspaceTrack(at:x,size:size))
    x+=size+gap

proc planWorkspace*(meta:WorkspaceMeta,width,height:float64):WorkspacePlan =
  let layout=meta.layout
  validateWorkspace(layout,meta.panels)
  let w=validExtent(width)
  let h=validExtent(height)
  let status=min(WorkspaceStatus,h/4)
  let contentH=h-status
  var plan=WorkspacePlan(content:rect(0,status,w,contentH),status:rect(0,0,w,status))
  proc addArea(id:string,r:WorkspaceRect,index,count:int,active:bool) =
    let header=min(WorkspaceHeader,r.h)
    let width=r.w/float64(count)
    let x=r.x+width*float64(index)
    let grid=layout.kind==WorkspaceKind.grid
    let unlocked=not meta.panels[panelIndex(meta.panels,id)].locked and not meta.disabled
    let commands=if unlocked:min(68.0,width*0.4) else:0.0
    let stretch=if grid and unlocked:min(36.0,width*0.23) else:0.0
    plan.areas.add(WorkspaceArea(id:id,outer:r,visible:active,
      body:(if active:rect(r.x,r.y+header,r.w,r.h-header) else:WorkspaceRect()),
      tab:rect(x,r.y,width-commands-stretch,header),
      commands:rect(x+width-commands-stretch,r.y,commands,header),
      stretch:rect(x+width-stretch,r.y,stretch,header)))
  if layout.kind==WorkspaceKind.grid:
    let gapX=min(float64(layout.gap),w/float64(2*layout.cols))
    let gapY=min(float64(layout.gap),contentH/float64(2*layout.rows))
    var cw=newSeq[float64](layout.cols)
    var rh=newSeq[float64](layout.rows)
    for cell in layout.cells:
      let p=meta.panels[panelIndex(meta.panels,cell.id)]
      let minW=(float64(p.minWidth)-gapX*float64(cell.colSpan-1))/float64(cell.colSpan)
      let minH=(float64(p.minHeight)-gapY*float64(cell.rowSpan-1))/float64(cell.rowSpan)
      for i in cell.col..<cell.col+cell.colSpan:cw[i]=max(cw[i],minW)
      for i in cell.row..<cell.row+cell.rowSpan:rh[i]=max(rh[i],minH)
    plan.cols=tracks(cw,w,gapX)
    plan.rows=tracks(rh,contentH,gapY)
    for track in plan.rows.mitems:track.at+=status
    for c in layout.cells:
      let x=plan.cols[c.col]
      let y=plan.rows[c.row]
      let lastX=plan.cols[c.col+c.colSpan-1]
      let lastY=plan.rows[c.row+c.rowSpan-1]
      addArea(c.id,rect(x.at,y.at,lastX.at+lastX.size-x.at,lastY.at+lastY.size-y.at),0,1,true)
  elif layout.dock.len>0:
    var minima:array[MaxWorkspaceShape,tuple[w,h:float64]]
    proc measure(i:int):tuple[w,h:float64] =
      let n=layout.dock[i]
      if n.kind==DockKind.group:
        for id in n.tabs:
          let p=meta.panels[panelIndex(meta.panels,id)]
          result.w=max(result.w,float64(p.minWidth))
          result.h=max(result.h,float64(p.minHeight))
      else:
        let a=measure(n.first)
        let b=measure(n.second)
        if n.kind==DockKind.horizontal:result=(a.w+b.w+WorkspaceGrip,max(a.h,b.h))
        else:result=(max(a.w,b.w),a.h+b.h+WorkspaceGrip)
      minima[i]=result
    proc arrange(i:int,r:WorkspaceRect) =
      let n=layout.dock[i]
      if n.kind==DockKind.group:
        for j,id in n.tabs:addArea(id,r,j,n.tabs.len,id==n.active)
      else:
        let horizontal=n.kind==DockKind.horizontal
        let extent=if horizontal:r.w else:r.h
        let grip=min(WorkspaceGrip,extent/4)
        let space=extent-grip
        let first=if horizontal:minima[n.first].w else:minima[n.first].h
        let second=if horizontal:minima[n.second].w else:minima[n.second].h
        let scale=if first+second>space:space/(first+second) else:1.0
        let lo=first*scale
        let hi=max(lo,space-second*scale)
        let a=clamp(space*float64(n.ratio)/1000,lo,hi)
        let b=max(0.0,space-a)
        let divider=if horizontal:rect(r.x+a,r.y,grip,r.h) else:rect(r.x,r.y+a,r.w,grip)
        plan.splits.add(WorkspaceSplit(index:i,axis:n.kind,outer:r,grip:divider,
          available:space,minimum:lo,maximum:hi))
        if horizontal:
          arrange(n.first,rect(r.x,r.y,a,r.h))
          arrange(n.second,rect(r.x+a+grip,r.y,b,r.h))
        else:
          arrange(n.first,rect(r.x,r.y,r.w,a))
          arrange(n.second,rect(r.x,r.y+a+grip,r.w,b))
    discard measure(0)
    arrange(0,plan.content)
  plan

func workspaceBox*(plan:WorkspacePlan,piece:WorkspacePiece):WorkspaceRect =
  case piece.part
  of WorkspacePart.status:return plan.status
  of WorkspacePart.divider:
    for s in plan.splits:
      if s.index==piece.split:return s.grip
  else:
    for a in plan.areas:
      if a.id!=piece.id:continue
      case piece.part
      of WorkspacePart.body:return a.body
      of WorkspacePart.tab:return a.tab
      of WorkspacePart.commands:return a.commands
      of WorkspacePart.stretch:return a.stretch
      else:discard

func trackAt(tracks:seq[WorkspaceTrack],at:float64):int =
  for i in 0..<tracks.high:
    let bisect=(tracks[i].at+tracks[i].size+tracks[i+1].at)/2
    if at<bisect:return i
  tracks.high

proc workspaceDrop*(meta:WorkspaceMeta,plan:WorkspacePlan,piece:WorkspacePiece,
                    x,y:float64):Option[WorkspaceAction] =
  if meta.disabled or not plan.content.has(x,y):return
  var action=WorkspaceAction(panel:piece.id)
  case piece.part
  of WorkspacePart.divider:
    for s in plan.splits:
      if s.index!=piece.split or s.available<=0:continue
      let raw=if s.axis==DockKind.horizontal:x-s.outer.x-s.grip.w/2
              else:y-s.outer.y-s.grip.h/2
      let amount=clamp(raw,s.minimum,s.maximum)
      action=WorkspaceAction(op:WorkspaceOp.splitRatio,split:s.index,
        ratio:clamp(int(round(1000*amount/s.available)),MinDockRatio,MaxDockRatio))
      return some(action)
  of WorkspacePart.tab,WorkspacePart.stretch:
    if meta.layout.kind==WorkspaceKind.grid:
      action.row=trackAt(plan.rows,y)
      action.col=trackAt(plan.cols,x)
      if piece.part==WorkspacePart.stretch:
        for c in meta.layout.cells:
          if c.id==piece.id:
            action.op=WorkspaceOp.resizeCell
            action.rowSpan=action.row-c.row+1
            action.colSpan=action.col-c.col+1
            return some(action)
      else:
        action.op=WorkspaceOp.moveCell
        return some(action)
    elif piece.part==WorkspacePart.tab:
      for a in plan.areas:
        if not a.visible or not a.outer.has(x,y):continue
        action.target=a.id
        if action.target==piece.id:
          for b in plan.areas:
            if b.id!=piece.id and b.outer==a.outer:action.target=b.id;break
        let rx=(x-a.outer.x)/a.outer.w
        let ry=(y-a.outer.y)/a.outer.h
        let edge=min(min(rx,1-rx),min(ry,1-ry))
        action.op=if edge>0.24:WorkspaceOp.dockTab
          elif edge==rx:WorkspaceOp.dockLeft
          elif edge==1-rx:WorkspaceOp.dockRight
          elif edge==ry:WorkspaceOp.dockTop
          else:WorkspaceOp.dockBottom
        return some(action)
  else:discard

func validPiece*(piece:WorkspacePiece):bool =
  case piece.part
  of WorkspacePart.status:piece.id=="" and piece.split==0
  of WorkspacePart.divider:piece.id=="" and piece.split in 0..<MaxWorkspaceShape
  else:workspaceId(piece.id) and piece.split==0
