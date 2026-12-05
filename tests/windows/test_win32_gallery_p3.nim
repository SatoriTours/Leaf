when not defined(windows): {.error:"Native Gallery P3 requires Windows".}
import std/[options,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,styles,native_theme]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,skin]
import leaf/ui/tokens
{.compile:"range_value_probe.c".}
proc rangeAttach(window:pointer):int32 {.importc:"leaf_range_probe_attach".}
proc rangeRelease() {.importc:"leaf_range_probe_release".}
proc rangeRead(readonly:ptr cint,value,minimum,maximum,step:ptr float64):int32 {.importc:"leaf_range_probe_read".}
proc rangeWrite(value:float64):int32 {.importc:"leaf_range_probe_write".}
proc UpdateWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc GetPixel(dc:HDC,x,y:int32):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc currentPixel(w:HWND):DWORD =
  discard refreshSkin(w)
  discard UpdateWindow(w)
  var rect:RECT
  require GetClientRect(w,addr rect)!=0
  let dc=GetDC(w)
  require dc!=nil
  defer:discard ReleaseDC(w,dc)
  GetPixel(dc,rect.right div 2,rect.bottom div 2)
import ../../examples/component_gallery/[main,model,catalog]

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountPage(id:string):Fixture =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  let app=galleryApplication(m)
  let activity=newUiScopeActivity()
  let rt=newRuntime(guardUiApplication(app,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(app.title,DipSize(width:680,height:790),theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  discard ShowWindow(h.windowHandle,SW_SHOW)
  w.safeListTurn()
  (h,w,s,rt)

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  check f.w.diagnostics.liveWindows==0
  check f.w.diagnostics.liveFonts==0
  check f.w.diagnostics.liveSelects==0
  check f.w.diagnostics.livePopovers==0

proc id(f:Fixture,key:string):NodeHandle = f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND = f.w.nativeWindowForTest(f.id(key))
proc settle(f:Fixture) =
  f.w.safeListTurn()
  f.w.safeListTurn()

proc text(window:HWND):string =
  let buffer=newWideCString(512)
  discard GetWindowTextW(window,cast[WidePtr](unsafeAddr buffer[0]),512)
  $buffer

proc cls(window:HWND):string =
  let buffer=newWideCString(100)
  discard GetClassNameW(window,cast[WidePtr](unsafeAddr buffer[0]),100)
  $buffer

proc edit(window:HWND,replacement:string) =
  let value=newWideCString(replacement)
  discard SendMessageW(window,EM_SETSEL,0,-1)
  discard SendMessageW(window,0x00c2,1,cast[LPARAM](unsafeAddr value[0])) # EM_REPLACESEL

proc key(window:HWND,v:WPARAM) = discard SendMessageW(window,WM_KEYDOWN,v,0)
proc activate(window:HWND) = discard SendMessageW(window,BM_CLICK,0,0)
proc pumpCalendarKey(f:Fixture,window:HWND,key:WPARAM) =
  require GetFocus()==window
  require PostMessageW(window,WM_KEYDOWN,key,1)!=0
  require PostMessageW(f.h.windowHandle,WM_HOST_TICK,0,0)!=0
  # Quit after the already queued key and wake, without closing the test HWNDs.
  PostQuitMessage(0)
  require f.h.pump()==0
proc at(x,y:int32):LPARAM = LPARAM((y shl 16) or (x and 0xffff))

suite "P3 native Gallery structured input":
  test "NumberInput EDIT retains HWND, native Undo and accepted stepping rules":
    let f=mountPage("number-input")
    try:
      let input=f.hwnd("value")
      require input!=nil and input.cls=="Edit"
      discard SetFocus(input)
      input.edit("7")
      f.settle()
      check input.text=="7"
      check SendMessageW(input,0x00c6,0,0)!=0 # EM_CANUNDO
      discard SendMessageW(input,0x00c7,0,0) # EM_UNDO
      f.settle()
      check input.text=="3"
      input.key(38)
      f.settle()
      check input.text=="4" and f.hwnd("value")==input
      discard SendMessageW(input,EM_SETSEL,0,1)
      discard f.rt.dispatch("p3-accept",Event(kind:change,checked:false))
      input.key(38)
      f.settle()
      check input.text=="4"
      check SendMessageW(input,EM_GETSEL,0,0)==0x00010000
    finally:f.close()

  test "native trackbar drags, uses keyboard lattice and settles refused native movement":
    let f=mountPage("slider")
    try:
      let slide=f.hwnd("p3-slider")
      require slide!=nil and slide.cls=="msctls_trackbar32"
      discard SetFocus(slide)
      check SendMessageW(slide,0x400,0,0)==65
      check SendMessageW(slide,0x418,0,0)==5 # TBM_GETLINESIZE.

      slide.key(39)
      f.settle()
      check SendMessageW(slide,0x400,0,0)==70
      var thumb,channel:RECT
      discard SendMessageW(slide,0x419,0,cast[LPARAM](addr thumb))
      discard SendMessageW(slide,0x41a,0,cast[LPARAM](addr channel))
      require thumb.right>thumb.left and channel.right>channel.left
      let x=(thumb.left+thumb.right) div 2
      let y=(thumb.top+thumb.bottom) div 2
      discard SendMessageW(slide,0x0201,1,at(x,y))
      discard SendMessageW(slide,0x0200,1,at(channel.left+4,y))
      discard SendMessageW(slide,0x0202,0,at(channel.left+4,y))
      f.settle()
      let accepted=SendMessageW(slide,0x400,0,0)
      check accepted<70 and accepted mod 5==0
      discard f.rt.dispatch("p3-accept",Event(kind:change,checked:false))
      slide.key(39)
      f.settle()
      check SendMessageW(slide,0x400,0,0)==accepted
    finally:f.close()

  test "read-only Slider keeps focus and value, even through the retained RangeValue pattern":
    let f=mountPage("slider")
    var closed=false
    defer:rangeRelease()
    try:
      let s=f.hwnd("p3-slider")
      require rangeAttach(cast[pointer](s))==1
      var readonly:cint
      var value,lo,hi,step:float64
      template readRange() = require rangeRead(addr readonly,addr value,addr lo,addr hi,addr step)==0
      readRange()
      check (readonly,value,lo,hi,step)==(0.cint,65.0,0.0,100.0,5.0)
      discard SetFocus(s)
      check rangeWrite(70)==0  # posted before the mode switches; not yet delivered
      discard f.rt.dispatch("p3-read-only",Event(kind:change,checked:true))
      f.settle()
      var message:MSG
      require PeekMessageW(addr message,s,0x8027,0x8027,1)!=0
      discard DispatchMessageW(addr message)
      f.settle()
      check SendMessageW(s,0x400,0,0)==65
      check f.hwnd("p3-slider")==s and IsWindowEnabled(s)!=0 and GetFocus()==s
      check (GetWindowLongW(s,GWL_STYLE) and 0x10000)!=0 # WS_TABSTOP
      readRange()
      check readonly==1
      check rangeWrite(70)==cast[int32](0x80131509'u32)
      s.key(39)
      discard SendMessageW(s,0x020a,WPARAM(120 shl 16),0)
      discard SendMessageW(s,0x0201,1,at(5,10))
      discard SendMessageW(s,0x0200,1,at(80,10))
      discard SendMessageW(s,0x0202,0,at(80,10))
      discard SendMessageW(s,0x0405,1,90)
      discard SendMessageW(s,0x0422,1,95)
      f.settle()
      check SendMessageW(s,0x400,0,0)==65
      f.hwnd("p3-set-slider").activate()
      f.settle()
      readRange()
      check value==80 and SendMessageW(s,0x400,0,0)==80
      discard f.rt.dispatch("p3-disabled",Event(kind:change,checked:true))
      f.settle()
      check IsWindowEnabled(s)==0
      check rangeWrite(70)==cast[int32](0x80040200'u32)
      discard f.rt.dispatch("p3-disabled",Event(kind:change,checked:false))
      discard f.rt.dispatch("p3-read-only",Event(kind:change,checked:false))
      f.settle()
      readRange()
      check readonly==0 and f.hwnd("p3-slider")==s
      check rangeWrite(81)<0
      check rangeWrite(75)==0
      require PeekMessageW(addr message,s,0x8027,0x8027,1)!=0
      discard DispatchMessageW(addr message)
      f.settle()
      readRange()
      check value==75 and SendMessageW(s,0x400,0,0)==75
      discard f.rt.dispatch("p3-accept",Event(kind:change,checked:false))
      check rangeWrite(70)==0
      require PeekMessageW(addr message,s,0x8027,0x8027,1)!=0
      discard DispatchMessageW(addr message)
      f.settle()
      readRange()
      check value==75 and SendMessageW(s,0x400,0,0)==75
      f.close()
      closed=true
      check rangeRead(addr readonly,addr value,addr lo,addr hi,addr step)==cast[int32](0x80040201'u32)
    finally:
      if not closed:f.close()

  test "custom draw crosses the SDK RECT boundary without moving or transposing edges":
    let rect=customDrawRectForTest(-17,-31,46,92)
    check (rect.left,rect.top,rect.right,rect.bottom)==(-17'i32,-31'i32,46'i32,92'i32)

  test "whole-star rating draws vectors with clean radio names, keys and controlled requests":
    let f=mountPage("rating")
    try:
      let three=f.hwnd("star-3")
      let four=f.hwnd("star-4")
      let five=f.hwnd("star-5")
      require three!=nil and four!=nil and five!=nil
      let group=f.hwnd("p3-rating")
      check group.cls=="Button" and (GetWindowLongW(group,GWL_STYLE) and 0xf)==7
      check group.text=="使用体验评分" and GetParent(three)==group
      check three.text=="3 星" and four.text=="4 星" and five.text=="5 星"
      check standardRatingMark(three)==RatingMark.filled
      check standardRatingMark(four)==RatingMark.outline
      require not highContrastActive()
      let ink=colorRef(rgb24(galleryLight.uiPalette[UiColorToken.primary]))
      check currentPixel(three)==ink
      check currentPixel(four)!=ink
      discard SetFocus(three)
      three.key(39)
      f.settle()
      check GetFocus()==four and SendMessageW(four,BM_GETCHECK,0,0)==1
      check currentPixel(four)==ink
      discard SetFocus(five)
      five.key(32)
      discard SendMessageW(five,0x0101,32,0)
      f.settle()
      check SendMessageW(five,BM_GETCHECK,0,0)==1
      discard f.rt.dispatch("p3-accept",Event(kind:change,checked:false))
      three.activate()
      f.settle()
      check SendMessageW(five,BM_GETCHECK,0,0)==1
      discard f.rt.dispatch("p3-read-only",Event(kind:change,checked:true))
      f.settle()
      check IsWindowEnabled(five)==0 and standardRatingMark(five)==RatingMark.filled
      f.hwnd("window-theme").activate()
      f.settle()
      check f.h.nativeTheme==galleryDark and f.hwnd("p3-rating")==group
      check group.text=="使用体验评分"
      # Wide group center is beyond its five fixed-size radio HWNDs.
      check currentPixel(group)==colorRef(surfaceColor(galleryDark,group))
    finally:f.close()

  test "ordinary Select focuses its popup; editable search keeps the EDIT focused":
    let select=mountPage("select")
    try:
      let trigger=select.hwnd("workspace-trigger")
      discard SetFocus(trigger)
      trigger.activate()
      select.settle()
      let popup=select.w.selectStateForTest(select.id("p3-select")).popup
      require popup!=nil
      check GetFocus()==popup
      popup.key(40)
      popup.key(13)
      select.settle()
      check select.rt.find("p3-select").node.selectProps.get.value=="dev"
      check GetFocus()==trigger
    finally:select.close()
    let combo=mountPage("combobox")
    try:
      let input=combo.hwnd("query")
      let root=combo.id("search-select")
      discard SetFocus(input)
      input.edit("杭")
      combo.settle()
      check combo.w.selectStateForTest(root).visible and GetFocus()==input
      input.key(40)
      input.key(13)
      combo.settle()
      check input.text=="杭州" and GetFocus()==input
      input.edit("无结果")
      combo.settle()
      require combo.w.selectStateForTest(root).visible
      input.key(13)
      combo.settle()
      check input.text=="无结果"
      input.key(27)
      combo.settle()
      check not combo.w.selectStateForTest(root).visible and GetFocus()==input
    finally:combo.close()

  test "Calendar navigation settles through the production Host message pump":
    let f=mountPage("calendar")
    try:
      let active=f.hwnd("day-22")
      require active!=nil and IsWindowEnabled(f.hwnd("day-23"))==0
      f.h.setSafeTick(proc()=f.w.safeListTurn())
      discard SetFocus(active)
      f.pumpCalendarKey(active,37)
      check f.hwnd("day-22").text=="22 ✓"
      check f.s.acceptedEntity(f.id("day-21")).props.standardUi.get.calendarDay=="active"
      require GetFocus()==f.hwnd("day-21")
      f.pumpCalendarKey(f.hwnd("day-21"),39)
      require GetFocus()==active
      f.pumpCalendarKey(active,39)
      check f.hwnd("day-22").text=="22 ✓"
      require GetFocus()==f.hwnd("day-24")
      f.pumpCalendarKey(f.hwnd("day-24"),13)
      check f.hwnd("day-24").text=="24 ✓"
      check GetFocus()==f.hwnd("day-24")
      let other=f.hwnd("day-20")
      let after=f.id("day-25")
      var handedOff=false
      f.h.setSafeTick(proc()=
        f.s.drainEvents()
        if not handedOff and f.s.acceptedEntity(after).props.standardUi.get.calendarDay=="active":
          discard SetFocus(other)
          handedOff=GetFocus()==other
        f.w.safeListTurn()
        if handedOff:check GetFocus()==other)
      f.pumpCalendarKey(f.hwnd("day-24"),39)
      check f.s.acceptedEntity(after).props.standardUi.get.calendarDay=="active"
      check handedOff and GetFocus()==other
    finally:f.close()

  test "Calendar skips disabled dates and DatePicker closes/returns focus without selecting":
    let calendar=mountPage("calendar")
    try:
      let active=calendar.hwnd("day-22")
      require active!=nil and IsWindowEnabled(calendar.hwnd("day-23"))==0
      discard SetFocus(active)
      active.key(39)
      calendar.settle()
      check GetFocus()==calendar.hwnd("day-24")
      calendar.hwnd("day-24").activate()
      calendar.settle()
      check calendar.hwnd("day-24").text=="24 ✓"
      calendar.hwnd("next-month").activate()
      calendar.settle()
      check calendar.rt.find("day-24").node.placeholder=="2026-12-24"
      let december=calendar.hwnd("day-24")
      discard SetFocus(december)
      december.key(33)
      calendar.settle()
      check calendar.rt.find("day-24").node.placeholder=="2026-11-24"
      check GetFocus()==calendar.hwnd("day-24")
    finally:calendar.close()
    let picker=mountPage("date-picker")
    try:
      let input=picker.hwnd("date-edit")
      input.edit("2000-02-29")
      picker.settle()
      input.key(13)
      picker.settle()
      check input.text=="2000-02-29"
      let trigger=picker.hwnd("date-trigger")
      discard SetFocus(trigger)
      trigger.activate()
      picker.settle()
      check picker.rt.find("date-picker-popup").node.popoverProps.get.open
      picker.hwnd("day-29").key(27)
      picker.settle()
      check not picker.rt.find("date-picker-popup").node.popoverProps.get.open
      check GetFocus()==trigger and input.text=="2000-02-29"
    finally:picker.close()

  test "TimeField, OtpInput and ColorPicker have native editing and controlled updates":
    let clock=mountPage("time-field")
    try:
      let control=clock.hwnd("time-edit")
      control.edit("23:58")
      clock.settle()
      control.key(38)
      clock.settle()
      check control.text=="23:59"
      discard SetFocus(control)
      discard clock.rt.dispatch("p3-read-only",Event(kind:change,checked:true))
      clock.settle()
      check GetFocus()==control and IsWindowEnabled(control)!=0
      check (GetWindowLongW(control,GWL_STYLE) and 0x10000)!=0
      check (GetWindowLongW(control,GWL_STYLE) and 0x800)!=0 # ES_READONLY
      discard SendMessageW(control,EM_SETSEL,0,2)
      control.key(38)
      control.key(13)
      discard SendMessageW(control,WM_CHAR,WPARAM(ord('7')),0)
      clock.settle()
      check control.text=="23:59" and SendMessageW(control,EM_GETSEL,0,0)==0x00020000
      discard clock.rt.dispatch("p3-disabled",Event(kind:change,checked:true))
      clock.settle()
      check IsWindowEnabled(control)==0
      discard clock.rt.dispatch("p3-disabled",Event(kind:change,checked:false))
      discard clock.rt.dispatch("p3-read-only",Event(kind:change,checked:false))
      clock.settle()
      check clock.hwnd("time-edit")==control and (GetWindowLongW(control,GWL_STYLE) and 0x800)==0
      control.edit("21:59")
      clock.settle()
      control.key(38)
      clock.settle()
      check control.text=="22:14"
    finally:clock.close()
    let otp=mountPage("otp-input")
    try:
      let input=otp.hwnd("otp-edit")
      discard SetFocus(input)
      input.edit("001234") # One native batch replacement; real clipboard remains a site check.
      otp.settle()
      check input.text=="001234"
      input.edit("x")
      otp.settle()
      check input.text=="001234"
      discard SendMessageW(input,EM_SETSEL,6,6)
      discard SendMessageW(input,WM_CHAR,8,0)
      otp.settle()
      check input.text=="00123"
    finally:otp.close()
    let color=mountPage("color-picker")
    try:
      let alpha=color.hwnd("channel-3")
      let hex=color.hwnd("hex-edit")
      check SendMessageW(alpha,0x401,0,0)==0 and SendMessageW(alpha,0x402,0,0)==255
      check SendMessageW(alpha,0x400,0,0)==255
      alpha.key(37)
      color.settle()
      check hex.text=="#245DE7FE"
      hex.edit("#ABCDEF80")
      color.settle()
      color.hwnd("apply-color").activate()
      color.settle()
      hex.edit("#00000000")
      color.settle()
      color.hwnd("cancel-color").activate()
      color.settle()
      check hex.text=="#ABCDEF80"
    finally:color.close()
