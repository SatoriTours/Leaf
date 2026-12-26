when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P8b requires Windows and leafProtocolProbes".}
import std/[math,options,sequtils,strutils,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,calls]
import leaf/ui as standard
import leaf/ui/gallery_visuals
import ../fixture_app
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

proc mountPage(id:string,nativeCalls=systemWin32Calls()):Fixture =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  mountApp(galleryApplication(m),nativeCalls=nativeCalls)

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveOverlays,d.livePopovers,d.liveSelects)==(0,0,0,0,0)
  check d.liveCarouselHosts==0 and d.liveSubclasses==0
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




proc UpdateWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc GetForegroundWindow():HWND {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetForegroundWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetCursorPos(x,y:int32):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc Sleep(ms:DWORD) {.stdcall,dynlib:"kernel32.dll",importc,raises:[].}

proc rect(w:HWND):RECT =
  require GetWindowRect(w,addr result)!=0

proc nativeClick(w:HWND) =
  require w!=nil
  discard SendMessageW(w,BM_CLICK,0,0)

proc settle(f:Fixture) =
  discard f.h.pumpQueued()
  f.turns()

proc movePointer(window:HWND) =
  let r=rect(window)
  require r.right>r.left and r.bottom>r.top
  require SetCursorPos((r.left+r.right) div 2,(r.top+r.bottom) div 2)!=0

suite "P8b native Chart and Carousel":
  test "Chart renders five actual frames on the same HWND; numeric route and resize use native windows":
    let f=mountPage("chart")
    try:
      let handle=f.id("chart-canvas")
      let window=f.hwnd("chart-canvas")
      require window!=nil and IsWindowVisible(window)!=0
      # The chart is now inside a scrolling clip. Complete its pending native
      # paint before comparing the frame diagnostics with subsequent updates.
      discard UpdateWindow(window)
      var last=0'u64
      for kind in ChartKind:
        f.hwnd("chart-kind-" & $kind).nativeClick()
        f.turns()
        let canvas=f.w.canvasDiagnostics(handle)
        check canvas.successfulDraws>0 and canvas.frameId>last and not canvas.faulted
        check f.hwnd("chart-canvas")==window
        last=canvas.frameId
      let toggle=f.hwnd("chart-data-toggle")
      require IsWindowVisible(toggle)!=0 and IsWindowEnabled(toggle)!=0
      toggle.nativeClick();f.turns()
      check f.rt.find("chart-data-toggle").node.text=="隐藏明细"
      let w=f.hwnd("items")
      check SendMessageW(w,0x1004,0,0)==7 # Native ListView item count
      let host=f.h.windowHandle
      let before=rect(host)
      require SetWindowPos(host,nil,0,0,430,before.bottom-before.top,0x16)!=0
      let ctx=f.h.context
      f.w.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),int(round(ctx.scale*96)))
      check f.w.canvasDiagnostics(handle).successfulDraws>0 and f.hwnd("chart-canvas")==window
    finally:f.close()

  test "Narrow production Chart exposes the data and the complete plotted frame through its viewport":
    # Exercise 12 real wheel messages at two lines per notch, independently
    # of the desktop's configured distance (including disabled scrolling).
    var native=systemWin32Calls()
    let original=native.systemParameters
    native.systemParameters=proc(action,param:UINT,value:pointer,flags,dpi:UINT):BOOL =
      if action!=SPI_GETWHEELSCROLLLINES:return original(action,param,value,flags,dpi)
      cast[ptr UINT](value)[]=2
      1
    let f=mountPage("chart",native)
    try:
      let h=f.h.windowHandle
      require SetWindowPos(h,nil,0,0,575,590,0x16)!=0
      let ctx=f.h.context
      f.w.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),int(round(ctx.scale*96)))
      let toggle=f.hwnd("chart-data-toggle")
      require IsWindowVisible(toggle)!=0
      toggle.nativeClick();f.turns()
      let rows=f.hwnd("items")
      let canvas=f.hwnd("chart-canvas")
      check SendMessageW(rows,0x1004,0,0)==14
      check IsWindowVisible(rows)!=0 and rect(rows).right>rect(rows).left
      var viewport=GetParent(canvas)
      var bar=SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:7)
      while viewport!=nil and viewport!=h:
        if GetScrollInfo(viewport,1,addr bar)!=0 and bar.nMax>int32(bar.nPage):break
        viewport=GetParent(viewport)
      require viewport!=nil and viewport!=h
      let old=bar.nPos
      for i in 1..12:
        discard SendMessageW(viewport,WM_MOUSEWHEEL,WPARAM(uint16(cast[uint16](-120'i16))) shl 16,0)
        f.turns()
      require GetScrollInfo(viewport,1,addr bar)!=0
      check bar.nPos>old and rect(canvas).bottom<=rect(viewport).bottom
    finally:f.close()

  test "Carousel keyboard changes real keyed subtrees, but the child EDIT never loses its own arrows":
    let f=mountPage("carousel")
    try:
      let next=f.hwnd("carousel-next")
      discard SetFocus(next)
      next.key(39);f.turns()
      let photo=f.hwnd("carousel-photo")
      require photo!=nil and IsWindow(photo)!=0
      next.key(39);f.turns()
      let edit=f.hwnd("carousel-draft")
      require IsWindow(photo)==0 and edit!=nil
      discard SetFocus(edit)
      edit.edit("原生草稿")
      f.turns()
      discard SendMessageW(edit,EM_SETSEL,1,1)
      edit.key(39)
      f.turns()
      check f.hwnd("carousel-draft")==edit and GetFocus()==edit
      check SendMessageW(edit,EM_GETSEL,0,0)==0x00020002
      discard f.rt.dispatch("carousel-reject",Event(kind:change,checked:true))
      discard SetFocus(next)
      next.key(35);f.turns()
      check f.hwnd("carousel-draft")==edit and GetFocus()==next
      discard f.rt.dispatch("carousel-reject",Event(kind:change,checked:false))
      next.key(35);f.turns()
      check IsWindow(edit)==0 and f.hwnd("carousel-end")!=nil
      f.hwnd("carousel-prev").nativeClick();f.turns()
      let remount=f.hwnd("carousel-draft")
      let caption=newWideCString(24)
      discard GetWindowTextW(remount,cast[WidePtr](unsafeAddr caption[0]),24)
      check $caption=="原生草稿"
      f.hwnd("carousel-prev").key(36);f.turns()
      check f.hwnd("carousel-overview")!=nil
    finally:f.close()

  test "Autoplay uses a real monotonic Win32 alarm, pauses without spinning and settles refusal":
    var playing=false
    var active="a"
    var visible=true
    var modal=false
    var accept=false
    var interval=500
    var requests:seq[CarouselIntent]
    var killed:seq[UINT_PTR]
    let request:CarouselRequest=proc(intent:CarouselIntent)=
      requests.add(intent)
      if intent.action==CarouselAction.start:playing=true
      elif intent.action==CarouselAction.pause:playing=false
      elif accept:active=intent.target
    let build:FixtureBuild=proc():Node =
      var children:seq[Node]
      if visible:
        children.add(carousel("实窗轮播",[
          CarouselSlide(id:"a",label:"甲",content:standard.input("甲草稿",key="inside-edit")),
          CarouselSlide(id:"b",label:"乙",content:standard.fieldDescription("乙内容",key="second-slide")),
          CarouselSlide(id:"c",label:"丙",content:standard.fieldDescription("丙内容",key="third-slide"))],
          active,request,playing=playing,loop=true,interval=interval,key="album"))
      children.add(standard.button("轮播区外",key="outside"))
      children.add(standard.dialog("模态暂停",modal,content= @[standard.fieldDescription("暂停自动播放")],key="popup"))
      core.ui(NodeKind.column,key="root",children=children)
    var native=systemWin32Calls()
    let kill=native.killTimer
    native.killTimer=proc(w:HWND,id:UINT_PTR):BOOL =
      killed.add(id)
      kill(w,id)
    let f=mountApp(fixtureApplication(build,"Carousel actual alarm").withNativeTheme(galleryLight),
      nativeCalls=native)
    var cursor:POINT
    let haveCursor=GetCursorPos(addr cursor)!=0
    defer:
      f.close()
      if haveCursor:discard SetCursorPos(cursor.x,cursor.y)
    let owner=f.h.windowHandle
    discard SetForegroundWindow(owner)
    require GetForegroundWindow()==owner
    let handle=f.id("album")
    let album=f.hwnd("album")
    proc alarm():tuple[timer:UINT_PTR,deadline:uint64,held,automatic:bool] =
      f.w.carouselTimerForTest(handle)
    let outside=f.hwnd("outside")
    movePointer(outside)
    discard SetFocus(outside)
    f.settle()
    check alarm().timer==0 and f.w.carouselHostForTest(handle)==nil
    f.hwnd("carousel-play").nativeClick();f.turns()
    check requests.len==1 and requests[^1].action==CarouselAction.start
    discard f.rt.refresh()
    discard SetFocus(outside)
    f.settle()
    let first=alarm().timer
    let firstHost=f.w.carouselHostForTest(handle)
    require first!=0 and firstHost!=nil and GetParent(firstHost)==album
    check IsWindowVisible(firstHost)==0
    discard SetFocus(f.hwnd("inside-edit"))
    f.settle()
    check alarm().timer==0 and first in killed and IsWindow(firstHost)==0
    Sleep(550);f.settle()
    check requests.len==1
    discard SetFocus(outside)
    f.settle()
    let armed=alarm().timer
    require armed!=0 and armed!=first
    movePointer(f.hwnd("inside-edit"))
    f.settle()
    check alarm().timer==0 and armed in killed
    movePointer(outside)
    f.settle()
    let timed=alarm().timer
    require timed!=0 and timed!=armed
    Sleep(620);f.settle() # Actual WM_TIMER, not a private clock call.
    check requests.len==2 and requests[^1].action==CarouselAction.tick and active=="a"
    check GetFocus()==outside and alarm().timer!=0 and alarm().timer!=timed

    # Accepting a fresh manual request wins over the already queued autoplay.
    Sleep(620)
    discard f.h.pumpQueued()
    require alarm().held and alarm().automatic
    accept=true
    f.hwnd("carousel-next").nativeClick()
    f.turns()
    check requests.len==3 and requests[^1].action==CarouselAction.next and active=="b"
    discard f.rt.refresh()
    discard SetFocus(outside)
    movePointer(outside)
    f.settle()
    check f.hwnd("second-slide")!=nil
    let retired=alarm().timer
    require retired!=0
    interval=900
    discard f.rt.refresh()
    f.settle()
    check retired in killed
    discard SendMessageW(f.w.carouselHostForTest(handle),WM_TIMER,retired,0)
    f.turns()
    check requests.len==3
    let preModal=alarm().timer
    require preModal!=0
    modal=true
    discard f.rt.refresh()
    f.settle()
    check alarm().timer==0 and preModal in killed
    modal=false
    discard f.rt.refresh()
    discard SetForegroundWindow(owner)
    discard SetFocus(outside)
    f.settle()
    let preHide=alarm().timer
    require preHide!=0
    discard ShowWindow(owner,SW_HIDE)
    f.turns()
    check alarm().timer==0 and preHide in killed
    discard ShowWindow(owner,SW_SHOW)
    discard SetForegroundWindow(owner)
    discard SetFocus(outside)
    f.settle()

    f.hwnd("carousel-play").nativeClick();f.turns()
    discard f.rt.refresh()
    discard SetFocus(outside)
    f.settle()
    check not playing and alarm().timer==0
    playing=true
    discard f.rt.refresh()
    f.settle()
    let live=alarm().timer
    require live!=0
    let liveHost=f.w.carouselHostForTest(handle)
    visible=false
    discard f.rt.refresh()
    f.settle()
    check IsWindow(album)==0 and IsWindow(liveHost)==0 and live in killed and alarm().timer==0

  test "Failure to arm Carousel surfaces as UI error and does not retry":
    var playing=false
    var attempts=0
    let request:CarouselRequest=proc(_:CarouselIntent)=discard
    let build:FixtureBuild=proc():Node =
      core.ui(NodeKind.column,key="root",children= @[
        carousel("测试",[
          CarouselSlide(id:"a",label:"甲",content:standard.fieldDescription("甲")),
          CarouselSlide(id:"b",label:"乙",content:standard.fieldDescription("乙"))],
          "a",request,playing=playing,key="album",interval=500),
        standard.button("外部",key="outside")])
    var native=systemWin32Calls()
    native.setTimer=proc(w:HWND,id:UINT_PTR,interval:UINT,cb:TIMERPROC):UINT_PTR =
      inc attempts
      0
    let f=mountApp(fixtureApplication(build,"Carousel timer failure").withNativeTheme(galleryLight),
      nativeCalls=native)
    var cursor:POINT
    let haveCursor=GetCursorPos(addr cursor)!=0
    defer:
      f.close()
      if haveCursor:discard SetCursorPos(cursor.x,cursor.y)
    discard SetForegroundWindow(f.h.windowHandle)
    require GetForegroundWindow()==f.h.windowHandle
    movePointer(f.hwnd("outside"))
    discard SetFocus(f.hwnd("outside"))
    playing=true
    discard f.rt.refresh()
    expect UiError:f.w.safeListTurn()
    check attempts==1 and f.s.faulted and f.w.carouselTimerForTest(f.id("album")).timer==0
    check f.w.carouselHostForTest(f.id("album"))==nil and f.w.diagnostics.liveCarouselHosts==0

  test "KillTimer failure destroys only that Carousel timer HWND; double failure retains its lease":
    for failDestroy in [false,true]:
      var playing=false
      var failedWindow:HWND
      var failKill=false
      var failDestroyNow=false
      var kills,destroys,arms:int
      var requests:seq[string]
      proc page(key:string):Node =
        carousel(key,[
          CarouselSlide(id:"a",label:"甲",content:standard.input("草稿",key=key & "-edit")),
          CarouselSlide(id:"b",label:"乙",content:standard.fieldDescription("乙"))],
          "a",proc(_:CarouselIntent)=requests.add(key),
          playing=playing,key=key,loop=true,interval=550)
      let build:FixtureBuild=proc():Node =
        core.ui(NodeKind.column,key="root",children= @[page("one"),page("two"),
          standard.button("轮播外",key="outside")])
      var native=systemWin32Calls()
      let arm=native.setTimer
      native.setTimer=proc(w:HWND,id:UINT_PTR,ms:UINT,cb:TIMERPROC):UINT_PTR =
        inc arms
        arm(w,id,ms,cb)
      let kill=native.killTimer
      native.killTimer=proc(w:HWND,id:UINT_PTR):BOOL =
        if w==failedWindow and failKill:
          inc kills
          return 0 # Do NOT call real KillTimer. A genuine registration remains.
        kill(w,id)
      let destroy=native.destroyWindow
      native.destroyWindow=proc(w:HWND):BOOL =
        if w==failedWindow:
          inc destroys
          if failDestroyNow:return 0
        destroy(w)
      let f=mountApp(fixtureApplication(build,"Isolated Carousel alarms").withNativeTheme(galleryLight),
        nativeCalls=native)
      var cursor:POINT
      let haveCursor=GetCursorPos(addr cursor)!=0
      defer:
        failDestroyNow=false
        f.close()
        if haveCursor:discard SetCursorPos(cursor.x,cursor.y)
      let owner=f.h.windowHandle
      discard SetForegroundWindow(owner)
      require GetForegroundWindow()==owner
      let outside=f.hwnd("outside")
      discard SetFocus(outside)
      movePointer(outside)
      playing=true
      discard f.rt.refresh()
      f.settle()
      let handle=f.id("one")
      let second=f.id("two")
      let main=f.hwnd("one")
      let edit=f.hwnd("one-edit")
      let other=f.w.carouselHostForTest(second)
      failedWindow=f.w.carouselHostForTest(handle)
      let firstId=f.w.carouselTimerForTest(handle).timer
      let secondId=f.w.carouselTimerForTest(second).timer
      require failedWindow!=nil and other!=nil and firstId!=0 and secondId!=0 and arms==2
      check failedWindow!=other and f.w.diagnostics.liveCarouselHosts==2
      failKill=true
      failDestroyNow=failDestroy
      discard SendMessageW(failedWindow,WM_TIMER,firstId,0)
      check kills==1 and destroys==1
      try:
        f.w.safeListTurn()
        check false
      except UiError as error:
        check error.msg.startsWith("KillTimer carousel failed")
        check error.msg.contains("DestroyWindow carousel timer host") == failDestroy
      check IsWindow(main)!=0 and IsWindow(edit)!=0 and GetFocus()==outside
      check IsWindow(other)!=0 and f.w.carouselTimerForTest(second).timer==secondId
      check requests.len==0 and arms==2
      if failDestroy:
        check IsWindow(failedWindow)!=0 and f.w.carouselHostForTest(handle)==failedWindow
        check f.w.carouselTimerForTest(handle).timer==firstId
        check f.w.diagnostics.liveCarouselHosts==2
        discard SendMessageW(failedWindow,WM_TIMER,firstId,0) # No retry from late delivery.
      else:
        check IsWindow(failedWindow)==0 and f.w.carouselHostForTest(handle)==nil
        check f.w.carouselTimerForTest(handle).timer==0 and f.w.diagnostics.liveCarouselHosts==1
        discard SendMessageW(other,WM_TIMER,firstId,0) # Stale ID cannot consume another lease.
      check kills==1 and destroys==1 and requests.len==0 and arms==2

      Sleep(660)
      var message:MSG
      if failDestroy:
        require PeekMessageW(addr message,failedWindow,WM_TIMER,WM_TIMER,PM_REMOVE)!=0
        check message.hwnd==failedWindow and message.wParam==firstId
        discard DispatchMessageW(addr message) # Proves the failed call really left a live alarm.
      else:
        # Only the other Carousel should wake; do not filter on a dead HWND.
        var ticks:seq[HWND]
        for _ in 0..<8:
          if PeekMessageW(addr message,nil,WM_TIMER,WM_TIMER,PM_REMOVE)==0:break
          ticks.add(message.hwnd)
          discard DispatchMessageW(addr message)
        check ticks.count(other)==1 and failedWindow notin ticks
      check kills==1 and destroys==1 and arms==2 and requests.len==0
      failDestroyNow=false # Explicit owner close can now end the retained failed lease.
