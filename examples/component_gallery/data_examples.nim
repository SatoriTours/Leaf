## The five native data routes use the same public API as external callers.
import std/[options,strutils,tables]
import leaf/[core,styles]
import leaf/ui as ui
import leaf/ui/[gallery,gallery_data]
import leaf/ui/gallery_navigation as nav
import ./[model,structured_examples]

const
  AssetColumns* = [DataColumn(id:"name",label:"名称",sortable:true),
    DataColumn(id:"size",label:"KB",sortable:true,numeric:true),
    DataColumn(id:"status",label:"状态",sortable:true)]
  AssetRows* = [
    DataRow(id:"theme",cells: @["浅色主题","18","已完成"]),
    DataRow(id:"tokens",cells: @["设计令牌","3","已完成"]),
    DataRow(id:"notes",cells: @["设计说明","28","进行中"]),
    DataRow(id:"cover",cells: @["组件封面","105","待处理"]),
    DataRow(id:"icons",cells: @["图标资源","42","已完成"]),
    DataRow(id:"draft",cells: @["不可编辑的参考草稿","4","只读"],disabled:true),
    DataRow(id:"wireframe",cells: @["窗口草图","42","待处理"])]
let recordKeys=block:
  var result=newSeq[string](10000)
  for i in 0..<result.len:result[i]="record-" & $(i+1)
  result

proc assetRows*(filtered:bool):seq[DataRow] =
  for r in AssetRows:
    if not filtered or r.cells[2]=="已完成":result.add(r)

proc finishLocalLoad*(v:var GalleryModel,id:string,token:uint64,success:bool) =
  if not acceptsTreeResult(v.treeNodes,id,token):return
  for node in v.treeNodes.mitems:
    if node.id==id:
      node.load=if success:TreeLoad.loaded else:TreeLoad.failed
      node.expanded=success
      break
  if success:v.treeNodes.add(TreeEntry(id:"example-main",parent:id,label:"main.nim"))

proc stretch(n:Node,minHeight=""):Node =
  var styles=n.styles
  styles["width"]="full"
  if minHeight!="":styles["min_height"]=minHeight
  core.ui(n.kind,key=n.key,text=n.text,placeholder=n.placeholder,disabled=n.disabled,
    styles=styles,attributes=n.attributes,onClick=n.handler(click),onChange=n.handler(change),onSubmit=n.handler(submit))

proc compactRow(nodes:seq[Node],key=""):Node =
  var children:seq[Node]
  for n in nodes:children.add(stretch(n))
  core.ui(NodeKind.row,key=key,children=children,styles=style({"gap":"6","width":"full"}))

proc compactControls(nodes:seq[Node],cols:int):seq[Node] =
  for start in countup(0,nodes.high,cols):
    result.add(compactRow(nodes[start..<min(start+cols,nodes.len)]))

proc phonePagination(p:Node):Node =
  # Preserve the exact shared buttons, check states and owner bindings. A full
  # width summary on its own line can wrap instead of being clipped beside EDIT.
  let controls=p.children[0].children
  let jump=p.children[1].children
  core.ui(NodeKind.column,key=p.key,children= @[
    compactRow(controls[0..1],"start"),compactRow(controls[2..<controls.len-2],"numbers"),
    compactRow(controls[^2..^1],"end"),stretch(jump[0]),stretch(jump[1],"40")],
    styles=style({"gap":"6","width":"full"}))

proc p6Example*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  proc info(value:string):Node=ui.fieldDescription(value)
  proc cmd(label,key:string,edit:proc(v:var GalleryModel,e:Event)):Node =
    gallery.button(label,bindAction(edit),key)
  proc buttonRow(children:seq[Node]):Node =
    core.ui(NodeKind.row,children=children,styles=style({"gap":"12","width":"full"}))
  proc choose(edit:proc(v:var GalleryModel,e:Event)):DataRequest =
    let call=bindAction(edit)
    result=proc(action:DataGesture,id:string)=call(Event(kind:change,value:id,dataGesture:some(action)))
  proc page(edit:proc(v:var GalleryModel,e:Event)):PageRequest =
    let call=bindAction(edit)
    result=proc(target:int)=call(Event(kind:change,value: $target))
  let reject=ui.switch("拒绝数据请求",m.dataReject,key="p6-reject",
    onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.dataReject=e.checked))
  case id
  of "list":
    var rows:seq[DataRow]
    let count=if m.listMode==1:0 elif m.listMode==2:1 else:42
    for i in 1..count:
      rows.add(DataRow(id:"draft-" & $i,disabled:i==3,
        cells: @["草稿 " & $i & "：这是应保留完整无障碍名称的长中文项目","11 月 " & $((i-1) mod 30+1) & " 日"]))
    let pick=choose(proc(v:var GalleryModel,e:Event)=
      if not v.dataReject:
        v.listId=e.value
        v.dataStatus=(if e.dataGesture.get==DataGesture.activate:"已激活：" else:"已选择：") & e.value)
    result= @[buttonRow(@[cmd("切换空／单条／长列表","p6-list-size",proc(v:var GalleryModel,e:Event)=
      v.listMode=(v.listMode+1) mod 3
      v.listId=""
      v.dataStatus="")]),reject,
      gallery_data.list("草稿列表",rows,m.listId,pick,key="p6-list",details=true),
      info(if m.dataStatus=="":"尚未请求草稿" else:m.dataStatus)]
  of "pagination":
    let total=if m.dataFilter:2 else:23
    let current=pageWindow(total,3,m.standalonePage)
    result= @[reject,cmd("切换短数据集","p6-page-shrink",proc(v:var GalleryModel,e:Event)=
      v.dataFilter=not v.dataFilter
      v.standalonePage=pageWindow(if v.dataFilter:2 else:23,3,v.standalonePage).page),
      pagination(total,3,current.page,page(proc(v:var GalleryModel,e:Event)=
        if not v.dataReject:v.standalonePage=parseInt(e.value)),key="p6-pages",
        jumpDraft=m.standaloneJump,
        onJumpChange=bindAction(proc(v:var GalleryModel,e:Event)=v.standaloneJump=e.value))]
    if mobile:result[^1]=phonePagination(result[^1])
    for i in current.first..<current.finish:result.add(info("可见记录 " & $(i+1)))
    if mobile:result= @[nav.scrollable("分页与可见记录",result,500,key="p6-page-viewport")]
  of "data-table":
    let rows=assetRows(m.dataFilter)
    let request=choose(proc(v:var GalleryModel,e:Event)=
      if v.dataReject:return
      case e.dataGesture.get
      of DataGesture.check:
        let checked=e.value notin v.tableSelected
        let visible=sortedPage(AssetColumns,assetRows(v.dataFilter),v.tableSort,3,v.tablePage)
        for row in visible:
          if row.id==e.value and not row.disabled:
            v.tableSelected=replacePageSelection(assetRows(v.dataFilter),[row],v.tableSelected,checked)
      else:discard)
    proc onSort(proposal:TableSortChange) =
      let update=bindAction(proc(v:var GalleryModel,e:Event)=
        if not v.dataReject:
          v.tableSort=proposal.order
          v.tablePage=proposal.page)
      update(Event(kind:change))
    let pageCheck=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.dataReject:
        let input=assetRows(v.dataFilter)
        let visible=sortedPage(AssetColumns,input,v.tableSort,3,v.tablePage)
        v.tableSelected=replacePageSelection(input,visible,v.tableSelected,e.checked))
    result= @[reject,cmd("切换只看已完成","p6-report-filter",proc(v:var GalleryModel,e:Event)=
      v.dataFilter=not v.dataFilter
      let input=assetRows(v.dataFilter)
      v.tableSelected=acceptedSelection(input,v.tableSelected)
      v.tablePage=pageWindow(input.len,3,v.tablePage).page),
      dataTable("设计资产清单",AssetColumns,rows,m.tableSort,3,m.tablePage,m.tableSelected,request,onSort,
        page(proc(v:var GalleryModel,e:Event)=
          if not v.dataReject:v.tablePage=parseInt(e.value)),
        proc(on:bool)=pageCheck(Event(kind:change,checked:on)),key="p6-report",
        jumpDraft=m.tableJump,onJumpChange=bindAction(proc(v:var GalleryModel,e:Event)=v.tableJump=e.value)),
      info("跨页已选 " & $m.tableSelected.len & " 项")]
    if mobile:
      let report=result[2]
      var compact:seq[Node]
      for child in report.children:
        if child.key=="report-pages":compact.add(phonePagination(child))
        elif child.kind==NodeKind.row:compact.add(compactControls(child.children,2))
        else:compact.add(child)
      result[2]=core.ui(NodeKind.column,key=report.key,children=compact,
        styles=style({"gap":"8","width":"full"}))
      result= @[nav.scrollable("设计资产表与分页",result,500,key="p6-report-viewport")]
  of "tree":
    let request=choose(proc(v:var GalleryModel,e:Event)=
      if v.dataReject:return
      for node in v.treeNodes.mitems:
        if node.id==e.value:
          case e.dataGesture.get
          of DataGesture.select:v.treeId=e.value
          of DataGesture.expand:
            if node.load==TreeLoad.loaded:node.expanded=true
            elif node.load in {TreeLoad.unloaded,TreeLoad.failed} and v.treeSerial<high(uint64):
              inc v.treeSerial
              node.generation=v.treeSerial
              node.load=TreeLoad.loading
          of DataGesture.collapse:node.expanded=false
          else:discard
          break)
    let token=m.treeSerial
    result= @[reject,tree("项目文件树",m.treeNodes,m.treeId,request,key="p6-tree"),
      buttonRow(@[
        cmd("本地加载成功","p6-tree-complete",proc(v:var GalleryModel,e:Event)=v.finishLocalLoad("examples",token,true)),
        cmd("模拟加载失败","p6-tree-failure",proc(v:var GalleryModel,e:Event)=v.finishLocalLoad("examples",token,false))]),
      info("模型选中：" & m.treeId & "；展开 examples 后可模拟完成或失败，失败后重试展开。")]
    if mobile:result[2]=compactRow(result[2].children)
  of "virtual-list":
    let select=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.dataReject:v.virtualId=e.value)
    proc build(i:int):Node =
      let key=recordKeys[i]
      core.ui(NodeKind.button,key="record-action",text=(if key==m.virtualId:"已选 · " else:"") &
        "样例记录 " & $(i+1),styles=style({"width":"full","height":"34"}),
        onClick=proc(e:Event)=select(Event(kind:click,value:key)))
    result= @[reject,buttonRow(@[
      cmd("跳到开头","p6-virtual-first",proc(v:var GalleryModel,e:Event)=
        if v.virtualSerial<high(uint64):inc v.virtualSerial;v.virtualLast=false),
      cmd("跳到末尾","p6-virtual-last",proc(v:var GalleryModel,e:Event)=
        if v.virtualSerial<high(uint64):inc v.virtualSerial;v.virtualLast=true)]),
      virtualRows("虚拟列表 · 10000 项","p6-virtual",recordKeys,build,m.virtualSerial,m.virtualLast),
      info("10,000 个真实 ID；滚动仅构建附近行。当前选择：" & m.virtualId)]
    if mobile:result[1]=compactRow(result[1].children)
  else:discard
