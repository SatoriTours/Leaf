when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P8c requires Windows and leafProtocolProbes".}
import std/[math,options,strutils,unittest,widestrs]
import leaf
import leaf/components
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/ui as standard
import leaf/ui/[gallery_workspace,gallery_visuals,gallery_documents]
import ../fixture_app
import leaf/backends/win32/[api,calls,host,backend,gallery_richedit]
import ../../examples/component_gallery/[main,model,catalog]

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountApp(a:Application,width=850.0,height=720.0,nativeCalls=systemWin32Calls()):Fixture =
  let activity=newUiScopeActivity()
  let rt=newRuntime(guardUiApplication(a,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(a.title,DipSize(width:width,height:height),theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h,nativeCalls)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  discard ShowWindow(h.windowHandle,SW_SHOW)
  w.safeListTurn()
  (h,w,s,rt)

proc mountPage(id:string):Fixture =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  mountApp(galleryApplication(m),1080,760)

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveOverlays,d.livePopovers,d.liveSelects)==(0,0,0,0,0)
proc id(f:Fixture,key:string):NodeHandle=f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND=f.w.nativeWindowForTest(f.id(key))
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




proc GetForegroundWindow():HWND {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetForegroundWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetCursorPos(x,y:int32):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc bounds(window:HWND):RECT =
  require window!=nil and GetWindowRect(window,addr result)!=0

proc center(window:HWND):POINT =
  let r=window.bounds
  POINT(x:(r.left+r.right) div 2,y:(r.top+r.bottom) div 2)

proc foreground(f:Fixture) =
  discard SetForegroundWindow(f.h.windowHandle)
  require GetForegroundWindow()==f.h.windowHandle

proc mouse(grip:HWND,message:UINT,screen:POINT) =
  var p=screen
  require ScreenToClient(grip,addr p)!=0
  require p.x in int32(low(int16))..int32(high(int16)) and p.y in int32(low(int16))..int32(high(int16))
  let packed=uint(cast[uint16](int16(p.x))) or (uint(cast[uint16](int16(p.y))) shl 16)
  discard SendMessageW(grip,message,if message==0x0202:0 else:1,LPARAM(packed))

proc nativeText(window:HWND):string =
  let buffer=newWideCString(256)
  discard GetWindowTextW(window,cast[WidePtr](unsafeAddr buffer[0]),256)
  $buffer

proc workspace(f:Fixture):WorkspaceMeta =
  normalizeProps(f.rt.find("workspace-board").node).standardUi.get.workspace.get

proc gridPoint(f:Fixture,row,col:int):POINT =
  let board=f.hwnd("workspace-board")
  var rect:RECT
  require GetClientRect(board,addr rect)!=0
  let scale=float64(GetDpiForWindow(board))/96
  let p=planWorkspace(f.workspace,float64(rect.right)/scale,float64(rect.bottom)/scale)
  let y=p.rows[row]
  let x=p.cols[col]
  result=POINT(x:int32(round(scale*(x.at+x.size/2))),y:int32(round(scale*(y.at+y.size/2))))
  require ClientToScreen(board,addr result)!=0

suite "P8c native workspace positions and editing state":
  test "Dock drag commits once, changes HWND geometry but does not reparent or recreate editing children":
    let f=mountPage("dock")
    defer:f.close()
    f.foreground()
    let note=f.hwnd("workspace-edit")
    let rich=f.hwnd("document")
    let noteParent=GetParent(note)
    let richParent=GetParent(rich)
    require note!=nil and rich!=nil and noteParent!=nil and richParent!=nil
    let oldNote=nativeText(note)
    discard SetFocus(note)
    note.edit("新草稿和选择")
    f.turns()
    discard SendMessageW(note,EM_SETSEL,1,3)
    require SendMessageW(note,0xc6,0,0)!=0 # EM_CANUNDO
    let original=richText(rich)
    discard SetFocus(rich)
    setRichSelection(rich,TextRange(first:0,last:0))
    let insert=newWideCString(" ")
    discard SendMessageW(rich,0xc2,1,cast[LPARAM](unsafeAddr insert[0]))
    f.turns()
    setRichSelection(rich,TextRange(first:1,last:3))
    f.turns()
    let selection=richSelection(rich)
    require SendMessageW(rich,0xc6,0,0)!=0
    let before=f.workspace
    let beforeRect=rich.bounds
    let source=f.hwnd("tab-source")
    let target=f.hwnd("panel-notes").center
    source.mouse(0x0201,source.center)
    require GetCapture()==source
    source.mouse(0x0200,target)
    check nativeText(f.hwnd("workspace-status")).startsWith("落点")
    check f.workspace==before and rich.bounds.left==beforeRect.left
    source.mouse(0x0202,target)
    source.mouse(0x0202,target)
    require GetCapture()!=source
    f.turns()
    check f.workspace.layout.dock.len==1
    check IsWindowVisible(note)==0 and IsWindowVisible(rich)!=0
    check rich.bounds.left<beforeRect.left
    check f.hwnd("document")==rich and GetParent(rich)==richParent
    check f.hwnd("workspace-edit")==note and GetParent(note)==noteParent

    discard SetFocus(rich)
    discard f.rt.dispatch("tab-notes",Event(kind:click))
    f.turns()
    check IsWindowVisible(rich)==0 and IsWindowVisible(note)!=0
    check GetFocus()==f.hwnd("tab-notes")
    check SendMessageW(note,EM_GETSEL,0,0)==0x00030001
    check nativeText(note)=="新草稿和选择"
    discard SendMessageW(note,0xc7,0,0)
    f.turns()
    check nativeText(note)==oldNote
    discard f.rt.dispatch("tab-source",Event(kind:click))
    f.turns()
    check IsWindowVisible(rich)!=0 and f.hwnd("document")==rich and GetParent(rich)==richParent
    check richSelection(rich)==selection
    discard SendMessageW(rich,0xc7,0,0)
    f.turns()
    check richText(rich)==original

  test "Divider keyboard, capture, Escape, live schema change and rejection settle without motion":
    let f=mountPage("dock")
    defer:f.close()
    f.foreground()
    let h=f.hwnd("divider-0")
    let edit=f.hwnd("workspace-edit")
    discard SetFocus(h)
    h.key(39)
    f.turns()
    check f.workspace.layout.dock[0].ratio==555
    discard SetFocus(edit)
    let accepted=f.workspace
    h.mouse(0x0201,h.center)
    require GetCapture()==h
    let p=f.hwnd("panel-source").center
    h.mouse(0x0200,p)
    h.key(27)
    check GetCapture()!=h and GetFocus()==edit and f.workspace==accepted
    h.mouse(0x0202,p);f.turns()
    check f.workspace==accepted
    h.mouse(0x0201,h.center)
    require GetCapture()==h
    let outside=f.hwnd("workspace-roundtrip")
    discard SetCapture(outside) # USER32 sends WM_CAPTURECHANGED to the old grip.
    check GetCapture()==outside
    discard ReleaseCapture()
    h.mouse(0x0202,p);f.turns()
    check f.workspace==accepted
    h.mouse(0x0201,h.center)
    require GetCapture()==h
    discard f.rt.dispatch("workspace-lock",Event(kind:change,checked:true))
    check GetCapture()!=h
    h.mouse(0x0202,p);f.turns()
    check f.workspace.layout==accepted.layout
    discard f.rt.dispatch("workspace-lock",Event(kind:change,checked:false))
    discard f.rt.dispatch("workspace-reject",Event(kind:change,checked:true))
    discard SetFocus(edit)
    let box=edit.bounds
    h.mouse(0x0201,h.center)
    h.mouse(0x0200,p)
    h.mouse(0x0202,p);f.turns()
    check f.workspace.layout==accepted.layout and edit.bounds.left==box.left
    check GetFocus()==edit
    discard f.rt.dispatch("workspace-reject",Event(kind:change,checked:false))
    h.mouse(0x0201,h.center)
    require GetCapture()==h
    discard ShowWindow(f.h.windowHandle,SW_HIDE)
    f.turns()
    check GetCapture()!=h and f.workspace.layout==accepted.layout

  test "Grid moves only at valid release and a separate grip grows the actual row span":
    let f=mountPage("grid-layout")
    defer:f.close()
    f.foreground()
    let edit=f.hwnd("workspace-edit")
    let source=f.hwnd("tab-notes")
    let grip=f.hwnd("stretch-notes")
    let panel=f.hwnd("panel-notes")
    let hBefore=panel.bounds.bottom-panel.bounds.top
    let schema=f.workspace
    let conflict=f.gridPoint(0,1)
    source.mouse(0x0201,source.center)
    require GetCapture()==source
    source.mouse(0x0200,conflict)
    check nativeText(f.hwnd("workspace-status")).contains("不能")
    source.mouse(0x0202,conflict);f.turns()
    check f.workspace==schema
    let resize=f.gridPoint(1,0)
    grip.mouse(0x0201,grip.center)
    require GetCapture()==grip
    grip.mouse(0x0200,resize)
    check nativeText(f.hwnd("workspace-status")).contains("2 行")
    grip.mouse(0x0202,resize);f.turns()
    check f.workspace.layout.cells[0].rowSpan==2
    check panel.bounds.bottom-panel.bounds.top>hBefore
    let shrink=f.gridPoint(0,0)
    grip.mouse(0x0201,grip.center)
    grip.mouse(0x0202,shrink);f.turns()
    check f.workspace.layout.cells[0].rowSpan==1
    let dest=f.gridPoint(0,2)
    source.mouse(0x0201,source.center)
    require GetCapture()==source
    source.mouse(0x0202,dest);f.turns()
    check f.workspace.layout.cells[0].col==2
    check f.hwnd("workspace-edit")==edit and GetParent(edit)==panel
    check GetCapture()==nil
    discard SetFocus(source)
    source.key(39) # Outside the last track: no effect.
    f.turns()
    check f.workspace.layout.cells[0].col==2
    source.key(37) # Occupied by Source: leave native position and content intact.
    f.turns()
    check f.workspace.layout.cells[0].col==2
    discard SetFocus(edit)
    let before=edit.bounds
    discard SendMessageW(edit,EM_SETSEL,1,1)
    edit.key(39)
    f.turns()
    check SendMessageW(edit,EM_GETSEL,0,0)==0x00020002 and edit.bounds==before

  test "preview failure unwinds capture without committing or closing the edit window":
    var failAt:HWND
    var failures=0
    var forceDpi=false
    var boardWindow:HWND
    var native=systemWin32Calls()
    let dpi=native.dpi
    native.dpi=proc(w:HWND):UINT =
      let actual=dpi(w)
      if w==boardWindow and forceDpi:actual+24 else:actual
    let send=native.send
    native.send=proc(w:HWND,msg:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
      if w==failAt and msg==WM_SETTEXT and failures==0:
        inc failures
        return 0
      send(w,msg,wp,lp)
    var m=initialModel().selectDemo("dock")
    for entry in componentCatalog:
      if entry.id=="dock":m.category=entry.category
    let f=mountApp(galleryApplication(m),1080,760,native)
    defer:f.close()
    f.foreground()
    let board=f.workspace
    boardWindow=f.hwnd("workspace-board")
    let probeGrip=f.hwnd("tab-source")
    let target=f.hwnd("panel-notes").center
    probeGrip.mouse(0x0201,probeGrip.center)
    require GetCapture()==probeGrip
    forceDpi=true
    probeGrip.mouse(0x0202,target)
    forceDpi=false
    f.turns()
    check GetCapture()!=probeGrip and f.workspace==board
    failAt=f.hwnd("workspace-status")
    let h=f.hwnd("tab-source")
    let edit=f.hwnd("workspace-edit")
    h.mouse(0x0201,h.center)
    require GetCapture()==h
    h.mouse(0x0200,f.hwnd("panel-notes").center)
    check failures==1 and GetCapture()!=h and IsWindow(edit)!=0
    try:
      f.w.safeListTurn()
      check false
    except UiError as error:
      check error.msg.startsWith("WM_SETTEXT workspace preview")
    check f.workspace==board

  test "An inactive Dock tab hides, but does not unmount, nested Carousel and releases its native alarm":
    var layout=WorkspaceLayout(dock: @[DockNode(tabs: @["album","other"],active:"album")])
    var playing=false
    var ticks=0
    let request:CarouselRequest=proc(intent:CarouselIntent) =
      if intent.action==CarouselAction.tick:inc ticks
    let build:FixtureBuild=proc():Node =
      let rotator=carousel("画片",[
        CarouselSlide(id:"a",label:"甲",content:standard.input("持久草稿",key="retained-slide")),
        CarouselSlide(id:"b",label:"乙",content:standard.fieldDescription("乙"))],
        "a",request,playing=playing,loop=true,interval=10_000,key="nested-album")
      let board=dock("停靠",[
        WorkspacePanel(id:"album",label:"画片",content:rotator),
        WorkspacePanel(id:"other",label:"说明",content:standard.fieldDescription("切换目标"))],
        layout,proc(p:WorkspaceChange)=layout=p.layout,key="workspace-board",height=330)
      core.ui(NodeKind.column,key="root",children= @[standard.button("工作区外",key="outside"),board])
    let f=mountApp(fixtureApplication(build,"Hidden workspace clock").withNativeTheme(galleryLight))
    var cursor:POINT
    let keep=GetCursorPos(addr cursor)!=0
    defer:
      f.close()
      if keep:discard SetCursorPos(cursor.x,cursor.y)
    f.foreground()
    let p=f.hwnd("outside").center
    require SetCursorPos(p.x,p.y)!=0
    discard SetFocus(f.hwnd("outside"))
    playing=true
    discard f.rt.refresh()
    f.turns()
    let handle=f.id("nested-album")
    let native=f.hwnd("nested-album")
    let child=f.hwnd("retained-slide")
    let alarm=f.w.carouselHostForTest(handle)
    require alarm!=nil and f.w.carouselTimerForTest(handle).timer!=0
    f.hwnd("tab-other").click()
    f.turns()
    check layout.dock[0].active=="other"
    discard f.rt.refresh() # This plain closure-backed fixture owns no managed State.
    f.turns()
    check IsWindowVisible(native)==0 and IsWindow(child)!=0
    check IsWindow(alarm)==0 and f.w.carouselTimerForTest(handle).timer==0
    f.hwnd("tab-album").click()
    f.turns()
    check layout.dock[0].active=="album"
    discard f.rt.refresh()
    f.turns()
    check IsWindowVisible(native)!=0 and f.hwnd("retained-slide")==child
    check f.w.carouselTimerForTest(handle).timer!=0 and ticks==0

type
  DeliveryModel=tuple[active,clean:State[string]]
  DeliveryFact=proc(key:string,e:Event) {.closure.}
  DeliveryOptions=tuple[refuse:bool,fact:DeliveryFact]

let DeliveryFixture=defineComponent[DeliveryOptions,DeliveryModel]("WorkspaceNativeDelivery",
  proc(ctx:MountContext,p:DeliveryOptions):DeliveryModel =
    (ctx.state("left"),ctx.state("原草稿")),
  proc(ctx:ComponentContext,p:DeliveryOptions,state:DeliveryModel):UiDescription =
    let layout=WorkspaceLayout(dock: @[DockNode(tabs: @["left","right"],active:ctx.value(state.active))])
    let request:WorkspaceRequest=proc(proposal:WorkspaceChange) =
      if not p.refuse:discard state.active.update(proc(_:string):string=proposal.layout.dock[0].active)
    proc receive(key:string):Callback =
      result=proc(e:Event)=p.fact(key,e)
    let clean:Callback=proc(e:Event)=
      p.fact("clean",e)
      discard state.clean.update(proc(_:string):string=e.value)
    let left=core.ui(NodeKind.column,key="contents",styles=style({"align":"stretch","gap":"6"}),children= @[
      standard.button("业务按钮",receive("old"),key="old"),
      standard.checkbox("普通选框",false,key="old-check",onChange=receive("check")),
      standard.input(ctx.value(state.clean),key="clean",onChange=clean),
      standard.input("已接受内容",key="dirty",onChange=receive("dirty")),
      editor("工作区编辑器","已接受富文本",proc(edit:EditorChange) =
        p.fact("rich",Event(kind:change,value:edit.text)),key="dirty-rich",height=90)])
    host(core.ui(NodeKind.column,key="frame",children= @[
      standard.button("外部业务按钮",receive("outside"),key="outside"),
      dock("工作区",[
        WorkspacePanel(id:"left",label:"左",content:left),
        WorkspacePanel(id:"right",label:"右",content:standard.fieldDescription("二"))],
        layout,request,key="workspace-board",height=380)])))

proc delivery(refuse:bool,fact:DeliveryFact):Application =
  componentApplication(component(DeliveryFixture,(refuse,fact)),"Workspace native delivery").withNativeTheme(galleryLight)

suite "P8c native workspace business gate":
  test "Native tab and old BM_CLICK batch deliver only when the old panel remains accepted-visible":
    for refuse in [false,true]:
      var old,boxes,outside:int
      let f=mountApp(delivery(refuse,proc(key:string,e:Event)=
        case key
        of "old":inc old
        of "check":inc boxes
        of "outside":inc outside
        else:discard))
      defer:f.close()
      f.foreground()
      let oldWindow=f.hwnd("old")
      let checkWindow=f.hwnd("old-check")
      let parent=GetParent(oldWindow)
      f.hwnd("tab-right").click()
      oldWindow.click()
      checkWindow.click()
      f.hwnd("outside").click()
      check f.s.queuedEvents()==4
      f.s.drainEvents()
      check (old,boxes,outside)==(ord(refuse),ord(refuse),1)
      if not refuse:
        check IsWindowVisible(oldWindow)==0 and IsWindow(oldWindow)!=0
        oldWindow.click()
        checkWindow.click()
        # Invoke the direct HWND notification route too, not only BM_CLICK.
        discard SendMessageW(parent,WM_COMMAND,WPARAM(GetDlgCtrlID(oldWindow)),cast[LPARAM](oldWindow))
        check f.s.queuedEvents()==0
        f.hwnd("tab-left").click()
        f.turns()
        check f.hwnd("old")==oldWindow and GetParent(oldWindow)==parent and IsWindowVisible(oldWindow)!=0
        oldWindow.click()
        f.turns()
        check old==1
        # Publishing A→B→A cannot re-authorize an older captured HWND event.
        oldWindow.click()
        discard f.rt.dispatch("tab-right",Event(kind:click))
        discard f.rt.dispatch("tab-left",Event(kind:click))
        check IsWindowVisible(oldWindow)!=0
        f.turns()
        check old==1

  test "Queued edit and composition settle internally while the clean EDIT keeps native selection and Undo":
    var dirtyCalls,richCalls,cancels:int
    var dirtyWindow:HWND
    var native=systemWin32Calls()
    let imm=native.immContext
    let notify=native.immNotify
    let release=native.immRelease
    let sentinel=cast[HIMC](1)
    native.immContext=proc(w:HWND):HIMC =
      if w==dirtyWindow:sentinel else:imm(w)
    native.immNotify=proc(context:HIMC,action,index,value:DWORD):BOOL =
      if context==sentinel:
        inc cancels
        return 1
      notify(context,action,index,value)
    native.immRelease=proc(w:HWND,context:HIMC):BOOL =
      if w==dirtyWindow and context==sentinel:1 else:release(w,context)
    let f=mountApp(delivery(false,proc(key:string,e:Event)=
      if key=="dirty":inc dirtyCalls
      if key=="rich":inc richCalls),nativeCalls=native)
    defer:f.close()
    f.foreground()
    let stable=f.hwnd("clean")
    let parent=GetParent(stable)
    let rich=f.hwnd("document")
    let richParent=GetParent(rich)
    dirtyWindow=f.hwnd("dirty")
    discard SetFocus(stable)
    stable.edit("保留已接受撤销")
    f.turns()
    discard SendMessageW(stable,EM_SETSEL,1,3)
    require SendMessageW(stable,0xc6,0,0)!=0
    let originalRich=richText(rich)
    f.hwnd("tab-right").click()
    dirtyWindow.edit("未获接受")
    discard SendMessageW(dirtyWindow,WM_IME_STARTCOMPOSITION,0,0)
    rich.edit("未获接受的富文本")
    require f.s.queuedEvents()>=3
    f.turns()
    check (dirtyCalls,richCalls)==(0,0) and cancels<=1
    check nativeText(dirtyWindow)=="已接受内容" and richText(rich)==originalRich
    let dirty=f.w.editorSettlementForTest(f.id("dirty"))
    check dirty.observed!=0 and dirty.observed==dirty.settled and dirty.phase==compositionNone
    discard SendMessageW(dirtyWindow,WM_IME_ENDCOMPOSITION,0,0)
    check f.s.queuedEvents()==0 # Internal native reconciliation, no business envelope.
    f.turns()
    let ended=f.w.editorSettlementForTest(f.id("dirty"))
    check ended.observed==ended.settled and ended.phase==compositionNone and dirtyCalls==0
    f.hwnd("tab-left").click()
    f.turns()
    check f.hwnd("clean")==stable and GetParent(stable)==parent
    check f.hwnd("document")==rich and GetParent(rich)==richParent
    check SendMessageW(stable,EM_GETSEL,0,0)==0x00030001
    check SendMessageW(stable,0xc6,0,0)!=0
    discard SendMessageW(stable,0xc7,0,0)
    f.turns()
    check nativeText(stable)=="原草稿"
