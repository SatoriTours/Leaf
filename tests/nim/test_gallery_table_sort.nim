import std/[options,sequtils,unittest]
import leaf/[core,styles]
import leaf/ui/gallery_data

type
  Proposal = tuple[order:SortOrder,page:int]
  Caller = ref object
    order:SortOrder
    page:int
    rows:seq[DataRow]
    columns:seq[DataColumn]
    selected:seq[string]
    reject:bool
    received:seq[Proposal]
    pageRequests:int
    rowRequests:seq[string]

proc caller():Caller =
  Caller(page:2,selected: @["b","g"],columns: @[
    DataColumn(id:"n",label:"数量",numeric:true,sortable:true),
    DataColumn(id:"name",label:"名称",sortable:true),
    DataColumn(id:"status",label:"状态")],rows: @[
    DataRow(id:"a",cells: @["30","乙","正常"]),
    DataRow(id:"b",cells: @["20","丙","正常"]),
    DataRow(id:"c",cells: @["40","庚","正常"]),
    DataRow(id:"d",cells: @["60","己","正常"]),
    DataRow(id:"e",cells: @["50","丁","禁用"],disabled:true),
    DataRow(id:"f",cells: @["70","戊","正常"]),
    DataRow(id:"g",cells: @["10","甲","正常"])])

proc build(m:Caller):Node =
  proc row(action:DataGesture,id:string) =
    if action==DataGesture.check:m.rowRequests.add(id)
    else:check action!=DataGesture.sort # Row callbacks must never receive a sort.
  proc sort(proposal:TableSortChange) =
    m.received.add((proposal.order,proposal.page))
    if not m.reject:(m.order,m.page)=(proposal.order,proposal.page)
  proc page(target:int) =
    inc m.pageRequests
    if not m.reject:m.page=target
  proc all(value:bool) =
    if not m.reject:m.selected=replacePageSelection(m.rows,sortedPage(m.columns,m.rows,m.order,3,m.page),m.selected,value)
  dataTable("独立资产表",m.columns,m.rows,m.order,3,m.page,m.selected,row,sort,page,all)

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let match=child.find(key)
    if match!=nil:return match

proc activate(n:Node,key:string) = n.find(key).handler(click)(Event(kind:click))
proc report(n:Node):GalleryData = normalizeProps(n.find("rows")).standardUi.get.data.get
proc notice(n:Node,id:string,action=DataGesture.sort) =
  n.find("rows").handler(change)(Event(kind:change,dataGesture:some(action),value:id))
proc ids(n:Node):seq[string] = n.report.rows.mapIt(it.id)

suite "Public report atomic sort request":
  test "native header and Tab-accessible button propose the same first page and global order":
    for header in [false,true]:
      let m=caller()
      let old=m.build()
      check old.ids== @["g"]
      if header:old.notice("n")
      else:old.activate("sort-n")
      check m.received== @[(SortOrder(column:"n"),0)]
      check m.pageRequests==0 and m.page==0
      let accepted=m.build()
      check accepted.ids== @["g","b","a"]
      check accepted.report.selected== @["g","b"]
      check m.selected== @["b","g"]

  test "refusal changes neither sort nor page nor selection; independent page request still works":
    let m=caller()
    let old=m.build()
    m.reject=true
    old.notice("n")
    old.activate("sort-n")
    check m.received== @[(SortOrder(column:"n"),0),(SortOrder(column:"n"),0)]
    check m.page==2 and m.order==SortOrder() and m.selected== @["b","g"]
    check m.build().ids== @["g"]
    check m.pageRequests==0
    m.reject=false
    old.activate("report-pages-prev")
    check m.page==1 and m.pageRequests==1
    check m.build().ids== @["d","e","f"]

  test "accepted order controls consecutive direction and invalid columns never propose":
    let m=caller()
    m.build().notice("n")
    m.build().activate("sort-n")
    check m.received== @[(SortOrder(column:"n"),0),(SortOrder(column:"n",descending:true),0)]
    check m.build().ids== @["f","d","e"]
    m.build().notice("name")
    check m.received[^1]==(SortOrder(column:"name"),0)
    m.build().notice("missing")
    m.build().notice("status")
    check m.received.len==3
    check m.build().find("sort-status")==nil

    # A fresh render uses the current columns, not the old availability.
    m.columns[0].sortable=false
    m.build().notice("n")
    check m.build().find("sort-n")==nil and m.received.len==3
    for row in m.rows.mitems:row.cells.delete(1)
    m.columns.delete(1)
    expect UiError:discard m.build() # The caller must clear a removed accepted column.
    m.order=SortOrder()
    m.build().notice("name")
    check m.received.len==3 and m.build().report.sort==SortOrder()

  test "sort preserves cross-page selection and selection gestures ignore disabled rows":
    let m=caller()
    m.build().notice("n")
    let first=m.build()
    let all=first.find("check-page")
    check normalizeProps(all).control.checkState.get==CheckState.mixed
    all.handler(change)(Event(kind:change))
    check m.selected== @["a","b","g"]
    m.build().activate("report-pages-next")
    let second=m.build()
    check second.ids== @["c","e","d"]
    second.notice("e",DataGesture.check)
    second.notice("a",DataGesture.check)
    second.notice("d",DataGesture.check)
    check m.rowRequests== @["d"]
    second.find("check-page").handler(change)(Event(kind:change))
    check m.selected== @["a","b","c","d","g"]
    m.build().activate("sort-n")
    check m.page==0 and m.selected== @["a","b","c","d","g"]

  test "empty data still proposes valid order, but cannot request page selection or navigation":
    let m=caller()
    m.rows= @[]
    m.selected= @[]
    m.page=0
    let empty=m.build()
    check empty.ids.len==0 and empty.find("check-page").disabled
    check empty.find("check-page").handler(change)==nil
    empty.notice("n")
    check m.received== @[(SortOrder(column:"n"),0)]
    empty.activate("report-pages-next")
    check m.pageRequests==0 and m.selected.len==0
