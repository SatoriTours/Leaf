## Internal per-host call table. System defaults forward every call to Win32.
import ./api

{.compile: "frame_probe.c".}
proc leafFrameCompositionRefreshHz(): int32 {.importc: "leaf_frame_composition_refresh_hz", header: "frame_probe.h".}
proc leafFrameMonitorRefreshHz(window: pointer): int32 {.importc: "leaf_frame_monitor_refresh_hz", header: "frame_probe.h".}

{.push stdcall, dynlib: "user32.dll", importc, raises: [].}
proc SetPropW(window: HWND, name: WidePtr, data: HANDLE): BOOL
{.pop.}

type Win32Calls* = object
  registerClass*: proc(windowClass: ptr WNDCLASSEXW): ATOM {.closure, raises: [CatchableError].}
  unregisterClass*: proc(name: WidePtr, instance: HINSTANCE): BOOL {.closure, raises: [CatchableError].}
  createWindow*: proc(exStyle: DWORD, className, title: WidePtr, style: DWORD, x,y,width,height: int32, parent: HWND, menu: HMENU, instance: HINSTANCE, param: pointer): HWND {.closure, raises: [CatchableError].}
  destroyWindow*: proc(window: HWND): BOOL {.closure, raises: [CatchableError].}
  defWindowProc*: proc(window: HWND, message: UINT, wparam: WPARAM, lparam: LPARAM): LRESULT {.closure, raises: [CatchableError].}
  setWindowData*: proc(window: HWND, index: int32, value: int): int {.closure, raises: [CatchableError].}
  getWindowData*: proc(window: HWND, index: int32): int {.closure, raises: [CatchableError].}
  clientRect*: proc(window: HWND, rect: ptr RECT): BOOL {.closure, raises: [CatchableError].}
  systemDpi*: proc(): UINT {.closure, raises: [CatchableError].}
  adjustRect*: proc(rect: ptr RECT, style: DWORD, menu: BOOL, exStyle: DWORD, dpi: UINT): BOOL {.closure, raises: [CatchableError].}
  dpi*: proc(window: HWND): UINT {.closure, raises: [CatchableError].}
  windowPos*: proc(window, after: HWND, x,y,width,height: int32, flags: UINT): BOOL {.closure, raises: [CatchableError].}
  showWindow*: proc(window: HWND, command: int32): BOOL {.closure, raises: [CatchableError].}
  getMessage*: proc(message: ptr MSG, window: HWND, first,last: UINT): BOOL {.closure, raises: [CatchableError].}
  peekMessage*: proc(message: ptr MSG, window: HWND, first,last,remove: UINT): BOOL {.closure, raises: [CatchableError].}
  translateMessage*: proc(message: ptr MSG): BOOL {.closure, raises: [CatchableError].}
  dispatchMessage*: proc(message: ptr MSG): LRESULT {.closure, raises: [CatchableError].}
  dialogMessage*: proc(window: HWND, message: ptr MSG): BOOL {.closure, raises: [CatchableError].}
  postMessage*: proc(window: HWND, message: UINT, wparam: WPARAM, lparam: LPARAM): BOOL {.closure, raises: [CatchableError].}
  setTimer*: proc(window: HWND, timer: UINT_PTR, interval: UINT, callback: TIMERPROC): UINT_PTR {.closure, raises: [CatchableError].}
  killTimer*: proc(window: HWND, timer: UINT_PTR): BOOL {.closure, raises: [CatchableError].}

  createFrameTimer*: proc(highResolution:bool):HANDLE {.closure,raises:[CatchableError].}
  armFrameTimer*: proc(timer:HANDLE,due100ns:int64):BOOL {.closure,raises:[CatchableError].}
  cancelFrameTimer*: proc(timer:HANDLE):BOOL {.closure,raises:[CatchableError].}
  closeFrameTimer*: proc(timer:HANDLE):BOOL {.closure,raises:[CatchableError].}
  waitFrameMessage*: proc(timer:HANDLE):DWORD {.closure,raises:[CatchableError].}
  compositionRefreshRate*: proc():UINT {.closure,raises:[CatchableError].}
  monitorRefreshRate*: proc(window:HWND):UINT {.closure,raises:[CatchableError].}

  immContext*: proc(window: HWND): HIMC {.closure, raises: [CatchableError].}
  immRelease*: proc(window: HWND, context: HIMC): BOOL {.closure, raises: [CatchableError].}
  immNotify*: proc(context: HIMC, action, index, value: DWORD): BOOL {.closure, raises: [CatchableError].}
  createFont*: proc(font: ptr LOGFONTW): HFONT {.closure, raises: [CatchableError].}
  deleteObject*: proc(obj: HGDIOBJ): BOOL {.closure, raises: [CatchableError].}
  setSubclass*: proc(window: HWND, callback: SUBCLASSPROC, id: UINT_PTR, data: DWORD_PTR): BOOL {.closure, raises: [CatchableError].}
  removeSubclass*: proc(window: HWND, callback: SUBCLASSPROC, id: UINT_PTR): BOOL {.closure, raises: [CatchableError].}
  defaultSubclass*: proc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.closure, raises: [CatchableError].}
  setText*: proc(window: HWND, text: WidePtr): BOOL {.closure, raises: [CatchableError].}
  invalidate*: proc(window: HWND, rect: pointer, erase: BOOL): BOOL {.closure, raises: [CatchableError].}
  enable*: proc(window: HWND, enabled: BOOL): BOOL {.closure, raises: [CatchableError].}
  send*: proc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.closure, raises: [CatchableError].}
  getDC*: proc(window: HWND): HDC {.closure, raises: [CatchableError].}
  releaseDC*: proc(window: HWND, dc: HDC): int32 {.closure, raises: [CatchableError].}
  selectObject*: proc(dc: HDC, obj: HGDIOBJ): HGDIOBJ {.closure, raises: [CatchableError].}
  textMetrics*: proc(dc: HDC, metric: ptr TEXTMETRICW): BOOL {.closure, raises: [CatchableError].}
  textExtent*: proc(dc: HDC, text: WidePtr, count: int32, size: ptr SIZE): BOOL {.closure, raises: [CatchableError].}
  drawText*: proc(dc: HDC, text: WidePtr, count: int32, rect: ptr RECT, flags: UINT): int32 {.closure, raises: [CatchableError].}
  systemParameters*: proc(action,param: UINT, value: pointer, flags,dpi: UINT): BOOL {.closure, raises: [CatchableError].}
  systemMetric*: proc(index: int32, dpi: UINT): int32 {.closure, raises: [CatchableError].}
  openTheme*: proc(window: HWND, classList: WidePtr, dpi: UINT): HTHEME {.closure, raises: [CatchableError].}
  closeTheme*: proc(theme: HTHEME): int32 {.closure, raises: [CatchableError].}
  themePartSize*: proc(theme: HTHEME, dc: HDC, part,state: int32, rect: ptr RECT, mode: int32, size: ptr SIZE): int32 {.closure, raises: [CatchableError].}
  themeMargins*: proc(theme: HTHEME, dc: HDC, part,state,property: int32, rect: ptr RECT, margins: ptr MARGINS): int32 {.closure, raises: [CatchableError].}
  rectRegion*: proc(left,top,right,bottom: int32): HRGN {.closure, raises: [CatchableError].}
  unionRegion*: proc(dest, part: HRGN): int32 {.closure, raises: [CatchableError].}
  setRegion*: proc(window: HWND, region: HRGN, redraw: BOOL): int32 {.closure, raises: [CatchableError].}
  scrollInfo*: proc(window: HWND, bar: int32, info: ptr SCROLLINFO): BOOL {.closure, raises: [CatchableError].}
  setScrollInfo*: proc(window: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 {.closure, raises: [CatchableError].}
  focusWindow*: proc(): HWND {.closure, raises: [CatchableError].}
  setFocus*: proc(window: HWND): HWND {.closure, raises: [CatchableError].}
  setCtrlId*: proc(window: HWND, value: int): int {.closure, raises: [CatchableError].}
  windowRect*: proc(window: HWND, rect: ptr RECT): BOOL {.closure, raises: [CatchableError].}
  isWindowEnabled*: proc(window: HWND): BOOL {.closure, raises: [CatchableError].}
  isWindowVisible*: proc(window: HWND): BOOL {.closure, raises: [CatchableError].}
  setLayeredWindowAttributes*: proc(window: HWND, color: DWORD, alpha: uint8,
    flags: DWORD): BOOL {.closure, raises: [CatchableError].}
  monitorFromWindow*: proc(window: HWND, flags: DWORD): HMonitor {.closure, raises: [CatchableError].}
  getMonitorInfo*: proc(monitor: HMonitor, info: pointer): BOOL {.closure, raises: [CatchableError].}
  setWindowTheme*: proc(window: HWND, subApp, subId: WidePtr): int32 {.closure, raises: [CatchableError].}
  getStockObject*: proc(index: int32): HGDIOBJ {.closure, raises: [CatchableError].}
  fillRect*: proc(dc: HDC, rect: ptr RECT, brush: HBRUSH): int32 {.closure, raises: [CatchableError].}
  setDCBrushColor*: proc(dc: HDC, color: DWORD): DWORD {.closure, raises: [CatchableError].}
  setTextColor*: proc(dc: HDC, color: DWORD): DWORD {.closure, raises: [CatchableError].}
  setDCPenColor*: proc(dc: HDC, color: DWORD): DWORD {.closure, raises: [CatchableError].}
  setBkMode*: proc(dc: HDC, mode: int32): int32 {.closure, raises: [CatchableError].}
  redrawWindow*: proc(window: HWND, update: ptr RECT, region: HRGN,
    flags: UINT): BOOL {.closure, raises: [CatchableError].}
  setProp*: proc(window: HWND, name: WidePtr, data: HANDLE): BOOL
    {.closure, raises: [CatchableError].}

proc wheelScrollLines*(calls: Win32Calls, dpi: UINT): UINT =
  ## Query on input so changes in Windows Settings take effect immediately.
  if calls.systemParameters(SPI_GETWHEELSCROLLLINES, 0, addr result, 0, dpi) == 0:
    result = 3

proc systemWin32Calls*(): Win32Calls =
  result.registerClass = proc(windowClass: ptr WNDCLASSEXW): ATOM = RegisterClassExW(windowClass)
  result.unregisterClass = proc(name: WidePtr, instance: HINSTANCE): BOOL = UnregisterClassW(name, instance)
  result.createWindow = proc(exStyle: DWORD, className, title: WidePtr, style: DWORD, x,y,width,height: int32, parent: HWND, menu: HMENU, instance: HINSTANCE, param: pointer): HWND = CreateWindowExW(exStyle,className,title,style,x,y,width,height,parent,menu,instance,param)
  result.destroyWindow = proc(window: HWND): BOOL = DestroyWindow(window)
  result.defWindowProc = proc(window: HWND, message: UINT, wparam: WPARAM, lparam: LPARAM): LRESULT = DefWindowProcW(window,message,wparam,lparam)
  result.setWindowData = proc(window: HWND, index: int32, value: int): int = SetWindowLongPtrW(window,index,value)
  result.getWindowData = proc(window: HWND, index: int32): int = GetWindowLongPtrW(window,index)
  result.clientRect = proc(window: HWND, rect: ptr RECT): BOOL = GetClientRect(window,rect)
  result.systemDpi = proc(): UINT = GetDpiForSystem()
  result.adjustRect = proc(rect: ptr RECT, style: DWORD, menu: BOOL, exStyle: DWORD, dpi: UINT): BOOL = AdjustWindowRectExForDpi(rect,style,menu,exStyle,dpi)
  result.dpi = proc(window: HWND): UINT = GetDpiForWindow(window)
  result.windowPos = proc(window, after: HWND, x,y,width,height: int32, flags: UINT): BOOL = SetWindowPos(window,after,x,y,width,height,flags)
  result.showWindow = proc(window: HWND, command: int32): BOOL = ShowWindow(window,command)
  result.getMessage = proc(message: ptr MSG, window: HWND, first,last: UINT): BOOL = GetMessageW(message,window,first,last)
  result.peekMessage = proc(message: ptr MSG, window: HWND, first,last,remove: UINT): BOOL = PeekMessageW(message,window,first,last,remove)
  result.translateMessage = proc(message: ptr MSG): BOOL = TranslateMessage(message)
  result.dispatchMessage = proc(message: ptr MSG): LRESULT = DispatchMessageW(message)
  result.dialogMessage = proc(window: HWND, message: ptr MSG): BOOL = IsDialogMessageW(window,message)
  result.postMessage = proc(window: HWND, message: UINT, wparam: WPARAM, lparam: LPARAM): BOOL = PostMessageW(window,message,wparam,lparam)
  result.setTimer = proc(window: HWND, timer: UINT_PTR, interval: UINT, callback: TIMERPROC): UINT_PTR = SetTimer(window,timer,interval,callback)
  result.killTimer = proc(window: HWND, timer: UINT_PTR): BOOL = KillTimer(window,timer)

  result.createFrameTimer = proc(highResolution:bool):HANDLE =
    # TIMER_MODIFY_STATE | SYNCHRONIZE, minimum access for this owned handle.
    CreateWaitableTimerExW(nil,nil,if highResolution:2'u32 else:0'u32,0x00100002'u32)
  result.armFrameTimer = proc(timer:HANDLE,due100ns:int64):BOOL =
    var due=due100ns
    SetWaitableTimerEx(timer,addr due,0,nil,nil,nil,0)
  result.cancelFrameTimer = proc(timer:HANDLE):BOOL = CancelWaitableTimer(timer)
  result.closeFrameTimer = proc(timer:HANDLE):BOOL = CloseHandle(timer)
  result.waitFrameMessage = proc(timer:HANDLE):DWORD =
    var handle=timer
    # Win10 QS_ALLINPUT (including TOUCH/POINTER), MWMO_INPUTAVAILABLE.
    # Block even without queued GUI input.
    MsgWaitForMultipleObjectsEx(1,addr handle,0xffffffff'u32,0x1cff'u32,0x0004'u32)
  result.compositionRefreshRate = proc():UINT =
    let value=leafFrameCompositionRefreshHz()
    if value>0:UINT(value) else:UINT(0)
  result.monitorRefreshRate = proc(window:HWND):UINT =
    let value=leafFrameMonitorRefreshHz(cast[pointer](window))
    if value>0:UINT(value) else:UINT(0)

  result.immContext = proc(window: HWND): HIMC = ImmGetContext(window)
  result.immRelease = proc(window: HWND, context: HIMC): BOOL = ImmReleaseContext(window, context)
  result.immNotify = proc(context: HIMC, action, index, value: DWORD): BOOL = ImmNotifyIME(context, action, index, value)
  result.createFont = proc(font: ptr LOGFONTW): HFONT = CreateFontIndirectW(font)
  result.deleteObject = proc(obj: HGDIOBJ): BOOL = DeleteObject(obj)
  result.setSubclass = proc(window: HWND, callback: SUBCLASSPROC, id: UINT_PTR, data: DWORD_PTR): BOOL = SetWindowSubclass(window,callback,id,data)
  result.removeSubclass = proc(window: HWND, callback: SUBCLASSPROC, id: UINT_PTR): BOOL = RemoveWindowSubclass(window,callback,id)
  result.defaultSubclass = proc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT = DefSubclassProc(window,message,wp,lp)
  result.setText = proc(window: HWND, text: WidePtr): BOOL = SetWindowTextW(window,text)
  result.invalidate = proc(window: HWND, rect: pointer, erase: BOOL): BOOL = InvalidateRect(window,rect,erase)
  result.enable = proc(window: HWND, enabled: BOOL): BOOL = EnableWindow(window,enabled)
  result.send = proc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT = SendMessageW(window,message,wp,lp)
  result.getDC = proc(window: HWND): HDC = GetDC(window)
  result.releaseDC = proc(window: HWND, dc: HDC): int32 = ReleaseDC(window,dc)
  result.selectObject = proc(dc: HDC, obj: HGDIOBJ): HGDIOBJ = SelectObject(dc,obj)
  result.textMetrics = proc(dc: HDC, metric: ptr TEXTMETRICW): BOOL = GetTextMetricsW(dc,metric)
  result.textExtent = proc(dc: HDC, text: WidePtr, count: int32, size: ptr SIZE): BOOL = GetTextExtentPoint32W(dc,text,count,size)
  result.drawText = proc(dc: HDC, text: WidePtr, count: int32, rect: ptr RECT, flags: UINT): int32 = DrawTextW(dc,text,count,rect,flags)
  result.systemParameters = proc(action,param: UINT, value: pointer, flags,dpi: UINT): BOOL =
    ## `SystemParametersInfoForDpi` does not support every action: it fails for
    ## `SPI_GETWHEELSCROLLLINES`, whose value is a line count rather than a
    ## per-DPI metric, so that one read goes through the plain API. The `dpi`
    ## argument is unused there. Every other action keeps the ForDpi behaviour,
    ## including `SPI_GETNONCLIENTMETRICS`.
    if action == SPI_GETWHEELSCROLLLINES:
      SystemParametersInfoW(action,param,value,flags)
    else:
      SystemParametersInfoForDpi(action,param,value,flags,dpi)
  result.systemMetric = proc(index: int32, dpi: UINT): int32 = GetSystemMetricsForDpi(index,dpi)
  result.openTheme = proc(window: HWND, classList: WidePtr, dpi: UINT): HTHEME = OpenThemeDataForDpi(window,classList,dpi)
  result.closeTheme = proc(theme: HTHEME): int32 = CloseThemeData(theme)
  result.themePartSize = proc(theme: HTHEME, dc: HDC, part,state: int32, rect: ptr RECT, mode: int32, size: ptr SIZE): int32 = GetThemePartSize(theme,dc,part,state,rect,mode,size)
  result.themeMargins = proc(theme: HTHEME, dc: HDC, part,state,property: int32, rect: ptr RECT, margins: ptr MARGINS): int32 = GetThemeMargins(theme,dc,part,state,property,rect,margins)
  result.rectRegion = proc(left,top,right,bottom: int32): HRGN = CreateRectRgn(left,top,right,bottom)
  result.unionRegion = proc(dest, part: HRGN): int32 = CombineRgn(dest, dest, part, 2) # RGN_OR
  result.setRegion = proc(window: HWND, region: HRGN, redraw: BOOL): int32 = SetWindowRgn(window,region,redraw)
  result.scrollInfo = proc(window: HWND, bar: int32, info: ptr SCROLLINFO): BOOL = GetScrollInfo(window,bar,info)
  result.setScrollInfo = proc(window: HWND, bar: int32, info: ptr SCROLLINFO, redraw: BOOL): int32 = SetScrollInfo(window,bar,info,redraw)
  result.focusWindow = proc(): HWND = GetFocus()
  result.setFocus = proc(window: HWND): HWND = SetFocus(window)
  result.setCtrlId = proc(window: HWND, value: int): int = SetWindowLongPtrW(window,GWL_ID,value)
  result.windowRect = proc(window: HWND, rect: ptr RECT): BOOL = GetWindowRect(window,rect)
  result.isWindowEnabled = proc(window: HWND): BOOL = IsWindowEnabled(window)
  result.isWindowVisible = proc(window: HWND): BOOL = IsWindowVisible(window)
  result.setLayeredWindowAttributes = proc(window: HWND, color: DWORD, alpha: uint8,
      flags: DWORD): BOOL = SetLayeredWindowAttributes(window,color,alpha,flags)
  result.monitorFromWindow = proc(window: HWND, flags: DWORD): HMonitor = MonitorFromWindow(window,flags)
  result.getMonitorInfo = proc(monitor: HMonitor, info: pointer): BOOL = GetMonitorInfoW(monitor,info)
  result.setWindowTheme = proc(window: HWND, subApp, subId: WidePtr): int32 =
    SetWindowTheme(window,subApp,subId)
  result.getStockObject = proc(index: int32): HGDIOBJ = GetStockObject(index)
  result.fillRect = proc(dc: HDC, rect: ptr RECT, brush: HBRUSH): int32 = FillRect(dc,rect,brush)
  result.setDCBrushColor = proc(dc: HDC, color: DWORD): DWORD = SetDCBrushColor(dc,color)
  result.setTextColor = proc(dc: HDC, color: DWORD): DWORD = SetTextColor(dc,color)
  result.setDCPenColor = proc(dc: HDC, color: DWORD): DWORD = SetDCPenColor(dc,color)
  result.setBkMode = proc(dc: HDC, mode: int32): int32 = SetBkMode(dc,mode)
  result.redrawWindow = proc(window: HWND, update: ptr RECT, region: HRGN,
      flags: UINT): BOOL = RedrawWindow(window,update,region,flags)
  result.setProp = proc(window: HWND, name: WidePtr, data: HANDLE): BOOL =
    SetPropW(window,name,data)
