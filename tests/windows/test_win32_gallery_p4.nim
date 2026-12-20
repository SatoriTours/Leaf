when not defined(windows): {.error:"Native Gallery P4 requires Windows".}
import std/[math,options,strutils,unittest,widestrs]
import leaf
import leaf/components
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,calls]
import leaf/ui as ui
import leaf/ui/gallery_actions
import ../fixture_app
import ../../examples/component_gallery/[main,model,catalog]

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountApp(a:Application,width=650.0,height=640.0,nativeCalls=systemWin32Calls()):Fixture =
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
  mountApp(galleryApplication(m))

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveOverlays,d.livePopovers,d.liveSelects)==(0,0,0,0,0)
  check f.w.liveProviderCountsForTest==(0,0)
proc id(f:Fixture,key:string):NodeHandle=f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND=f.w.nativeWindowForTest(f.id(key))
proc pumpPostedKey(f:Fixture,w:HWND,key:WPARAM,message=WM_KEYDOWN) =
  require PostMessageW(w,message,key,0)!=0
  # Native setup can enqueue more than a single bounded Host pump batch.
  var sent:MSG
  for batch in 0..<12:
    discard f.h.pumpQueued()
    if PeekMessageW(addr sent,w,message,message,0)==0:return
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
proc MoveWindow(window:HWND,x,y,w,h:int32,repaint:BOOL):BOOL
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc EndMenu():BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
type MenuInvalidation=enum none,hideTrigger,disableTrigger,destroyTrigger,disableOwner
var
  sawMenuMode:bool
  menuInvalidation:MenuInvalidation
  menuTrigger:HWND
type GuiThreadInfo {.importc:"GUITHREADINFO",header:"<windows.h>",bycopy.}=object
  cbSize,flags:DWORD
  hwndActive,hwndFocus,hwndCapture,hwndMenuOwner,hwndMoveSize,hwndCaret:HWND
  rcCaret:RECT
proc GetGUIThreadInfo(thread:DWORD,info:ptr GuiThreadInfo):BOOL
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc stopMenu(w:HWND,message:UINT,id:UINT_PTR,time:DWORD) {.stdcall,raises:[].} =
  discard KillTimer(w,id)
  var info=GuiThreadInfo(cbSize:DWORD(sizeof(GuiThreadInfo)))
  if GetGUIThreadInfo(GetCurrentThreadId(),addr info)!=0:
    sawMenuMode=(info.flags and 4)!=0 and info.hwndMenuOwner==w
  case menuInvalidation
  of hideTrigger:discard ShowWindow(menuTrigger,SW_HIDE)
  of disableTrigger:discard EnableWindow(menuTrigger,0)
  of destroyTrigger:discard DestroyWindow(menuTrigger)
  of disableOwner:discard EnableWindow(w,0)
  else:discard
  discard EndMenu()

suite "P4 native Gallery actions":
  test "Dialog rejects a close without unblocking owner or escaping Tab":
    let f=mountPage("dialog")
    try:
      let owner=f.h.windowHandle
      let trigger=f.hwnd("open-dialog")
      let hold=f.hwnd("p4-hold")
      hold.click()
      f.turns()
      discard SetFocus(trigger)
      trigger.click()
      f.turns()
      let surface=f.w.overlaySurfaceForTest(f.id("p4-dialog"))
      let cancel=f.hwnd("dialog-cancel")
      require surface!=nil and GetFocus()==cancel
      check IsWindowEnabled(owner)==0
      var escape=MSG(hwnd:cancel,message:WM_KEYDOWN,wParam:27)
      require IsDialogMessageW(surface,addr escape)!=0
      f.turns()
      check IsWindowVisible(surface)!=0 and IsWindowEnabled(owner)==0
      for i in 0..3:
        var tab=MSG(hwnd:GetFocus(),message:WM_KEYDOWN,wParam:9)
        discard IsDialogMessageW(surface,addr tab)
        check GetFocus() in [cancel,f.hwnd("dialog-confirm")]
      f.hwnd("dialog-confirm").click()
      f.turns()
      check IsWindowEnabled(owner)!=0 and GetFocus()==trigger
    finally:f.close()

  test "Gallery quick navigation fits narrow clients without replacing buttons":
    let f=mountPage("button")
    try:
      let owner=f.h.windowHandle
      let keys=["p1-avatar","p1-button","p1-checkbox","p1-icon","p1-label","p1-switch","p2-first","p3-first"]
      var shortcuts:array[keys.len,HWND]
      for i,key in keys:shortcuts[i]=f.hwnd(key)
      let scale=f.h.context.scale
      for width in [900,590,520]:
        require MoveWindow(owner,20,24,int32(float64(width)*scale),int32(740*scale),1)!=0
        f.turns()
        for i,key in keys:
          let w=shortcuts[i]
          check f.hwnd(key)==w and IsWindowVisible(w)!=0 and IsWindowEnabled(w)!=0
          var r:RECT
          require GetWindowRect(w,addr r)!=0
          var parent=GetParent(w)
          while parent!=nil:
            var c:RECT
            var origin:POINT
            require GetClientRect(parent,addr c)!=0 and ClientToScreen(parent,addr origin)!=0
            check r.left>=origin.x and r.right<=origin.x+c.right
            check r.top>=origin.y and r.bottom<=origin.y+c.bottom
            if parent==owner:break
            parent=GetParent(parent)
    finally:f.close()

  test "Popover actual control and Escape close restore the trigger":
    let f=mountPage("popover")
    try:
      let trigger=f.hwnd("view-options")
      discard SetFocus(trigger)
      trigger.click()
      f.turns()
      let grid=f.hwnd("grid-check")
      require grid!=nil and IsWindowVisible(grid)!=0 and GetFocus()==grid
      grid.click()
      f.turns()
      check SendMessageW(grid,BM_GETCHECK,0,0)==1
      grid.key(27)
      f.turns()
      check IsWindowVisible(grid)==0 and GetFocus()==trigger
    finally:f.close()

  test "Tooltip uses a real hover/focus title window without moving focus":
    let f=mountPage("tooltip")
    var tip:HWND
    try:
      let handle=f.id("p4-tip")
      let trigger=f.hwnd("p4-tip")
      discard SetFocus(trigger)
      tip=f.w.actionWindowsForTest(handle).tip
      require tip!=nil and IsWindowVisible(tip)!=0
      check GetFocus()==trigger
      trigger.key(27)
      check IsWindowVisible(tip)==0 and GetFocus()==trigger
      discard SetFocus(f.hwnd("window-theme"))
      discard SendMessageW(trigger,0x0200,0,0)
      discard SendMessageW(trigger,0x02a1,0,0)
      let other=f.hwnd("window-theme")
      require IsWindowVisible(tip)!=0 and GetFocus()==other
      f.pumpPostedKey(other,27)
      f.turns()
      check IsWindowVisible(tip)==0 and GetFocus()==other
      discard SendMessageW(trigger,0x0200,0,0)
      check IsWindowVisible(tip)==0
      discard SendMessageW(trigger,0x02a3,0,0)
      check IsWindowVisible(tip)==0
    finally:f.close()
    check IsWindow(tip)==0

  test "The foreground Gallery receives Tooltip Escape as a system key when no child has focus":
    let f=mountPage("tooltip")
    try:
      let owner=f.h.windowHandle
      let trigger=f.hwnd("p4-tip")
      discard SetFocus(owner)
      require GetFocus()==owner
      discard SetFocus(nil)
      require GetFocus()==nil
      discard SendMessageW(trigger,0x02a1,0,0) # Real tooltip publication from the hover notification.
      let tip=f.w.actionWindowsForTest(f.id("p4-tip")).tip
      require tip!=nil and IsWindowVisible(tip)!=0
      f.pumpPostedKey(owner,27,0x0104'u32) # WM_SYSKEYDOWN + no HWND focus is USER32's real path.
      check IsWindowVisible(tip)==0 and GetFocus()==nil
    finally:f.close()

  test "Menu and split dropdown enter actual USER32 menu mode and cancel without a request":
    for (id,child) in [("menu","p4-menu"),("dropdown-button","menu-action")]:
      let f=mountPage(id)
      try:
        let owner=f.h.windowHandle
        let trigger=f.hwnd(child)
        if id=="dropdown-button":
          f.hwnd("primary-action").click()
          f.turns()
        discard SetFocus(trigger)
        trigger.click()
        sawMenuMode=false
        let timer=SetTimer(owner,334,120,stopMenu)
        require timer!=0
        defer:discard KillTimer(owner,timer)
        f.turns()
        check sawMenuMode
        check IsWindowEnabled(owner)!=0
      finally:f.close()

  test "Menu rechecks the original usable HWND after processing nested native messages":
    for fault in [none,hideTrigger,disableTrigger,destroyTrigger,disableOwner]:
      let f=mountPage("menu")
      try:
        let owner=f.h.windowHandle
        let trigger=f.hwnd("p4-menu")
        menuTrigger=trigger
        menuInvalidation=fault
        defer:
          menuTrigger=nil
          menuInvalidation=none
        discard SetFocus(trigger)
        f.w.useCancelledMenuChoiceForTest("pin")
        trigger.click()
        sawMenuMode=false
        let timer=SetTimer(owner,338,120,stopMenu)
        require timer!=0
        defer:discard KillTimer(owner,timer)
        f.turns()
        check sawMenuMode
        check ("pin" in f.rt.find("p4-menu-status").node.text)==(fault==none)
        if fault==disableOwner:discard EnableWindow(owner,1)
      finally:f.close()

  test "Notification same-batch manual and timer events collapse, and rejection permits retry":
    for manualFirst in [false,true]:
      let f=mountPage("notification")
      try:
        f.hwnd("p4-hold").click()
        f.hwnd("p4-notify").click()
        f.turns()
        let first=f.hwnd("toast-close")
        let handle=f.id("toast-close")
        let token=f.w.actionWindowsForTest(handle).timer
        require first!=nil and token!=0
        if manualFirst:first.click()
        discard SendMessageW(first,WM_TIMER,WPARAM(token),0)
        first.click()
        first.click()
        check f.s.queuedEvents==1 # intentionally no drain between any of these
        f.turns()
        check f.hwnd("toast-close")==first
        check f.w.actionWindowsForTest(handle).timer==0
        discard SendMessageW(first,WM_TIMER,WPARAM(token),0)
        check f.s.queuedEvents==0
        f.hwnd("p4-hold").click()
        f.turns()
        first.click()
        check f.s.queuedEvents==1
        f.turns()
        check IsWindow(first)==0
        f.hwnd("p4-notify").click()
        f.turns()
        let replacement=f.hwnd("toast-close")
        let next=f.w.actionWindowsForTest(f.id("toast-close")).timer
        require replacement!=nil and next!=0 and next!=token
        discard SendMessageW(replacement,WM_TIMER,WPARAM(token),0)
        check f.s.queuedEvents==0
        check f.w.actionWindowsForTest(f.id("toast-close")).timer==next
      finally:f.close()

  test "Notification owns and kills one timer before a rejected timeout":
    let f=mountPage("notification")
    try:
      f.hwnd("p4-hold").click()
      f.hwnd("p4-notify").click()
      f.turns()
      let close=f.hwnd("toast-close")
      let handle=f.id("toast-close")
      let timer=f.w.actionWindowsForTest(handle).timer
      require close!=nil and timer!=0
      discard SetFocus(close)
      discard SendMessageW(close,WM_TIMER,WPARAM(timer),0)
      f.turns()
      check f.hwnd("toast-close")==close
      check f.w.actionWindowsForTest(handle).timer==0
      discard SendMessageW(close,WM_TIMER,WPARAM(timer),0)
      f.turns()
      check f.s.queuedEvents==0
      f.hwnd("p4-hold").click()
      f.turns()
      discard SetFocus(close)
      close.click()
      f.turns()
      check IsWindow(close)==0
      check GetFocus()==f.hwnd("p4-notify")
    finally:f.close()

  test "Notification returns after synchronous native hide but keeps explicit focus and modal ownership":
    type Exit = enum timed, redirect, removeTarget, openModal
    for route in Exit:
      var list, other:HWND
      var sawNativeHide, moved:bool
      var nativeCalls=systemWin32Calls()
      let stockShow=nativeCalls.showWindow
      nativeCalls.showWindow=proc(w:HWND,cmd:int32):BOOL =
        let ownedHide=w==list and cmd==SW_HIDE and GetFocus()==list
        result=stockShow(w,cmd)
        if ownedHide:
          sawNativeHide=IsWindowVisible(w)==0 and GetFocus()==GetParent(w)
          if route==redirect:
            discard SetFocus(other)
            moved=GetFocus()==other
      let content=defineComponent[Exit,State[bool]]("ToastFocusFixture",
        proc(ctx:MountContext,kind:Exit):State[bool]=ctx.state(true),
        proc(ctx:ComponentContext,kind:Exit,state:State[bool]):UiDescription =
          let open=ctx.value(state)
          var nodes= @[ui.button("另一个操作",key="other")]
          if open or kind!=removeTarget:nodes.add(ui.button("通知触发者",key="trigger"))
          let items=if open: @[ToastItem(id:"notice",text:"演示通知",generation:1,milliseconds:6000)]
            else: @[]
          let toast=notifications(items,"trigger",proc(id:string,g:uint64,reason:ToastDismissal)=
            discard state.update(proc(_:bool):bool=false),key="toast-list")
          nodes.add(column(@[toast],key="toast-wrapper",styles=style({"height":"90","width":"full"})))
          nodes.add(ui.dialog("通知后确认",not open and kind==openModal,closable=false,key="owned-dialog",
            content= @[ui.button("模态内操作",key="modal-action")]))
          host(column(nodes,key="root")))
      let f=mountApp(componentApplication(component(content,route),"Toast focus",650,640)
        .withNativeTheme(galleryLight),nativeCalls=nativeCalls)
      try:
        list=f.hwnd("toast-list")
        other=f.hwnd("other")
        let trigger=f.hwnd("trigger")
        let closer=f.hwnd("toast-close")
        require list!=nil and other!=nil and trigger!=nil and closer!=nil
        discard SetFocus(closer)
        require GetFocus()==closer
        if route==timed:
          let timer=f.w.actionWindowsForTest(f.id("toast-close")).timer
          require timer!=0
          discard SendMessageW(closer,WM_TIMER,WPARAM(timer),0)
        else:closer.click()
        f.turns()
        check IsWindow(closer)==0 and IsWindowVisible(list)==0
        case route
        of timed:
          check sawNativeHide
          check GetFocus()==trigger
        of redirect:
          check sawNativeHide and moved
          check GetFocus()==other
        of removeTarget:check IsWindow(trigger)==0 and GetFocus()!=trigger
        of openModal:
          check IsWindowEnabled(f.h.windowHandle)==0
          check GetFocus()==f.hwnd("modal-action")
      finally:f.close()

  test "Sheet matches owner right client edge and restores focus from modal":
    let f=mountPage("sheet")
    try:
      let owner=f.h.windowHandle
      let trigger=f.hwnd("open-sheet")
      discard SetFocus(trigger)
      trigger.click()
      f.turns()
      let surface=f.w.overlaySurfaceForTest(f.id("p4-sheet"))
      var client,sheet:RECT
      var origin:POINT
      require surface!=nil and GetClientRect(owner,addr client)!=0 and ClientToScreen(owner,addr origin)!=0
      require GetWindowRect(surface,addr sheet)!=0
      check sheet.right==origin.x+client.right
      check sheet.top==origin.y and sheet.bottom==origin.y+client.bottom
      check GetFocus()==f.hwnd("sheet-name")
      var ownerFrame:RECT
      require GetWindowRect(owner,addr ownerFrame)!=0
      require MoveWindow(owner,ownerFrame.left,ownerFrame.top,300,453,1)!=0
      let context=f.h.context
      f.w.relayout(DipSize(width:context.contentWidth,height:context.contentHeight),
        int(round(context.scale*96)))
      f.turns()
      origin=POINT()
      require GetClientRect(owner,addr client)!=0 and ClientToScreen(owner,addr origin)!=0
      require GetWindowRect(surface,addr sheet)!=0
      check sheet.left>=origin.x and sheet.right==origin.x+client.right
      check sheet.top==origin.y and sheet.bottom==origin.y+client.bottom
      var escape=MSG(hwnd:f.hwnd("sheet-name"),message:WM_KEYDOWN,wParam:27)
      require IsDialogMessageW(surface,addr escape)!=0
      f.turns()
      check IsWindowEnabled(owner)!=0 and GetFocus()==trigger
    finally:f.close()

  test "64 public commands scroll into view in a narrow host and in an owned panel":
    for inPanel in [false,true]:
      var queryText,runId:string
      var items:seq[ActionItem]
      for i in 0..<MaxGalleryActions:
        items.add(ActionItem(id: $i,label:"长中文命令：检查当前项目文档与原生视图 " & $i,
          group:(if i<32:"第一组检查" else:"第二组检查"),disabled:i==2))
      let app=fixtureApplication(proc():Node =
        let cmd=command("动作",queryText,items,proc(e:Event)=queryText=e.value,
          proc(id:string)=runId=id,key="large-command",viewportHeight=224)
        if inPanel:
          column(@[ui.popover(ui.popoverTrigger("显示命令",key="command-trigger"),
            ui.popoverContent(@[cmd]),open=true,width=280,name="命令")])
        else:cmd,
        "Command viewport",300,260).withNativeTheme(galleryLight)
      let f=mountApp(app,300,260)
      try:
        let query=f.hwnd("command-query")
        let viewport=f.hwnd("command-viewport")
        let idle=f.hwnd("command-0")
        let tail=f.hwnd("command-63")
        require query!=nil and viewport!=nil and idle!=nil and tail!=nil
        proc inside(w:HWND):bool =
          var rect,clip:RECT
          var origin:POINT
          if GetWindowRect(w,addr rect)==0 or GetClientRect(viewport,addr clip)==0 or
              ClientToScreen(viewport,addr origin)==0:return false
          rect.top>=origin.y and rect.bottom<=origin.y+clip.bottom
        discard SetFocus(query)
        query.key(40)
        f.turns()
        check GetFocus()==idle and inside(idle)
        if not inPanel:
          var tab=MSG(hwnd:idle,message:WM_KEYDOWN,wParam:9)
          require IsDialogMessageW(f.h.windowHandle,addr tab)!=0
          f.turns()
          let next=f.hwnd("command-1")
          check GetFocus()==next and inside(next)
          next.key(40)
          f.turns()
          let enabled=f.hwnd("command-3")
          check GetFocus()==enabled and inside(enabled)
          discard SetFocus(idle)
        idle.key(35)
        f.turns()
        check GetFocus()==tail and inside(tail)
        tail.click()
        f.turns()
        check runId=="63" and GetFocus()==query
        query.key(40)
        f.turns()
        idle.key(35)
        f.turns()
        check GetFocus()==tail
        items.delete(items.high)
        discard f.rt.refresh()
        f.turns()
        check GetFocus()==query and IsWindow(tail)==0
        query.edit(" 1")
        f.turns()
        discard f.rt.refresh()
        f.turns()
        check f.hwnd("command-query")==query
        query.key(40)
        f.turns()
        let first=f.hwnd("command-1")
        check GetFocus()==first and inside(first)
      finally:f.close()

  test "Command uses actual EDIT, candidate focus, callback and Escape":
    let f=mountPage("command")
    try:
      let query=f.hwnd("command-query")
      discard SetFocus(query)
      query.edit("插入")
      f.turns()
      query.key(40)
      let action=f.hwnd("command-add")
      check GetFocus()==action
      action.key(27)
      check GetFocus()==query
      query.key(13)
      f.turns()
      query.edit("清空")
      f.turns()
      check IsWindowEnabled(f.hwnd("command-clear"))!=0
    finally:f.close()

  test "Focused Command candidate Enter submits once through the production Host pump":
    var invoked: seq[string]
    let app=fixtureApplication(proc():Node =
      command("Local commands","insert",[
        ActionItem(id:"disabled",label:"insert disabled",disabled:true),
        ActionItem(id:"record",label:"insert record"),
        ActionItem(id:"other",label:"insert other")],
        nil,proc(id:string)=invoked.add(id),key="local-command"),
      "Command Enter",500,400).withNativeTheme(galleryLight)
    let f=mountApp(app,500,400)
    try:
      f.h.setSafeTick(proc()=f.w.safeListTurn())
      let query=f.hwnd("command-query")
      let candidate=f.hwnd("command-record")
      require query!=nil and candidate!=nil
      proc pumpKey(target:HWND, vk:WPARAM, flags:LPARAM=1, msg:UINT=WM_KEYDOWN) =
        require PostMessageW(target,msg,vk,flags)!=0
        require PostMessageW(f.h.windowHandle,WM_HOST_TICK,0,0)!=0
        PostQuitMessage(0)
        require f.h.pump()==0
      discard SetFocus(query)
      require GetFocus()==query
      pumpKey(query,40)
      require GetFocus()==candidate and invoked.len==0
      pumpKey(candidate,13)
      require invoked== @["record"]
      check GetFocus()==query
      # Once the candidate hands focus back, repeated keydown follows the EDIT.
      pumpKey(query,13,0x40000001)
      check invoked== @["record"]
      pumpKey(query,13,0xc0000001,0x0101) # WM_KEYUP
      pumpKey(query,13)
      check invoked== @["record","record"]
      # Pick the nondefault row: submitting the EDIT would run "record" again.
      pumpKey(query,40)
      require GetFocus()==candidate
      pumpKey(candidate,35)
      let other=f.hwnd("command-other")
      require GetFocus()==other
      pumpKey(other,13)
      check invoked== @["record","record","other"] and GetFocus()==query
      pumpKey(query,13,0xc0000001,0x0101)
      # A stale addressed candidate key must not activate it from the query.
      pumpKey(other,13)
      check invoked== @["record","record","other"] and GetFocus()==query
    finally:f.close()
