when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P6 requires Windows and leafProtocolProbes".}
import std/[options,strutils,tables,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend]
import leaf/ui/gallery_data
import ../fixture_app
import ../../examples/component_gallery/[main,model,catalog]

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountApp(a:Application,width=850.0,height=720.0):Fixture =
  let activity=newUiScopeActivity()
  let rt=newRuntime(guardUiApplication(a,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(a.title,DipSize(width:width,height:height),theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  discard ShowWindow(h.windowHandle,SW_SHOW)
  w.safeListTurn()
  (h,w,s,rt)

proc mountPage(id:string,dark=false):Fixture =
  var m=initialModel().selectDemo(id)
  m.dark=dark
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  mountApp(galleryApplication(m))

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveOverlays,d.livePopovers,d.liveSelects)==(0,0,0,0,0)
proc id(f:Fixture,key:string):NodeHandle=f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND=f.w.nativeWindowForTest(f.id(key))
proc pumpPostedKey(f:Fixture,w:HWND,key:WPARAM) =
  require PostMessageW(w,WM_KEYDOWN,key,0)!=0
  # Native setup can enqueue more than a single bounded Host pump batch.
  var sent:MSG
  for batch in 0..<12:
    discard f.h.pumpQueued()
    if PeekMessageW(addr sent,w,WM_KEYDOWN,WM_KEYDOWN,0)==0:return
  require false # The test must reach actual dispatch, not mistake a queued key for input.

proc turns(f:Fixture) =
  for i in 0..2:f.w.safeListTurn()
proc click(w:HWND) =
  require w!=nil
  discard SendMessageW(w,BM_CLICK,0,0)
proc key(w:HWND,v:WPARAM) =
  require w!=nil
  discard SendMessageW(w,WM_KEYDOWN,v,0)
proc edit(w:HWND,text:string) =
  let wide=newWideCString(text)
  discard SendMessageW(w,EM_SETSEL,0,-1)
  discard SendMessageW(w,0xc2,1,cast[LPARAM](unsafeAddr wide[0]))

proc className(window:HWND):string =
  let w=newWideCString(64)
  require GetClassNameW(window,cast[WidePtr](unsafeAddr w[0]),64)>0
  $w

type
  Lvi {.importc:"LVITEMW",header:"<commctrl.h>",bycopy.}=object
    state,stateMask:UINT
  Lvn {.importc:"NMLISTVIEW",header:"<commctrl.h>",bycopy.}=object
    hdr: Notify
    iSubItem:int32
  Notify {.importc:"NMHDR",header:"<commctrl.h>",bycopy.}=object
    hwndFrom:HWND
    idFrom:UINT_PTR
    code:UINT

proc itemCheck(w:HWND,index:int,on:bool) =
  var i=Lvi(stateMask:0xf000,state:(if on:0x2000'u32 else:0x1000'u32))
  discard SendMessageW(w,0x102b,WPARAM(index),cast[LPARAM](addr i))
proc itemState(w:HWND,index:int,mask:LPARAM):int = int(SendMessageW(w,0x102c,WPARAM(index),mask))
proc requestListSelection(w:HWND,index:int) =
  # The stock SelectionItem proxy moves the caret, clears all, then selects.
  var i=Lvi(stateMask:1,state:1)
  discard SendMessageW(w,0x102b,WPARAM(index),cast[LPARAM](addr i))
  i.stateMask=2
  i.state=0
  discard SendMessageW(w,0x102b,cast[WPARAM](-1),cast[LPARAM](addr i))
  i.state=2
  discard SendMessageW(w,0x102b,WPARAM(index),cast[LPARAM](addr i))
proc usableBox(w:HWND):bool =
  var r:RECT
  IsWindowVisible(w)!=0 and GetClientRect(w,addr r)!=0 and r.right>0 and r.bottom>0
proc contents(w:HWND):string =
  let b=newWideCString(96)
  discard GetWindowTextW(w,cast[WidePtr](unsafeAddr b[0]),96)
  $b

proc UpdateWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc count(w:HWND):int = int(SendMessageW(w,0x1004,0,0))

proc colClick(w:HWND,col:int32) =
  var n=Lvn(hdr:Notify(hwndFrom:w,idFrom:UINT_PTR(GetDlgCtrlID(w)),code:cast[UINT](-108'i32)),iSubItem:col)
  discard SendMessageW(GetParent(w),0x4e,WPARAM(n.hdr.idFrom),cast[LPARAM](addr n))

suite "P6 Windows native data routes":
  test "List uses stock row identity, keyboard and refuses disabled/model-rejected selection":
    let f=mountPage("list")
    try:
      let w=f.hwnd("items")
      require w.className=="SysListView32" and w.count==42
      check w.usableBox and GetParent(w).usableBox
      discard SetFocus(w)
      w.key(36); f.turns()
      check w.itemState(0,2)==2
      w.key(40); f.turns()
      check w.itemState(1,2)==2
      w.key(40); f.turns()
      check w.itemState(2,2)==0 and w.itemState(3,2)==2
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:true))
      w.key(35);f.turns()
      check w.itemState(3,2)==2 and GetFocus()==w
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:false))
      w.key(36); f.turns()
      require w.itemState(0,2)==2
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:true))
      w.requestListSelection(1)
      for i in 0..2:discard f.h.pumpQueued()
      f.turns()
      check f.s.acceptedEntity(f.id("items")).props.standardUi.get.data.get.selected== @["draft-1"]
      check w.itemState(0,2)==2 and w.itemState(1,2)==0
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:false))
      w.requestListSelection(2) # A disabled target must not unselect the accepted row either.
      for i in 0..2:discard f.h.pumpQueued()
      f.turns()
      check f.s.acceptedEntity(f.id("items")).props.standardUi.get.data.get.selected== @["draft-1"]
      check w.itemState(0,2)==2 and w.itemState(2,2)==0
      w.requestListSelection(1)
      w.requestListSelection(1)
      w.requestListSelection(3)
      for i in 0..2:discard f.h.pumpQueued()
      f.turns()
      check f.s.acceptedEntity(f.id("items")).props.standardUi.get.data.get.selected == @["draft-4"]
      check w.itemState(3,2)==2 and w.itemState(1,2)==0
      f.hwnd("p6-list-size").click(); f.turns()
      check w.count==0
      f.hwnd("p6-list-size").click();f.turns()
      check w.count==1 and IsWindow(w)!=0
      w.requestListSelection(0)
      discard f.rt.dispatch("next",Event(kind:click))
      require IsWindow(w)==0
      for i in 0..2:discard f.h.pumpQueued()
      f.turns()
      check IsWindow(w)==0 and not f.s.faulted
    finally:f.close()

  test "Pagination uses actual three-state buttons and Enter on a native EDIT":
    let f=mountPage("pagination")
    try:
      f.hwnd("p6-pages-last").click();f.turns()
      check SendMessageW(f.hwnd("p6-pages-p-7"),BM_GETCHECK,0,0)==1
      let jump=f.hwnd("p6-pages-jump")
      require jump.className=="Edit" or jump.className=="EDIT"
      discard SetFocus(jump)
      require GetFocus()==jump and IsWindowEnabled(jump)!=0 and
        (GetWindowLongW(jump,GWL_STYLE) and 0x800)==0
      discard SendMessageW(jump,WM_CHAR,ord('2'),0) # USER32 EDIT applies the character.
      require jump.contents=="2"
      f.turns()
      check jump.contents=="2" and GetFocus()==jump
      f.pumpPostedKey(jump,13)
      f.turns()
      check SendMessageW(f.hwnd("p6-pages-p-1"),BM_GETCHECK,0,0)==1
      f.hwnd("p6-page-shrink").click();f.turns()
      check IsWindowEnabled(f.hwnd("p6-pages-next"))==0 and IsWindowEnabled(jump)==0
    finally:f.close()

  test "Report navigation shows the first rows and sets native colors at initial install":
    var colors:array[2,tuple[background,textBackground,text:LRESULT]]
    for i,dark in [false,true]:
      let f=mountPage("settings",dark)
      try:
        # Mount a new report in the already visible Gallery, like the real route.
        f.hwnd("next").click();f.turns()
        let w=f.hwnd("rows")
        require w.count==3 and w.usableBox
        discard UpdateWindow(w)
        check SendMessageW(w,0x1027,0,0)==0 # LVM_GETTOPINDEX, not just item storage.
        var first:RECT # LVIR_BOUNDS
        require SendMessageW(w,0x100e,0,cast[LPARAM](addr first))!=0
        check first.top>=0 and first.bottom>first.top
        colors[i]=(SendMessageW(w,0x1000,0,0),SendMessageW(w,0x1025,0,0),SendMessageW(w,0x1023,0,0))
        check colors[i].background==colors[i].textBackground
      finally:f.close()
    check colors[0].background!=colors[1].background and colors[1].background!=0xffffff
    check colors[0].text!=colors[1].text and colors[1].text!=colors[1].background

  test "Report uses native columns, check images, mixed scope and global sorting at 3/3/1":
    let f=mountPage("data-table")
    try:
      let w=f.hwnd("rows")
      let header=cast[HWND](SendMessageW(w,0x101f,0,0))
      require w.className=="SysListView32" and header.className=="SysHeader32"
      check SendMessageW(header,0x1200,0,0)==3
      check w.count==3 and w.itemState(0,0xf000)==0x2000
      let all=f.hwnd("check-page")
      check SendMessageW(all,BM_GETCHECK,0,0)==2
      all.click();f.turns()
      check w.itemState(1,0xf000)==0x2000
      f.hwnd("report-pages-next").click();f.turns()
      check w.count==3 and w.itemState(2,0xf000)==0
      w.itemCheck(2,true);f.turns() # disabled Row does not adopt stock state images
      check w.itemState(2,0xf000)==0
      discard SetFocus(w)
      w.key(36);w.key(32);f.turns()
      check w.itemState(0,0xf000)==0x2000
      f.hwnd("report-pages-next").click();f.turns()
      check w.count==1
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:true))
      w.colClick(1);f.turns()
      f.hwnd("sort-size").click();f.turns()
      check w.count==1 and SendMessageW(f.hwnd("report-pages-p-2"),BM_GETCHECK,0,0)==1
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:false))
      w.colClick(1);f.turns()
      check w.count==3 and SendMessageW(f.hwnd("report-pages-p-0"),BM_GETCHECK,0,0)==1
      f.hwnd("report-pages-last").click();f.turns()
      check w.count==1
      f.hwnd("sort-size").click();f.turns()
      check w.count==3 and SendMessageW(f.hwnd("report-pages-p-0"),BM_GETCHECK,0,0)==1
      let bySize=normalizeProps(f.rt.find("rows").node).standardUi.get.data.get
      check bySize.sort==SortOrder(column:"size",descending:true)
      check bySize.rows[0].id=="cover"
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:true))
      let before=w.itemState(0,0xf000)
      w.itemCheck(0,before!=0x2000);f.turns()
      check w.itemState(0,0xf000)==before
    finally:f.close()

  test "Tree is a stock hierarchy, with keyboard and rejected expansion; local retries add real children":
    let f=mountPage("tree")
    try:
      let w=f.hwnd("items")
      require w.className=="SysTreeView32"
      check SendMessageW(w,0x1105,0,0)==6
      check w.usableBox and GetParent(w).usableBox
      let root=SendMessageW(w,0x110a,0,0) # TVGN_ROOT
      require root!=0
      let branch=SendMessageW(w,0x110a,4,root) # TVGN_CHILD
      require branch!=0 and SendMessageW(w,0x110a,3,branch)==root
      discard SetFocus(w)
      w.key(36);w.key(39);f.turns()
      check SendMessageW(w,0x110a,9,0)==branch
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:true))
      w.key(37);f.turns()
      check (SendMessageW(w,0x1127,WPARAM(branch),0x20) and 0x20)!=0 # TVM_GETITEMSTATE
      discard f.rt.dispatch("p6-reject",Event(kind:change,checked:false))
      w.key(37);f.turns()
      check (SendMessageW(w,0x1127,WPARAM(branch),0x20) and 0x20)==0
      w.key(35);f.turns() # disabled tail skipped
      w.key(39);f.turns() # request examples
      proc loadState():TreeLoad =
        for e in normalizeProps(f.rt.find("items").node).standardUi.get.data.get.tree:
          if e.id=="examples":return e.load
        fail("examples tree item missing")
      check loadState()==TreeLoad.loading
      f.hwnd("p6-tree-failure").click();f.turns()
      check loadState()==TreeLoad.failed
      discard SetFocus(w) # After clicking an external button, return to the tree.
      require GetFocus()==w
      w.key(39);f.turns()
      check loadState()==TreeLoad.loading
      discard f.rt.dispatch("p6-tree-complete",Event(kind:click));f.turns()
      check loadState()==TreeLoad.loaded
      check SendMessageW(w,0x1105,0,0)==7
      check GetFocus()==w
    finally:f.close()

  test "Tree preserves HWND and restores the closest visible ancestor when its accepted child disappears":
    var records= @[TreeEntry(id:"root",label:"父级",load:TreeLoad.loaded,expanded:true),
      TreeEntry(id:"a",parent:"root",label:"甲"),TreeEntry(id:"b",parent:"root",label:"乙")]
    var selected="a"
    var requests:seq[string]
    let onTree:DataRequest=proc(action:DataGesture,id:string)=
      if action==DataGesture.select:
        selected=id
        requests.add(id)
    let app=fixtureApplication(proc():Node=tree("树",records,selected,onTree),"P6 reorder",600,360)
      .withNativeTheme(galleryLight)
    let f=mountApp(app)
    try:
      let w=f.hwnd("items")
      discard SetFocus(w)
      swap(records[1],records[2])
      discard f.rt.refresh();f.turns()
      let root=SendMessageW(w,0x110a,0,0)
      let last=SendMessageW(w,0x110a,1,SendMessageW(w,0x110a,4,root))
      check last!=0 and SendMessageW(w,0x110a,9,0)==last
      records.delete(2)
      discard f.rt.refresh();f.turns()
      check f.hwnd("items")==w and GetFocus()==w
      check SendMessageW(w,0x110a,9,0)==0 and requests.len==0
      w.key(39);f.turns()
      check requests== @["b"]
    finally:f.close()

  test "VirtualList consumes real end/first intents, binds a tail row and bounds HWNDs":
    let f=mountPage("virtual-list")
    try:
      let viewport=f.hwnd("p6-virtual")
      require viewport!=nil
      f.hwnd("p6-virtual-last").click();f.turns()
      var tail:MountedEntity
      for e in f.s.acceptedEntities.values:
        if e.row.isSome and e.row.get.itemIndex==9999:tail=e
      require tail.handle!=NoHandle and tail.row.get.itemKey=="record-10000"
      let endRow=f.w.rowWindowForTest(tail.handle)
      require endRow!=nil and IsWindow(endRow)!=0
      let d=f.w.diagnostics
      check d.liveRows<=16 and d.liveWindows<100
      endRow.click();f.turns()
      check f.rt.find("p6-virtual").children[^1].node.text.contains("已选")
      discard SendMessageW(viewport,WM_KEYDOWN,0x24,0) # Home
      f.turns()
      check f.rt.find("p6-virtual").children[0].listIndex==0
      check f.w.diagnostics.liveRows<=16
      f.hwnd("p6-virtual-last").click();f.turns()
      check f.rt.find("p6-virtual").children[^1].node.text.contains("已选")
    finally:f.close()
