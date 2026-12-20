when not defined(windows): {.error:"Native theme tests require Windows".}
import ../fixture_app
import std/[unittest,widestrs,strutils,sequtils,tables,math]
import leaf/[core,ui_thread,native_layout,native_theme,styles,backend_session,reading]
import leaf/components
import leaf/backend as protocol
import leaf/backends/win32/[api,calls,host,backend,skin]
import leaf/ui as standard
from leaf/ui/gallery import toggle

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
proc mounted(build:FixtureBuild,theme=shadcnLight,calls=systemWin32Calls(),reactive:ReactiveBuild=nil,
    mode=protocol.strict):Fixture =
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
  let s=win.attachWin32Backend(runtime,mode)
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
proc GetWindowDC(w:HWND):HDC {.stdcall,dynlib:"user32.dll",importc,raises:[].}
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

proc withButtonDraw(button: HWND, state: UINT, sample: proc(dc:HDC,r:RECT)) =
  # Drive the production parent's NM_CUSTOMDRAW path with the actual
  # mounted BUTTON and its fonts/metadata, but render into an isolated HDC.
  var rect: RECT
  require GetClientRect(button, addr rect) != 0
  let screen = GetDC(button)
  require screen != nil
  defer: discard ReleaseDC(button, screen)
  let buffer = CreateCompatibleDC(screen)
  require buffer != nil
  defer: check DeleteDC(buffer) != 0
  let bitmap = CreateCompatibleBitmap(screen, rect.right, rect.bottom)
  require bitmap != nil
  defer: check DeleteObject(bitmap) != 0
  let previous = SelectObject(buffer, bitmap)
  require previous != nil and cast[int](previous) != -1
  defer: check SelectObject(buffer, previous) == bitmap
  var draw: TestCustomDraw
  draw.hdr.hwndFrom = button
  draw.hdr.code = cast[UINT](-12'i32)
  draw.uItemState = state
  draw.dwDrawStage = 1
  draw.hdc = buffer
  draw.rc.right = rect.right
  draw.rc.bottom = rect.bottom
  require SendMessageW(GetParent(button),0x4e,0,cast[LPARAM](addr draw)) == 4
  sample(buffer,draw.rc)

type IconInk = object
  coverage: float64 ## ink mass inside the slot, anti-aliased blends included
  stray: int ## samples that are neither the fill nor a blend towards the ink

func rgbChannels(pixel: uint32): array[3, float64] =
  [float64((pixel shr 16) and 0xff'u32), float64((pixel shr 8) and 0xff'u32),
    float64(pixel and 0xff'u32)]

proc iconInkInLeadingSlot(button: HWND, ink: uint32): IconInk =
  # The production path fills the whole client with the real surface before the
  # glyph, so that fill is what GDI+ blended the stroke into. Weight the blend
  # instead of demanding one pixel of exact ink, which only exists at some DPIs.
  var probe: IconInk
  withButtonDraw(button,0,proc(dc:HDC,r:RECT) =
    let dpi = float64(GetDpiForWindow(button))/96
    let fill = rgbChannels(GetPixel(dc,r.right-int32(6*dpi),r.top+int32(3*dpi)))
    let target = rgbChannels(colorRef(ink))
    var span = 0.0
    for channel in 0..2:
      span += (target[channel]-fill[channel])*(target[channel]-fill[channel])
    require span > 16.0 # the ink must be distinguishable from its fill
    for x in int32(10*dpi) .. int32(22*dpi):
      for y in 4'i32 ..< r.bottom-4:
        let sample = rgbChannels(GetPixel(dc,x,y))
        var mix = 0.0
        for channel in 0..2:
          mix += (sample[channel]-fill[channel])*(target[channel]-fill[channel])
        mix = mix / span
        var offLine = 0.0
        for channel in 0..2:
          offLine = max(offLine, abs(sample[channel]-(fill[channel]+mix*(target[channel]-fill[channel]))))
        if offLine > 24.0: inc probe.stray
        else: probe.coverage += min(max(mix,0.0),1.0))
  probe

proc pixels(button:HWND,state:UINT=0):tuple[edge,face:DWORD] =
  var colors:tuple[edge,face:DWORD]
  withButtonDraw(button,state,proc(dc:HDC,r:RECT) =
    colors = (GetPixel(dc,r.left,r.top),GetPixel(dc,r.right-10,(r.top+r.bottom) div 2)))
  colors

proc checkSwitchPixels(toggle: HWND, theme:NativeTheme, checked, disabled:bool) =
  let nativeCheck = SendMessageW(toggle,BM_GETCHECK,0,0)
  require nativeCheck == ord(checked) and (IsWindowEnabled(toggle)==0)==disabled
  let p = palette(theme)
  let dpi = GetDpiForWindow(toggle)
  require dpi >= 96
  let scale = float64(dpi)/96
  withButtonDraw(toggle,0,proc(dc:HDC,r:RECT) =
    let width = int32(round(36*scale))
    let height = int32(round(20*scale))
    let inset = int32(round(3*scale))
    let dot = height-2*inset
    let top = r.top+(r.bottom-r.top-height) div 2
    let y = top+height div 2
    let leftLobe = r.left+inset+dot div 2
    let rightLobe = r.left+width-inset-dot+dot div 2
    let thumbX = if nativeCheck==1: rightLobe else: leftLobe
    let trackX = if nativeCheck==1: leftLobe else: rightLobe
    # Middle of the gap between track end (36 DIP) and caption start (48 DIP).
    let canvasX = r.left+int32(round(42*scale))
    require top>=r.top and top+height<=r.bottom and canvasX<r.right
    require abs(thumbX-trackX)>dot div 2 + 1
    check GetPixel(dc,trackX,y)==colorRef(if disabled:p.line elif checked:p.accent else:p.controlLine)
    check GetPixel(dc,thumbX,y)==colorRef(if checked and not disabled:p.onAccent else:p.surface)
    check GetPixel(dc,canvasX,y)==colorRef(p.canvas))

proc editOuterCorner(edit: HWND): DWORD =
  # Only the ordinary, rounded workbench frame, not USER32 high contrast.
  # Window DC origin = outer top-left; map the client origin before sampling.
  var outer,client:RECT
  var clientOrigin:POINT
  require GetWindowRect(edit,addr outer)!=0 and GetClientRect(edit,addr client)!=0
  require ClientToScreen(edit,addr clientOrigin)!=0
  require client.right>0 and client.bottom>0 and clientOrigin.x>outer.left and clientOrigin.y>outer.top
  # (0,0) is outside the client, outside the 5px rounded corner even with
  # its 1px stroke, and also outside the >=5px GDI fallback at >=96 DPI.
  require GetDpiForWindow(edit)>=96 and min(outer.right-outer.left,outer.bottom-outer.top)>12
  discard SendMessageW(edit,0x0085,1,0) # WM_NCPAINT, entire nonclient area
  let dc=GetWindowDC(edit)
  require dc!=nil
  defer: check ReleaseDC(edit,dc)!=0
  result=GetPixel(dc,0,0)
  require result!=0xffffffff'u32 # CLR_INVALID is not a colour observation

proc GetTextColor(dc:HDC):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc GetDCBrushColor(dc:HDC):DWORD {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}

proc ctlColors(w: HWND, message: UINT): tuple[ink,bg: DWORD, brush: LRESULT] =
  let dc = GetDC(w)
  require dc != nil
  defer: check ReleaseDC(w,dc) != 0
  result.brush = SendMessageW(GetParent(w),message,cast[WPARAM](dc),cast[LPARAM](w))
  require result.brush != 0
  result.ink = GetTextColor(dc)
  result.bg = GetBkColor(dc)
  if result.brush == cast[LRESULT](GetStockObject(18)):
    check GetDCBrushColor(dc) == result.bg

proc rightClientPixel(w: HWND): DWORD =
  var r: RECT
  require GetClientRect(w,addr r) != 0 and r.right > 8 and r.bottom > 4
  let dc = GetDC(w)
  require dc != nil
  defer: check ReleaseDC(w,dc) != 0
  GetPixel(dc,r.right-5,r.bottom div 2)

suite "ordinary page background":
  test "nested STATIC surfaces, independent controls and exact ghost states":
    for theme in [systemTheme,workbenchDark]:
      var outer, inner: string
      var toggleOn = true
      var toggleDisabled = false
      let f = mounted(proc(): Node =
        let size = style({"width":"160","height":"36"})
        var a = style({"width":"full","height":"full","padding":"14","gap":"8"})
        var b = style({"padding":"10","gap":"6","width":"full"})
        if outer.len > 0: a["background"] = outer
        if inner.len > 0: b["background"] = inner
        var own = size
        own["background"] = "#715635"
        let action = button("Action",variant=(if theme==systemTheme:"default" else:"ghost"),styles=size)
        let boundary = if theme==systemTheme: text("baseline")
          else: core.ui(NodeKind.row,attributes=style({"variant":"secondary"}),children= @[text("Panel")])
        column(@[row(@[text("Inherited",styles=size),text("Own",styles=own),action],styles=b),
          input("Editor",key="edit",styles=size),boundary,switch("Toggle",toggleOn,key="toggle",disabled=toggleDisabled,styles=size),
          button("Plain",variant="default",styles=size)],styles=a),theme)
      try:
        let root = f.h.windowHandle
        discard ShowWindow(root,SW_SHOW)
        discard SetForegroundWindow(root)
        let label = find(root,"Inherited"); let explicit = find(root,"Own")
        let edit = find(root,"Editor"); let action = find(root,"Action"); let plain = find(root,"Plain")
        require label!=nil and explicit!=nil and edit!=nil and action!=nil and plain!=nil
        let rowWindow = GetParent(label); let columnWindow = GetParent(rowWindow)
        let baseline = ctlColors(label,0x0138)
        let editBase = ctlColors(edit,0x0133)
        let creates = f.win.diagnostics.creates
        let texts = f.win.diagnostics.setTexts
        discard SetFocus(edit)
        discard SendMessageW(edit,EM_SETSEL,1,4)
        var plainBase:DWORD
        let toggle=find(root,"Toggle")
        require toggle!=nil
        let propName=newWideCString("Leaf.Plain.Fill")
        proc rawFill(w:HWND):uint = cast[uint](GetPropW(w,cast[WidePtr](unsafeAddr propName[0])))
        if theme==workbenchDark and not highContrastActive():
          plainBase = pixels(plain).face
          check editOuterCorner(edit)==colorRef(palette(theme).canvas)
        for phase in 0..3:
          toggleOn = phase in [0,2]
          toggleDisabled = phase >= 2
          outer = if phase < 3: "#363636" else: ""
          inner = if phase == 1: "#000000" else: ""
          require f.runtime.refresh()
          require api.RedrawWindow(root,nil,nil,0x185)!=0
          check rawFill(columnWindow)==(if phase<3:0x363637'u else:0'u)
          check rawFill(rowWindow)==(if phase==1:1'u else:0'u)
          check ctlColors(edit,0x0133)==editBase
          if highContrastActive():
            check ctlColors(label,0x0138)==baseline
          else:
            if phase < 3:
              let nearest = if phase == 1: 0'u32 else: colorRef(0x363636)
              for w in [rowWindow,label]:
                check ctlColors(w,0x0138).bg == nearest
                check rightClientPixel(w)==nearest
              check rightClientPixel(columnWindow)==colorRef(0x363636)
              check ctlColors(explicit,0x0138).bg==colorRef(0x715635)
            else: check ctlColors(label,0x0138)==baseline
            if theme == workbenchDark:
              let parentFill = if phase < 3: 0x363636'u32 else: palette(theme).canvas
              let face = if phase == 1: 0'u32 else: parentFill
              check ctlColors(find(root,"Panel"),0x0138).bg==colorRef(palette(theme).panel)
              check pixels(action).face==colorRef(face)
              check pixels(action,0x40).face==colorRef(if phase in [0,2]:0x444444'u32 else:palette(theme).accentSoft)
              discard EnableWindow(action,0)
              check pixels(action,0x40).face==colorRef(face)
              discard EnableWindow(action,1)
              checkSwitchPixels(toggle,theme,toggleOn,toggleDisabled)
              check editOuterCorner(edit)==colorRef(parentFill)
              check rightClientPixel(edit)==editBase.bg
              check pixels(plain).face==plainBase
              check pixels(plain).edge==colorRef(parentFill)
          check GetFocus()==edit and selection(edit)==(1'u32,4'u32)
          check find(root,"Inherited")==label and f.win.diagnostics.creates==creates and f.win.diagnostics.setTexts==texts
        let resources = GetGuiResources(GetCurrentProcess(),0)
        for n in 1..24:
          outer="#" & toHex(0x123400+n,6)
          require f.runtime.refresh()
          discard ctlColors(label,0x0138)
        check GetGuiResources(GetCurrentProcess(),0)<=resources+2
      finally: close(f)

  test "failure after writing black to the actual container HWND replays accepted RGB":
    var fill = "#123456"
    var target:HWND
    var failed = false
    var calls = systemWin32Calls()
    let redraw = calls.redrawWindow
    var observed:uint
    let propName = newWideCString("Leaf.Plain.Fill")
    calls.redrawWindow = proc(w:HWND,r:ptr RECT,g:HRGN,flags:UINT):BOOL =
      if w==target and not failed:
        failed = true
        # The RGB property has already changed, even in system high contrast.
        observed = cast[uint](GetPropW(w,cast[WidePtr](unsafeAddr propName[0])))
        setLastError(5)
        return 0
      redraw(w,r,g,flags)
    let f = mounted(proc():Node =
      column(@[text("Leaf")],styles=style({"background":fill})),systemTheme,calls)
    defer: close(f)
    let root=f.h.windowHandle
    target=GetParent(find(root,"Leaf"))
    let before=ctlColors(find(root,"Leaf"),0x0138)
    let rev=f.runtime.acceptedRevision
    fill="#00000011"
    expect UiError: discard f.runtime.refresh()
    check not failed and f.runtime.acceptedRevision==rev
    check GetParent(find(root,"Leaf"))==target and ctlColors(find(root,"Leaf"),0x0138)==before
    fill="#000"
    expect UiError: discard f.runtime.refresh()
    check failed and observed == 1 and not f.s.faulted and f.runtime.acceptedRevision==rev
    let label=find(root,"Leaf")
    check ctlColors(label,0x0138)==before
    require f.runtime.refresh()
    if not highContrastActive(): check ctlColors(label,0x0138).bg==0

  test "compatible raw variant still blocks a descendant after a sibling write fails and replays":
    var boundary = true
    var peerColor = "#135724"
    var failed = false
    var afterWrite:uint
    var target:HWND
    let fillName = newWideCString("Leaf.Plain.Fill")
    proc rawFill(w:HWND):uint = cast[uint](GetPropW(w,cast[WidePtr](unsafeAddr fillName[0])))
    var calls=systemWin32Calls()
    let redraw=calls.redrawWindow
    calls.redrawWindow=proc(w:HWND,r:ptr RECT,g:HRGN,flags:UINT):BOOL =
      if target!=nil and w==target and not failed:
        afterWrite=rawFill(w)
        failed=true
        setLastError(5)
        return 0
      redraw(w,r,g,flags)
    let f=mounted(proc():Node =
      let inside=row(@[text("Inside")],key="declared",styles=style({"background":"#135724"}))
      let guard=core.ui(NodeKind.column,key="guard",children= @[inside],
        attributes=(if boundary:style({"variant":"danger"}) else:default(Styles)))
      column(@[guard,row(@[text("Peer")],key="peer",styles=style({"background":peerColor}))],
        styles=style({"background":"#123456"})),workbenchDark,calls,mode=protocol.compatible)
    defer: close(f)
    let root=f.h.windowHandle
    # A truly unsupported raw column variant: the effective variant itself
    # cannot be what stops the ordinary HWND chain during restore.
    let guardHandle=f.s.handleFor(f.runtime.find("guard").id)
    check f.s.acceptedEntities[guardHandle].props.control.variant.get(variantDefault)==variantDefault
    proc verify(blocked:bool) =
      let inside=find(root,"Inside")
      let peer=find(root,"Peer")
      require inside!=nil and peer!=nil
      let inner=GetParent(inside)
      let guard=GetParent(inner)
      let page=GetParent(guard)
      require GetParent(GetParent(peer))==page
      check rawFill(page)==0x123457'u
      check rawFill(inner)==(if blocked:0'u else:0x135725'u)
      check rawFill(GetParent(peer))==0x135725'u
      if not highContrastActive():
        # If the replay lost the raw boundary, Inside would inherit #123456
        # even though its own effective fill was correctly omitted.
        check ctlColors(inside,0x0138).bg==colorRef(if blocked:palette(workbenchDark).canvas else:0x135724'u32)
        check ctlColors(peer,0x0138).bg==colorRef(0x135724)
    verify(true)
    target=GetParent(find(root,"Peer"))
    let rev=f.runtime.acceptedRevision
    let gen=f.s.mountGeneration
    peerColor="#000"
    expect UiError: discard f.runtime.refresh()
    require failed and afterWrite==1 and not f.s.faulted
    check f.runtime.acceptedRevision==rev and f.s.mountGeneration==gen+1
    verify(true) # resolves fresh HWNDs after replay, not pre-failure handles
    peerColor="#135724"
    boundary=false
    require f.runtime.refresh()
    verify(false) # unchanged child declaration now paints, same neighbour

suite "opaque native text and edit colors":
  test "real STATIC and EDIT retain system or theme defaults for each absent field":
    for theme in [systemTheme,shadcnDark]:
      var ink,fill: string
      proc page(): Node =
        let box = style({"width":"180","height":"40"})
        var d = box
        if ink.len != 0: d["color"] = ink
        if fill.len != 0: d["background"] = fill
        column(@[text("MMM",key="t",styles=d),text("peer",styles=box),
          input("edit",key="e",styles=d),input("sibling",styles=box),
          input("many lines",key="m",multiline=true,styles=d)])
      let f=mounted(page,theme)
      try:
        let root=f.h.windowHandle
        discard ShowWindow(root,SW_SHOW)
        discard SetForegroundWindow(root)
        let label=find(root,"MMM"); let peer=find(root,"peer")
        let edit=find(root,"edit"); let other=find(root,"sibling")
        let multi=find(root,"many lines")
        require label!=nil and peer!=nil and edit!=nil and other!=nil and multi!=nil
        let sm=0x0138'u32; let em=0x0133'u32
        let labelBase=ctlColors(peer,sm); let editBase=ctlColors(other,em)
        require ctlColors(label,sm)==labelBase and ctlColors(edit,em)==editBase
        discard SetFocus(edit)
        require GetFocus()==edit
        discard SendMessageW(edit,EM_SETSEL,1,3)
        ink="#ab1122"; require f.runtime.refresh()
        let userInk=colorRef(0xab1122)
        let userFill=colorRef(0x236241)
        if not highContrastActive():
          check ctlColors(label,sm).ink==userInk and ctlColors(edit,em).ink==userInk
          check ctlColors(label,sm).bg==labelBase.bg and ctlColors(edit,em).bg==editBase.bg
        fill="#236241"; require f.runtime.refresh()
        require api.RedrawWindow(root,nil,nil,0x185) != 0 # invalidate/erase/all children/update now
        if highContrastActive():
          check ctlColors(label,sm)==labelBase and ctlColors(edit,em)==editBase
        else:
          for (w,msg) in [(label,sm),(edit,em),(multi,em)]:
            let receipt=ctlColors(w,msg)
            check receipt.ink==userInk and receipt.bg==userFill
            check receipt.brush==cast[LRESULT](GetStockObject(18))
            check rightClientPixel(w)==userFill # reads the actual painted window
        check ctlColors(peer,sm)==labelBase and ctlColors(other,em)==editBase
        check selection(edit)==(1'u32,3'u32) and GetFocus()==edit
        # Stock read-only EDIT routes colors via WM_CTLCOLORSTATIC. A disabled
        # EDIT uses that message too, but must match its disabled unstyled peer.
        require SendMessageW(edit,0x00cf,1,0)!=0
        if not highContrastActive():
          require api.RedrawWindow(root,nil,nil,0x185) != 0
          check ctlColors(edit,sm).bg==userFill and rightClientPixel(edit)==userFill
        require SendMessageW(edit,0x00cf,0,0)!=0
        discard EnableWindow(edit,0); discard EnableWindow(other,0)
        check ctlColors(edit,sm)==ctlColors(other,sm)
        discard EnableWindow(edit,1); discard EnableWindow(other,1)
        ink=""; require f.runtime.refresh()
        check ctlColors(edit,em).ink==editBase.ink and ctlColors(label,sm).ink==labelBase.ink
        if not highContrastActive(): check ctlColors(edit,em).bg==userFill
        let layouts=f.win.diagnostics.layouts
        let resources=GetGuiResources(GetCurrentProcess(),0)
        for n in 1..32:
          fill="#" & toHex(0x132400+n,6)
          require f.runtime.refresh()
          if not highContrastActive(): check ctlColors(edit,em).bg==colorRef(uint32(0x132400+n))
        check GetGuiResources(GetCurrentProcess(),0)<=resources+2
        fill=""; require f.runtime.refresh()
        check find(root,"edit")==edit and find(root,"MMM")==label
        check ctlColors(edit,em)==editBase and ctlColors(label,sm)==labelBase
        check f.win.diagnostics.layouts==layouts
      finally: close(f)

  test "color changes leave a natively disabled EDIT alone until enabled changes":
    var disabled = true
    var hint = "declared"
    var d: Styles
    let f = mounted(proc(): Node =
      column(@[input("value",key="e",disabled=disabled,placeholder=hint,styles=d),
        input("peer",disabled=true)]),systemTheme)
    defer: close(f)
    let root = f.h.windowHandle
    let edit = find(root,"value")
    let peer = find(root,"peer")
    require edit != nil and peer != nil and IsWindowEnabled(edit) == 0
    disabled = false
    require f.runtime.refresh() and IsWindowEnabled(edit) != 0
    discard EnableWindow(edit,0)
    let cue = newWideCString("native cue")
    require SendMessageW(edit,EM_SETCUEBANNER,0,cast[LPARAM](unsafeAddr cue[0])) != 0
    discard SendMessageW(edit,EM_SETSEL,1,3)
    proc currentCue(): string =
      let buf = newWideCString(64)
      require SendMessageW(edit,EM_GETCUEBANNER,cast[WPARAM](unsafeAddr buf[0]),64) != 0
      $buf
    for next in [style({"background":"#236241"}),default(Styles),style({"color":"#ab1122"})]:
      d = next
      require f.runtime.refresh()
      check find(root,"value") == edit and IsWindowEnabled(edit) == 0
      check ctlColors(edit,0x0138) == ctlColors(peer,0x0138)
      check currentCue() == "native cue" and selection(edit) == (1'u32,3'u32)
    # A real declarative change remains authoritative in either direction.
    discard EnableWindow(edit,1)
    disabled = true
    hint = "next cue"
    require f.runtime.refresh()
    check IsWindowEnabled(edit) == 0 and currentCue() == hint
    disabled = false
    require f.runtime.refresh()
    check IsWindowEnabled(edit) != 0 and find(root,"value") == edit
    if not highContrastActive(): check ctlColors(edit,0x0133).ink == colorRef(0xab1122)

  test "theme switch changes only inherited colors and leaves the focused EDIT alone":
    var mode=UiColorMode.light
    let f=mounted(proc():Node =
      standard.theme(mode,column(@[text("ink",styles=style({"color":"#112233"})),
        text("plain label"),input("fill",styles=style({"background":"#506070"})),
        input("plain edit")]),key="theme"),shadcnLight)
    defer: close(f)
    let root=f.h.windowHandle
    discard ShowWindow(root,SW_SHOW)
    let edit=find(root,"fill"); let plain=find(root,"plain edit")
    let label=find(root,"ink"); let peer=find(root,"plain label")
    require edit!=nil and plain!=nil and label!=nil and peer!=nil
    discard SetFocus(edit)
    discard SendMessageW(edit,EM_SETSEL,1,3)
    let lightBg=ctlColors(peer,0x0138).bg
    mode=UiColorMode.dark
    require f.runtime.refresh()
    require f.h.nativeTheme==shadcnDark
    check GetFocus()==edit and selection(edit)==(1'u32,3'u32) and find(root,"fill")==edit
    let dark=ctlColors(peer,0x0138)
    let editBase=ctlColors(plain,0x0133)
    let styled=ctlColors(label,0x0138)
    let filled=ctlColors(edit,0x0133)
    if not highContrastActive():
      check dark.bg!=lightBg and styled.bg==dark.bg and styled.ink==colorRef(0x112233)
      check filled.ink==editBase.ink and filled.bg==colorRef(0x506070)
    else:
      check styled==dark and filled==editBase

  test "partial HWND color update failure restores both accepted fields":
    var next=false
    var target:HWND
    var updates=0
    var calls=systemWin32Calls()
    let setter=calls.setProp
    calls.setProp=proc(w:HWND,name:WidePtr,value:HANDLE):BOOL =
      if w==target:
        inc updates
        if updates==2:
          target=nil
          setLastError(5)
          return 0
      setter(w,name,value)
    let f=mounted(proc():Node =
      input("restore ink",key="edit",styles=style({"color":(if next:"#abc" else:"#def"),
        "background":(if next:"#123" else:"#456")})),systemTheme,calls)
    defer: close(f)
    target=find(f.h.windowHandle,"restore ink")
    require target!=nil
    let before=ctlColors(target,0x0133)
    let rev=f.runtime.acceptedRevision
    next=true
    var error=""
    try: discard f.runtime.refresh()
    except UiError as e: error=e.msg
    check updates==2 and "SetPropW plain color" in error and "restore failed" notin error
    require not f.s.faulted and f.runtime.acceptedRevision==rev
    check ctlColors(find(f.h.windowHandle,"restore ink"),0x0133)==before
    require f.runtime.refresh()
    if not highContrastActive():
      check ctlColors(find(f.h.windowHandle,"restore ink"),0x0133).bg==colorRef(0x112233)

suite "Pine Paper native presentation":
  test "checked gallery Toggle paints three faces without changing BM_GETCHECK":
    require not highContrastActive()
    for theme in [leafLight, leafDark, galleryDark]:
      let f = mounted(proc(): Node =
        column(@[gallery.toggle("Pinned", true), gallery.toggle("Disabled", true, disabled=true)],
          styles=style({"width":"full","height":"full","align":"stretch"})), theme)
      try:
        let pinned = find(f.h.windowHandle, "Pinned")
        let disabled = find(f.h.windowHandle, "Disabled")
        require pinned != nil and disabled != nil
        let idle = pixels(pinned).face
        let hover = pixels(pinned, 0x40).face
        let down = pixels(pinned, 0x41).face
        check idle == colorRef(theme.palette.accentSoft)
        if theme == galleryDark:
          check hover == idle
          check down == idle
        else:
          check hover != idle
          check down notin [idle, hover]
          check pixels(pinned, 1).face == down
          check pixels(disabled, 0x41).face == colorRef(theme.palette.panel)
        check SendMessageW(pinned, BM_GETCHECK, 0, 0) == 1
      finally: f.close()

  test "resized Pine selections and captions repaint at their new extent":
    require not highContrastActive()
    var panel, action: HWND
    var repainted: seq[HWND]
    var calls = systemWin32Calls()
    let invalidate = calls.invalidate
    calls.invalidate = proc(w: HWND, rect: pointer, erase: BOOL): BOOL =
      result = invalidate(w, rect, erase)
      if w in [panel, action] and rect == nil and result != 0: repainted.add(w)
    let f = mounted(proc(): Node =
      column(@[column(@[
          button("Summary", variant="ghost", leading=true,
            styles=style({"width":"full", "height":"32"}))],
          variant="selected", styles=style({"width":"full", "height":"44", "py":"6"}))],
        variant="secondary", styles=style({"width":"full", "height":"full"})), leafDark, calls)
    defer: f.close()
    action = find(f.h.windowHandle, "Summary")
    require action != nil
    panel = GetParent(action)
    for width in [260.0, 520.0]:
      repainted.setLen(0)
      f.win.relayout(DipSize(width:width, height:480), int(GetDpiForWindow(panel)))
      check panel in repainted
      check action in repainted
      withButtonDraw(action, 0, proc(dc:HDC,r:RECT) =
        check GetPixel(dc,0,0) == colorRef(leafDark.palette.accentSoft)
        discard SendMessageW(panel,0x0318,cast[WPARAM](dc),0)
        check GetPixel(dc,0,0) == colorRef(leafDark.palette.panel)
        check GetPixel(dc,r.right div 2,2) == colorRef(leafDark.palette.accentSoft))

  test "selected leading buttons, action faces and stock EDIT use the accepted palette":
    require not highContrastActive()
    for theme in [leafLight, leafDark]:
      let size = style({"width":"160","height":"32"})
      let f = mounted(proc(): Node =
        column(@[
          column(@[button("Selected", variant="ghost", leading=true, styles=size)],
            variant="selected", styles=size),
          button("Save", styles=size),
          standard.button("Standard"),
          input("Search", styles=size),
          input("Body", variant="ghost", multiline=true,
            styles=style({"width":"240","height":"100"}))],
          variant="primary", styles=style({"width":"full","height":"full"})), theme)
      try:
        let root = f.h.windowHandle
        let p = theme.palette
        let selected = find(root, "Selected")
        let search = find(root, "Search")
        let body = find(root, "Body")
        require selected != nil and search != nil and body != nil
        let scale = float64(GetDpiForWindow(selected))/96
        withButtonDraw(selected, 0, proc(dc:HDC,r:RECT) =
          check GetPixel(dc,0,0) == colorRef(p.surface)
          check GetPixel(dc,int32(round(3*scale)),r.bottom div 2) == colorRef(p.accentSoft)
          check GetPixel(dc,r.right-10,r.bottom div 2) == colorRef(p.accentSoft))
        for state in [0x40'u32, 0x41'u32]:
          withButtonDraw(selected, state, proc(dc:HDC,r:RECT) =
            check GetPixel(dc,0,0) == colorRef(p.surface)
            check GetPixel(dc,r.right-10,r.bottom div 2) ==
              colorRef(ghostButtonColors(theme,p.accentSoft,hot=true,pressed=state==0x41).fill))
        for caption in ["Save", "Standard"]:
          let action = find(root, caption)
          require action != nil
          check pixels(action).face == colorRef(p.accent)
          check pixels(action, 0x40).face == colorRef(p.accentHover)
          check pixels(action, 0x41).face == colorRef(buttonColors(theme, primary=true, pressed=true).fill)
          discard EnableWindow(action, 0)
          check pixels(action, 0x41).face == colorRef(p.panel)
        check ctlColors(search, 0x0133).bg == colorRef(theme.semanticStatus.inputBackground)
        check ctlColors(body, 0x0133).bg == colorRef(p.surface)
        discard SetFocus(body)
        discard SendMessageW(body, EM_SETSEL, 1, 3)
        check selection(body) == (1'u32, 3'u32)
      finally: f.close()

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
      let leadingInk = iconInkInLeadingSlot(leading,palette(theme).ink)
      if leadingInk.coverage < 3.0:
        echo "leading icon ink: theme=", theme, " dpi=", GetDpiForWindow(leading),
          " coverage=", leadingInk.coverage, " stray=", leadingInk.stray
      check leadingInk.coverage >= 3.0 # a whole glyph outline, not one pixel
      check leadingInk.stray == 0 # every sample is fill or a blend towards ink
      check iconInkInLeadingSlot(centered,palette(theme).ink).coverage == 0
      withIcon = false
      discard f.runtime.refresh()
      f.win.safeListTurn()
      check find(root, "Shared leading") == leading
      check presentationBits(leading) == 0
      check iconInkInLeadingSlot(leading,palette(theme).ink).coverage == 0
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
  test "reading rows repaint at the final width after wrapping and scrollbar changes":
    const title = "给读书摘记做一次减法和整理"
    let paragraph = repeat("旧书摊前，沿着河岸慢慢走过一个街区。", 20)
    var targets: array[2, HWND]
    var invalidatedWidth: array[2, int32]
    var calls = systemWin32Calls()
    let invalidate = calls.invalidate
    let region = calls.setRegion
    calls.setRegion = proc(w: HWND, r: HRGN, redraw: BOOL): int32 =
      result = region(w, r, redraw)
      for i, target in targets:
        if w == target: invalidatedWidth[i] = 0 # An earlier invalidation used the old clip.
    calls.invalidate = proc(w: HWND, rect: pointer, erase: BOOL): BOOL =
      result = invalidate(w, rect, erase)
      for i, target in targets:
        if w == target and rect == nil and erase != 0 and result != 0:
          var client: RECT
          if GetClientRect(w, addr client) != 0: invalidatedWidth[i] = client.right
    let f = mounted(proc(): Node =
      column(@[readingView(title, paragraph, "reader")],
        styles=style({"width":"full", "height":"full"})), leafLight, calls)
    defer: f.close()
    let root = f.h.windowHandle
    proc settle() =
      # Allow the variable list to correct its client width after SetScrollInfo.
      for turn in 1..3: f.win.safeListTurn()
    proc client(w: HWND): RECT =
      require GetClientRect(w, addr result) != 0
    settle()
    targets = [find(root, title), find(root, paragraph)]
    require targets[0] != nil and targets[1] != nil
    let viewport = GetParent(GetParent(targets[0]))
    require viewport != nil
    let wide = client(root).right
    let original = client(targets[0])
    let narrow = int32(round(210 * f.h.context.scale))
    for width in [narrow, wide]:
      var outer: RECT
      require GetWindowRect(root, addr outer) != 0
      invalidatedWidth = [0'i32, 0'i32]
      let outerWidth = outer.right - outer.left + width - client(root).right
      require SetWindowPos(root, nil, outer.left, outer.top, outerWidth, outer.bottom - outer.top,
        SWP_NOZORDER or SWP_NOACTIVATE) != 0
      settle()
      check ((uint32(GetWindowLongW(viewport, GWL_STYLE)) and WS_VSCROLL) != 0) == (width == narrow)
      check (client(targets[0]).bottom > original.bottom) == (width == narrow)
      for i, target in targets:
        check invalidatedWidth[i] == client(target).right
        check invalidatedWidth[i] > 0
      invalidatedWidth = [0'i32, 0'i32]
      if width == narrow:
        var before, after: RECT
        require GetWindowRect(targets[0], addr before) != 0
        discard SendMessageW(viewport, WM_VSCROLL, SB_LINEDOWN, 0)
        settle()
        require GetWindowRect(targets[0], addr after) != 0
        check after.top < before.top
        check invalidatedWidth == [0'i32, 0'i32]
        discard SendMessageW(viewport, WM_VSCROLL, SB_TOP, 0)
        settle()
      f.win.relayout(DipSize(width: f.h.context.contentWidth, height: f.h.context.contentHeight),
        int(GetDpiForWindow(root)))
      check invalidatedWidth == [0'i32, 0'i32]
    check client(targets[0]).right == original.right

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
