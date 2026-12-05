import std/unittest
import leaf/gallery_data_protocol

suite "Gallery data contracts":
  test "bounded pagination handles empty, dynamic shrink and last partial page":
    check pageWindow(0,3,4)==(0,0,0,0)
    check pageWindow(7,3,0)==(0,3,0,3)
    check pageWindow(7,3,1)==(1,3,3,6)
    check pageWindow(7,3,99)==(2,3,6,7)
    check pageWindow(2,3,2)==(0,1,0,2)
    expect ValueError:discard pageWindow(high(int),3,0)
    expect ValueError:discard pageWindow(30,0,0)

  test "numeric sort is global, stable, and empties sort last in both directions":
    let cols=[DataColumn(id:"size",label:"体积",numeric:true)]
    let rows=[DataRow(id:"x",cells: @["10"]),DataRow(id:"m",cells: @[""]),
      DataRow(id:"a",cells: @["2"]),DataRow(id:"b",cells: @["2"])]
    let first=sortedPage(cols,rows,SortOrder(column:"size"),2,0)
    check first.len==2
    if first.len==2:check first[0].id=="a" and first[1].id=="b"
    let desc=sortedPage(cols,rows,SortOrder(column:"size",descending:true),2,1)
    check desc.len==2
    if desc.len==2:check desc[0].id=="b" and desc[1].id=="m"

  test "reject invalid identity, column, missing cell and overflow":
    let cols=[DataColumn(id:"size",label:"大小",numeric:true,sortable:true)]
    let row=DataRow(id:"a",cells: @["5"])
    expect ValueError:discard sortedPage(cols,[row,row],SortOrder(),3,0)
    expect ValueError:discard sortedPage(cols,[row],SortOrder(column:"missing"),3,0)
    expect ValueError:discard sortedPage(cols,[DataRow(id:"b")],SortOrder(),3,0)
    expect ValueError:
      discard sortedPage(cols,[DataRow(id:"o",cells: @["999999999999999999999"])],SortOrder(),3,0)

  test "selection skips disabled rows and normalizes filtered and deleted IDs":
    let a=DataRow(id:"a")
    let b=DataRow(id:"b",disabled:true)
    let c=DataRow(id:"c")
    let rows=[a,b,c]
    check currentPageCheck([a,b],["a"])==PageCheck.on
    check currentPageCheck([b],["b"])==PageCheck.off
    check currentPageCheck([a,c],["a"])==PageCheck.mixed
    check replacePageSelection(rows,[a,b],["c"],true)== @["a","c"]
    check replacePageSelection(rows,[a,b],["a","b","c","deleted"],false)== @["c"]
    check acceptedSelection([c],["a","c","c","deleted"])== @["c"]

  test "tree admits reordered parent records but rejects cycles, repeats and unloaded parent links":
    let child=TreeEntry(id:"child",parent:"root",label:"子项")
    let root=TreeEntry(id:"root",label:"上级",load:TreeLoad.loaded)
    validTree([child,root])
    check not canExpand([root],root)
    check canExpand([child,root],root)
    check not treeVisible([child,root],child)
    var open=root
    open.expanded=true
    check treeVisible([child,open],child)
    expect ValueError:validTree([open])
    expect ValueError:validTree([child,root,root])
    expect ValueError:validTree([child])
    expect ValueError:validTree([
      TreeEntry(id:"a",parent:"b",label:"A",load:TreeLoad.loaded),
      TreeEntry(id:"b",parent:"a",label:"B",load:TreeLoad.loaded)])
    expect ValueError:validTree([child,TreeEntry(id:"root",label:"上级",load:TreeLoad.unloaded)])
    var chain:seq[TreeEntry]
    for i in 0..MaxTreeLevel:
      chain.add(TreeEntry(id: $i,parent:(if i==0:"" else: $(i-1)),label:"节点",load:TreeLoad.loaded))
    expect ValueError:validTree(chain)
