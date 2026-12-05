when not defined(windows): {.error:"Native gallery P2 requires Windows".}
import std/[options,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,styles,native_theme]
import leaf/backend as protocol
import leaf/backends/win32/[api,host,backend,skin,gallery_media]
import ../../examples/component_gallery/[main,model,view]

const png=staticRead("../fixtures/gallery_media/translucent.png")
const jpeg=staticRead("../fixtures/gallery_media/landscape.jpg")

proc childNamed(parent:HWND,name:string):HWND =
  proc visit(window:HWND,payload:LPARAM):BOOL {.stdcall,raises:[].} =
    var caption:array[512,WCHAR]
    discard GetWindowTextW(window,addr caption[0],int32(caption.len))
    let query=cast[ptr tuple[name:string,found:HWND]](payload)
    if $cast[WideCString](addr caption[0])==query.name:
      query.found=window
      return 0
    1
  var query=(name:name,found:HWND(nil))
  discard EnumChildWindows(parent,visit,cast[LPARAM](addr query))
  query.found

proc read(window:HWND):string =
  let buffer=newWideCString(512)
  discard GetWindowTextW(window,cast[WidePtr](unsafeAddr buffer[0]),512)
  $buffer

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountPage(page,category:string,width=650):Fixture =
  var m=initialModel().selectDemo(page)
  m.category=category
  let activity=newUiScopeActivity()
  let app=galleryApplication(m)
  let rt=newRuntime(guardUiApplication(app,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(app.title,DipSize(width:float64(width),height:560),theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  (h,w,s,rt)

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  check f.w.diagnostics.liveWindows==0
  check f.w.diagnostics.liveFonts==0
  check f.w.diagnostics.liveRoots==0
  check f.w.liveProviderCountsForTest==(0,0)
  check not f.rt.animationPumpPending

proc childByRole(parent:HWND,role:UiRole):HWND =
  proc visit(window:HWND,payload:LPARAM):BOOL {.stdcall,raises:[].} =
    let query=cast[ptr tuple[role:UiRole,found:HWND]](payload)
    let actual=standardRole(window)
    if actual==some(query.role):
      query.found=window
      return 0
    1
  var query=(role:role,found:HWND(nil))
  discard EnumChildWindows(parent,visit,cast[LPARAM](addr query))
  query.found

proc DeleteDC(dc:HDC):BOOL {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc GetPixel(dc:HDC,x,y:int32):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc CreateCompatibleDC(dc:HDC):HDC {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc CreateCompatibleBitmap(dc:HDC,w,h:int32):HGDIOBJ {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}

proc GetUpdateRect(window:HWND,rect:ptr RECT,erase:BOOL):BOOL
    {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc UpdateWindow(window:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetPixel(dc:HDC,x,y:int32,value:DWORD):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc GetClipRgn(dc:HDC,region:HRGN):int32 {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}

suite "Gallery P2 native executable contracts":
  test "Textarea stays native and keeps Undo and selection across a theme change":
    let f=mountPage("textarea","表单")
    try:
      let edit=childByRole(f.h.windowHandle,UiRole.textarea)
      require edit!=nil
      check (GetWindowLongW(edit,GWL_STYLE) and 4)==4
      let old=edit.read
      let added=newWideCString("中文新行\r\n")
      discard SendMessageW(edit,EM_SETSEL,0,0)
      discard SendMessageW(edit,0x00c2,1,cast[LPARAM](unsafeAddr added[0]))
      f.s.drainEvents()
      check edit.read=="中文新行\r\n" & old
      require SendMessageW(edit,0x00c6,0,0)!=0
      discard SendMessageW(edit,EM_SETSEL,1,2)
      discard f.rt.dispatch("window-theme",Event(kind:click))
      check f.h.nativeTheme==galleryDark
      check childByRole(f.h.windowHandle,UiRole.textarea)==edit
      check SendMessageW(edit,EM_GETSEL,0,0)==0x00020001
      require SendMessageW(edit,0x00c6,0,0)!=0
      discard SendMessageW(edit,0x00c7,0,0)
      f.s.drainEvents()
      check edit.read==old
    finally:f.close()

  test "accepted Attachment removal and restore keep the focused native action":
    let f=mountPage("attachment","基础")
    try:
      let owner=f.h.windowHandle
      let action=childNamed(owner,"移除附件：preview.bmp")
      require action!=nil
      var bounds:RECT
      require GetWindowRect(action,addr bounds)!=0
      check abs(float64(bounds.right-bounds.left)/f.h.context.scale-28)<=1
      discard SetFocus(action)
      require GetFocus()==action
      discard SendMessageW(action,BM_CLICK,0,0)
      f.s.drainEvents()
      check childNamed(owner,"恢复附件")==action
      check IsWindowEnabled(action)!=0
      check GetFocus()==action
      var tab=MSG(hwnd:action,message:WM_KEYDOWN,wParam:9)
      require IsDialogMessageW(owner,addr tab)!=0
      let protection=childNamed(owner,"保护附件（拒绝删除请求）")
      require protection!=nil
      check GetFocus()==protection
      discard SetFocus(action)
      discard SendMessageW(action,BM_CLICK,0,0)
      f.s.drainEvents()
      check childNamed(owner,"移除附件：preview.bmp")==action
      check GetFocus()==action
      discard f.rt.dispatch("p2-protect",Event(kind:change,checked:true))
      discard SendMessageW(action,BM_CLICK,0,0)
      f.s.drainEvents()
      check childNamed(owner,"移除附件：preview.bmp")==action
      check GetFocus()==action
      discard f.rt.dispatch("window-theme",Event(kind:click))
      check childNamed(owner,"移除附件：preview.bmp")==action
      check IsWindowEnabled(action)!=0
      check GetFocus()==action
    finally:f.close()

  test "Alert updates a real live provider and removes it on navigation":
    let f=mountPage("alert","基础")
    try:
      f.w.safeListTurn()
      let live=childByRole(f.h.windowHandle,UiRole.alert)
      require live!=nil
      check f.w.liveProviderCountsForTest==(1,1)
      check live.read=="保存成功\n已接受当前更改。"
      discard f.rt.dispatch("p2-alert-toggle",Event(kind:click))
      f.w.safeListTurn()
      check live.read=="保存失败\n请检查本地权限；草稿保留。"
      check childByRole(f.h.windowHandle,UiRole.alert)==live
      check f.w.liveProviderCountsForTest==(1,1)
      discard f.rt.dispatch("nav-表单",Event(kind:click))
      f.w.safeListTurn()
      check f.w.liveProviderCountsForTest==(0,0)
    finally:f.close()

  test "long description wraps inside a 390 DIP gallery window":
    let f=mountPage("description-list","布局",390)
    try:
      let owner=f.h.windowHandle
      let long=childNamed(owner,"这是一段较长的中文说明，用于核对窄窗口换行后是否能完整阅读。")
      let following=childNamed(owner,"来源")
      require long!=nil and following!=nil
      var r, next, outer:RECT
      require GetWindowRect(long,addr r)!=0 and GetWindowRect(following,addr next)!=0
      require GetWindowRect(owner,addr outer)!=0
      check r.right<outer.right
      check float64(r.bottom-r.top)/f.h.context.scale > 24
      check next.top>=r.bottom
    finally:f.close()

  test "GroupBox has a native group caption and Toggle retains stock checked state":
    let group=mountPage("group-box","布局")
    try:
      let native=childByRole(group.h.windowHandle,UiRole.galleryGroupBox)
      require native!=nil
      check native.read=="预览偏好"
      check (GetWindowLongW(native,GWL_STYLE) and 0xf)==7
    finally:group.close()
    let toggle=mountPage("toggle","基础")
    try:
      let native=childByRole(toggle.h.windowHandle,UiRole.galleryToggle)
      require native!=nil
      check (GetWindowLongW(native,GWL_STYLE) and 0xf)==int32(BS_AUTOCHECKBOX)
      check SendMessageW(native,BM_GETCHECK,0,0)==0
      discard SendMessageW(native,BM_CLICK,0,0)
      toggle.s.drainEvents()
      check SendMessageW(native,BM_GETCHECK,0,0)==1
      discard toggle.rt.dispatch("p2-accept",Event(kind:change,checked:false))
      discard SendMessageW(native,BM_CLICK,0,0)
      toggle.s.drainEvents()
      check SendMessageW(native,BM_GETCHECK,0,0)==1
    finally:toggle.close()

  test "WIC decodes local PNG JPEG BMP into bounded target pixels":
    let source=galleryImageSource(png).get
    let transparent=decodeGalleryMedia(source,8,4,ImageFit.contain).get
    check (transparent.width,transparent.height)==(8,4)
    check transparent.bgra[0..3]=="\x00\x18\x74\x80"
    check transparent.bgra[16..19]=="\x00\x00\x00\x00"
    let photo=galleryImageSource(jpeg).get
    let contain=decodeGalleryMedia(photo,90,90,ImageFit.contain).get
    let cover=decodeGalleryMedia(photo,90,90,ImageFit.cover).get
    check (contain.width,contain.height)==(90,60)
    check (cover.width,cover.height)==(90,90)
    check contain.bgra[3]=='\xff'
    let bigger=decodeGalleryMedia(photo,4000,4000,ImageFit.cover).get
    check (bigger.width,bigger.height,bigger.bgra.len)==(1024,1024,4*1024*1024)
    let bmp=decodeGalleryMedia(galleryImageSource(previewBitmap).get,48,48,ImageFit.contain).get
    check (bmp.width,bmp.height,bmp.bgra[3])==(48,32,'\xff')
    let damaged=GalleryImageSource(format:GalleryImageFormat.png,bytes:png[0..<40])
    check decodeGalleryMedia(damaged,100,100,ImageFit.contain).isNone
    let wrongCodec=GalleryImageSource(format:GalleryImageFormat.bmp,bytes:jpeg)
    check decodeGalleryMedia(wrongCodec,100,100,ImageFit.contain).isNone

  test "PNG alpha blends against the Gallery surface and Avatar paint failure restores its clip":
    require not highContrastActive()
    let f=mountPage("avatar","基础")
    try:
      let window=childNamed(f.h.windowHandle,"山间头像")
      let base=childNamed(f.h.windowHandle,"默认头像")
      require window!=nil and base!=nil
      let screen=GetDC(window)
      require screen!=nil
      defer:discard ReleaseDC(window,screen)
      let dc=CreateCompatibleDC(screen)
      require dc!=nil
      defer:discard DeleteDC(dc)
      var r:RECT
      require GetClientRect(window,addr r)!=0 and r.right>0 and r.bottom>0
      let bm=CreateCompatibleBitmap(screen,r.right,r.bottom)
      require bm!=nil
      defer:discard DeleteObject(bm)
      let before=SelectObject(dc,bm)
      defer:discard SelectObject(dc,before)
      let wp=cast[WPARAM](dc)
      let source=galleryImageSource(png).get
      let pixels=decodeGalleryMedia(source,int(r.right),int(r.bottom),ImageFit.cover)
      require pixels.isSome
      let props=StandardUiProps(role:UiRole.galleryAvatar,imageSource:some(source),imageFit:ImageFit.cover)
      require galleryMediaMessage(galleryLight,window,0x0318,wp,props,pixels)
      let surface=surfaceColor(galleryLight,GetParent(window))
      check GetPixel(dc,r.right-3,r.bottom div 2)==colorRef(surface)
      let mixed=GetPixel(dc,r.right div 4,r.bottom div 2)
      check mixed!=colorRef(surface) and mixed!=colorRef(0xe83000) and mixed!=0xffffffff'u32
      check GetPixel(dc,0,0)==colorRef(surface) # rounded avatar clip
      for target in [window,base]:
        var reply:LRESULT
        require skinMessage(galleryLight,target,0x0318,wp,0,reply)
        var baseline:seq[DWORD]
        for y in 0..<r.bottom:
          for x in 0..<r.right:baseline.add(GetPixel(dc,x,y))
        let gdi=GetGuiResources(GetCurrentProcess(),0)
        for fault in [GalleryMediaFault.clip,GalleryMediaFault.blend]:
          for i in 0..<8:
            require galleryMediaMessage(galleryLight,target,0x0318,wp,props,pixels,fault)
          var equal=true
          for y in 0..<r.bottom:
            for x in 0..<r.right:
              equal=equal and GetPixel(dc,x,y)==baseline[int(y*r.right+x)]
          check equal
          check GetGuiResources(GetCurrentProcess(),0)==gdi
        check target.read==(if target==window:"山间头像" else:"默认头像")
    finally:f.close()

  test "DC infrastructure failures propagate through the native subclass without retry":
    require not highContrastActive()
    let f=mountPage("avatar","基础")
    try:
      let window=childNamed(f.h.windowHandle,"山间头像")
      require window!=nil
      defer:setGalleryPaintFaultForTest(nil)
      discard ShowWindow(f.h.windowHandle,SW_SHOW)
      discard UpdateWindow(window)
      f.w.safeListTurn()
      proc checkReport(operation:string,before:uint64) =
        check f.w.diagnostics.callbackErrors==before+1
        try:
          f.w.safeListTurn()
          check false
        except UiError as error:
          check error.msg=="Gallery paint: " & operation & " failed"
        f.w.safeListTurn()
        check f.w.diagnostics.callbackErrors==before+1
      for operation in ["BeginPaint","SaveDC (media)","SaveDC (clip)","RestoreDC (clip)",
          "SaveDC (avatar/icon fallback)","RestoreDC (avatar/icon fallback)","RestoreDC (media)","EndPaint"]:
        let before=f.w.diagnostics.callbackErrors
        setGalleryPaintFaultForTest(window,operation,GalleryMediaFault.clip)
        discard SendMessageW(window,0,0,0) # non-paint message never touches the guard
        check f.w.diagnostics.callbackErrors==before
        require InvalidateRect(window,nil,0)!=0
        require GetUpdateRect(window,nil,0)!=0
        discard SendMessageW(window,0x000f,0,0)
        check GetUpdateRect(window,nil,0)==0
        discard UpdateWindow(window) # no pending invalidation, even with the fault still armed
        checkReport(operation,before)
        setGalleryPaintFaultForTest(nil)
        require InvalidateRect(window,nil,0)!=0
        discard SendMessageW(window,0x000f,0,0)
        check GetUpdateRect(window,nil,0)==0
        f.w.safeListTurn()
        check f.w.diagnostics.callbackErrors==before+1

      let baseline=f.w.diagnostics.callbackErrors
      discard SendMessageW(window,0x0318,0,0) # applicable PRINTCLIENT but no borrowed DC
      checkReport("WM_PRINTCLIENT DC",baseline)
      var r:RECT
      require GetClientRect(window,addr r)!=0 and r.right>0 and r.bottom>0
      let screen=GetDC(window)
      require screen!=nil
      defer:discard ReleaseDC(window,screen)
      let dc=CreateCompatibleDC(screen)
      require dc!=nil
      defer:discard DeleteDC(dc)
      let bm=CreateCompatibleBitmap(screen,r.right,r.bottom)
      require bm!=nil
      defer:discard DeleteObject(bm)
      let stock=SelectObject(dc,bm)
      defer:discard SelectObject(dc,stock)
      let region=CreateRectRgn(0,0,0,0)
      require region!=nil
      defer:discard DeleteObject(cast[HGDIOBJ](region))
      let dcArg=cast[WPARAM](dc)
      let x=r.right div 2
      let y=r.bottom div 2
      let sentinel=colorRef(0x012345)
      let bg=colorRef(surfaceColor(galleryLight,GetParent(window)))
      require SetPixel(dc,x,y,sentinel)!=0xffffffff'u32
      var before=f.w.diagnostics.callbackErrors
      setGalleryPaintFaultForTest(window,"SaveDC (media)")
      discard SendMessageW(window,0x0318,dcArg,0)
      checkReport("SaveDC (media)",before)
      check GetPixel(dc,x,y)==sentinel # no default full-caption or backdrop draw
      before=f.w.diagnostics.callbackErrors
      setGalleryPaintFaultForTest(window,"RestoreDC (clip)",GalleryMediaFault.clip)
      discard SendMessageW(window,0x0318,dcArg,0)
      checkReport("RestoreDC (clip)",before)
      check GetPixel(dc,x,y)==bg # only the original backdrop; no unsafe clipped fallback
      check GetClipRgn(dc,region)==0 # outer restore popped the failed inner scope
      setGalleryPaintFaultForTest(nil)
      discard SendMessageW(window,0x0318,dcArg,0)
      f.w.safeListTurn()
      let recovered=GetPixel(dc,x,y)
      check recovered!=bg and recovered!=sentinel and recovered!=0xffffffff'u32
      check GetClipRgn(dc,region)==0
      check window.read=="山间头像"
    finally:f.close()

  test "Gallery image supplies a real DIB and letterboxing without owning an HBITMAP":
    require not highContrastActive()
    let f=mountPage("image","基础")
    try:
      let img=childNamed(f.h.windowHandle,"山景 · 包含")
      require img!=nil
      var rect:RECT
      require GetClientRect(img,addr rect)!=0 and rect.right>0 and rect.bottom>0
      let screen=GetDC(img)
      require screen!=nil
      defer:discard ReleaseDC(img,screen)
      let dc=CreateCompatibleDC(screen)
      require dc!=nil
      defer:discard DeleteDC(dc)
      let bm=CreateCompatibleBitmap(screen,rect.right,rect.bottom)
      require bm!=nil
      defer:discard DeleteObject(bm)
      let before=SelectObject(dc,bm)
      defer:discard SelectObject(dc,before)
      discard SendMessageW(img,0x0318,cast[WPARAM](dc),0)
      let background=colorRef(palette(galleryLight).surface)
      check GetPixel(dc,2,rect.bottom div 2)==background
      let pixel=GetPixel(dc,rect.right div 2,rect.bottom div 2)
      check pixel!=0xffffffff'u32 and pixel!=background
      check childNamed(f.h.windowHandle,"坏图回退 · 图片不可用")!=nil
    finally:f.close()
