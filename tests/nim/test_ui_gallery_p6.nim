import std/[options,strutils,unittest]
import leaf
import leaf/components
import leaf/[backend,host_protocol,styles]
import leaf/backends/win32/capabilities
import leaf/ui/gallery_data
import ../../examples/component_gallery/[main,model,catalog,data_examples]

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc verify(n:MountedNode,theme:NativeTheme) =
  let p=normalizeHostProps(n.node,nativeStrict)
  discard checkTypedCapabilities(n.id,n.node.kind,p.normalized,win32Capabilities(theme),strict,
    overlay=p.overlay,select=p.select,popover=p.popover)
  for child in n.children:verify(child,theme)

proc fire(r:Runtime,key:string,kind=click,value="",checked=false) =
  discard r.dispatch(key,Event(kind:kind,value:value,checked:checked))
proc gesture(r:Runtime,key,id:string,action:DataGesture) =
  discard r.dispatch(key,Event(kind:change,value:id,dataGesture:some(action)))
proc data(r:Runtime,key:string):GalleryData =
  normalizeProps(r.find(key).node).standardUi.get.data.get
proc checked(r:Runtime,key:string):CheckState = normalizeProps(r.find(key).node).control.checkState.get

suite "P6 public and production gallery consumers":
  test "strict typed data roles, including virtual source on the production runtime":
    for id in ["list","pagination","data-table","tree","virtual-list"]:
      let r=demo(id)
      try:
        r.find("gallery-root").verify(galleryLight)
        r.fire("window-theme")
        r.find("gallery-root").verify(galleryDark)
        if id=="virtual-list":check r.find("p6-virtual").node.listSource.len==10000
      finally:r.closeRuntime()

  test "unsupported capability cannot degrade a native data view into a label":
    let n=gallery_data.list("数据",[DataRow(id:"id",cells: @["row"])],"",nil).children[0]
    let p=normalizeHostProps(n,hostCompatible)
    var caps=win32Capabilities(galleryLight)
    caps.controls.excl(cfGalleryData)
    expect UiError:discard checkTypedCapabilities("items",n.kind,p.normalized,caps,compatible)

  test "List rejects disabled or missing entries, controlled refusal and transitions long, empty, single":
    let r=demo("list")
    defer:r.closeRuntime()
    check r.data("items").rows.len==42
    r.gesture("items","draft-3",DataGesture.select)
    r.gesture("items","absent",DataGesture.activate)
    check r.data("items").selected.len==0
    r.gesture("items","draft-2",DataGesture.select)
    check r.data("items").selected== @["draft-2"]
    r.fire("p6-reject",change,checked=true)
    r.gesture("items","draft-1",DataGesture.select)
    check r.data("items").selected== @["draft-2"]
    r.fire("p6-list-size")
    check r.data("items").rows.len==0
    r.fire("p6-list-size")
    check r.data("items").rows.len==1
    let actionOnly=gallery_data.list("仅激活",[DataRow(id:"r",cells: @["行"])],"",nil,selectRows=false)
    check not normalizeProps(actionOnly.children[0]).standardUi.get.data.get.selectRows

  test "Pagination tail, rejected jumps, valid jump and shrink":
    let r=demo("pagination")
    defer:r.closeRuntime()
    r.fire("p6-pages-last")
    check r.checked("p6-pages-p-7")==CheckState.on
    r.fire("p6-pages-jump",change,value=" 2 ")
    check r.find("p6-pages-jump").node.text==" 2 "
    check r.checked("p6-pages-p-7")==CheckState.on
    r.fire("p6-pages-jump",submit,value="9999999999")
    check r.checked("p6-pages-p-7")==CheckState.on
    r.fire("p6-pages-jump",submit,value=" 2 ")
    check r.checked("p6-pages-p-1")==CheckState.on
    r.fire("p6-reject",change,checked=true)
    r.fire("p6-pages-first")
    check r.checked("p6-pages-p-1")==CheckState.on
    r.fire("p6-page-shrink")
    check r.checked("p6-pages-p-0")==CheckState.on
    check r.find("p6-pages-first").node.disabled and r.find("p6-pages-next").node.disabled

  test "Report spans 3-3-1; all is per page; global sort and filter reconcile stable ids":
    let r=demo("data-table")
    defer:r.closeRuntime()
    check r.data("rows").rows.len==3 and r.checked("check-page")==CheckState.mixed
    r.fire("check-page",change)
    check r.checked("check-page")==CheckState.on
    r.fire("report-pages-next")
    check r.data("rows").rows.len==3 and r.checked("check-page")==CheckState.off
    r.gesture("rows","draft",DataGesture.check)
    check r.data("rows").selected.len==0
    r.fire("check-page",change)
    check r.data("rows").selected== @["cover","icons"]
    r.fire("report-pages-next")
    check r.data("rows").rows.len==1 and r.data("rows").rows[0].id=="wireframe"
    r.gesture("rows","size",DataGesture.sort)
    check r.data("rows").rows[0].id=="tokens"
    check r.checked("report-pages-p-0")==CheckState.on
    r.fire("sort-size")
    check r.data("rows").rows[0].id=="cover"
    check r.data("rows").sort.descending
    r.fire("p6-report-filter")
    check r.data("rows").rows.len==3
    check r.data("rows").selected== @["icons","theme","tokens"]

  test "Tree keeps accepted hidden selection; lazy failures retry; removed/stale generation cannot revive":
    let r=demo("tree")
    defer:r.closeRuntime()
    r.gesture("items","colors",DataGesture.select)
    r.gesture("items","tokens",DataGesture.collapse)
    check r.data("items").selected== @["colors"]
    r.gesture("items","private",DataGesture.select)
    check r.data("items").selected== @["colors"]
    r.gesture("items","examples",DataGesture.expand)
    var data=r.data("items")
    check data.tree[4].load==TreeLoad.loading
    let old=data.tree[4].generation
    r.fire("p6-tree-failure")
    check r.data("items").tree[4].load==TreeLoad.failed
    r.gesture("items","examples",DataGesture.expand)
    data=r.data("items")
    check not acceptsTreeResult(data.tree,"examples",old)
    r.fire("p6-tree-complete")
    check r.data("items").tree[^1].id=="example-main"
    var model=initialModel()
    model.treeNodes.delete(4)
    model.finishLocalLoad("examples",old,true)
    check model.treeNodes.len==5

  test "10k raw RowBuilder stays cold until materialized, jumps and reuses only active rows":
    let r=demo("virtual-list")
    defer:r.closeRuntime()
    check r.find("p6-virtual").children.len==0
    discard r.materialize("p6-virtual",0,9)
    check r.find("p6-virtual").children.len<=13
    discard r.materialize("p6-virtual",9992,10000)
    let rows=r.find("p6-virtual").children
    check rows.len<=12 and rows[^1].listIndex==9999
    check rows[^1].node.text.contains("10000")
    r.fire("p6-virtual-last")
    check normalizeProps(r.find("p6-virtual").node).standardUi.get.dataJump==(1'u64,true)

  test "VirtualRows validates an ephemeral builder and empty sources never call it":
    var builds=0
    let build:RowBuilder=proc(i:int):Node =
      inc builds
      core.ui(NodeKind.text,text= $i)
    let empty=virtualRows("空列表","empty",@[],build)
    check empty.listSource.len==0 and builds==0
    expect UiError:discard virtualRows("同键","bad",@["x","x"],build)
    expect UiError:discard virtualRows("负行高","bad",@["x"],build,rowHeight= -1)
    let single=virtualRows("单条","single",@["x"],build)
    check single.listSource.buildRow(0).text=="0" and builds==1

  test "10k counted builder materializes only visible windows":
    var calls=0
    var ids=newSeq[string](10000)
    for i in 0..<ids.len:ids[i]="key-" & $i
    let list=virtualRows("计数列表","measured",ids,proc(i:int):Node =
      inc calls
      core.ui(NodeKind.text,text= $i))
    let rt=newRuntime(componentApplication(host(list),"P6 measurement"))
    defer:rt.closeRuntime()
    check calls==0
    discard rt.materialize("measured",0,9)
    let initial=calls
    check initial==11
    discard rt.materialize("measured",0,9)
    check calls==initial
    discard rt.materialize("measured",9992,10000)
    let tail=rt.find("measured").children
    check tail.len==10 and tail[^1].listIndex==9999
    check calls==21
    echo "P6 10000 records: headless builderCalls=",calls,", tail activeRows=",tail.len
