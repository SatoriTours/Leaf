when not defined(windows): {.error:"Native Gallery P5 requires Windows".}
import std/[math,options,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,calls]
import leaf/ui/gallery_navigation
import leaf/ui as ui
import ../fixture_app
import ../../examples/component_gallery/[main,model,catalog]

proc MoveWindow(w:HWND,x,y,wid,h:int32,repaint:BOOL):BOOL
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc WindowFromPoint(pt:POINT):HWND {.stdcall,dynlib:"user32.dll",importc,raises:[].}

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

proc pos(x,y:int32):LPARAM = LPARAM((y shl 16) or (x and 0xffff))
proc caption(w:HWND):string =
  let wide=newWideCString(256)
  discard GetWindowTextW(w,cast[WidePtr](unsafeAddr wide[0]),256)
  $wide

suite "P5 native navigation and layout":
  test "Collapsible restores a focused child only on accepted closing; Accordion never keeps two bodies":
    let f=mountPage("collapsible")
    try:
      let trigger=f.hwnd("disclosure-trigger")
      trigger.key(39)
      f.turns()
      let old=f.hwnd("line-numbers")
      require old!=nil
      discard SetFocus(old)
      discard f.rt.dispatch("p5-reject",Event(kind:change,checked:true))
      trigger.click()
      f.turns()
      check IsWindow(old)!=0
      discard SetFocus(old)
      require GetFocus()==old
      # An addressed key request takes the same checked/settle path without
      # normal keyboard routing (or the external UIA client's focus move).
      trigger.key(37)
      f.turns()
      check IsWindowVisible(old)!=0 and IsWindowEnabled(old)!=0 and GetFocus()==old
      check SendMessageW(trigger,BM_GETCHECK,0,0)==1
      discard f.rt.dispatch("p5-reject",Event(kind:change,checked:false))
      discard SetFocus(old)
      require GetFocus()==old
      trigger.key(37)
      f.turns()
      check IsWindow(old)==0
      check GetFocus()==trigger
      trigger.key(39)
      f.turns()
      check IsWindowVisible(f.hwnd("line-numbers"))!=0
    finally:f.close()
    let a=mountPage("accordion")
    try:
      let old=a.rt.find("sizes")
      let next=a.rt.find("colors")
      let oldTrigger=a.w.nativeWindowForTest(a.s.handleFor(old.children[0].id))
      let newTrigger=a.w.nativeWindowForTest(a.s.handleFor(next.children[0].id))
      check SendMessageW(oldTrigger,BM_GETCHECK,0,0)==1
      newTrigger.click()
      a.turns()
      check SendMessageW(oldTrigger,BM_GETCHECK,0,0)==0
      check SendMessageW(newTrigger,BM_GETCHECK,0,0)==1
    finally:a.close()

  test "native tab moves focus without selecting, accepts Space, and preserves stored EDIT draft":
    let f=mountPage("tabs")
    try:
      let strip=f.hwnd("tab-strip")
      let before=f.hwnd("tab-draft")
      before.edit("跨页草稿")
      f.turns()
      discard SetFocus(strip)
      check SendMessageW(strip,0x1304,0,0)==3 # TCM_GETITEMCOUNT
      check SendMessageW(strip,0x130b,0,0)==0
      strip.key(39)
      check SendMessageW(strip,0x132f,0,0)==1
      check SendMessageW(strip,0x130b,0,0)==0
      strip.key(32)
      f.turns()
      check SendMessageW(strip,0x130b,0,0)==1 and IsWindow(before)==0
      strip.key(35) # last enabled, skipping disabled explanation
      check SendMessageW(strip,0x132f,0,0)==1
      strip.key(36)
      strip.key(13)
      f.turns()
      check f.hwnd("tab-draft").caption=="跨页草稿"
      check f.hwnd("tab-strip")==strip and GetFocus()==strip
      var tab=MSG(hwnd:strip,message:WM_KEYDOWN,wParam:9)
      require IsDialogMessageW(f.h.windowHandle,addr tab)!=0
      check GetFocus()==f.hwnd("tab-draft")
    finally:f.close()

  test "Tab reordering preserves accepted selection and keyboard candidate by ID":
    var order = @["alpha","beta"]
    let app=fixtureApplication(proc():Node =
      var pages:seq[TabPage]
      for id in order:
        pages.add(TabPage(item:NavigationChoice(id:id,label:id),
          panel:ui(NodeKind.text,text=id)))
      tabs("有序标签",pages,"alpha",nil,key="reordered-tabs"),"Gallery Tab reorder",650,640).withNativeTheme(galleryLight)
    let f=mountApp(app)
    try:
      let strip=f.hwnd("tab-strip")
      discard SetFocus(strip)
      check SendMessageW(strip,0x1304,0,0)==2
      check SendMessageW(strip,0x130b,0,0)==0
      strip.key(39)
      check SendMessageW(strip,0x132f,0,0)==1
      order = @["beta","alpha"]
      discard f.rt.refresh()
      f.turns()
      check f.hwnd("tab-strip")==strip and GetFocus()==strip
      check SendMessageW(strip,0x130b,0,0)==1
      check SendMessageW(strip,0x132f,0,0)==0
    finally:f.close()

  test "Toolbar arrows use sibling controls and Settings & Sidebar update setters":
    let toolbar=mountPage("toolbar")
    try:
      let fromTool=toolbar.hwnd("select")
      let toTool=toolbar.hwnd("pan")
      discard SetFocus(fromTool)
      fromTool.key(39)
      check GetFocus()==toTool
      toTool.click()
      toolbar.turns()
      check SendMessageW(toTool,BM_GETCHECK,0,0)==1
      check SendMessageW(fromTool,BM_GETCHECK,0,0)==0
    finally:toolbar.close()
    let sidebar=mountPage("sidebar")
    try:
      sidebar.hwnd("components").click()
      sidebar.turns()
      check SendMessageW(sidebar.hwnd("components"),BM_GETCHECK,0,0)==1
    finally:sidebar.close()
    let settings=mountPage("settings")
    try:
      settings.hwnd("density-edit").edit("紧凑")
      settings.turns()
      settings.hwnd("notification").click()
      settings.turns()
      settings.hwnd("appearance").click()
      settings.turns()
      check settings.hwnd("density-edit").caption=="紧凑"
      settings.hwnd("settings-cancel").click()
      settings.turns()
      check settings.hwnd("density-edit").caption=="标准"
    finally:settings.close()

  test "Toolbar wraps the same twelve HWNDs, and the narrow viewport reveals keyboard and mouse targets":
    var choices:seq[ToolAction]
    for i in 0..<12:
      choices.add(ToolAction(id:"tool-" & $i,label:"长中文工具栏动作可访问名称 " & $i,
        disabled:i==1,toggle:i==11,pressed:i==11))
    var calls:seq[(string,bool)]
    let request:ToolRequest=proc(id:string,on:bool)=calls.add((id,on))
    let app=fixtureApplication(proc():Node=toolbar("窄窗工具栏",choices,request,key="wrap-tools"),
      "Toolbar resize regression",560,240).withNativeTheme(galleryLight)
    let f=mountApp(app,560,240)
    try:
      let viewport=f.hwnd("wrap-tools")
      let first=f.hwnd("tool-0")
      let second=f.hwnd("tool-2")
      let tail=f.hwnd("tool-11")
      require viewport!=nil and first!=nil and tail!=nil
      proc frame(w:HWND):RECT =
        require GetWindowRect(w,addr result)!=0
      proc inside(w:HWND):bool =
        var origin:POINT
        var client:RECT
        require ClientToScreen(viewport,addr origin)!=0 and GetClientRect(viewport,addr client)!=0
        let r=frame(w)
        r.left>=origin.x and r.right<=origin.x+client.right and r.top>=origin.y and r.bottom<=origin.y+client.bottom
      discard SetFocus(first)
      first.key(39)
      f.turns()
      check GetFocus()==second and inside(second)
      second.key(35)
      f.turns()
      require GetFocus()==tail and inside(tail)
      let original=frame(tail)
      let owner=f.h.windowHandle
      let before=frame(owner)
      let scale=f.h.context.scale
      require MoveWindow(owner,before.left,before.top,int32(round(130*scale)),int32(round(250*scale)),1)!=0
      let narrow=f.h.context
      f.w.relayout(DipSize(width:narrow.contentWidth,height:narrow.contentHeight),int(round(narrow.scale*96)))
      f.turns()
      require f.hwnd("tool-11")==tail and GetFocus()==tail and inside(tail)
      let r=frame(tail)
      check r.left==frame(first).left and r.left==frame(second).left
      check r.left!=original.left or r.top!=original.top
      check r.right>r.left and r.bottom-r.top>=int32(narrow.scale*33)
      let midpoint=POINT(x:(r.left+r.right) div 2,y:(r.top+r.bottom) div 2)
      check WindowFromPoint(midpoint)==tail
      let click=pos((r.right-r.left) div 2,(r.bottom-r.top) div 2)
      discard SendMessageW(tail,0x0201,1,click)
      discard SendMessageW(tail,0x0202,0,click)
      f.turns()
      check calls== @[("tool-11",false)]
      check SendMessageW(tail,BM_GETCHECK,0,0)==1 # model refused toggle
      tail.key(36)
      f.turns()
      require GetFocus()==first and inside(first)
      var tab=MSG(hwnd:first,message:WM_KEYDOWN,wParam:9)
      require IsDialogMessageW(owner,addr tab)!=0
      f.turns()
      check GetFocus()==second and inside(second)
    finally:f.close()

  test "StatusBar has bounded slots; Scrollable runs the real vertical bar":
    let f=mountPage("status-bar")
    try:
      var a,b,c:RECT
      require GetWindowRect(f.hwnd("left"),addr a)!=0 and GetWindowRect(f.hwnd("center"),addr b)!=0 and
        GetWindowRect(f.hwnd("right"),addr c)!=0
      check a.right<=b.left and b.right<=c.left
      f.hwnd("status-change").click()
      f.turns()
      check f.hwnd("left").caption=="已离线"
    finally:f.close()
    let scroll=mountPage("scrollable")
    try:
      let view=scroll.hwnd("p5-scroll")
      discard SetFocus(view)
      view.key(35)
      scroll.turns()
      var bar=SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:4 or 2 or 1)
      require GetScrollInfo(view,1,addr bar)!=0
      check bar.nPos>0
      view.key(36)
      scroll.turns()
      require GetScrollInfo(view,1,addr bar)!=0
      check bar.nPos==0
    finally:scroll.close()

  test "Divider captures pointer and commits on release, ignores refused or cancelled move":
    let f=mountPage("resizable")
    try:
      let grip=f.hwnd("split-grip")
      var before,after:RECT
      require GetWindowRect(grip,addr before)!=0
      discard SendMessageW(grip,0x0201,1,pos(5,10))
      check GetCapture()==grip
      discard SendMessageW(grip,0x0200,1,pos(80,10))
      discard SendMessageW(grip,0x0202,0,pos(80,10))
      f.turns()
      require GetWindowRect(grip,addr after)!=0
      check after.left>before.left and GetCapture()!=grip
      let ratio=f.rt.find("p5-split").node.normalizeProps.standardUi.get.split.get.ratio
      discard SendMessageW(grip,0x0201,1,pos(5,10))
      grip.key(27)
      discard SendMessageW(grip,0x0202,0,pos(125,10))
      f.turns()
      check GetCapture()!=grip and f.rt.find("p5-split").node.normalizeProps.standardUi.get.split.get.ratio==ratio
      discard SendMessageW(grip,0x0201,1,pos(5,10))
      require GetCapture()==grip
      discard ReleaseCapture()
      discard SendMessageW(grip,0x0202,0,pos(-40,10))
      f.turns()
      check f.rt.find("p5-split").node.normalizeProps.standardUi.get.split.get.ratio==ratio
      discard f.rt.dispatch("p5-reject",Event(kind:change,checked:true))
      grip.key(36)
      f.turns()
      check f.rt.find("p5-split").node.normalizeProps.standardUi.get.split.get.ratio==ratio
    finally:f.close()

  test "Stepper blocks next until template and field completion":
    let f=mountPage("stepper")
    try:
      check IsWindowEnabled(f.hwnd("step-next"))==0
      f.hwnd("template-ready").click()
      f.turns()
      f.hwnd("step-next").click()
      f.turns()
      check IsWindowEnabled(f.hwnd("step-next"))==0
      f.hwnd("step-draft").edit("已配置")
      f.turns()
      check IsWindowEnabled(f.hwnd("step-next"))!=0
    finally:f.close()

  test "Navigation only claims its keys and blocks background actions behind a modal":
    var modal=false
    var changed=0
    var watched:HWND
    var delegated:seq[tuple[msg:UINT,key:WPARAM,hasMsg:bool]]
    var nativeCalls=systemWin32Calls()
    let stock=nativeCalls.defaultSubclass
    nativeCalls.defaultSubclass=proc(w:HWND,m:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
      if w==watched and m in [WM_GETDLGCODE, WM_KEYDOWN]:
        delegated.add((m,wp,lp!=0))
      stock(w,m,wp,lp)
    let a=fixtureApplication(proc():Node =
      column(@[
        toolbar("工具",@[ToolAction(id:"one",label:"甲"),ToolAction(id:"two",label:"乙")],
          proc(id:string,pressed:bool)=inc changed),
        stepper("步骤",@[StepChoice(id:"first",label:"第一",complete:true),
          StepChoice(id:"second",label:"第二",complete:true),
          StepChoice(id:"third",label:"第三",complete:true)],"third",ui.fieldDescription("说明"),
          proc(id:string)=inc changed),
        collapsible("详情",false,ui.fieldDescription("明细"),proc(e:Event)=inc changed),
        ui.dialog("确认",modal,closable=false,key="modal",
          content= @[ui.button("留在模态",key="modal-target")])
      ]),"Native navigation gate").withNativeTheme(galleryLight)
    let f=mountApp(a,nativeCalls=nativeCalls)
    try:
      let tool=f.hwnd("one")
      let lastTool=f.hwnd("two")
      let step=f.hwnd("step-first")
      let lastStep=f.hwnd("step-second")
      let disclosure=f.hwnd("disclosure-trigger")
      discard SetFocus(tool)
      tool.key(39)
      check GetFocus()==lastTool
      discard SetFocus(step)
      step.key(40)
      check GetFocus()==lastStep
      for (target, supported, unsupported) in [(tool,39'u,38'u),(step,40'u,39'u),(disclosure,39'u,40'u)]:
        watched=target
        discard SetFocus(target)
        delegated.setLen(0)
        var msg=MSG(hwnd:target,message:WM_KEYDOWN,wParam:unsupported)
        let plain=SendMessageW(target,WM_GETDLGCODE,supported,0)
        let unused=SendMessageW(target,WM_GETDLGCODE,unsupported,cast[LPARAM](addr msg))
        target.key(unsupported)
        check (plain and 4)==0 and (unused and 4)==0
        check delegated== @[(WM_GETDLGCODE,supported,false),(WM_GETDLGCODE,unsupported,true),(WM_KEYDOWN,unsupported,false)]
        check GetFocus()==target
      watched=nil
      modal=true
      discard f.rt.refresh()
      f.turns()
      let target=f.hwnd("modal-target")
      require GetFocus()==target and IsWindowEnabled(f.h.windowHandle)==0
      for (background,keyCode) in [(tool,39'u),(step,40'u),(disclosure,39'u),(disclosure,13'u)]:
        var msg=MSG(hwnd:background,message:WM_KEYDOWN,wParam:keyCode)
        check (SendMessageW(background,WM_GETDLGCODE,keyCode,cast[LPARAM](addr msg)) and 4)==0
        background.key(keyCode)
      check f.s.queuedEvents==0
      f.turns()
      check GetFocus()==target and changed==0
    finally:f.close()

  test "Scrollable viewport takes Tab and scrolls through the production Host pump":
    let f=mountPage("scrollable")
    try:
      f.h.setSafeTick(proc()=f.w.safeListTurn())
      let view=f.hwnd("p5-scroll")
      let before=GetNextDlgTabItem(f.h.windowHandle,view,1)
      require view!=nil and before!=nil and before!=view
      discard SetFocus(before)
      require GetFocus()==before
      proc pump(vk:WPARAM) =
        require PostMessageW(GetFocus(),WM_KEYDOWN,vk,1)!=0
        require PostMessageW(f.h.windowHandle,WM_HOST_TICK,0,0)!=0
        PostQuitMessage(0)
        require f.h.pump()==0
      pump(9)
      require GetFocus()==view
      var bar=SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:7)
      require GetScrollInfo(view,1,addr bar)!=0 and bar.nPos==0
      pump(40)
      require GetScrollInfo(view,1,addr bar)!=0
      check bar.nPos>0 and bar.nPos<bar.nMax-int32(bar.nPage)+1 and GetFocus()==view
      pump(35)
      require GetScrollInfo(view,1,addr bar)!=0
      check bar.nPos==bar.nMax-int32(bar.nPage)+1 and GetFocus()==view
      pump(36)
      require GetScrollInfo(view,1,addr bar)!=0
      check bar.nPos==0 and GetFocus()==view
    finally:f.close()

  test "Scrollable keeps recursive focus for dynamic interactive descendants":
    var mode=0
    let app=fixtureApplication(proc():Node =
      var rows= @[ui.label("Read-only",key="read-row")]
      if mode in [1,2]:
        rows.add(column(@[input("value",key="child-edit",disabled=mode==2)],key="nested"))
      if mode==3:
        rows.add(column(@[ui.scrollArea(ui.scrollAreaContent(@[ui.label("invalid")]),80,key="invalid-inner")],key="nested-invalid"))
      column(@[
        ui.button("Before",key="left"),
        scrollable("Records",rows,120,key="dynamic"),
        ui.button("After",key="right")]),
      "Scrollable transition",500,400).withNativeTheme(galleryLight)
    let f=mountApp(app,500,400)
    try:
      f.h.setSafeTick(proc()=f.w.safeListTurn())
      let view=f.hwnd("dynamic")
      let first=f.hwnd("left")
      let last=f.hwnd("right")
      proc next(w:HWND):HWND = GetNextDlgTabItem(f.h.windowHandle,w,0)
      proc tab(w:HWND) =
        require GetFocus()==w
        require PostMessageW(w,WM_KEYDOWN,9,1)!=0
        PostQuitMessage(0)
        require f.h.pump()==0
      require next(first)==view
      discard SetFocus(first)
      tab(first)
      require GetFocus()==view
      mode=1
      discard f.rt.refresh()
      f.turns()
      let field=f.hwnd("child-edit")
      require field!=nil and f.hwnd("dynamic")==view and GetFocus()==view
      discard SetFocus(first)
      tab(first)
      require GetFocus()==field and next(field)==last
      mode=3 # Existing contract rejects the unsupported nested scroll before apply.
      expect UiError:discard f.rt.refresh()
      f.turns()
      require f.hwnd("dynamic")==view and f.hwnd("child-edit")==field
      check GetFocus()==field and next(first)==field
      discard SetFocus(first)
      mode=2
      discard f.rt.refresh()
      f.turns()
      check f.hwnd("child-edit")==field and IsWindowEnabled(field)==0
      check next(first)==last and GetFocus()==first
      mode=1
      discard f.rt.refresh()
      f.turns()
      require f.hwnd("child-edit")==field and IsWindowEnabled(field)!=0
      discard ShowWindow(field,SW_HIDE)
      check IsWindowVisible(field)==0 and next(first)==last and GetFocus()==first
      discard ShowWindow(field,SW_SHOW)
      tab(first)
      require GetFocus()==field
      discard SetFocus(first)
      mode=0
      discard f.rt.refresh()
      f.turns()
      check f.hwnd("dynamic")==view and IsWindow(field)==0
      check GetFocus()==first and next(first)==view
    finally:f.close()
