when not defined(windows): {.error:"Native theme tests require Windows".}
import ../fixture_app
import std/[unittest,widestrs,strutils,sequtils]
import leaf/[ui_thread,native_layout,native_theme,styles,backend_session,reading]
import leaf/backend as protocol
import leaf/backends/win32/[api,calls,host,backend,skin]
import leaf/ui as standard

proc GetBkColor(dc:HDC):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc SetForegroundWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
var children:seq[HWND]
proc collect(w:HWND,data:LPARAM):BOOL {.stdcall,raises:[].} =
  children.add(w);1
proc text(w:HWND):string =
  let s=newWideCString(4096)
  discard GetWindowTextW(w,cast[WidePtr](unsafeAddr s[0]),4096)
  $s
proc find(parent:HWND,name:string):HWND =
  children.setLen(0);discard EnumChildWindows(parent,collect,0)
  for w in children:
    if text(w)==name:return w
proc selection(w:HWND):tuple[first,last:uint32] =
  discard SendMessageW(w,EM_GETSEL,cast[WPARAM](addr result.first),cast[LPARAM](addr result.last))
proc canvasColor(w:HWND):DWORD =
  # Root uses CLIPCHILDREN and the full-size root child can clip every pixel
  # from its DC. Consume the real CTLCOLOR path instead of GetPixel(CLR_INVALID).
  children.setLen(0);discard EnumChildWindows(w,collect,0)
  let child=children[0]
  let dc=GetDC(w)
  discard SendMessageW(w,0x0138,cast[WPARAM](dc),cast[LPARAM](child))
  result=GetBkColor(dc)
  discard ReleaseDC(w,dc)

type ReactiveBuild=ref object
  build:FixtureBuild
  signal:State[int]
let ReactiveRoot=defineComponent[ReactiveBuild,State[int]]("ReactiveThemeFixture",
  proc(ctx:MountContext,p:ReactiveBuild):State[int] =
    result=ctx.state(0);p.signal=result,
  proc(ctx:ComponentContext,p:ReactiveBuild,signal:State[int]):UiDescription =
    discard ctx.value(signal)
    host(p.build()))

type Fixture=tuple[h:Win32Host,win:Win32Backend,s:BackendSession,runtime:Runtime]
proc mounted(build:FixtureBuild,theme=shadcnLight,calls=systemWin32Calls(),reactive:ReactiveBuild=nil):Fixture =
  let activity=newUiScopeActivity()
  var app=fixtureApplication(build,"Standard runtime theme",560,640)
  if reactive!=nil:
    reactive.build=build
    app=componentApplication(component(ReactiveRoot,reactive),"Standard runtime theme",560,640)
  app=app.withNativeTheme(theme)
  let runtime=newRuntime(guardUiApplication(app,
    proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(app.title,DipSize(width:560,height:640),calls,theme)
  h.setStartupScope(proc():bool=activity.busy or runtime.installingUpdate or runtime.installingHook)
  let win=newWin32Backend(h,calls)
  let s=win.attachWin32Backend(runtime,protocol.strict)
  win.bindSession(s);h.bindSession(s,proc():bool=activity.busy)
  (h,win,s,runtime)
proc close(f:Fixture) =
  f.h.destroyHost();f.runtime.closeRuntime()
  check f.win.diagnostics.liveWindows==0
  check f.win.diagnostics.liveFonts==0
  check f.win.diagnostics.liveRoots==0
  check f.win.fieldAnnotationCountsForTest==(0,0)

proc DeleteDC(dc: HDC): BOOL {.stdcall, dynlib:"gdi32.dll", importc, raises:[].}
proc CreateCompatibleDC(dc: HDC): HDC {.stdcall, dynlib:"gdi32.dll", importc, raises:[].}
proc CreateCompatibleBitmap(dc: HDC, width,height:int32): HGDIOBJ {.stdcall, dynlib:"gdi32.dll", importc, raises:[].}
proc GetPixel(dc: HDC, x,y: int32): DWORD {.stdcall, dynlib:"gdi32.dll", importc, raises:[].}

proc GetPropW(window: HWND, name: WidePtr): HANDLE {.stdcall, dynlib:"user32.dll", importc, raises:[].}

const presentationProperty = [0x4c'u16, 0x65, 0x61, 0x66, 0x2e, 0x42, 0x74, 0x6e, 0]

proc presentationBits(w: HWND): uint =
  cast[uint](GetPropW(w, unsafeAddr presentationProperty[0]))

type
  TestNotifyHeader {.importc: "NMHDR", header:"<commctrl.h>", bycopy.} = object
    hwndFrom: HWND
    code: UINT
  TestCustomDraw {.importc: "NMCUSTOMDRAW", header:"<commctrl.h>", bycopy.} = object
    hdr: TestNotifyHeader
    dwDrawStage: DWORD
    hdc: HDC
    rc: RECT
    uItemState: UINT

proc iconInkInLeadingSlot(button: HWND, ink: uint32): int =
  # Drive the production parent's NM_CUSTOMDRAW path with the actual
  # mounted BUTTON and its fonts/metadata, but render into an isolated HDC.
  var rect: RECT
  require GetClientRect(button, addr rect) != 0
  let screen = GetDC(button)
  require screen != nil
  defer: discard ReleaseDC(button, screen)
  let buffer = CreateCompatibleDC(screen)
  require buffer != nil
  defer: discard DeleteDC(buffer)
  let bitmap = CreateCompatibleBitmap(screen, rect.right, rect.bottom)
  require bitmap != nil
  defer: discard DeleteObject(bitmap)
  let previous = SelectObject(buffer, bitmap)
  defer: discard SelectObject(buffer, previous)
  var draw: TestCustomDraw
  draw.hdr.hwndFrom = button
  draw.hdr.code = cast[UINT](-12'i32)
  draw.dwDrawStage = 1
  draw.hdc = buffer
  draw.rc.right = rect.right
  draw.rc.bottom = rect.bottom
  require SendMessageW(GetParent(button),0x4e,0,cast[LPARAM](addr draw)) == 4
  let dpi = float64(GetDpiForWindow(button))/96
  for x in int32(10*dpi) .. int32(22*dpi):
    for y in 4'i32 ..< rect.bottom-4:
      if GetPixel(buffer,x,y) == colorRef(ink): inc result

suite "workbench native presentation":
  test "the real selected surface, text-only name, and divider use workbench semantics":
    require not highContrastActive()
    let theme = workbenchDark
    let f=mounted(proc():Node =
      column(@[
        column(@[button("Shared option", variant="ghost", icon=ButtonIcon.notebook,
          leading=true, styles=style({"width":"full","height":"32"}))],
          variant="selected",styles=style({"width":"full","height":"32"})),
        separator(styles=style({"width":"full","height":"1"})),
        text("A short name in a narrow label", singleLine=true,
          styles=style({"width":"36","height":"24"}))],
        styles=style({"width":"full","height":"full","padding":"8"})), theme)
    try:
      let root=f.h.windowHandle
      let option=find(root,"Shared option")
      let shortLabel=find(root,"A short name in a narrow label")
      require option!=nil and shortLabel!=nil
      check IsWindowEnabled(option)!=0
      check surfaceColor(theme,GetParent(option))==palette(theme).accentSoft
      check (uint32(GetWindowLongW(shortLabel,GWL_STYLE)) and 0x401f'u32)==0x400c'u32
      var divider:HWND
      var rect:RECT
      children.setLen(0); discard EnumChildWindows(root,collect,0)
      for child in children:
        if GetClientRect(child,addr rect)!=0 and rect.bottom == 1 and rect.right > 20:
          divider=child
          break
      require divider!=nil
      check (uint32(GetWindowLongW(divider,GWL_STYLE)) and 0x1f)!=SS_ETCHEDHOR
      let screen=GetDC(divider)
      require screen!=nil
      defer: discard ReleaseDC(divider,screen)
      let buffer=CreateCompatibleDC(screen)
      require buffer!=nil
      defer: discard DeleteDC(buffer)
      let bitmap=CreateCompatibleBitmap(screen,32,2)
      require bitmap!=nil
      defer: discard DeleteObject(bitmap)
      let previous=SelectObject(buffer,bitmap)
      defer: discard SelectObject(buffer,previous)
      discard SendMessageW(divider,0x0318,cast[WPARAM](buffer),0)
      check GetPixel(buffer,3,0)==colorRef(palette(theme).line)
    finally: f.close()

  test "first managed mount installs presentation and later updates can remove it":
    require not highContrastActive()
    let theme = workbenchDark
    let reactive = ReactiveBuild()
    var withIcon = true
    let dims = style({"width":"240","height":"32"})
    let f = mounted(proc(): Node =
      column(@[
        button("Shared leading", key="leading", variant="ghost", styles=dims,
          icon=(if withIcon: ButtonIcon.notebook else: ButtonIcon.none), leading=withIcon),
        button("Shared centered", key="centered", variant="ghost", styles=dims)],
        styles=style({"width":"full","height":"full","padding":"8","gap":"4"})),
      theme, reactive=reactive)
    try:
      let root = f.h.windowHandle
      let leading = find(root, "Shared leading")
      let centered = find(root, "Shared centered")
      require leading != nil and centered != nil
      check text(leading) == "Shared leading"
      check presentationBits(leading) == (0x100'u or uint(ord(ButtonIcon.notebook)))
      check presentationBits(centered) == 0
      check iconInkInLeadingSlot(leading,palette(theme).ink) > 0
      check iconInkInLeadingSlot(centered,palette(theme).ink) == 0
      withIcon = false
      discard f.runtime.refresh()
      f.win.safeListTurn()
      check find(root, "Shared leading") == leading
      check presentationBits(leading) == 0
      check iconInkInLeadingSlot(leading,palette(theme).ink) == 0
    finally: f.close()

  test "recycled native rows clear presentation from their previous binding":
    let theme = workbenchDark
    let keys = (0..199).toSeq.mapIt($it)
    let f = mounted(proc(): Node =
      column(@[virtualList("workbench-recycle", keys, proc(i: int): Node =
        column(@[button("Entry " & $i, variant="ghost",
          icon=(if i < 100: ButtonIcon.plus else: ButtonIcon.none), leading=i < 100,
          styles=style({"width":"full","height":"32"}))],
          styles=style({"width":"full","height":"36"})),
        rowHeight=36,overscan=0,styles=style({"width":"full","height":"180"}))],
        styles=style({"width":"full","height":"full"})), theme)
    try:
      let root = f.h.windowHandle
      f.win.safeListTurn()
      discard f.h.pumpQueued()
      f.win.safeListTurn()
      let start = find(root, "Entry 0")
      require start != nil
      check presentationBits(start) == (0x100'u or uint(ord(ButtonIcon.plus)))
      var viewport = GetParent(start)
      while viewport != nil and viewport != root and
          (uint32(GetWindowLongW(viewport,GWL_STYLE)) and WS_VSCROLL)==0:
        viewport=GetParent(viewport)
      require viewport != nil and viewport != root
      var initial: seq[HWND]
      for index in 0..4:
        let button = find(root, "Entry " & $index)
        require button != nil
        check presentationBits(button) == (0x100'u or uint(ord(ButtonIcon.plus)))
        initial.add(button)
      discard SendMessageW(viewport,WM_VSCROLL,3,0) # page down, park old slots
      f.win.safeListTurn()
      let before = f.win.diagnostics.reusedRows
      discard SendMessageW(viewport,WM_VSCROLL,7,0) # bottom, reuse for plain rows
      f.win.safeListTurn()
      check f.win.diagnostics.reusedRows > before
      var reused = 0
      for index in 195..199:
        let button = find(root, "Entry " & $index)
        require button != nil
        check presentationBits(button) == 0
        if button in initial: inc reused
      check reused > 0
    finally: f.close()

suite "shared native reading":
  test "a wrapped quote remains a real text caption with allocated lines":
    let quote = "原样保留 & <字面文字>。从地铁口经过梧桐街，再往前走一个街区。"
    let f=mounted(proc():Node =
      column(@[readingView("真实阅读标题", "> " & quote, "reader", "仅存于本机")],
        styles=style({"width":"204","height":"full","padding":"8"})), workbenchDark)
    try:
      let root=f.h.windowHandle
      let dpi=float64(GetDpiForWindow(root))/96
      # Variable rows may become live on the next standard safe list turn.
      f.win.safeListTurn()
      discard f.h.pumpQueued()
      f.win.safeListTurn()
      let title=find(root,"真实阅读标题")
      let blockWindow=find(root,quote)
      require title!=nil and blockWindow!=nil
      var rect:RECT
      require GetClientRect(blockWindow,addr rect)!=0
      check float64(rect.bottom) >= 54*dpi
      check SendMessageW(title,WM_GETFONT,0,0)!=SendMessageW(blockWindow,WM_GETFONT,0,0)
      check text(blockWindow)==quote
    finally: f.close()

suite "transactional window-root shadcn theme":
  test "mode changes preserve EDIT HWND, focus, fonts, selection, undo and scroll":
    require not highContrastActive()
    var mode=UiColorMode.light
    var declared=true
    var name="Native draft"
    var bio=(0..16).toSeq.mapIt("Line " & $it).join("\r\n")
    let originalBio=bio
    var fontSets=0
    let reactive=ReactiveBuild()
    let sys=systemWin32Calls()
    var c=sys
    c.send=proc(w:HWND,m:UINT,wp:WPARAM,lp:LPARAM):LRESULT =
      if m==WM_SETFONT:inc fontSets
      sys.send(w,m,wp,lp)
    let f=mounted(proc():Node =
      let body=column(@[
        standard.field(@[standard.label("Name"),standard.input(name,key="name",
          onChange=proc(e:Event)=
            name=e.value
            discard reactive.signal.update(proc(n:int):int=n+1)),standard.fieldDescription("Name hint")]),
        standard.field(@[standard.label("Biography"),standard.textarea(bio,key="bio",
          onChange=(proc(e:Event)=
            bio=e.value
            discard reactive.signal.update(proc(n:int):int=n+1)),height=96),standard.fieldDescription("Bio hint")]),
        standard.checkbox("Confirm",true,key="check"),standard.switch("Notify",false,key="switch"),
        standard.button("Save",key="save")],key="body",styles=style({"padding":"24","gap":"16","width":"full"}))
      if declared:standard.theme(mode,body,key="theme")
      else:column(@[body],key="theme",styles=style({"width":"full"})),shadcnDark,c,reactive)
    try:
      check f.h.nativeTheme==shadcnLight
      let root=f.h.windowHandle
      let edit=find(root,name)
      let area=find(root,bio)
      require edit!=nil and area!=nil
      let font=SendMessageW(edit,WM_GETFONT,0,0)
      let areaFont=SendMessageW(area,WM_GETFONT,0,0)
      discard SetForegroundWindow(root);discard SetFocus(area)
      for w in [edit,area]:
        discard SendMessageW(w,EM_SETSEL,0,0)
        let prefix=newWideCString("Changed ")
        discard SendMessageW(w,0x00c2,1,cast[LPARAM](unsafeAddr prefix[0]))
      f.win.safeListTurn();discard f.runtime.refresh()
      require name=="Changed Native draft" and bio=="Changed " & originalBio
      require SendMessageW(edit,0x00c6,0,0)!=0 and SendMessageW(area,0x00c6,0,0)!=0
      discard SendMessageW(edit,EM_SETSEL,1,4)
      discard SendMessageW(area,EM_SETSEL,1,4)
      discard SendMessageW(area,0x00b6,0,3) # EM_LINESCROLL
      let scroll=SendMessageW(area,0x00ce,0,0) # EM_GETFIRSTVISIBLELINE
      f.win.safeListTurn()
      let ring=f.win.focusAdornmentForTest
      require ring!=nil
      let before=f.win.diagnostics
      fontSets=0
      for next in [UiColorMode.dark,UiColorMode.light,UiColorMode.dark]:
        mode=next;discard f.runtime.refresh();f.win.safeListTurn()
        check f.h.nativeTheme==(if next==UiColorMode.dark:shadcnDark else:shadcnLight)
        check canvasColor(root)==colorRef(if next==UiColorMode.dark:0x0a0a0a'u32 else:0xffffff'u32)
        check find(root,name)==edit and find(root,bio)==area
        check GetFocus()==area
        check selection(edit)==(1'u32,4'u32) and selection(area)==(1'u32,4'u32)
        check SendMessageW(area,0x00ce,0,0)==scroll
        check SendMessageW(edit,0x00c6,0,0)!=0 and SendMessageW(area,0x00c6,0,0)!=0 # EM_CANUNDO
        check SendMessageW(edit,WM_GETFONT,0,0)==font and SendMessageW(area,WM_GETFONT,0,0)==areaFont
        check fontSets==0
        check f.win.focusAdornmentForTest==ring
        check f.win.diagnostics.creates==before.creates
        check f.win.diagnostics.liveWindows==before.liveWindows
        check f.win.diagnostics.liveFonts==before.liveFonts
        check f.win.fieldAnnotationCountsForTest==(1,2)
      for w in [edit,area]:discard SendMessageW(w,0x0304,0,0) # WM_UNDO
      f.win.safeListTurn();discard f.runtime.refresh()
      check name=="Native draft" and bio==originalBio
      mode=UiColorMode.light;discard f.runtime.refresh()
      check f.h.nativeTheme==shadcnLight
      declared=false;discard f.runtime.refresh()
      check f.h.nativeTheme==shadcnDark
      check find(root,name)==edit and find(root,bio)==area
    finally:f.close()

  test "nested mode rejects before candidate HWND or window theme mutation":
    var nested=false
    let f=mounted(proc():Node =
      var nodes= @[standard.input("Accepted",key="edit")]
      if nested:nodes.add(standard.theme(UiColorMode.light,standard.input("Rejected",key="new")))
      standard.theme(UiColorMode.dark,column(nodes,key="body"),key="theme"))
    try:
      let edit=find(f.h.windowHandle,"Accepted")
      let creates=f.win.diagnostics.creates
      nested=true
      expect UiError:discard f.runtime.refresh()
      check f.win.diagnostics.creates==creates
      check find(f.h.windowHandle,"Accepted")==edit
      check find(f.h.windowHandle,"Rejected")==nil
      check f.h.nativeTheme==shadcnDark
    finally:f.close()

  test "apply failure restores accepted mode instead of retaining rejected colors":
    var mode=UiColorMode.light
    var label="Accepted"
    var failNext=false
    var fired=false
    let sys=systemWin32Calls()
    var c=sys
    c.setText=proc(w:HWND,s:WidePtr):BOOL =
      if failNext:
        failNext=false;fired=true;return 0
      sys.setText(w,s)
    let f=mounted(proc():Node=standard.theme(mode,standard.button(label,key="button"),key="theme"),calls=c)
    try:
      mode=UiColorMode.dark;label="Rejected";failNext=true
      expect UiError:discard f.runtime.refresh()
      check fired
      check f.h.nativeTheme==shadcnLight
      check canvasColor(f.h.windowHandle)==colorRef(0xffffff)
      check find(f.h.windowHandle,"Accepted")!=nil
      check find(f.h.windowHandle,"Rejected")==nil
    finally:f.close()

  test "independent native windows do not share a runtime color mode":
    var mode=UiColorMode.dark
    let a=mounted(proc():Node=standard.theme(mode,standard.input("A"),key="theme"))
    let b=mounted(proc():Node=standard.theme(UiColorMode.light,standard.input("B"),key="theme"))
    try:
      check a.h.nativeTheme==shadcnDark and b.h.nativeTheme==shadcnLight
      mode=UiColorMode.light;discard a.runtime.refresh()
      mode=UiColorMode.dark;discard a.runtime.refresh()
      check a.h.nativeTheme==shadcnDark and b.h.nativeTheme==shadcnLight
    finally:
      b.close();a.close()
