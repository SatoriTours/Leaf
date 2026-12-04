## Stock native data surfaces. Callbacks request changes; caller renders accepted state.
import std/[json,jsonutils,math,options,strutils,tables]
import ../[core,gallery_data_protocol]
import ../ui as standard
export gallery_data_protocol

type
  DataRequest* = proc(action:DataGesture,id:string) {.closure.}
  PageRequest* = proc(page:int) {.closure.}
  TableSortChange* = object
    order*:SortOrder
    page*:int ## Zero-based target, always the first page for a sort change.
  TableSortRequest* = proc(change:TableSortChange) {.closure.}

proc surface(label,key:string,data:GalleryData,height:float64,request:DataRequest,
    onColumnSort:proc(id:string) {.closure.}=nil):Node =
  if label.len==0 or key.len==0:fail("native data needs a label and key")
  validateData(data)
  let bytes= $data.toJson()
  if bytes.len>3*MaxDataBytes:fail("native data description exceeds encoding budget")
  proc receive(e:Event) =
    if e.kind!=change or e.dataGesture.isNone:return
    let action=e.dataGesture.get
    let id=e.value
    if action==DataGesture.sort:
      if data.kind==GalleryDataKind.report and onColumnSort!=nil:onColumnSort(id)
      return
    if request==nil:return
    if data.kind==GalleryDataKind.tree:
      for r in data.tree:
        if r.id==id and not r.disabled and treeVisible(data.tree,r):
          if action==DataGesture.select or
              (action==DataGesture.expand and canExpand(data.tree,r)) or
              (action==DataGesture.collapse and r.expanded):request(action,id)
          return
    else:
      for r in data.rows:
        if r.id==id and not r.disabled:
          if action==DataGesture.activate or
              (action==DataGesture.select and data.kind==GalleryDataKind.list and data.selectRows) or
              (action==DataGesture.check and data.kind==GalleryDataKind.report):request(action,id)
          return
  core.ui(NodeKind.tag,key=key,text=label,onChange=receive,
    styles={"width":"full","height": $height}.toTable,
    attributes={"ui_role":"galleryData","ui_data":bytes}.toTable)

proc list*(label:string,rows:openArray[DataRow],selected:string,request:DataRequest,
    key="data-list",height=160.0,selectRows=true,details=false):Node =
  var columns= @[DataColumn(id:"label",label:"名称")]
  if details:columns.add(DataColumn(id:"detail",label:"详情"))
  let selectedIds=if selected=="": @[] else: @[selected]
  core.ui(NodeKind.column,key=key,styles={"width":"full"}.toTable,
    children= @[surface(label,"items",GalleryData(kind:GalleryDataKind.list,
    rows: @rows,columns:columns,selectRows:selectRows,selected:selectedIds),height,request)])

proc pagination*(total,size,page:int,request:PageRequest,key="pagination",
    jumpDraft="",onJumpChange:Callback=nil):Node =
  ## The caller owns the jump field's draft, separately from the accepted page.
  let bounds=pageWindow(total,size,page)
  proc go(target:int):Callback =
    result=proc(e:Event) =
      if target in 0..<bounds.pages and target!=bounds.page and request!=nil:request(target)
  proc cmd(label,id:string,target:int):Node =
    core.ui(NodeKind.button,key=key & "-" & id,text=label,onClick=go(target),disabled=target notin 0..<bounds.pages or target==bounds.page,
      styles={"height":"40","width":"52"}.toTable)
  var buttons= @[cmd("首页","first",0),cmd("上一页","prev",bounds.page-1)]
  if bounds.pages>0:
    let first=min(max(0,bounds.page-1),max(0,bounds.pages-3))
    for target in first..<min(bounds.pages,first+3):
      let label="第 " & $(target+1) & " 页"
      # Real stock check state exposes the current page independently of paint.
      buttons.add(core.ui(NodeKind.checkbox,text=label,onChange=go(target),key=key & "-p-" & $target,
        attributes={"ui_role":"checkbox","check_state":(if target==bounds.page:"on" else:"off")}.toTable,
        styles={"height":"40","width":"76"}.toTable))
  buttons.add(cmd("下一页","next",bounds.page+1))
  buttons.add(cmd("尾页","last",bounds.pages-1))
  proc jump(e:Event) =
    let raw=e.value.strip
    if raw.len==0 or raw.len>10 or raw.find({'\x00'..'/', ':'..'\xff'})>=0:return
    let n=parseBiggestInt(raw)
    if n in 1..int64(bounds.pages):go(int(n)-1)(e)
  let summary=if bounds.pages==0:"无记录" else:"第 " & $(bounds.page+1) & " / " & $bounds.pages & " 页 · 共 " & $total & " 项"
  core.ui(NodeKind.column,key=key,styles={"gap":"8"}.toTable,children= @[
    core.ui(NodeKind.row,styles={"gap":"12"}.toTable,children=buttons),
    core.ui(NodeKind.row,styles={"gap":"12"}.toTable,children= @[
      core.ui(NodeKind.input,text=jumpDraft,placeholder="输入页码并按 Enter",key=key & "-jump",
        onChange=onJumpChange,onSubmit=jump,
        styles={"width":"190","height":"40"}.toTable,disabled=bounds.pages<=1),
      standard.fieldDescription(summary)])])

proc dataTable*(label:string,columns:openArray[DataColumn],rows:openArray[DataRow],
    sort:SortOrder,size,page:int,selected:openArray[string],request:DataRequest,
    onSort:TableSortRequest,pageRequest:PageRequest,setPageChecked:proc(on:bool) {.closure.},
    key="report",height=178.0,jumpDraft="",onJumpChange:Callback=nil):Node =
  ## Accept or reject the complete sort proposal in the caller's model.
  ## Sort never invokes pageRequest or changes the accepted selection.
  if sort.column!="" and (columnIndex(columns,sort.column)<0 or
      not columns[columnIndex(columns,sort.column)].sortable):fail("report sort column is not sortable")
  let visible=sortedPage(columns,rows,sort,size,page)
  let checked=acceptedSelection(visible,selected)
  var count=0
  for r in visible:
    if not r.disabled:inc count
  let state=CheckState(ord(currentPageCheck(visible,checked)))
  proc all(e:Event) =
    if count!=0 and setPageChecked!=nil:setPageChecked(state!=CheckState.on)
  let sortColumns= @columns
  proc proposeSort(id:string) =
    if onSort==nil:return
    let i=columnIndex(sortColumns,id)
    if i<0 or not sortColumns[i].sortable:return
    onSort(TableSortChange(order:SortOrder(column:id,
      descending:sort.column==id and not sort.descending),page:0))
  proc sortBy(id:string):Callback =
    result=proc(e:Event)=proposeSort(id)
  var controls:seq[Node]
  for col in columns:
    if col.sortable:
      let suffix=if col.id!=sort.column:"" elif sort.descending:"：降序" else:"：升序"
      controls.add(standard.button("排序：" & col.label & suffix,sortBy(col.id),key="sort-" & col.id))
  var children= @[standard.checkbox("选择当前页",state,all,key="check-page",disabled=count==0)]
  if controls.len>0:
    # A native header is clickable, but stock report headers aren't tab stops.
    # Use the same sorting request for tab/keyboard accessibility.
    children.add(core.ui(NodeKind.row,children=controls,styles={"gap":"8"}.toTable))
  children.add(surface(label,"rows",GalleryData(kind:GalleryDataKind.report,columns:sortColumns,rows:visible,
    sort:sort,selectRows:true,selected:checked),height,request,onColumnSort=proposeSort))
  children.add(pagination(rows.len,size,page,pageRequest,"report-pages",jumpDraft,onJumpChange))
  core.ui(NodeKind.column,key=key,styles={"gap":"8"}.toTable,children=children)

proc tree*(label:string,nodes:openArray[TreeEntry],selected:string,request:DataRequest,
    key="tree",height=200.0):Node =
  var accepted:seq[string]
  for node in nodes:
    if node.id==selected and not node.disabled:accepted.add(selected);break
  core.ui(NodeKind.column,key=key,styles={"width":"full"}.toTable,
    children= @[surface(label,"items",GalleryData(kind:GalleryDataKind.tree,
    tree: @nodes,selected:accepted,selectRows:true),height,request)])

proc virtualRows*(label,key:string,ids:seq[string],row:RowBuilder,jumpSerial:uint64=0,
    jumpToLast=false,height=220.0,rowHeight=34.0,overscan=2):Node =
  ## Fixed-height, windowed rows. Builder is pure and called on demand; keep any
  ## drafts/selection in a model keyed by ID, not inside recyclable HWNDs.
  if label.len==0 or classify(rowHeight) in {fcNan,fcInf,fcNegInf} or
      classify(height) in {fcNan,fcInf,fcNegInf} or rowHeight<24 or rowHeight>256 or height<60 or height>1200:
    fail("invalid fixed-row gallery viewport")
  virtualList(key,ids,row,rowHeight=rowHeight,estimatedHeight=rowHeight,overscan=overscan,
    label=label,styles={"width":"full","height": $height}.toTable,
    attributes={"ui_role":"galleryVirtualViewport","ui_virtual_jump":
      $jumpSerial & ":" & (if jumpToLast:"last" else:"first")}.toTable)
