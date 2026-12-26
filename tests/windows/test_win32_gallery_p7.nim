when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P7 requires Windows and leafProtocolProbes".}
import std/[math,options,strutils,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,calls]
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


proc rect(w:HWND):RECT =
  require w!=nil and GetWindowRect(w,addr result)!=0

proc resize(f:Fixture,width:int) =
  let window=f.h.windowHandle
  let screen=rect(window)
  let scale=f.h.context.scale
  require SetWindowPos(window,nil,0,0,int32(round(float64(width)*scale)),screen.bottom-screen.top,0x0016)!=0
  let ctx=f.h.context
  f.w.relayout(DipSize(width:ctx.contentWidth,height:ctx.contentHeight),int(round(ctx.scale*96)))
  f.turns()

proc caption(w:HWND):string =
  let n=GetWindowTextLengthW(w)+1
  let data=newWideCString(int(n))
  discard GetWindowTextW(w,cast[WidePtr](unsafeAddr data[0]),n)
  $data

proc bar(window:HWND):tuple[pos,last:int32] =
  var state=SCROLLINFO(cbSize:UINT(sizeof(SCROLLINFO)),fMask:7)
  require GetScrollInfo(window,1,addr state)!=0
  (state.nPos,max(0'i32,state.nMax-max(0'i32,int32(state.nPage)-1)))

proc element(n:MountedNode,key:string):MountedNode =
  if n.node.key==key:return n
  for child in n.children:
    let e=child.element(key)
    if e!=nil:return e

proc local(f:Fixture,scope,key:string):HWND =
  let e=f.rt.find(scope).element(key)
  require e!=nil
  f.w.nativeWindowForTest(f.s.handleFor(e.id))

suite "P7 target windows and controlled events":
  test "Message uses real text bounds, both directions; Marker caption remains meaningful":
    let f=mountPage("message")
    try:
      let received=f.hwnd("received")
      let response=f.hwnd("response")
      let body=f.local("received","body")
      let author=f.local("received","caption")
      let left=f.local("received","surface")
      let right=f.local("response","surface")
      check caption(author).contains("林知远 · 10:24")
      check caption(body).contains("已更新组件清单")
      check rect(left).left==rect(received).left
      check abs(rect(right).right-rect(response).right)<=1
      check rect(right).left>rect(response).left
      let wide=rect(received)
      f.resize(330)
      check rect(received).bottom-rect(received).top>=wide.bottom-wide.top
      check rect(author).bottom<=rect(body).top and rect(body).bottom<=rect(received).bottom
    finally:f.close()
    let m=mountPage("marker")
    try:
      check caption(m.local("created","label"))=="创建 · 已完成"
      check caption(m.local("review","status-icon"))=="当前"
    finally:m.close()

  test "MessageScroller uses real scrollbar position, preserves a measured row, follows only the tail":
    # One notch followed by Up must leave the first row partially visible.
    var native=systemWin32Calls()
    let original=native.systemParameters
    native.systemParameters=proc(action,param:UINT,value:pointer,flags,dpi:UINT):BOOL =
      if action!=SPI_GETWHEELSCROLLLINES:return original(action,param,value,flags,dpi)
      cast[ptr UINT](value)[]=2
      1
    let f=mountPage("message-scroller",native)
    try:
      let port=f.hwnd("viewport")
      f.hwnd("p7-batch").click()
      f.turns()
      check port.bar.last>50 and port.bar.pos==port.bar.last
      discard SetFocus(port)
      port.key(36) # Home
      f.turns()
      check port.bar.pos==0
      discard SendMessageW(port,WM_MOUSEWHEEL,WPARAM(uint32(cast[uint16](-120'i16)) shl 16),0)
      port.key(38) # Retain a partial first message after the wheel.
      f.turns()
      let anchor=f.hwnd("initial-1")
      let rowTop=rect(anchor).top-rect(port).top
      let before=port.bar
      check before.pos>0 and before.pos<before.last
      f.hwnd("p7-batch").click()
      f.turns()
      check port.bar.pos==before.pos and rect(anchor).top-rect(port).top==rowTop
      check caption(f.hwnd("tail")).contains("3 条新消息")
      let history=f.hwnd("history")
      discard f.rt.dispatch("p7-history-refuse",Event(kind:change,checked:true))
      history.click();history.click();f.turns()
      let refused=normalizeProps(f.rt.find("history").node).standardUi.get
      check refused.historyGeneration==some(1'u64) # Same captured batch did not claim #2.
      check IsWindowEnabled(history)!=0 and port.bar.pos==before.pos
      check rect(anchor).top-rect(port).top==rowTop
      expect UiError:discard f.rt.find("old-1-1")
      discard f.rt.dispatch("p7-history-refuse",Event(kind:change,checked:false))
      history.click();f.turns()
      check IsWindowEnabled(history)==0
      f.hwnd("p7-history-error").click();f.turns()
      f.hwnd("history").click();f.turns()
      f.hwnd("p7-history-ok").click();f.turns()
      check rect(anchor).top-rect(port).top==rowTop
      check f.rt.find("old-3-1").node.key=="old-3-1"
      check port.bar.pos>before.pos and caption(f.hwnd("tail")).contains("3 条新消息")
      f.resize(380)
      check abs(rect(anchor).top-rect(port).top-rowTop)<=1
      f.hwnd("tail").click();f.turns()
      check port.bar.pos==port.bar.last and not caption(f.hwnd("tail")).contains("条新消息")
      let composer=f.hwnd("p7-composer")
      discard SetFocus(composer)
      composer.edit("保留焦点")
      f.turns()
      discard SendMessageW(composer,EM_SETSEL,1,3)
      let selection=SendMessageW(composer,EM_GETSEL,0,0)
      let undo=SendMessageW(composer,0x00c6,0,0) # EM_CANUNDO
      require undo!=0
      let tail=port.bar
      discard f.rt.dispatch("p7-batch",Event(kind:click))
      f.turns()
      check port.bar.pos==port.bar.last and port.bar.last>tail.last
      check GetFocus()==composer and caption(composer)=="保留焦点"
      check SendMessageW(composer,EM_GETSEL,0,0)==selection and SendMessageW(composer,0x00c6,0,0)==undo

      discard SetFocus(port)
      let readingTail=port.bar
      discard f.rt.dispatch("p7-batch",Event(kind:click))
      f.turns()
      check GetFocus()==port and port.bar.pos==readingTail.pos and port.bar.last>readingTail.last
      port.key(35) # Explicit End reaches the same viewport tail despite reading focus.
      f.turns()
      check port.bar.pos==port.bar.last
      discard SetFocus(nil)
      let noFocusTail=port.bar
      discard f.rt.dispatch("p7-batch",Event(kind:click))
      f.turns()
      check GetFocus()==nil and port.bar.pos==port.bar.last and port.bar.last>noFocusTail.last
    finally:f.close()

  test "Questionnaire exercises native EDIT IME gating, choices, backtracking and duplicate submission":
    let f=mountPage("questionnaire")
    try:
      let first=f.hwnd("answer")
      discard SetFocus(first)
      first.key(13);f.turns()
      check caption(f.hwnd("error")).contains("必填")
      first.edit("林知远");f.turns()
      discard SendMessageW(first,WM_IME_STARTCOMPOSITION,0,0)
      first.key(13);f.turns()
      check IsWindow(first)!=0 and GetFocus()==first
      discard SendMessageW(first,WM_IME_ENDCOMPOSITION,0,0)
      f.turns()
      first.key(13);f.turns()
      let radio=f.hwnd("option-easy")
      check IsWindow(first)==0 and GetFocus()==radio
      radio.click();f.turns()
      check SendMessageW(radio,BM_GETCHECK,0,0)==1
      f.hwnd("previous-question").click();f.turns()
      let previous=f.hwnd("answer")
      check caption(previous)=="林知远"
      previous.edit("林知远（已修订）");f.turns()
      previous.key(13);f.turns()
      check SendMessageW(f.hwnd("option-easy"),BM_GETCHECK,0,0)==1
      f.hwnd("advance-question").click();f.turns()
      f.hwnd("option-input").click();f.turns()
      f.hwnd("advance-question").click();f.turns()
      let finalEdit=f.hwnd("answer")
      finalEdit.edit("12");f.turns()
      discard f.rt.dispatch("p7-refuse",Event(kind:change,checked:true))
      finalEdit.key(13)
      f.hwnd("advance-question").click()
      f.turns()
      check caption(finalEdit)=="12"
      check caption(f.hwnd("p7-question-result")).contains("拒绝")
      check IsWindowEnabled(f.hwnd("advance-question"))==0
      discard f.rt.dispatch("p7-refuse",Event(kind:change,checked:false))
      f.hwnd("p7-rearm").click();f.turns()
      f.hwnd("advance-question").click();f.turns()
      check caption(f.hwnd("p7-question-result")).contains("4 个有稳定 ID 的答案")
    finally:f.close()

  test "Questionnaire reuses the native EDIT through mode changes and blocks native writes":
    let f=mountPage("questionnaire")
    try:
      let editor=f.hwnd("answer")
      require editor!=nil
      discard SetFocus(editor)
      editor.edit("林知远");f.turns()
      discard SendMessageW(editor,EM_SETSEL,1,2)
      let previousSelection=SendMessageW(editor,EM_GETSEL,0,0)
      let previousUndo=SendMessageW(editor,0x00c6,0,0)
      discard f.rt.dispatch("p7-view-only",Event(kind:change,checked:true))
      f.turns()
      check f.hwnd("answer")==editor and GetFocus()==editor and IsWindowEnabled(editor)!=0
      check caption(editor)=="林知远" and SendMessageW(editor,EM_GETSEL,0,0)==previousSelection
      check SendMessageW(editor,0x00c6,0,0)==previousUndo
      editor.edit("不可替换")
      discard SendMessageW(editor,EM_SETSEL,1,2)
      discard SendMessageW(editor,WM_IME_STARTCOMPOSITION,0,0)
      editor.key(13)
      discard SendMessageW(editor,WM_IME_ENDCOMPOSITION,0,0)
      f.turns()
      check f.hwnd("answer")==editor and caption(editor)=="林知远"
      discard f.rt.dispatch("p7-lock-form",Event(kind:change,checked:true))
      f.turns()
      check f.hwnd("answer")==editor and IsWindowEnabled(editor)==0
      check IsWindowEnabled(f.hwnd("advance-question"))==0 and IsWindowEnabled(f.hwnd("reset-question"))==0
      editor.key(13)
      f.turns()
      check f.hwnd("answer")==editor and caption(editor)=="林知远"
      discard f.rt.dispatch("p7-lock-form",Event(kind:change,checked:false))
      discard f.rt.dispatch("p7-view-only",Event(kind:change,checked:false))
      f.turns()
      check f.hwnd("answer")==editor and IsWindowEnabled(editor)!=0
      check SendMessageW(editor,EM_GETSEL,0,0)==previousSelection
      discard SetFocus(editor)
      editor.key(13);f.turns()
      check f.hwnd("option-easy")!=nil
    finally:f.close()
