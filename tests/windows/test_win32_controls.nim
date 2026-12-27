import ../fixture_app
from ../../examples/counter import counterApp
from leaf/backends/win32/skin import highContrastActive
when not defined(windows): {.error: "Real Win32 controls tests require Windows".}
import std/[unittest, tables, options, os, widestrs, strutils, sets, math]
import leaf/[core, widgets, styles, backend, backend_session, native_layout, ui_thread, native_theme]
import leaf/components
import leaf/backends/win32/[api, calls, host, backend, container_bars]

type DLLVERSIONINFO = object
  cbSize,major,minor,build,platform: DWORD
proc DllGetVersion(info:ptr DLLVERSIONINFO):int32 {.stdcall,dynlib:"comctl32.dll",importc,raises:[].}
var version=DLLVERSIONINFO(cbSize:DWORD(sizeof(DLLVERSIONINFO)))
doAssert DllGetVersion(addr version)==0 and version.major>=6
var common=INITCOMMONCONTROLSEX(dwSize:DWORD(sizeof(INITCOMMONCONTROLSEX)),dwICC:ICC_PROGRESS_CLASS)
doAssert initControls(addr common)!=0
echo "ACTUAL_COMMON_CONTROLS_MAJOR=",version.major

proc openHost():Win32Host=createHost("Task4 owner",DipSize(width:400,height:300))
proc render():Node=text("中文 😀",key="x")
proc app(scope:ExecutionScope=nil):Application=
  fixtureApplication(render, "Task4", 400, 300, scope)
proc textEntity():MountedEntity=
  MountedEntity(handle:NodeHandle(1),kind:NodeKind.text,props:normalizeProps(text("中文 😀")))

suite "W-STARTUP and W-INSTALL native owner":
  test "startup native owner requires full Scope guard and rejects second claim":
    let h=openHost()
    expect UiError:discard newWin32Backend(h)
    h.setStartupScope(proc():bool=false)
    let win=newWin32Backend(h)
    check win.asBackend==win.asBackend
    expect UiError:discard newWin32Backend(h)
    h.destroyHost()
    check win.diagnostics.liveRoots==0

  test "real measured startup resources stay owned through busy Scope and explicit safe close":
    let h=openHost();let window=h.windowHandle
    var busy=false
    h.setStartupScope(proc():bool=busy)
    let win=newWin32Backend(h)
    let size=win.measureControl(textEntity(),DipSize(width:100,height:100))
    check size.width>0 and size.height>0
    check win.diagnostics.liveFonts>0
    busy=true
    expect UiError:h.destroyHost()
    check IsWindow(window)!=0
    check h.diagnostics.pendingClose
    check win.diagnostics.liveFonts>0
    busy=false
    h.destroyHost()
    check IsWindow(window)==0
    check win.diagnostics.liveFonts==0
    check win.diagnostics.liveRoots==0

  test "observed retained hook install closes only the exact real provisional Session":
    let h=openHost();let window=h.windowHandle
    let activity=newUiScopeActivity()
    var calls,failAt:int
    let primary=newException(ValueError,"Task4 install exit")
    let cause=newException(IOError,"Task4 cause");primary.parent=cause
    let scope:ExecutionScope=proc(body:proc(){.closure.})=
      inc calls
      if failAt!=0 and calls>failAt:raise newException(UiError,"Task4 cleanup entry refused")
      body()
      if calls==failAt:raise primary
    let runtime=newRuntime(guardUiApplication(app(scope),proc():uint64=uint64(GetCurrentThreadId()),activity))
    h.setStartupScope(proc():bool=activity.busy or runtime.installingUpdate or runtime.installingHook)
    let win=newWin32Backend(h)
    failAt=calls+1
    var first:ref CatchableError
    try:discard win.attachWin32Backend(runtime)
    except CatchableError as error:first=error
    check first != nil
    var chain: ref Exception = first
    var sawPrimary = false
    while chain != nil:
      if chain == primary: sawPrimary = true; break
      chain = chain.parent
    check sawPrimary
    check first of ValueError or first.parent == primary
    check runtime.committerOwner == 0
    # A rejected managed attach leaves the caller-owned Host untouched.
    h.destroyHost()
    check runtime.committerOwner==0 and runtime.preparerOwner==0
    check IsWindow(window)==0
    check win.diagnostics.liveRoots==0


var enumerated:seq[HWND]
proc collect(window:HWND,data:LPARAM):BOOL {.stdcall,raises:[].}=
  enumerated.add(window)
  1
proc descendants(parent:HWND):seq[HWND]=
  enumerated.setLen(0)
  discard EnumChildWindows(parent,collect,0)
  enumerated
proc nativeText(window:HWND):string=
  let size=GetWindowTextLengthW(window)+1
  let value=newWideCString(int(size))
  discard GetWindowTextW(window,cast[WidePtr](unsafeAddr value[0]),size)
  $value
proc nativeClass(window:HWND):string=
  let value=newWideCString(256)
  discard GetClassNameW(window,cast[WidePtr](unsafeAddr value[0]),256)
  $value
proc findText(parent:HWND,value:string):HWND=
  for window in descendants(parent):
    if nativeText(window)==value:return window
proc findClass(parent:HWND,value:string):seq[HWND]=
  for window in descendants(parent):
    if nativeClass(window).toLowerAscii==value.toLowerAscii:result.add(window)
type Fixture=tuple[h:Win32Host,win:Win32Backend,s:BackendSession,runtime:Runtime,activity:UiScopeActivity]
proc mountedApp(app:Application,c:Win32Calls=systemWin32Calls()):Fixture=
  let activity=newUiScopeActivity()
  let runtime=newRuntime(guardUiApplication(app,
    proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=openHost()
  h.setStartupScope(proc():bool=activity.busy or runtime.installingUpdate or runtime.installingHook)
  let win=newWin32Backend(h,c)
  let session=win.attachWin32Backend(runtime)
  win.bindSession(session)
  h.bindSession(session,proc():bool=activity.busy)
  (h,win,session,runtime,activity)

proc mounted(render:proc():Node,c:Win32Calls=systemWin32Calls(),theme=systemTheme):Fixture=
  let activity=newUiScopeActivity()
  let runtime=newRuntime(guardUiApplication(fixtureApplication(render, "Task4", 400, 300).withNativeTheme(theme),
    proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost("Task4 owner", DipSize(width:400,height:300), theme=theme)
  h.setStartupScope(proc():bool=activity.busy or runtime.installingUpdate or runtime.installingHook)
  let win=newWin32Backend(h,c)
  let session=win.attachWin32Backend(runtime)
  win.bindSession(session)
  h.bindSession(session,proc():bool=activity.busy)
  (h,win,session,runtime,activity)

proc hitAt(p: POINT): HWND {.stdcall, dynlib:"user32.dll", importc:"WindowFromPoint", raises:[].}
proc readWindowRegion(w: HWND, r: HRGN): int32 {.stdcall, dynlib:"user32.dll", importc:"GetWindowRgn", raises:[].}
proc regionContains(r: HRGN, x,y: int32): BOOL {.stdcall, dynlib:"gdi32.dll", importc:"PtInRegion", raises:[].}

proc drawable(dc: HDC, x,y: int32): BOOL {.stdcall, dynlib:"gdi32.dll", importc:"PtVisible", raises:[].}

proc canPaint(window: HWND, screen: POINT): bool =
  var local = screen
  require ScreenToClient(window, addr local) != 0
  let dc = GetDC(window)
  require dc != nil
  defer: check ReleaseDC(window,dc) != 0
  drawable(dc,local.x,local.y) != 0

proc overflowPanel(visible: bool, click: Callback = nil, actionWidth = "60"): Node =
  column(@[input("retained", key="edit", styles=style({"width":"20","height":"16"})),
    button("overflow action", key="over", onClick=click, styles=style({"width":actionWidth,"height":"16"}))],
    key="panel", styles=style({"width":"20","height":"20","gap":"16",
      "overflow": (if visible: "visible" else: "hidden")}))

suite "ordinary Win32 container scrolling":
  test "the stock bars use actual client pages, stable HWNDs and recover both axes":
    var width = "60"
    var height = "40"
    var overflow = "scroll"
    var badRead, wrote, queriedThumb: bool
    var c = systemWin32Calls()
    let setInfo = c.setScrollInfo
    let getInfo = c.scrollInfo
    c.setScrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 =
      result = setInfo(w,bar,info,redraw)
      if badRead: wrote = true
    c.scrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO): BOOL =
      if badRead and wrote:
        badRead = false
        return 0
      result = getInfo(w,bar,info)
      if info.fMask == SIF_TRACKPOS and bar == SB_HORZ and result != 0:
        queriedThumb = true
    let f = mounted(proc():Node = column(@[input("scroll child", key="child",
      styles=style({"width":width,"height":height}))], key="owner",
      styles=style({"width":"120","height":"100","overflow":overflow})),c)
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host,SW_SHOW)
    var child = findText(host,"scroll child")
    require child != nil
    var owner = GetParent(child)
    proc bars(x,y:bool) =
      let flags = GetWindowLongW(owner,GWL_STYLE)
      check ((flags and 0x00100000) != 0) == x
      check ((flags and 0x00200000) != 0) == y
    proc info(bar:int32):SCROLLINFO =
      result = SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:SIF_ALL)
      require GetScrollInfo(owner,bar,addr result) != 0
    proc layoutTurn() =
      let ctx = f.h.context
      f.win.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight), int(ctx.scale*96))
    bars(false,false)
    for step in [("180","40",true,false),("60","160",false,true),("120","160",true,true)]:
      width = step[0]; height = step[1]
      require f.runtime.refresh()
      bars(step[2],step[3])
      check findText(host,"scroll child") == child and GetParent(child) == owner
    var client:RECT
    require GetClientRect(owner,addr client) != 0
    check info(SB_HORZ).nPage == UINT(client.right)
    check info(SB_VERT).nPage == UINT(client.bottom)
    var barPoint = POINT(x:client.right div 2, y:client.bottom + 1)
    require ClientToScreen(owner,addr barPoint) != 0
    let hitPoint = LPARAM((cast[uint32](barPoint.y) shl 16) or (cast[uint32](barPoint.x) and 0xffff))
    check SendMessageW(owner,0x0084,0,hitPoint) == 6 # HTHSCROLL, not transparent STATIC
    let rev = f.runtime.acceptedRevision
    let trackPos = info(SB_HORZ).nTrackPos
    discard SendMessageW(owner,WM_HSCROLL,WPARAM(SB_THUMBTRACK or (65535 shl 16)),0)
    layoutTurn()
    check queriedThumb and info(SB_HORZ).nPos == trackPos
    discard SendMessageW(owner,WM_HSCROLL,SB_BOTTOM,0)
    discard SendMessageW(owner,WM_VSCROLL,SB_LINEDOWN,0)
    layoutTurn()
    let x = info(SB_HORZ).nPos
    let y = info(SB_VERT).nPos
    require x > 0 and y > 0
    var origin:POINT
    require ClientToScreen(owner,addr origin) != 0
    var rect:RECT
    require GetWindowRect(child,addr rect) != 0
    check rect.left == origin.x-x and rect.top == origin.y-y
    discard SendMessageW(child,WM_MOUSEWHEEL,WPARAM(120 shl 16),0)
    layoutTurn()
    check info(SB_VERT).nPos < y and info(SB_HORZ).nPos == x
    discard SendMessageW(owner,WM_VSCROLL,SB_PAGEDOWN,0)
    layoutTurn()
    let afterPage = info(SB_VERT).nPos
    check afterPage > y and f.runtime.acceptedRevision == rev
    width = "200"; badRead = true
    expect UiError: discard f.runtime.refresh()
    check wrote and not badRead and not f.s.faulted and f.runtime.acceptedRevision == rev
    child = findText(host,"scroll child") # restore may rebuild the native tree
    require child != nil
    owner = GetParent(child)
    check info(SB_HORZ).nPos == x and info(SB_VERT).nPos == afterPage
    require f.runtime.refresh()
    check findText(host,"scroll child") == child
    overflow = "hidden"
    require f.runtime.refresh()
    bars(false,false)
    overflow = "scroll"
    require f.runtime.refresh()
    bars(true,true)
    check info(SB_HORZ).nPos == 0 and info(SB_VERT).nPos == 0
    let beforeWheel = f.runtime.acceptedRevision
    discard SendMessageW(child,0x020E,WPARAM(120 shl 16),0)
    f.h.setSafeTick(proc() =
      check info(SB_HORZ).nPos > 0 and info(SB_VERT).nPos == 0
      check f.runtime.acceptedRevision == beforeWheel
      f.h.requestClose())
    check f.h.pump() == 0

  test "a bar that should be removed but stays visible is refused and rolled back":
    var sticky = true # claim success without letting the native bar disappear
    var c = systemWin32Calls()
    let write = c.setScrollInfo
    c.setScrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 =
      if sticky and int64(info.nPage) >= int64(info.nMax) - int64(info.nMin) + 1:
        return info.nPos
      write(w,bar,info,redraw)
    var overflow = "scroll"
    let f = mounted(proc():Node = column(@[input("sticky child",key="c",
      styles=style({"width":"180","height":"30"}))],key="p",
      styles=style({"width":"100","height":"80","overflow":overflow})),c)
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host,SW_SHOW)
    var child = findText(host,"sticky child")
    require child != nil
    var owner = GetParent(child)
    proc bars(x,y:bool) =
      let flags = GetWindowLongW(owner,GWL_STYLE)
      check ((flags and 0x00100000) != 0) == x
      check ((flags and 0x00200000) != 0) == y
    require f.runtime.refresh()
    bars(true,false)
    let rev = f.runtime.acceptedRevision
    overflow = "hidden"
    var reason = ""
    var axis = ""
    var verdict = barAccepted
    var detail = ""
    try: discard f.runtime.refresh()
    except UiError as error:
      reason = error.msg
      if error of ContainerScrollError:
        let bar = (ref ContainerScrollError)(error)
        axis = bar.axis
        verdict = bar.failure
        detail = bar.detail
    require reason == "Win32 container scrollbar readback failed"
    # Whichever axis the plan drops first is the one that reports here.
    check axis in ["horizontal","vertical"] and verdict == barExpectationUnmet
    check "scroll bar exists against the plan's page range" in detail
    check f.runtime.acceptedRevision == rev and not f.s.faulted
    child = findText(host,"sticky child") # recovery may rebuild the native tree
    require child != nil
    owner = GetParent(child)
    bars(true,false) # the accepted bars survived the refused removal
    sticky = false
    require f.runtime.refresh()
    child = findText(host,"sticky child")
    require child != nil
    owner = GetParent(child)
    bars(false,false) # the honest write removes them now

  test "a failed geometry turn restores the bar and child without poisoning the next input":
    var failRead, failPost: bool
    var writes: seq[int32]
    var c = systemWin32Calls()
    let write = c.setScrollInfo
    let read = c.scrollInfo
    let post = c.postMessage
    c.setScrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 =
      result = write(w,bar,info,redraw)
      if bar == SB_HORZ: writes.add(info.nPos)
    c.scrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO): BOOL =
      if failRead and bar == SB_HORZ:
        failRead = false
        return 0
      read(w,bar,info)
    c.postMessage = proc(w: HWND, msg: UINT, wp: WPARAM, lp: LPARAM): BOOL =
      if failPost and msg == WM_HOST_TICK:
        failPost = false
        return 0
      post(w,msg,wp,lp)
    let f = mounted(proc():Node = column(@[input("rollback child",key="c",
      styles=style({"width":"180","height":"30"}))],key="p",
      styles=style({"width":"100","height":"80","overflow":"scroll"})),c)
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host,SW_SHOW)
    let child = findText(host,"rollback child")
    require child != nil
    let owner = GetParent(child)
    let ctx = f.h.context
    let line = int32(GetDpiForWindow(owner)) div 4
    let rev = f.runtime.acceptedRevision
    proc checkPosition(pos:int32) =
      var origin:POINT
      var rect:RECT
      var info = SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:SIF_POS)
      require GetScrollInfo(owner,SB_HORZ,addr info) != 0
      require ClientToScreen(owner,addr origin) != 0 and GetWindowRect(child,addr rect) != 0
      check info.nPos == pos and rect.left == origin.x-pos
      check f.runtime.acceptedRevision == rev and not f.s.faulted
    # Also bound the pump if a regression silently swallows a fault.
    f.h.setSafeTick(proc() = f.h.requestClose())
    checkPosition(0)
    writes.setLen(0)
    discard SendMessageW(owner,WM_HSCROLL,SB_LINEDOWN,0)
    failRead = true
    var reason = ""
    var axis = ""
    var verdict = barAccepted
    var detail = ""
    var written = (nMin:0'i32, nMax:0'i32, nPage:0'u32, nPos:0'i32)
    try: discard f.h.pump()
    except UiError as error:
      reason = error.msg
      if error of ContainerScrollError:
        let bar = (ref ContainerScrollError)(error)
        axis = bar.axis
        verdict = bar.failure
        detail = bar.detail
        written = bar.written
    require reason == "Win32 container scrollbar readback failed"
    check axis == "horizontal" and verdict == barStateDiffers
    check "present scroll bar does not report the written state" in detail
    check written.nPos == line # the attempt that was refused is reported
    check writes == @[line,0'i32]
    checkPosition(0)
    f.win.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),int(ctx.scale*96))
    checkPosition(0)
    discard SendMessageW(owner,WM_HSCROLL,SB_LINEDOWN,0)
    failPost = true
    discard SendMessageW(owner,WM_HSCROLL,SB_LINEDOWN,0)
    try: discard f.h.pump()
    except UiError as error: reason = error.msg
    require reason.startsWith("PostMessageW container scroll failed")
    checkPosition(0)
    f.h.setSafeTick(proc() =
      checkPosition(line) # first wake survived; second line never entered the queue
      f.h.requestClose())
    check f.h.pump() == 0

  test "rejected synchronous model does not commit an unpumped WM_SIZE":
    for backBeforeTick in [false,true]:
      var width = "480" # Initial host client is 400 DIP; avoid top-level min tracking sizes.
      var inject, wrote: bool
      var c = systemWin32Calls()
      let write = c.setScrollInfo
      let read = c.scrollInfo
      c.setScrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 =
        result = write(w,bar,info,redraw)
        if inject and bar == SB_HORZ: wrote = true
      c.scrollInfo = proc(w: HWND, bar: int32, info: ptr SCROLLINFO): BOOL =
        if inject and wrote and bar == SB_HORZ:
          inject = false
          return 0
        read(w,bar,info)
      let f = mounted(proc():Node = column(@[input("resize child",key="c",
        styles=style({"width":width,"height":"30"}))],key="p",styles=style({"overflow":"scroll"})),c)
      defer: f.h.destroyHost()
      let host = f.h.windowHandle
      discard ShowWindow(host,SW_SHOW)
      proc clientWidth():int32 =
        var r: RECT
        require GetClientRect(host,addr r) != 0
        r.right-r.left
      proc resizeClient(toWidth:int32) =
        var r: RECT
        require GetWindowRect(host,addr r) != 0
        require SetWindowPos(host,nil,0,0,r.right-r.left+toWidth-clientWidth(),r.bottom-r.top,
          SWP_NOZORDER or SWP_NOACTIVATE or 0x0002'u32) != 0
        require clientWidth() == toWidth # WM_SIZE was synchronous; don't pump its wake.
      proc facts():tuple[page,pos,childX,childWidth:int32] =
        let child = findText(host,"resize child") # recovery re-creates the HWNDs
        require child != nil
        let owner = GetParent(child)
        var info = SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:SIF_ALL)
        var origin:POINT
        var rect:RECT
        require GetScrollInfo(owner,SB_HORZ,addr info) != 0
        require ClientToScreen(owner,addr origin) != 0 and GetWindowRect(child,addr rect) != 0
        (int32(info.nPage),info.nPos,rect.left-origin.x,rect.right-rect.left)
      let dpi = int(GetDpiForWindow(host))
      let line = int32(dpi div 4)
      let smallRange = int32(round(10.0*f.h.context.scale))
      let acceptedPage = clientWidth()
      discard SendMessageW(GetParent(findText(host,"resize child")),WM_HSCROLL,SB_LINEDOWN,0)
      let ctx = f.h.context
      f.win.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),dpi)
      let accepted = facts()
      require accepted.page == acceptedPage and accepted.pos == line and accepted.childX == -line
      let wide = accepted.childWidth-smallRange
      require wide > acceptedPage and smallRange < line
      resizeClient(wide)
      let rev = f.runtime.acceptedRevision
      width = "490"; inject = true
      var reason = ""
      var axis = ""
      var verdict = barAccepted
      try: discard f.runtime.refresh()
      except UiError as error:
        reason = error.msg
        if error of ContainerScrollError:
          let bar = (ref ContainerScrollError)(error)
          axis = bar.axis
          verdict = bar.failure
      require reason == "Win32 container scrollbar readback failed" and wrote and not inject
      check axis == "horizontal" and verdict == barStateDiffers
      check not f.s.faulted and f.runtime.acceptedRevision == rev
      check facts() == accepted
      check int32(round(f.h.context.contentWidth*f.h.context.scale)) == wide
      if backBeforeTick: resizeClient(acceptedPage)
      f.h.setSafeTick(proc() =
        let now = facts()
        if backBeforeTick: check now == accepted
        else: check now == (wide,smallRange,-smallRange,accepted.childWidth)
        check f.runtime.acceptedRevision == rev
        f.h.requestClose())
      check f.h.pump() == 0

  test "inner range stops at its viewport; HWND clipping and offsets use the actual parent":
    let f = mounted(proc():Node = column(@[row(@[
      input("nested edit",key="innerEdit",styles=style({"width":"200","height":"32"}))],
      key="inner",styles=style({"width":"140","height":"70","overflow":"scroll"}))],
      key="outer",styles=style({"width":"100","height":"100","overflow":"scroll"})))
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host,SW_SHOW)
    let edit = findText(host,"nested edit")
    require edit != nil
    let inner = GetParent(edit)
    let outer = GetParent(inner)
    require GetParent(outer) == host
    let dpi = int(GetDpiForWindow(outer))
    discard SendMessageW(outer,WM_HSCROLL,SB_BOTTOM,0)
    discard SendMessageW(inner,WM_HSCROLL,SB_BOTTOM,0)
    let ctx = f.h.context
    f.win.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),dpi)
    var a,b,c: RECT
    require GetWindowRect(outer,addr a) != 0 and GetWindowRect(inner,addr b) != 0
    require GetWindowRect(edit,addr c) != 0
    check a.left-b.left == int32(round(140.0*float64(dpi)/96)-round(100.0*float64(dpi)/96))
    check b.left-c.left == int32(round(200.0*float64(dpi)/96)-round(140.0*float64(dpi)/96))
    let inside = POINT(x:a.left+8,y:a.top+int32(dpi div 8))
    check canPaint(edit,inside) and not canPaint(edit,POINT(x:a.left-2,y:inside.y))

suite "plain Win32 visible overflow":
  test "actual hole and overlap pick different HWNDs, stable EDIT survives clipping and z order changes":
    var visible = true
    var backFirst = false
    var clicks = 0
    let f = mounted(proc(): Node =
      # Both siblings start at y=0 regardless of order. Their children are
      # still actual descendants, not top-level or reparented popup windows.
      let slot = style({"width":"80", "height":"0", "overflow":"visible"})
      let front = column(@[overflowPanel(visible, proc(e: Event) = inc clicks)], key="front", styles=slot)
      let back = column(@[button("underneath", key="under",
        styles=style({"width":"80","height":"64"}))], key="back", styles=slot)
      column((if backFirst: @[back,front] else: @[front,back]), key="page"))
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host, SW_SHOW)
    require SetWindowPos(host, nil, 0,0,0,0, 0x0003) != 0 # show this test owner on top
    let edit = findText(host,"retained")
    let over = findText(host,"overflow action")
    let under = findText(host,"underneath")
    require edit != nil and over != nil and under != nil
    let panel = GetParent(edit)
    require panel == GetParent(over) and panel != host
    let dpi = int32(GetDpiForWindow(host))
    proc point(x,y: int32): POINT =
      result = POINT(x:(x*dpi+48) div 96, y:(y*dpi+48) div 96)
      require ClientToScreen(host, addr result) != 0
    let overlap = point(40,40)
    let hole = point(40,24)
    proc checkShape() =
      let region = CreateRectRgn(0,0,0,0)
      require region != nil
      defer: check DeleteObject(cast[HGDIOBJ](region)) != 0
      require readWindowRegion(panel, region) == 3 # COMPLEXREGION (not the hull)
      for sample in [(overlap,true),(hole,false)]:
        var local = sample[0]
        require ScreenToClient(panel, addr local) != 0
        check (regionContains(region,local.x,local.y) != 0) == sample[1]
    checkShape()
    require hitAt(hole) == under
    check canPaint(over,overlap) and canPaint(under,hole)
    check not canPaint(under,overlap)
    let hit = hitAt(overlap)
    require hit == over
    discard SendMessageW(hit, BM_CLICK, 0, 0)
    f.s.drainEvents()
    check clicks == 1
    discard SetFocus(edit)
    require GetFocus() == edit
    discard SendMessageW(edit, EM_SETSEL, 1, 5)
    proc retained() =
      check findText(host,"retained") == edit and GetParent(edit) == panel
      check GetFocus() == edit and nativeText(edit) == "retained"
      check SendMessageW(edit,EM_GETSEL,0,0) == LRESULT(1 or (5 shl 16))
    visible = false
    require f.runtime.refresh()
    retained()
    check hitAt(overlap) == under
    visible = true
    require f.runtime.refresh()
    retained()
    checkShape()
    check hitAt(overlap) == over
    backFirst = true
    require f.runtime.refresh()
    retained()
    check hitAt(overlap) == under
    check canPaint(under,overlap) and not canPaint(over,overlap)

  test "offscreen parent exposes only the returning EDIT fragment inside a hidden ancestor":
    var visible = true
    let f = mounted(proc(): Node =
      let overflow = if visible: "visible" else: "hidden"
      column(@[row(@[text("", key="spacer", styles=style({"width":"120","height":"0"})),
        column(@[row(@[input("returning", key="edit", styles=style({"width":"60","height":"25"}))],
          key="inner", styles=style({"width":"55","height":"10","overflow":overflow}))],
          key="outside", styles=style({"width":"10","height":"18","align":"end","overflow":overflow}))],
        key="limit", styles=style({"width":"95","height":"50"}))], key="page"))
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host, SW_SHOW)
    require SetWindowPos(host,nil,0,0,0,0,0x0003) != 0
    let edit = findText(host, "returning")
    require edit != nil
    let inner = GetParent(edit)
    let outside = GetParent(inner)
    let dpi = int32(GetDpiForWindow(host))
    proc px(dip: int32): int32 = (dip*dpi + 48) div 96
    var origin: POINT
    require ClientToScreen(host, addr origin) != 0
    let inside = POINT(x:origin.x+px(85), y:origin.y+px(5))
    let beyond = POINT(x:origin.x+px(105), y:inside.y)
    proc checkFragment() =
      var rect: RECT
      require GetWindowRect(edit, addr rect) != 0
      check rect.left == origin.x+px(75) and rect.right == origin.x+px(135)
      require GetWindowRect(outside, addr rect) != 0
      check rect.left == origin.x+px(75) and rect.right == origin.x+px(95)
      check hitAt(inside) == edit and hitAt(beyond) != edit
    checkFragment()
    discard SetFocus(edit)
    require GetFocus() == edit
    discard SendMessageW(edit, EM_SETSEL, 1, 4)
    visible = false
    require f.runtime.refresh()
    let empty = CreateRectRgn(0,0,0,0)
    require empty != nil
    defer: check DeleteObject(cast[HGDIOBJ](empty)) != 0
    check readWindowRegion(edit,empty) == 1 # NULLREGION, not SW_HIDE
    check hitAt(inside) != edit and GetFocus() == edit
    visible = true
    require f.runtime.refresh()
    checkFragment()
    check GetParent(edit) == inner and GetFocus() == edit
    check nativeText(edit) == "returning" and SendMessageW(edit,EM_GETSEL,0,0) == LRESULT(1 or (4 shl 16))

  test "cross-parent move involving an accepted visible branch rejects before touching HWNDs":
    let f = mounted(proc(): Node =
      column(@[overflowPanel(true), column(@[],key="other")], key="page"))
    defer: f.h.destroyHost()
    let edit = findText(f.h.windowHandle,"retained")
    require edit != nil
    let parent = GetParent(edit)
    let h = f.s.handleFor(f.runtime.find("edit").id)
    let other = f.s.handleFor(f.runtime.find("other").id)
    let batch = UpdateBatch(isDelta:true, revision:f.runtime.acceptedRevision+1,
      ops: @[UpdateOp(kind:opMove,handle:h,parent:other,index:0)])
    let before = f.win.diagnostics
    expect UiError: f.win.asBackend.prepare(batch)
    f.win.asBackend.discardPrepared()
    check f.win.diagnostics.creates == before.creates and GetParent(edit) == parent
    check f.s.acceptedEntities[h].parent != other

  test "rejected union deletes both owned regions, restores hidden model and retries":
    var actionWidth = "60"
    var rejectInstall = false
    var visible, reject, transferred, scratchFreed, transferredDeleted: bool
    var badDest, badPart, goodDest, goodPart: HRGN
    var freedDest, freedPart: bool
    var c = systemWin32Calls()
    let combine = c.unionRegion
    let install = c.setRegion
    let release = c.deleteObject
    c.unionRegion = proc(dest, part: HRGN): int32 =
      if reject:
        reject = false
        badDest = dest; badPart = part
        setLastError(5)
        return 0
      goodDest = dest; goodPart = part
      combine(dest,part)
    c.setRegion = proc(w: HWND, r: HRGN, redraw: BOOL): int32 =
      if rejectInstall and r == goodDest:
        rejectInstall = false
        badDest = r; badPart = goodPart
        freedDest = false; freedPart = false
        setLastError(5)
        return 0
      result = install(w,r,redraw)
      if r == goodDest and result != 0: transferred = true
    c.deleteObject = proc(obj: HGDIOBJ): BOOL =
      result = release(obj)
      let r = cast[HRGN](obj)
      if result != 0:
        if r == badDest: freedDest = true
        if r == badPart: freedPart = true
        if r == goodPart and transferred: scratchFreed = true
        if r == goodDest and transferred: transferredDeleted = true
    let f = mounted(proc(): Node = column(@[overflowPanel(visible, actionWidth=actionWidth)], key="page"), c)
    defer: f.h.destroyHost()
    discard ShowWindow(f.h.windowHandle, SW_SHOW)
    let before = f.runtime.acceptedRevision
    visible = true; reject = true
    expect UiError: discard f.runtime.refresh()
    check f.runtime.acceptedRevision == before and not f.s.faulted
    check badDest != nil and badPart != nil and freedDest and freedPart
    let panelId = f.s.handleFor(f.runtime.find("panel").id)
    check not f.s.acceptedEntities[panelId].props.layout.visibleOverflow
    check IsWindowVisible(findText(f.h.windowHandle,"overflow action")) == 0
    require f.runtime.refresh()
    check f.s.acceptedEntities[panelId].props.layout.visibleOverflow
    check transferred and scratchFreed and not transferredDeleted

    # A later failed transfer restores the already-complex accepted region,
    # not the newer width or a rectangular fallback.
    let accepted = f.runtime.acceptedRevision
    actionWidth = "72"; rejectInstall = true
    expect UiError: discard f.runtime.refresh()
    check f.runtime.acceptedRevision == accepted and not f.s.faulted
    check not rejectInstall and freedDest and freedPart
    let restored = findText(f.h.windowHandle, "overflow action")
    require restored != nil and IsWindowVisible(restored) != 0
    let region = CreateRectRgn(0,0,0,0)
    require region != nil
    defer: check DeleteObject(cast[HGDIOBJ](region)) != 0
    check readWindowRegion(GetParent(restored),region) == 3
    var rect: RECT
    require GetWindowRect(restored, addr rect) != 0
    check rect.right - rect.left == (60*int32(GetDpiForWindow(restored))+48) div 96

proc currentObject(dc:HDC,kind:UINT): HGDIOBJ
  {.stdcall,importc:"GetCurrentObject",dynlib:"gdi32.dll",raises:[].}

proc installedFont(w: HWND): HFONT =
  cast[HFONT](SendMessageW(w,WM_GETFONT,0,0))

proc fontDescriptor(font: HFONT): LOGFONTW =
  require font != nil
  require GetObjectW(cast[HGDIOBJ](font),int32(sizeof(result)),addr result) == int32(sizeof(result))

proc descriptor(w: HWND): LOGFONTW = fontDescriptor(installedFont(w))

proc fontBox(w: HWND): tuple[width,height:int32] =
  var rect: RECT
  require GetWindowRect(w,addr rect) != 0
  (rect.right-rect.left,rect.bottom-rect.top)

proc sampleInk(dc:HDC):DWORD {.stdcall,dynlib:"gdi32.dll",importc:"GetTextColor",raises:[].}
proc samplePixel(dc:HDC,x,y:int32):DWORD {.stdcall,dynlib:"gdi32.dll",importc:"GetPixel",raises:[].}

proc parentInk(w:HWND):DWORD =
  let dc=GetDC(w)
  require dc!=nil
  defer: check ReleaseDC(w,dc)!=0
  require SendMessageW(GetParent(w),0x0138,cast[WPARAM](dc),cast[LPARAM](w))!=0
  sampleInk(dc)

proc hasPaintedInk(w:HWND, ink:DWORD):bool =
  let dc=GetDC(w)
  require dc!=nil
  defer: check ReleaseDC(w,dc)!=0
  var r:RECT
  require GetClientRect(w,addr r)!=0
  for y in 0'i32..<r.bottom:
    for x in 0'i32..<r.right:
      if samplePixel(dc,x,y)==ink: return true

proc captionPixels(w:HWND, label:string):tuple[width,height:int32] =
  # Independent HWND reference in physical pixels. ASCII fixture strings:
  # UTF-16 length is their byte length, not the number of UTF-8 bytes in general.
  let dc=GetDC(w)
  require dc!=nil
  defer:check ReleaseDC(w,dc)!=0
  let font=installedFont(w)
  let old=SelectObject(dc,cast[HGDIOBJ](font))
  require old!=nil and cast[int](old)!= -1
  defer:check SelectObject(dc,old)==cast[HGDIOBJ](font)
  var metrics:TEXTMETRICW
  require GetTextMetricsW(dc,addr metrics)!=0
  result.height=metrics.tmHeight
  for part in [label," "]:
    let wide=newWideCString(part)
    var size:SIZE
    require GetTextExtentPoint32W(dc,cast[WidePtr](unsafeAddr wide[0]),int32(part.len),addr size)!=0
    result.width+=size.cx
    result.height=max(result.height,size.cy)

suite "stock checkbox caption font":
  test "real two-state BUTTON uses its installed caption font without scaling the check glyph":
    for theme in [systemTheme,workbenchDark]:
      var calls=systemWin32Calls()
      let create=calls.createFont;let release=calls.deleteObject;let send=calls.send
      var owned:HashSet[pointer]
      var allocations,deletions,changes,pendingWrites:int
      var primary,peer:HWND
      var watch=false
      var inUse=false
      calls.createFont=proc(lf:ptr LOGFONTW):HFONT =
        result=create(lf)
        if result!=nil:
          inc allocations
          owned.incl(cast[pointer](result))
      calls.deleteObject=proc(obj:HGDIOBJ):BOOL =
        let font=cast[pointer](obj) in owned
        if font:
          for w in [primary,peer]:
            if w!=nil and IsWindow(w)!=0 and cast[pointer](installedFont(w))==cast[pointer](obj):
              inUse=true
        result=release(obj)
        if font and result!=0:
          inc deletions
          owned.excl(cast[pointer](obj))
      calls.send=proc(w:HWND,msg:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
        if watch and w==primary and msg==BM_SETCHECK:inc pendingWrites
        send(w,msg,wp,lp)
      var d:Styles
      const caption = "Ag W"
      let wideCaption = newWideCString(caption)
      let extent = calls.textExtent
      var measuredFonts: seq[HFONT]
      calls.textExtent = proc(dc:HDC,text:WidePtr,count:int32,size:ptr SIZE):BOOL =
        if count == caption.len and equalMem(text, unsafeAddr wideCaption[0], caption.len*sizeof(WCHAR)):
          measuredFonts.add(cast[HFONT](currentObject(dc,6))) # OBJ_FONT during actual caption measurement
        extent(dc,text,count,size)
      var label=caption
      var sawChecked=false
      let f=mounted(proc():Node=column(@[
        checkbox(label,false,key="c",styles=d,onChange=proc(e:Event)=
          sawChecked=e.checked;inc changes), # intentionally keep accepted model false
        core.ui(NodeKind.checkbox,key="peer",text="Peer",styles=d)],styles=style({"align":"start"})),calls,theme)
      try:
        let root=f.h.windowHandle
        discard ShowWindow(root,SW_SHOW)
        primary=findText(root,label);peer=findText(root,"Peer")
        require primary!=nil and peer!=nil
        for w in [primary,peer]:
          check nativeClass(w).toLowerAscii=="button"
          check (GetWindowLongW(w,GWL_STYLE) and 15)==int32(BS_AUTOCHECKBOX)
          check SendMessageW(w,BM_GETCHECK,0,0)==0
        discard SetFocus(primary)
        require GetFocus()==primary
        let base=installedFont(primary)
        let baseLf=descriptor(primary)
        let baseBox=fontBox(primary)
        let chrome=baseBox.width-captionPixels(primary,label).width
        let baseCount=owned.len
        require chrome>0 and base==installedFont(peer)
        for (weight,number) in [("normal",400),("medium",500),("semibold",600),("bold",700)]:
          measuredFonts.setLen(0)
          d=style({"font_size":"32.5","weight":weight})
          require f.runtime.refresh()
          let font=installedFont(primary)
          let lf=descriptor(primary)
          require font!=nil and measuredFonts.len>0
          for observed in measuredFonts: check observed==font
          check font!=base and font==installedFont(peer)
          check lf.lfHeight== -int32(round(32.5*float64(GetDpiForWindow(primary))/96)) and lf.lfWeight==number
          let glyphText=captionPixels(primary,label)
          let box=fontBox(primary)
          check abs(box.width-(chrome+glyphText.width))<=1
          check box.height>=glyphText.height-1 and box.width>baseBox.width
          check findText(root,label)==primary and GetFocus()==primary and changes==0
          check owned.len==baseCount+1 and not inUse
        # A real BM_CLICK is observed through the parent BN_CLICKED. Refresh an
        # unrelated caption before the official drain: no intermediate model write.
        discard SendMessageW(primary,BM_CLICK,0,0)
        require SendMessageW(primary,BM_GETCHECK,0,0)==1 and changes==0
        watch=true
        label="New W"
        require f.runtime.refresh()
        watch=false
        check pendingWrites==0 and SendMessageW(primary,BM_GETCHECK,0,0)==1
        f.s.drainEvents()
        check changes==1 and sawChecked and SendMessageW(primary,BM_GETCHECK,0,0)==0
        for n in 16..39:
          d["font_size"] = $n
          require f.runtime.refresh()
          check installedFont(primary)==installedFont(peer) and owned.len==baseCount+1
        d=default(Styles)
        label="Ag W"
        require f.runtime.refresh()
        f.s.drainEvents()
        check findText(root,label)==primary and GetFocus()==primary and changes==1
        check installedFont(primary)==base and descriptor(primary)==baseLf
        check fontBox(primary)==baseBox and owned.len==baseCount and not inUse
      finally:f.h.destroyHost()
      check owned.len==0 and allocations==deletions and not inUse

  test "post-WM_SETFONT failure replays the accepted checked caption and permits retry":
    var c=systemWin32Calls()
    let send=c.send
    var target:HWND
    var requested,delivered:HFONT
    var applied:LOGFONTW
    var bytesRead:int32
    c.send=proc(w:HWND,msg:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
      result=send(w,msg,wp,lp)
      if w==target and msg==WM_SETFONT and target!=nil:
        target=nil
        requested=cast[HFONT](wp)
        delivered=installedFont(w)
        bytesRead=GetObjectW(cast[HGDIOBJ](delivered),int32(sizeof(applied)),addr applied)
        raise newException(UiError,"after WM_SETFONT checkbox")
    var size="18"
    let f=mounted(proc():Node=checkbox("Restore",true,key="c",
      styles=style({"font_size":size,"weight":"medium"})),c,workbenchDark)
    defer:f.h.destroyHost()
    let root=f.h.windowHandle
    target=findText(root,"Restore")
    require target!=nil
    let dpi=float64(GetDpiForWindow(target))
    let before=descriptor(target)
    require before.lfHeight== -int32(round(18*dpi/96)) and before.lfWeight==500
    let rev=f.runtime.acceptedRevision
    let gen=f.s.mountGeneration
    size="32"
    expect UiError:discard f.runtime.refresh()
    require delivered!=nil and delivered==requested and bytesRead==int32(sizeof(applied))
    check applied.lfHeight== -int32(round(32*dpi/96)) and applied.lfWeight==500
    require not f.s.faulted and f.runtime.acceptedRevision==rev and f.s.mountGeneration==gen+1
    let restored=findText(root,"Restore")
    require restored!=nil
    check descriptor(restored)==before and SendMessageW(restored,BM_GETCHECK,0,0)==1
    require f.runtime.refresh()
    check descriptor(restored).lfHeight== -int32(round(32*float64(GetDpiForWindow(restored))/96))
    check descriptor(restored).lfWeight==500 and SendMessageW(restored,BM_GETCHECK,0,0)==1

suite "typed native control fonts":
  test "public counter app keeps its 28 DIP bold heading and 64 DIP counter on click":
    let f = mountedApp(counterApp())
    defer: f.h.destroyHost()
    let root = f.h.windowHandle
    let heading = findText(root,"Leaf 计数器")
    let count = findText(root,"0")
    let add = findText(root,"增加 +1")
    require heading != nil and count != nil and add != nil
    let dpi = float64(GetDpiForWindow(root))
    check descriptor(heading).lfHeight == -int32(round(28*dpi/96)) and descriptor(heading).lfWeight == 700
    check descriptor(count).lfHeight == -int32(round(64*dpi/96))
    let footer = findText(root,"界面和业务逻辑由 Nim 定义")
    require footer != nil
    discard ShowWindow(root,SW_SHOW)
    require SetWindowPos(root,nil,0,0,0,0,0x0003)!=0
    proc checkInks() =
      require RedrawWindow(root,nil,nil,0x185)!=0
      if not highContrastActive():
        check parentInk(count)==colorRef(0x93c5fd)
        check parentInk(footer)==colorRef(0x9ca3af)
        check hasPaintedInk(count,colorRef(0x93c5fd)) # actual large digit, not only the parent reply
    checkInks()
    let font = installedFont(count)
    discard SendMessageW(add,BM_CLICK,0,0)
    f.s.drainEvents()
    discard f.runtime.flush()
    check findText(root,"1") == count and installedFont(count) == font
    checkInks()

  test "multiline EDIT measures with its bound font and does not borrow single-line margins":
    for theme in [workbenchDark, systemTheme, shadcnDark]:
      var calls = systemWin32Calls()
      let adjust = calls.adjustRect
      let metrics = calls.textMetrics
      let send = calls.send
      let create = calls.createWindow
      var dcFont, marginFont: HFONT
      var marginDpi: UINT
      var marginWindow: HWND
      var created: seq[DWORD]
      var adjusted: DWORD
      var recording = false
      calls.adjustRect = proc(rect:ptr RECT,style:DWORD,menu:BOOL,ex:DWORD,dpi:UINT):BOOL =
        if recording: adjusted = style
        adjust(rect,style,menu,ex,dpi)
      calls.textMetrics = proc(dc:HDC, value:ptr TEXTMETRICW): BOOL =
        if recording: dcFont = cast[HFONT](currentObject(dc,6)) # OBJ_FONT
        metrics(dc,value)
      calls.send = proc(w:HWND,msg:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
        if recording and msg == EM_GETMARGINS:
          marginWindow = w
          marginFont = installedFont(w)
          marginDpi = GetDpiForWindow(w)
        send(w,msg,wp,lp)
      calls.createWindow = proc(ex:DWORD,cls,title:WidePtr,style:DWORD,x,y,cx,cy:int32,
          parent:HWND,menu:HMENU,instance:HINSTANCE,param:pointer):HWND =
        if recording: created.add(style)
        create(ex,cls,title,style,x,y,cx,cy,parent,menu,instance,param)
      var font: Styles
      var mainEdit: HWND
      var enableCalls = 0
      let enable = calls.enable
      calls.enable = proc(w:HWND, state:BOOL):BOOL =
        if mainEdit != nil and w == mainEdit: inc enableCalls
        enable(w,state)
      let f = mounted(proc():Node =
        var fixed = font
        fixed["height"] = "42"
        var fill = font
        fill["height"] = "full"
        column(@[input("same",multiline=true,key="body",styles=font,resetToken=3),
          input("same",key="single"),input("fixed",multiline=true,key="fixed",styles=fixed),
          column(@[input("fill",multiline=true,key="fill",styles=fill)],styles=style({"height":"75"}))]),calls,theme)
      try:
        let body = f.s.acceptedEntities[f.s.handleFor(f.runtime.find("body").id)]
        let single = f.s.acceptedEntities[f.s.handleFor(f.runtime.find("single").id)]
        var w, peer: HWND
        for edit in findClass(f.h.windowHandle,"EDIT"):
          if nativeText(edit) != "same": continue
          if (GetWindowLongW(edit,GWL_STYLE) and 4) != 0: w = edit
          else: peer = edit
        require w != nil and peer != nil
        let bound = installedFont(w)
        require bound != nil
        let dpi = float64(GetDpiForWindow(w))
        let offered = DipSize(width:321,height:123)
        recording = true
        let measured = f.win.measureControl(body,offered)
        check marginWindow == w and dcFont == bound and marginFont == bound
        let liveStyle = adjusted
        check created.len == 0
        marginWindow = nil
        discard f.win.measureControl(single,offered)
        check marginWindow == peer
        marginWindow = nil
        discard f.win.measureControl(body,offered)
        check marginWindow == nil # now a hit for the multiline entry, too
        var future = body
        future.handle = NoHandle # prepared HWND unavailable
        future.props.control.value = some("line 1\nline 2\nline 3")
        check f.win.measureControl(future,offered).height == measured.height
        require created.len == 1
        let style = created[0]
        check style == adjusted and style == liveStyle
        let required = WS_VSCROLL or 4'u32 or 0x40'u32 or 0x1000'u32
        check (style and required) == required and (style and 0x80'u32) == 0
        check ((style and WS_BORDER) != 0) == (theme == systemTheme or highContrastActive())
        check marginWindow != w and IsWindow(marginWindow) == 0
        check dcFont == bound and marginFont == bound and installedFont(w) == bound
        if theme == shadcnDark:
          # Neutral multiline EDIT uses the reading font for both variants.
          var candidate = body
          candidate.props.control.variant = some(variantPrimary)
          discard ShowWindow(f.h.windowHandle,SW_SHOW)
          discard SetFocus(w)
          require GetFocus() == w
          discard SendMessageW(w,EM_SETSEL,1,3)
          let undo = SendMessageW(w,EM_CANUNDO,0,0)
          let before = f.win.diagnostics
          marginWindow = nil
          check f.win.measureControl(candidate,offered) == measured
          check marginWindow == w and dcFont == bound and marginFont == bound and created.len == 1
          marginWindow = nil
          check f.win.measureControl(candidate,offered) == measured
          check marginWindow == nil and created.len == 1

          # A distinct prospective font at the same key must miss the cache
          # and use a detached EDIT while the accepted HWND stays focused.
          candidate.props.decoration.fontSize = some(24.0)
          check f.win.measureControl(candidate,offered).height > measured.height
          check created.len == 2 and created[1] == style
          check dcFont != bound and marginFont == dcFont and installedFont(w) == bound
          check fontDescriptor(dcFont).lfHeight == -int32(round(24*dpi/96))
          check marginWindow != nil and marginWindow != w and IsWindow(marginWindow) == 0
          check nativeText(w) == "same" and SendMessageW(w,EM_CANUNDO,0,0) == undo
          check GetFocus() == w and SendMessageW(w,EM_GETSEL,0,0) == 0x00030001
          let after = f.win.diagnostics
          check (after.creates,after.setTexts,after.layouts) == (before.creates,before.setTexts,before.layouts)
        # Measure the prospective styled candidate before installing it. Only
        # the detached stock EDIT may receive the future font at this point.
        mainEdit = w
        let base = descriptor(w)
        let fixed = findText(f.h.windowHandle,"fixed")
        let fill = findText(f.h.windowHandle,"fill")
        require fixed != nil and fill != nil
        let baseline = (fontBox(w).height,fontBox(fixed).height,fontBox(fill).height)
        if theme == workbenchDark: check base.lfHeight == -int32(round(16*dpi/96))
        elif theme == shadcnDark:
          check base.lfHeight == -int32(round(16*dpi/96))
          check descriptor(peer).lfHeight == -int32(round(14*dpi/96))
        else: check base == descriptor(peer)
        check abs(float64(baseline[1]) - 42*dpi/96) <= 1
        check abs(float64(baseline[2]) - 75*dpi/96) <= 1
        discard ShowWindow(f.h.windowHandle,SW_SHOW)
        discard SetFocus(w)
        discard SendMessageW(w,EM_SETSEL,1,3)
        let before = f.win.diagnostics
        font = style({"font_size":"32.5","weight":"medium"})
        var styled = body
        styled.props.decoration = normalizeProps(input("same",multiline=true,styles=font)).decoration
        let n = created.len
        let hidden = f.win.measureControl(styled,offered)
        require created.len == n+1 and created[^1] == liveStyle
        let proposed = dcFont
        check proposed != bound and marginFont == proposed and installedFont(w) == bound
        check IsWindow(marginWindow) == 0 and float64(marginDpi) == dpi
        recording = false
        require f.runtime.refresh()
        check installedFont(w) == proposed
        let lf = descriptor(w)
        check lf.lfHeight == -int32(round(32.5*dpi/96)) and lf.lfWeight == 500
        check lf.lfFaceName == base.lfFaceName
        check (fontBox(fixed).height,fontBox(fill).height) == (baseline[1],baseline[2])
        check fontBox(w).height > baseline[0]
        check abs(float64(fontBox(w).height)-hidden.height*dpi/96) <= 1
        recording = true
        marginWindow = nil
        let live = f.win.measureControl(f.s.acceptedEntities[body.handle],DipSize(width:322,height:123))
        check live == hidden and marginWindow == w and marginFont == proposed and dcFont == proposed
        recording = false
        for pair in [("bold",700),("semibold",600),("normal",400)]:
          font = style({"weight":pair[0]})
          require f.runtime.refresh()
          check descriptor(w).lfWeight == int32(pair[1]) and descriptor(w).lfHeight == base.lfHeight
        font = default(Styles)
        require f.runtime.refresh()
        check installedFont(w) == bound and descriptor(w) == base
        check (fontBox(w).height,fontBox(fixed).height,fontBox(fill).height) == baseline
        check enableCalls == 0 and GetFocus() == w
        check nativeText(w) == "same" and SendMessageW(w,EM_GETSEL,0,0) == 0x00030001
        check f.win.diagnostics.creates == before.creates and f.win.diagnostics.setTexts == before.setTexts
        check f.s.acceptedEntities[body.handle].props.control == body.props.control
      finally: f.h.destroyHost()

  test "actual fonts drive wrapped STATIC, EDIT and BUTTON; updates retire only unused fonts":
    var size, weight: string
    var value = "editable"
    let words = "word wrap word wrap word wrap"
    proc fontPage(): Node =
      var d: Styles
      if size.len != 0: d["font_size"] = size
      if weight.len != 0: d["weight"] = weight
      var bounded = d
      bounded["width"] = "110"
      column(@[input(value, key="edit", styles=d, onChange=proc(e: Event) = value=e.value),
        button("Grow", key="btn", styles=d, variant="default"),
        text(words,key="wrap",styles=bounded), text("unaffected",key="plain")])
    var c = systemWin32Calls()
    let create = c.createFont
    let release = c.deleteObject
    var owned: HashSet[pointer]
    var watched: seq[HWND]
    var deletedInUse = false
    c.createFont = proc(lf: ptr LOGFONTW): HFONT =
      result = create(lf)
      if result != nil: owned.incl(cast[pointer](result))
    c.deleteObject = proc(obj: HGDIOBJ): BOOL =
      if cast[pointer](obj) in owned:
        for w in watched:
          if IsWindow(w) != 0 and cast[pointer](installedFont(w)) == cast[pointer](obj): deletedInUse=true
      result = release(obj)
      if result != 0: owned.excl(cast[pointer](obj))
    let f = mounted(fontPage,c)
    defer: f.h.destroyHost()
    let host = f.h.windowHandle
    discard ShowWindow(host,SW_SHOW)
    let edit = findText(host,value)
    let btn = findText(host,"Grow")
    let wrapped = findText(host,words)
    let plain = findText(host,"unaffected")
    require edit != nil and btn != nil and wrapped != nil and plain != nil
    watched = @[edit,btn,wrapped,plain]
    let base = descriptor(plain)
    let baseFont = installedFont(plain)
    let start = [fontBox(edit),fontBox(btn),fontBox(wrapped)]
    let baseCount = owned.len
    discard SetFocus(edit)
    require GetFocus() == edit
    discard SendMessageW(edit,EM_SETSEL,2,5)
    size = "32"
    require f.runtime.refresh()
    let chosen = installedFont(edit)
    require chosen != baseFont and chosen == installedFont(btn) and chosen == installedFont(wrapped)
    let large = descriptor(edit)
    let dpi = int32(GetDpiForWindow(host))
    check large.lfHeight == -int32(round(32.0*float64(dpi)/96))
    check large.lfWeight == base.lfWeight and large.lfFaceName == base.lfFaceName
    check fontBox(edit).width > start[0].width and fontBox(edit).height > start[0].height
    check fontBox(btn).width > start[1].width and fontBox(btn).height > start[1].height
    check fontBox(wrapped).width == start[2].width and fontBox(wrapped).height > start[2].height
    # Independent stock measurements with the selected HWND font, not the cache.
    var ideal: SIZE
    require SendMessageW(btn,BCM_GETIDEALSIZE,0,cast[LPARAM](addr ideal)) != 0
    check abs(fontBox(btn).width-ideal.cx) <= 1 and abs(fontBox(btn).height-ideal.cy) <= 1
    block:
      let dc = GetDC(wrapped)
      require dc != nil
      defer: check ReleaseDC(wrapped,dc) != 0
      let old = SelectObject(dc,cast[HGDIOBJ](chosen))
      require old != nil and cast[int](old) != -1
      defer: check SelectObject(dc,old) == cast[HGDIOBJ](chosen)
      let caption = newWideCString(words)
      var r = RECT(right:fontBox(wrapped).width)
      require DrawTextW(dc,cast[WidePtr](unsafeAddr caption[0]),int32(words.len),addr r,
        DT_CALCRECT or DT_WORDBREAK or DT_NOPREFIX) != 0
      check abs(fontBox(wrapped).height-(r.bottom-r.top)) <= 1
    check SendMessageW(edit,EM_GETSEL,0,0) == LRESULT(2 or (5 shl 16))
    check GetFocus() == edit and findText(host,value) == edit
    discard SendMessageW(edit,0x0102,WPARAM(ord('Z')),0) # WM_CHAR replaces the retained selection
    check nativeText(edit) == "edZble"
    f.s.drainEvents()
    discard f.runtime.refresh() # publish the controlled fixture value
    check value == "edZble" and nativeText(edit) == value
    for pair in [("normal",400),("medium",500),("semibold",600),("bold",700)]:
      weight = pair[0]
      require f.runtime.refresh()
      for w in [edit,btn,wrapped]: check descriptor(w).lfWeight == int32(pair[1])
    let warmGdi = GetGuiResources(GetCurrentProcess(),0)
    for n in 18..45:
      size = $n
      require f.runtime.refresh()
      check installedFont(plain) == baseFont and descriptor(plain) == base
      check owned.len <= baseCount + 1 # actual CreateFontIndirectW/DeleteObject receipts
    check GetGuiResources(GetCurrentProcess(),0) <= warmGdi+2
    size = ""
    require f.runtime.refresh()
    check descriptor(edit).lfHeight == base.lfHeight and descriptor(edit).lfWeight == 700
    weight = ""
    require f.runtime.refresh()
    check installedFont(edit) == baseFont and installedFont(btn) == baseFont
    check fontBox(wrapped) == start[2] and GetFocus() == edit
    check owned.len == baseCount and not deletedInUse
    f.h.destroyHost()
    check owned.len == 0 and not deletedInUse

  test "theme and DPI invalidation rebind styled fonts without replacing the EDIT":
    var weight = ""
    let f = mounted(proc(): Node =
      var d = style({"font_size":"21"})
      if weight.len != 0: d["weight"] = weight
      column(@[input("styled",key="s",styles=d,variant="primary"),
        input("role base",key="b",variant="primary")]), theme=shadcnLight)
    defer: f.h.destroyHost()
    let owner = f.h.windowHandle
    discard ShowWindow(owner,SW_SHOW)
    let edit = findText(owner,"styled")
    let peer = findText(owner,"role base")
    require edit != nil and peer != nil
    let old = descriptor(edit)
    let inherited = descriptor(peer)
    check old.lfFaceName == inherited.lfFaceName and old.lfWeight == inherited.lfWeight
    discard SetFocus(edit)
    discard SendMessageW(edit,EM_SETSEL,1,4)
    weight = "medium"
    require f.runtime.refresh()
    let before = installedFont(edit)
    discard SendMessageW(owner,WM_THEMECHANGED,0,0)
    discard SendMessageW(owner,WM_DPICHANGED,0,0) # invalidate at current monitor DPI, not a simulated monitor move
    f.h.setSafeTick(proc() =
      let current = descriptor(edit)
      check installedFont(edit) != before and findText(owner,"styled") == edit
      check current.lfFaceName == inherited.lfFaceName and current.lfWeight == 500
      check current.lfHeight == -int32(round(21.0*float64(GetDpiForWindow(owner))/96))
      check descriptor(peer) == inherited and GetFocus() == edit
      check SendMessageW(edit,EM_GETSEL,0,0) == LRESULT(1 or (4 shl 16))
      f.h.requestClose())
    check f.h.pump() == 0

  test "font creation and post-install deletion failures restore the prior accepted font":
    for multi in [false,true]:
      var size = "15"
      var refuse = false
      var c = systemWin32Calls()
      var refuseOld: HGDIOBJ
      let delete = c.deleteObject
      c.deleteObject = proc(obj: HGDIOBJ): BOOL =
        if obj == refuseOld and obj != nil:
          refuseOld = nil
          setLastError(5)
          return 0
        delete(obj)
      let create = c.createFont
      c.createFont = proc(lf: ptr LOGFONTW): HFONT =
        if refuse:
          refuse = false
          setLastError(8)
          return nil
        create(lf)
      let f = mounted(proc(): Node = input("retry",key="edit",multiline=multi,styles=style({"font_size":size})),c)
      defer: f.h.destroyHost()
      let rev = f.runtime.acceptedRevision
      let previous = descriptor(findText(f.h.windowHandle,"retry"))
      size = "34"; refuse = true
      expect UiError: discard f.runtime.refresh()
      check not refuse and f.runtime.acceptedRevision == rev and not f.s.faulted
      check descriptor(findText(f.h.windowHandle,"retry")) == previous
      refuseOld = cast[HGDIOBJ](installedFont(findText(f.h.windowHandle,"retry")))
      var msg = ""
      try: discard f.runtime.refresh()
      except UiError as e: msg = e.msg
      check "DeleteObject styled font" in msg and "restore failed" notin msg
      check refuseOld == nil and f.runtime.acceptedRevision == rev and not f.s.faulted
      check descriptor(findText(f.h.windowHandle,"retry")) == previous
      require f.runtime.refresh()
      check descriptor(findText(f.h.windowHandle,"retry")).lfHeight < previous.lfHeight

suite "incremental native layout work":
  test "typed min/max updates preserve HWNDs and resize uses the real client area":
    var stage = 0
    let f = mounted(proc(): Node =
      var bounds = style({"width": "full", "height": "4"})
      if stage < 2:
        bounds["min_height"] = if stage == 0: "24" else: "32"
        bounds["max_width"] = if stage == 0: "180" else: "220"
      column(@[text("bounded", key="target", styles=bounds),
        text("fluid", key="fluid", styles=style({"width":"full", "height":"16"}))]))
    defer: f.h.destroyHost()
    let window = f.h.windowHandle
    let target = findText(window, "bounded")
    let fluid = findText(window, "fluid")
    require target != nil and fluid != nil
    proc extent(w: HWND): tuple[w,h: int32] =
      var r: RECT
      require GetWindowRect(w, addr r) != 0
      (r.right - r.left, r.bottom - r.top)
    let dpi = int32(GetDpiForWindow(window))
    proc px(dip: int32): int32 = (dip * dpi + 48) div 96
    check extent(target) == (px(180), px(24))
    stage = 1
    require f.runtime.refresh()
    check findText(window, "bounded") == target
    check extent(target) == (px(220), px(32))

    let before = extent(fluid)
    var outer: RECT
    require GetWindowRect(window, addr outer) != 0
    require SetWindowPos(window, nil, outer.left, outer.top,
      outer.right - outer.left + 64, outer.bottom - outer.top + 32, SWP_NOZORDER or SWP_NOACTIVATE) != 0
    var observed = false
    f.h.setSafeTick(proc() =
      # nativeTick consumed WM_SIZE before this ordinary safe turn.
      var client: RECT
      require GetClientRect(window, addr client) != 0
      check extent(target) == (px(220), px(32))
      check extent(fluid).w == client.right and client.right > before.w
      stage = 2
      require f.runtime.refresh()
      check findText(window, "bounded") == target
      check extent(target) == (client.right, px(4))
      observed = true
      f.h.requestClose())
    check f.h.pump() == 0
    check observed

  test "around and evenly switch on stable HWNDs, narrow then wide honors changed shrink":
    const caption = "alpha beta gamma delta alpha beta gamma delta alpha beta gamma delta"
    var evenly, shrinkFirst = false
    let f = mounted(proc(): Node =
      row(@[text(caption, key="a", styles=style({"width":"160",
          "flex_shrink": (if shrinkFirst: "1" else: "0")})),
        text("second", key="b", styles=style({"width":"80", "height":"24",
          "flex_shrink": (if shrinkFirst: "0" else: "1")}))], key="root",
        styles=style({"gap":"16", "justify": (if evenly: "evenly" else: "around")})))
    defer: f.h.destroyHost()
    let window = f.h.windowHandle
    let a = findText(window, caption)
    let b = findText(window, "second")
    require a != nil and b != nil
    let parent = GetParent(a)
    let dpi = int32(GetDpiForWindow(window))
    proc px(dip: int32): int32 = (dip * dpi + 48) div 96
    proc local(w: HWND): RECT =
      require GetWindowRect(w, addr result) != 0
      discard MapWindowPoints(nil, parent, cast[ptr POINT](addr result), 2)
    proc clientWidth(): int32 =
      var r: RECT
      require GetClientRect(parent, addr r) != 0
      r.right
    proc verifyWide() =
      let left = local(a)
      let right = local(b)
      let inner = right.left - left.right - px(16)
      check abs(left.right - left.left - px(160)) <= 1
      check abs(right.right - right.left - px(80)) <= 1
      check left.left > 0 and abs(left.left - (clientWidth()-right.right)) <= 1
      check abs(inner - left.left * (if evenly: 1 else: 2)) <= 2
    verifyWide()
    evenly = true
    require f.runtime.refresh()
    verifyWide()
    let wide = clientWidth()
    let wideHeight = local(a).bottom - local(a).top
    proc resizeTo(width: int32) =
      var outer, client: RECT
      require GetWindowRect(window, addr outer) != 0
      require GetClientRect(window, addr client) != 0
      require SetWindowPos(window, nil, outer.left, outer.top,
        outer.right-outer.left + width-client.right, outer.bottom-outer.top,
        SWP_NOACTIVATE or SWP_NOZORDER) != 0
    resizeTo(px(208))
    var phase = 0
    f.h.setSafeTick(proc() =
      if phase == 0:
        check abs(clientWidth()-px(208)) <= 1
        check local(a).left == 0 and abs(local(a).right-px(160)) <= 1
        check abs(local(b).left-px(176)) <= 1 and local(b).right == clientWidth()
        shrinkFirst = true
        require f.runtime.refresh()
        check local(a).left == 0 and abs(local(a).right-px(112)) <= 1
        check local(a).bottom - local(a).top > wideHeight
        check abs(local(b).left-px(128)) <= 1 and local(b).right == clientWidth()
        inc phase
        resizeTo(wide)
      else:
        check clientWidth() == wide
        verifyWide()
        check local(a).bottom - local(a).top == wideHeight
        check findText(window, caption) == a and findText(window, "second") == b
        inc phase
        f.h.requestClose())
    proc deadline(w: HWND, msg: UINT, id: UINT_PTR, now: DWORD) {.stdcall, raises: [].} =
      discard KillTimer(nil, id)
      PostQuitMessage(97)
    let timer = SetTimer(nil, 0, 10_000, deadline)
    require timer != 0
    defer: discard KillTimer(nil, timer)
    check f.h.pump() == 0
    check phase == 2

  test "max width changes native text wrapping and the following HWND position":
    const words = "one two three four five six seven eight nine ten eleven twelve"
    var narrow = false
    let f = mounted(proc(): Node =
      column(@[text(words, key="wrapped", styles=style({"width": "full",
        "max_width": (if narrow: "72" else: "280")})),
        text("following", key="following")]))
    defer: f.h.destroyHost()
    let wrapped = findText(f.h.windowHandle, words)
    let following = findText(f.h.windowHandle, "following")
    require wrapped != nil and following != nil
    var wide, small, after: RECT
    require GetWindowRect(wrapped, addr wide) != 0
    narrow = true
    require f.runtime.refresh()
    require GetWindowRect(wrapped, addr small) != 0
    require GetWindowRect(following, addr after) != 0
    check small.right - small.left < wide.right - wide.left
    check small.bottom - small.top > wide.bottom - wide.top
    check after.top == small.bottom

  test "ten changed fixed leaves do not lay out or touch a thousand native windows":
    var changed = false
    var positions, regions, shows: int
    var c = systemWin32Calls()
    let realPos = c.windowPos
    let realRegion = c.setRegion
    let realShow = c.showWindow
    c.windowPos = proc(w, after: HWND, x,y,width,height: int32, flags: UINT): BOOL =
      inc positions
      realPos(w, after, x,y,width,height,flags)
    c.setRegion = proc(w: HWND, r: HRGN, redraw: BOOL): int32 =
      inc regions
      realRegion(w,r,redraw)
    c.showWindow = proc(w: HWND, command: int32): BOOL =
      inc shows
      realShow(w,command)
    let f = mounted(proc(): Node =
      var children: seq[Node]
      for i in 0..<1000:
        children.add(text((if changed and i < 10: "new " else: "old ") & $i,
          key = "leaf" & $i, styles=style({"width":"80", "height":"1"})))
      column(children, key="root"), c)
    defer: f.h.destroyHost()
    let before = f.win.diagnostics
    positions = 0; regions = 0; shows = 0
    changed = true
    check f.runtime.refresh()
    check f.win.diagnostics.layouts == before.layouts
    check f.win.diagnostics.measures == before.measures
    check f.win.diagnostics.setTexts == before.setTexts + 10
    check positions == 0 and regions == 0 and shows == 0
    for i in 0..<10:
      check findText(f.h.windowHandle, "new " & $i) != nil

  test "single-line STATIC repaints once after the new width and clip are installed":
    const caption = "松石笔记摘要 — a long single line"
    var label, ordinary: HWND
    var events: seq[string]
    var c = systemWin32Calls()
    let position = c.windowPos
    let region = c.setRegion
    let invalidate = c.invalidate
    c.windowPos = proc(w, after: HWND, x,y,width,height: int32, flags: UINT): BOOL =
      result = position(w,after,x,y,width,height,flags)
      if w == label: events.add("position")
    c.setRegion = proc(w: HWND, r: HRGN, redraw: BOOL): int32 =
      result = region(w,r,redraw)
      if w == label: events.add("clip")
    c.invalidate = proc(w: HWND, rect: pointer, erase: BOOL): BOOL =
      if w == label: events.add(if rect == nil and erase != 0: "repaint" else: "partial")
      if w == ordinary: events.add("ordinary")
      invalidate(w,rect,erase)
    let f = mounted(proc(): Node =
      column(@[text(caption, key="excerpt", singleLine=true,
          styles=style({"width":"full", "height":"18"})),
        text("ordinary", key="other", styles=style({"width":"full", "height":"18"}))]), c, leafLight)
    defer: f.h.destroyHost()
    label = findText(f.h.windowHandle, caption)
    ordinary = findText(f.h.windowHandle, "ordinary")
    require label != nil and ordinary != nil
    check (GetWindowLongW(label, GWL_STYLE) and 0x4000) != 0 # SS_ENDELLIPSIS
    let ctx = f.h.context
    for width in [120.0, ctx.contentWidth]:
      let size = DipSize(width: width, height: ctx.contentHeight)
      events.setLen(0)
      f.win.relayout(size, int(ctx.scale * 96))
      check events == @["position", "clip", "repaint"]
      check IsWindow(label) != 0
      events.setLen(0)
      f.win.relayout(size, int(ctx.scale * 96))
      check events.len == 0

  test "identical geometry submits no position region visibility or order calls":
    var positions, regions, shows: int
    var c = systemWin32Calls()
    let realPos = c.windowPos
    let realRegion = c.setRegion
    let realShow = c.showWindow
    c.windowPos = proc(w, after: HWND, x,y,width,height: int32, flags: UINT): BOOL =
      inc positions
      realPos(w,after,x,y,width,height,flags)
    c.setRegion = proc(w: HWND, r: HRGN, redraw: BOOL): int32 =
      inc regions
      realRegion(w,r,redraw)
    c.showWindow = proc(w: HWND, command: int32): BOOL =
      inc shows
      realShow(w,command)
    let f = mounted(proc(): Node =
      column(@[text("stable", key="label"), button("button", key="button")], key="root"), c)
    defer: f.h.destroyHost()
    let ctx = f.h.context
    positions = 0; regions = 0; shows = 0
    f.win.relayout(DipSize(width:ctx.contentWidth, height:ctx.contentHeight), int(ctx.scale * 96))
    check positions == 0 and regions == 0 and shows == 0
    # A real clip change must still be applied, then become quiet again.
    f.win.relayout(DipSize(width:20, height:10), int(ctx.scale * 96))
    check regions > 0
    positions = 0; regions = 0; shows = 0
    f.win.relayout(DipSize(width:20, height:10), int(ctx.scale * 96))
    check positions == 0 and regions == 0 and shows == 0

suite "W-MAP11 DEFAULT STABLE PREPARE RECOVER SOURCE":
  test "all eleven stock kinds are real Unicode native children with actual state":
    let f=mounted(proc():Node=column(@[row(@[
      text("正文中文 😀",key="text"),tag("标签中文",key="tag",variant="default"),
      button("按钮",key="button",disabled=true),input("输入 😀",key="input",placeholder="提示"),
      checkbox("复选",true,key="check"),switch("开关",false,key="toggle"),
      progress(42,key="progress"),spinner(key="spinner"),separator(key="separator")],key="row")],key="root"))
    defer:f.h.destroyHost()
    let children=descendants(f.h.windowHandle)
    check children.len==11
    check f.win.diagnostics.liveWindows==11
    check f.win.diagnostics.liveSubclasses==11
    check f.win.diagnostics.liveFonts>0
    check findText(f.h.windowHandle,"正文中文 😀")!=nil
    let edits=findClass(f.h.windowHandle,"EDIT");check edits.len==1
    if edits.len==1:
      check nativeText(edits[0])=="输入 😀"
      check SendMessageW(edits[0],WM_GETFONT,0,0)!=0
    let button=findText(f.h.windowHandle,"按钮");check button!=nil
    if button!=nil:check IsWindowEnabled(button)==0
    let checked=findText(f.h.windowHandle,"复选");check checked!=nil
    if checked!=nil:check SendMessageW(checked,BM_GETCHECK,0,0)==1
    let progress=findClass(f.h.windowHandle,"msctls_progress32");check progress.len==2
    var marquee,determinate:int
    for window in progress:
      if (DWORD(GetWindowLongW(window,GWL_STYLE)) and PBS_MARQUEE)!=0:inc marquee
      else:inc determinate;check SendMessageW(window,PBM_GETPOS,0,0)==42
    check marquee==1 and determinate==1

  test "full typed property removal restores native defaults and accepted is metadata only":
    let f=mounted(proc():Node=column(@[
      button("old",key="b",disabled=true),input("oldinput",key="i",placeholder="oldhint",disabled=true),
      checkbox("oldcheck",true,key="c",disabled=true),progress(57,key="p")],key="root"))
    defer:f.h.destroyHost()
    let old=f.s.acceptedEntities
    var next=old
    var batch=UpdateBatch(revision:f.runtime.acceptedRevision+1)
    for handle,e in old:
      if e.kind in {NodeKind.button,NodeKind.input,NodeKind.checkbox,NodeKind.progress}:
        next[handle].props=NormalizedProps()
        batch.ops.add(UpdateOp(kind:opUpdate,handle:handle,parent:e.parent,index:e.index,nodeKind:e.kind,nodeId:e.nodeId,props:NormalizedProps()))
    f.win.asBackend.prepare(batch)
    check nativeText(findText(f.h.windowHandle,"old"))=="old"
    f.win.asBackend.apply(batch)
    let before=f.win.diagnostics
    f.win.asBackend.accepted(next,batch.revision)
    let after=f.win.diagnostics
    check after.creates==before.creates and after.setTexts==before.setTexts and after.layouts==before.layouts
    let edits=findClass(f.h.windowHandle,"EDIT");check edits.len==1
    if edits.len==1:
      check nativeText(edits[0])==""
      check IsWindowEnabled(edits[0])!=0
      let cue=newWideCString(64)
      check SendMessageW(edits[0],EM_GETCUEBANNER,cast[WPARAM](unsafeAddr cue[0]),64)!=0
      check $cue==""
    for window in findClass(f.h.windowHandle,"BUTTON"):
      check nativeText(window)==""
      check IsWindowEnabled(window)!=0
      check SendMessageW(window,BM_GETCHECK,0,0)==0
    for window in findClass(f.h.windowHandle,"msctls_progress32"):
      check SendMessageW(window,PBM_GETPOS,0,0)==0

  test "stable input keeps HWND selection and no text setter across unrelated moves":
    var changed=false
    let f=mounted(proc():Node=
      let a=input("alpha😀",key="a");let b=input("beta",key="b")
      if changed:column(@[b,text("changed",key="label"),a,button("new",key="new")],key="root")
      else:column(@[a,b,text("old",key="label")],key="root"))
    defer:f.h.destroyHost()
    let a=findText(f.h.windowHandle,"alpha😀");let b=findText(f.h.windowHandle,"beta")
    check a!=nil and b!=nil
    let ah=f.s.handleFor(f.runtime.find("a").id)
    if a!=nil:discard SendMessageW(a,EM_SETSEL,1,3)
    let before=f.win.diagnostics
    changed=true
    check f.runtime.refresh()
    check findText(f.h.windowHandle,"alpha😀")==a
    check findText(f.h.windowHandle,"beta")==b
    check f.s.handleFor(f.runtime.find("a").id)==ah
    if a!=nil:check SendMessageW(a,EM_GETSEL,0,0)==LRESULT(1 or (3 shl 16))
    check f.win.diagnostics.creates==before.creates+1
    check f.win.diagnostics.setTexts==before.setTexts+1 # only unrelated label

  test "prepare hidden child never alters old visible text rect font and discard releases it":
    let f=mounted(proc():Node=column(@[text("visible",key="v")],key="root"))
    defer:f.h.destroyHost()
    let existing=findText(f.h.windowHandle,"visible");check existing!=nil
    let old=f.s.acceptedEntities
    let handle=f.s.handleFor(f.runtime.find("v").id)
    let entity=old[handle]
    var rect:RECT;discard GetWindowRect(existing,addr rect)
    let font=SendMessageW(existing,WM_GETFONT,0,0)
    let baseline=f.win.diagnostics
    let batch=UpdateBatch(revision:f.runtime.acceptedRevision+1,ops: @[
      UpdateOp(kind:opUpdate,handle:handle,parent:entity.parent,index:entity.index,nodeKind:entity.kind,props:normalizeProps(text("candidate"))),
      UpdateOp(kind:opCreate,handle:NodeHandle(9000),parent:entity.parent,index:1,nodeKind:NodeKind.text,nodeId:"temporary",props:normalizeProps(text("hidden")))])
    f.win.asBackend.prepare(batch)
    check nativeText(existing)=="visible"
    var actual:RECT;discard GetWindowRect(existing,addr actual)
    check actual==rect
    check SendMessageW(existing,WM_GETFONT,0,0)==font
    let hidden=findText(f.h.windowHandle,"hidden");check hidden!=nil
    if hidden!=nil:check IsWindowVisible(hidden)==0
    check f.win.diagnostics.liveWindows==baseline.liveWindows+1
    f.win.asBackend.discardPrepared()
    check f.win.diagnostics.liveWindows==baseline.liveWindows
    check f.win.diagnostics.liveSubclasses==baseline.liveSubclasses
    check f.win.diagnostics.liveRoots==baseline.liveRoots
    if hidden!=nil:check IsWindow(hidden)==0

  test "real apply second text failure restores accepted without replaying business":
    var fail=false;var setters,actions:int
    var c=systemWin32Calls();let real=c.setText
    c.setText=proc(window:HWND,value:WidePtr):BOOL=
      if fail:
        inc setters
        if setters==2:setLastError(5);return 0
      real(window,value)
    type ApplyModel = object
      a, b: string
    let ApplyRoot=defineComponent[int,State[ApplyModel]]("ApplyRoot",
      proc(ctx:MountContext,p:int):State[ApplyModel]=ctx.state(ApplyModel(a:"old",b:"old")),
      proc(ctx:ComponentContext,p:int,m:State[ApplyModel]):UiDescription=
        let v=ctx.value(m)
        host(column(@[text(v.a&" A",key="a"),text(v.b&" B",key="b"),
          button("go",key="go",onClick=proc(e:Event)=(inc actions;
            discard m.set(ApplyModel(a:"new",b:"new"))))],key="root")))
    let f=mountedApp(componentApplication(component(ApplyRoot,0),"Task4",400,300),c)
    defer:f.h.destroyHost()
    check descendants(f.h.windowHandle).len==4
    let generation=f.s.mountGeneration
    fail=true
    expect UiError:discard f.runtime.dispatch("go",Event(kind:click))
    check actions==1
    check f.s.mountGeneration==generation+1
    check not f.s.faulted
    check findText(f.h.windowHandle,"old A")!=nil
    check findText(f.h.windowHandle,"old B")!=nil
    check f.runtime.find("a").node.text=="old A"

  test "setter A suppresses only itself while actual User B is copied then drained once":
    var a,b:int
    var value="oldA"
    var trigger=false
    var inputWindow,buttonWindow:HWND
    var c=systemWin32Calls();let real=c.setText
    c.setText=proc(window:HWND,text:WidePtr):BOOL=
      if trigger and window==inputWindow:
        trigger=false
        discard SendMessageW(buttonWindow,BM_CLICK,0,0)
      real(window,text)
    let f=mounted(proc():Node=column(@[input(value,key="a",onChange=proc(e:Event)=inc a),
      button("UserB",key="b",onClick=proc(e:Event)=inc b)],key="root"),c)
    defer:f.h.destroyHost()
    inputWindow=findText(f.h.windowHandle,"oldA");buttonWindow=findText(f.h.windowHandle,"UserB")
    check inputWindow!=nil and buttonWindow!=nil
    value="newA";trigger=true
    check f.runtime.refresh()
    check a==0 and b==0
    check f.s.queuedEvents==1
    f.s.drainEvents()
    check a==0 and b==1
    check f.s.queuedEvents==0
    discard SendMessageW(f.h.windowHandle,WM_COMMAND,WPARAM(GetDlgCtrlID(buttonWindow)),0)
    check f.s.queuedEvents==0

  test "explicit reset capability is advertised by the complete input backend":
    let f = mounted(proc(): Node = input("x", key="i", resetToken=1))
    defer: f.h.destroyHost()
    check cfInputReset in f.win.asBackend.capabilities.controls
    check findText(f.h.windowHandle, "x") != nil

suite "Win32 resource failures and bounded native measurement":
  test "partial hidden prepare failure releases its actual HWND and subclass":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    var c = systemWin32Calls()
    let real = c.setSubclass
    var number = 0
    c.setSubclass = proc(window: HWND, callback: SUBCLASSPROC, id: UINT_PTR, data: DWORD_PTR): BOOL =
      inc number
      if number == 2: setLastError(5); return 0
      real(window, callback, id, data)
    let win = newWin32Backend(h, c)
    let runtime = newRuntime(fixtureApplication(proc(): Node = column(@[input("x")], key="root"), "failure", 400, 300))
    expect UiError: discard win.attachWin32Backend(runtime)
    check win.diagnostics.liveWindows == 0
    check win.diagnostics.liveSubclasses == 0
    check win.diagnostics.liveFonts == 0

  test "native child destruction failure retains ownership and supports an exact retry":
    var fail = false
    var c = systemWin32Calls()
    let real = c.destroyWindow
    c.destroyWindow = proc(window: HWND): BOOL =
      if fail: setLastError(5); return 0
      real(window)
    let f = mounted(proc(): Node = input("retained", key="i"), c)
    let window = findText(f.h.windowHandle, "retained")
    fail = true
    expect UiError: f.h.destroyHost()
    check IsWindow(window) != 0
    check not f.s.disposed
    check f.win.diagnostics.liveWindows == 1
    fail = false
    f.h.destroyHost()
    check IsWindow(window) == 0
    check f.win.diagnostics.liveWindows == 0
    check f.win.diagnostics.liveFonts == 0

  test "same local text constraints use native measure cache and narrow text wraps":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    let win = newWin32Backend(h)
    var entity = textEntity()
    entity.props = normalizeProps(text("some longer native text that must wrap across several lines"))
    let wide = win.measureControl(entity, DipSize(width: 350, height: 200))
    let before = win.diagnostics.measures
    check win.measureControl(entity, DipSize(width: 350, height: 200)) == wide
    check win.diagnostics.measures == before
    let narrow = win.measureControl(entity, DipSize(width: 80, height: 200))
    check narrow.height > wide.height
    check win.diagnostics.measures == before + 1

  test "theme font invalidation relayout preserves editor HWND and never renders business":
    var renders = 0
    let f = mounted(proc(): Node =
      inc renders
      column(@[input("stable font", key="i")], key="root"))
    defer: f.h.destroyHost()
    let window = findText(f.h.windowHandle, "stable font")
    let before = renders
    discard SendMessageW(f.h.windowHandle, WM_THEMECHANGED, 0, 0)
    f.h.setSafeTick(proc() =
      check renders == before
      check findText(f.h.windowHandle, "stable font") == window
      check f.win.diagnostics.liveFonts == 1
      f.h.requestClose())
    check f.h.pump() == 0

  test "input intrinsic size includes placeholder and twenty average characters":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    let win = newWin32Backend(h)
    var entity = textEntity()
    entity.kind = NodeKind.input
    entity.props = normalizeProps(input("", placeholder="x"))
    let small = win.measureControl(entity, DipSize(width: 1000, height: 100))
    entity.props = normalizeProps(input("", placeholder="a substantially longer placeholder containing 中文 and many more visible characters"))
    let large = win.measureControl(entity, DipSize(width: 1000, height: 100))
    check large.width > small.width
    check large.height == small.height

  test "checkbox intrinsic measurement uses the current native theme":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    var c = systemWin32Calls()
    let realOpen = c.openTheme
    var opened = 0
    c.openTheme = proc(window: HWND, classList: WidePtr, dpi: UINT): HTHEME =
      inc opened
      realOpen(window, classList, dpi)
    let win = newWin32Backend(h, c)
    var entity = textEntity()
    entity.kind = NodeKind.checkbox
    entity.props = normalizeProps(checkbox("中文 native", false))
    let measured = win.measureControl(entity, DipSize(width: 500, height: 100))
    check measured.width > 0 and measured.height > 0
    check opened == 1

  test "failed nested child release never destroys its ancestor and retries cleanly":
    var c = systemWin32Calls()
    let realDestroy = c.destroyWindow
    var selected: HWND
    var once = true
    c.destroyWindow = proc(window: HWND): BOOL =
      if window == selected and once:
        once = false
        setLastError(5)
        return 0
      realDestroy(window)
    let f = mounted(proc(): Node = column(@[input("child", key="i")], key="root"), c)
    selected = findText(f.h.windowHandle, "child")
    let parent = GetParent(selected)
    expect UiError: f.h.destroyHost()
    check IsWindow(selected) != 0
    check IsWindow(parent) != 0
    check not f.s.disposed
    f.h.destroyHost()
    check f.s.disposed
    check f.win.diagnostics.liveWindows == 0
    check f.win.diagnostics.liveSubclasses == 0
    check f.win.diagnostics.liveRoots == 0

  test "fully clipped cumulative positions never overflow platform coordinates":
    var children: seq[Node]
    for i in 0..<2200:
      children.add(text("x", key = $i, styles=style({"width":"1000000"})))
    let f = mounted(proc(): Node = row(children, key="root"))
    defer: f.h.destroyHost()
    check f.win.diagnostics.liveWindows == children.len + 1
    for dpi in [96, 144, 192]:
      f.win.relayout(DipSize(width: 400, height: 300), dpi)
    check f.win.diagnostics.liveWindows == children.len + 1

  test "region transfer exception and cleanup failure retain owned GDI for retry":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    var c = systemWin32Calls()
    let realRegion = c.rectRegion
    let realDelete = c.deleteObject
    var regions: seq[HRGN]
    var failDelete = true
    c.rectRegion = proc(left,top,right,bottom: int32): HRGN =
      result = realRegion(left,top,right,bottom)
      regions.add(result)
    c.setRegion = proc(window: HWND, region: HRGN, redraw: BOOL): int32 =
      raise newException(UiError, "region-transfer-primary")
    c.deleteObject = proc(obj: HGDIOBJ): BOOL =
      for region in regions:
        if cast[pointer](obj) == cast[pointer](region) and failDelete:
          setLastError(5)
          return 0
      realDelete(obj)
    let win = newWin32Backend(h, c)
    let runtime = newRuntime(fixtureApplication(proc(): Node = input("x"), "region", 400, 300))
    try:
      discard win.attachWin32Backend(runtime)
      check false
    except UiError as error:
      check "region-transfer-primary" in error.msg
    check regions.len == 1
    check GetObjectType(cast[HGDIOBJ](regions[0])) != 0
    failDelete = false
    h.destroyHost()
    check GetObjectType(cast[HGDIOBJ](regions[0])) == 0
    check win.diagnostics.liveRoots == 0

  test "diagnostics include a retained hidden measurement window until cleanup succeeds":
    let h = openHost()
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    var c = systemWin32Calls()
    let realDestroy = c.destroyWindow
    var reject = true
    c.destroyWindow = proc(window: HWND): BOOL =
      if reject:
        reject = false
        setLastError(5)
        return 0
      realDestroy(window)
    let win = newWin32Backend(h, c)
    let entity = MountedEntity(handle: NodeHandle(1), kind: NodeKind.input,
      props: normalizeProps(input("value", placeholder="hint")))
    expect UiError: discard win.measureControl(entity, DipSize(width: 400, height: 300))
    check descendants(h.windowHandle).len == 1
    check win.diagnostics.liveWindows == 1
    discard win.measureControl(entity, DipSize(width: 400, height: 300))
    check descendants(h.windowHandle).len == 0
    check win.diagnostics.liveWindows == 0
    h.destroyHost()
    check win.diagnostics.liveFonts == 0 and win.diagnostics.liveRoots == 0
