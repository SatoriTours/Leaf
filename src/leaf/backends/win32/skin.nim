## Optional stock-control skin. No input handling, business callbacks or owned
## GDI objects. Native EDIT/BUTTON windows retain their OS semantics.
when not defined(windows): {.error: "Win32 skin requires Windows".}
import std/[math, options, widestrs]
from ../../core import MaxStringBytes, MaxDepth, fail
import ../../ui/[tokens, appearance, gallery_tokens, icons, avatar, icon_paths]
import ../../[native_theme, styles, gallery_paint]
import ./[api, reading_text, gallery_media, gdiplus_draw]


const
  SkinCtlColorEdit* = 0x0133'u32
  SkinCtlColorStatic = 0x0138'u32
  SkinCtlColorButton = 0x0135'u32
  SkinEraseBackground = 0x0014'u32
  SkinNotify = 0x004e'u32
  PrimaryName = [0x4c'u16, 0x65, 0x61, 0x66, 0x2e, 0x4d, 0x61, 0x74,
    0x73, 0x75, 0x2e, 0x50, 0x72, 0x69, 0x6d, 0x61, 0x72, 0x79, 0]

type
  HighContrast {.importc: "HIGHCONTRASTW", header: "<windows.h>", bycopy.} = object
    cbSize: UINT
    dwFlags: DWORD
    lpszDefaultScheme: WidePtr
  NotifyHeader {.importc: "NMHDR", header: CommonControlsHeader, bycopy.} = object
    hwndFrom: HWND
    idFrom: UINT_PTR
    code: UINT
  PaintStruct {.importc: "PAINTSTRUCT", header: "<windows.h>", bycopy.} = object
    hdc: HDC
    fErase: BOOL
    rcPaint: RECT
    fRestore, fIncUpdate: BOOL
    rgbReserved: array[32, uint8]
  CustomDraw {.importc: "NMCUSTOMDRAW", header: CommonControlsHeader, bycopy.} = object
    hdr: NotifyHeader
    dwDrawStage: DWORD
    hdc: HDC
    rc: RECT
    dwItemSpec: DWORD_PTR
    uItemState: UINT
    lItemlParam: LPARAM

{.push stdcall, dynlib: "user32.dll", importc, raises: [].}
proc GetPropW(window: HWND, name: WidePtr): HANDLE
proc RemovePropW(window: HWND, name: WidePtr): HANDLE
proc SetPropW(window: HWND, name: WidePtr, value: HANDLE): BOOL
proc FillRect(dc: HDC, rect: ptr RECT, brush: HBRUSH): int32
proc RedrawWindow(window: HWND, update: ptr RECT, region: HRGN, flags: UINT): BOOL
proc BeginPaint(window: HWND, paint: ptr PaintStruct): HDC
proc EndPaint(window: HWND, paint: ptr PaintStruct): BOOL
proc GetWindowDC(window: HWND): HDC
proc ClientToScreen(window: HWND, point: ptr POINT): BOOL
proc ScreenToClient(window: HWND, point: ptr POINT): BOOL
proc GetWindow(window: HWND, command: UINT): HWND
{.pop.}
proc SetWindowTheme(window: HWND, subApp, subId: WidePtr): int32
  {.stdcall, dynlib: "uxtheme.dll", importc, raises: [].}

proc useSystemCheckColors*(window: HWND): int32 {.raises: [].} =
  ## Classic stock check glyph, themed text colors: do not leave dark labels
  ## black on dark backgrounds. High contrast still uses native system colors.
  const empty = [0'u16]
  let status = SetWindowTheme(window, unsafeAddr empty[0], unsafeAddr empty[0])
  if status < 0: return status
  if SetPropW(window, unsafeAddr PrimaryName[0], cast[HANDLE](3)) == 0: return -1
  0

proc checkColorsPrepared*(window: HWND, stockOnly=false): bool {.raises: [].} =
  let marker=cast[uint](GetPropW(window, unsafeAddr PrimaryName[0]))
  marker==3 or (not stockOnly and marker==4)

proc setToggleSkin*(window: HWND): BOOL {.raises: [].} =
  SetPropW(window, unsafeAddr PrimaryName[0], cast[HANDLE](4))

proc refreshSkin*(window: HWND): BOOL {.raises: [].} =
  RedrawWindow(window, nil, nil, 1 or 4 or 0x80 or 0x400) # invalidate/erase/all children
{.push stdcall, dynlib: "gdi32.dll", importc, raises: [].}
proc GetStockObject(index: int32): HGDIOBJ
proc SaveDC(dc: HDC): int32
proc RestoreDC(dc: HDC, saved: int32): BOOL
proc SetDCBrushColor(dc: HDC, color: DWORD): DWORD
proc SetDCPenColor(dc: HDC, color: DWORD): DWORD
proc SetTextColor(dc: HDC, color: DWORD): DWORD
proc SetBkColor(dc: HDC, color: DWORD): DWORD
proc GetBkColor(dc: HDC): DWORD
proc SetBkMode(dc: HDC, mode: int32): int32
proc RoundRect(dc: HDC, left,top,right,bottom,width,height: int32): BOOL
proc ExcludeClipRect(dc: HDC, left,top,right,bottom: int32): int32
proc IntersectClipRect(dc: HDC, left,top,right,bottom: int32): int32
proc MoveToEx(dc: HDC, x,y: int32, previous: ptr POINT): BOOL
proc LineTo(dc: HDC, x,y: int32): BOOL
proc CreatePen(style, width: int32, color: DWORD): HGDIOBJ
proc Arc(dc: HDC, left, top, right, bottom, xr1, yr1, xr2, yr2: int32): BOOL
proc SetArcDirection(dc: HDC, direction: int32): int32
proc Ellipse(dc: HDC, left, top, right, bottom: int32): BOOL
proc Polygon(dc: HDC, points: ptr POINT, count: int32): BOOL
{.pop.}

{.compile: "native_text.c".}
{.passL: "-ld2d1 -ldwrite -lgdi32".}
proc openCaptions(): pointer {.cdecl, importc: "leaf_caption_open", raises: [].}
proc closeCaptions(handle: pointer) {.cdecl, importc: "leaf_caption_close", raises: [].}
proc paintCaption(handle: pointer, dc: HDC, text: WidePtr, count: int32,
    bounds: ptr RECT, flags, bg: DWORD): cint {.cdecl, importc: "leaf_caption_draw", raises: [].}
proc paintEdit(handle: pointer, window: HWND, dc: HDC,
    bg: DWORD): cint {.cdecl, importc: "leaf_edit_draw", raises: [].}

# A single lazy Direct2D target per UI thread, owned until its last backend
# closes. Do not create a factory for each row or during native startup.
var captionPainter {.threadvar.}: pointer
var captionUsers {.threadvar.}: int
var captionTried {.threadvar.}: bool
when defined(leafProtocolProbes):
  var captionDirectWriteForTest* {.threadvar.}: bool
  var editDirectWriteLinesForTest* {.threadvar.}: int

proc retainCaptions*() = inc captionUsers

proc releaseCaptions*() =
  dec captionUsers
  if captionUsers == 0:
    closeCaptions(captionPainter)
    captionPainter = nil
    captionTried = false

proc ensureCaptions() =
  if not captionTried:
    captionTried = true
    captionPainter = openCaptions()

proc smoothCaption(theme: NativeTheme, dc: HDC, text: WidePtr, count: int32,
    bounds: var RECT, flags: DWORD, bg: DWORD): bool =
  if theme.isShadcn and captionUsers > 0 and count > 0:
    ensureCaptions()
    result = paintCaption(captionPainter, dc, text, count, addr bounds, flags, bg) != 0
    when defined(leafProtocolProbes): captionDirectWriteForTest = result

proc drawCaption(theme: NativeTheme, dc: HDC, text: WidePtr, count: int32,
    bounds: var RECT, flags: DWORD, bg: DWORD) =
  if not theme.smoothCaption(dc, text, count, bounds, flags, bg):
    discard DrawTextW(dc, text, count, addr bounds, flags)

proc modernGeometry*(theme: NativeTheme): bool = theme.isShadcn or theme.isPinePaper
proc buttonPresentation*(theme: NativeTheme): bool =
  theme.isWorkbench or theme.isUnifiedTheme or theme.isShadcn

template aaFillRoundRect(dc: HDC, left, top, right, bottom: int32,
    radiusPx: float32, fillRgb: uint32, gdi: untyped) =
  ## Anti-aliased rounded fill. The GDI statement after the colon is the exact
  ## legacy fallback used when the system GDI+ library is unavailable or fails.
  if not aaRoundRect(dc, left, top, right, bottom, radiusPx, argb(fillRgb),
      argb(fillRgb), fill = true, stroke = false):
    discard SetDCBrushColor(dc, colorRef(fillRgb))
    discard SetDCPenColor(dc, colorRef(fillRgb))
    gdi

template aaRoundRectOr(dc: HDC, left, top, right, bottom: int32,
    radiusPx: float32, fillRgb, borderRgb: uint32, gdi: untyped) =
  ## Anti-aliased filled and stroked rounded rectangle with a GDI fallback.
  if not aaRoundRect(dc, left, top, right, bottom, radiusPx, argb(fillRgb),
      argb(borderRgb), fill = true, stroke = true):
    discard SetDCBrushColor(dc, colorRef(fillRgb))
    discard SetDCPenColor(dc, colorRef(borderRgb))
    gdi

proc highContrastActive*(): bool {.raises: [].} =
  var setting = HighContrast(cbSize: UINT(sizeof(HighContrast)))
  # Failure conservatively leaves native system painting in charge.
  SystemParametersInfoW(0x0042, setting.cbSize, addr setting, 0) == 0 or
    (setting.dwFlags and 1) != 0

proc syncCaptionTheme*(theme: NativeTheme, window: HWND) {.raises: [].} =
  ## Optional documented DWM dark caption. Unsupported systems retain their
  ## native frame; never make this decoration a startup/cleanup failure.
  if theme == systemTheme: return
  proc DwmSetWindowAttribute(window: HWND, attr: DWORD, value: pointer,
      size: DWORD): int32 {.stdcall, dynlib: "dwmapi.dll", importc, raises: [].}
  var dark: BOOL = if theme.isDarkTheme and not highContrastActive(): 1 else: 0
  discard DwmSetWindowAttribute(window, 20, addr dark, DWORD(sizeof(dark)))

const
  # Static UTF-16 names: zero heap allocation and usable from raises: [] procs.
  DarkModeExplorerName = [0x44'u16, 0x61, 0x72, 0x6b, 0x4d, 0x6f, 0x64, 0x65,
    0x5f, 0x45, 0x78, 0x70, 0x6c, 0x6f, 0x72, 0x65, 0x72, 0]
  ExplorerName = [0x45'u16, 0x78, 0x70, 0x6c, 0x6f, 0x72, 0x65, 0x72, 0]

proc syncScrollbarTheme*(theme: NativeTheme, window: HWND) {.raises: [].} =
  ## Native scrollbars follow the app theme through the documented uxtheme
  ## class override. High contrast clears that override so the system theme
  ## wins, and the classic system theme never restyles a real HWND.
  if theme == systemTheme or window == nil: return
  if highContrastActive():
    # Drop any earlier DarkMode_Explorer override: a null sub-application id
    # returns the class to the system theme, which in high contrast is the
    # user's own scrollbar colours. Forcing "Explorer" here would override them.
    discard SetWindowTheme(window, nil, nil)
  elif theme.isDarkTheme:
    discard SetWindowTheme(window, unsafeAddr DarkModeExplorerName[0], nil)
  else:
    discard SetWindowTheme(window, unsafeAddr ExplorerName[0], nil)

proc semanticVariant*(window: HWND): ControlVariant {.raises: [].} =
  let marker = cast[uint](GetPropW(window, unsafeAddr PrimaryName[0]))
  if marker >= 10 and marker <= uint(ord(high(ControlVariant)))+10:
    return ControlVariant(marker-10)
  variantDefault

proc setSemanticVariant*(window: HWND, variant: ControlVariant): BOOL {.raises: [].} =
  SetPropW(window, unsafeAddr PrimaryName[0], cast[HANDLE](ord(variant)+10))

proc primaryButton*(window: HWND): bool {.raises: [].} =
  cast[uint](GetPropW(window, unsafeAddr PrimaryName[0])) == 1 or
    semanticVariant(window) == variantPrimary

const SelectedSurface = 4
const SurfaceName = [0x4c'u16, 0x65, 0x61, 0x66, 0x2e, 0x53, 0x75, 0x72, 0x66, 0x61, 0x63, 0x65, 0]

proc setSurfaceVariant*(window: HWND, variant: ControlVariant): BOOL {.raises: [].} =
  SetPropW(window, unsafeAddr SurfaceName[0], cast[HANDLE](
    if variant == variantPrimary: 1 elif variant == variantSecondary: 2
    elif variant == variantSelected: SelectedSurface else: 3))

type SetPropProc* = proc(window: HWND, name: WidePtr, data: HANDLE): BOOL
  {.closure, raises: [CatchableError].}

proc markPanelSurface*(window: HWND, setProp: SetPropProc): BOOL
    {.raises: [CatchableError].} =
  ## Mark an owned panel window as the primary surface through the caller's
  ## SetProp entry point, so the failure is a real and reportable native error.
  ## plainSurfaceColor walks up from every child to this mark, so the panel fill
  ## and the body/text backgrounds resolve through one source instead of
  ## surface-vs-canvas drift.
  setProp(window, unsafeAddr SurfaceName[0], cast[HANDLE](1))


func propertyName(name: static[string]): auto =
  var value: array[name.len+1, WCHAR]
  for i, c in name: value[i] = WCHAR(ord(c))
  value
const
  UiRoleName = propertyName("Leaf.Ui.Role")
  UiVariantName = propertyName("Leaf.Ui.Variant")
  UiStateName = propertyName("Leaf.Ui.State")
  UiOpacityName = propertyName("Leaf.Ui.Opacity")
  UiAngleName = propertyName("Leaf.Ui.Angle")

const
  PageMember = propertyName("Leaf.Plain.PageMember") # 1: pass-through container; 2: ordinary STATIC text
  InkName = propertyName("Leaf.Plain.Ink")
  FillName = propertyName("Leaf.Plain.Fill")

proc styledRgb(window: HWND, name: WidePtr): Option[uint32] =
  let encoded = cast[uint](GetPropW(window, name))
  if encoded != 0: return some(uint32(encoded-1))

proc syncPlainColors*(window: HWND, d: DecorationProps, setProp: SetPropProc): bool =
  ## Store scalar RGB+1, never a brush or Nim pointer. Zero means absent, not black.
  ## Compare the actual HWND: a reborrowed row can have a different old binding.
  for (name, color) in [(unsafeAddr InkName[0], d.color), (unsafeAddr FillName[0], d.background)]:
    var encoded: uint
    if color.isSome:
      let c = color.get
      if c.a != 255: fail("Win32 plain colors require opaque RGB")
      encoded = 1 + ((uint(c.r) shl 16) or (uint(c.g) shl 8) or uint(c.b))
    if cast[uint](GetPropW(window,name)) == encoded: continue
    if encoded == 0:
      if RemovePropW(window,name) == nil: fail("RemovePropW plain color failed: " & $lastError())
    elif setProp(window,name,cast[HANDLE](encoded)) == 0:
      fail("SetPropW plain color failed: " & $lastError())
    result = true

proc syncPageMember*(window: HWND, member: uint, setProp: SetPropProc): bool =
  if cast[uint](GetPropW(window,unsafeAddr PageMember[0])) == member: return false
  if member == 0:
    if RemovePropW(window,unsafeAddr PageMember[0]) == nil: fail("RemovePropW page surface failed")
  elif setProp(window,unsafeAddr PageMember[0],cast[HANDLE](member)) == 0:
    fail("SetPropW page surface failed")
  true

proc pageFill(window: HWND): Option[uint32] =
  # Never walk across a special native surface or a non-container HWND.
  var w = window
  for depth in 0..MaxDepth:
    if w == nil or cast[uint](GetPropW(w,unsafeAddr PageMember[0])) != 1: break
    if IsWindowEnabled(w) != 0:
      let rgb = styledRgb(w,unsafeAddr FillName[0])
      if rgb.isSome: return rgb
    w = GetParent(w)

proc staticFill(window: HWND): Option[uint32] =
  if IsWindowEnabled(window) == 0: return
  result = styledRgb(window,unsafeAddr FillName[0])
  if result.isNone and GetPropW(window,unsafeAddr PageMember[0]) != nil:
    result = pageFill(GetParent(window))

proc clearPlainColors*(window: HWND) {.raises:[].} =
  discard RemovePropW(window,unsafeAddr PageMember[0])
  # The values are integers, not handles to owned GDI objects.
  discard RemovePropW(window,unsafeAddr InkName[0])
  discard RemovePropW(window,unsafeAddr FillName[0])

proc systemPlainColors(parent: HWND, message: UINT, wp: WPARAM, lp: LPARAM,
                       reply: var LRESULT): bool =
  let child = cast[HWND](lp)
  let dc = cast[HDC](wp)
  if child == nil or dc == nil or GetParent(child) != parent: return false
  let ink = styledRgb(child,unsafeAddr InkName[0])
  let fill = staticFill(child) # unmarked EDIT keeps only its own explicit fill
  if (ink.isNone and fill.isNone) or IsWindowEnabled(child)==0 or highContrastActive(): return false
  # Ask USER32 for the message-specific baseline (including read-only EDIT).
  # With ink only, return its exact brush; do not invent the missing background.
  reply = DefWindowProcW(parent,message,wp,lp)
  if ink.isSome: discard SetTextColor(dc,colorRef(ink.get))
  if fill.isSome:
    let bg = colorRef(fill.get)
    discard SetBkColor(dc,bg)
    discard SetDCBrushColor(dc,bg)
    reply = cast[LRESULT](GetStockObject(18)) # stock DC_BRUSH, never DeleteObject
  reply != 0

proc standardRole*(window: HWND): Option[UiRole] {.raises: [].} =
  let value = cast[uint](GetPropW(window, unsafeAddr UiRoleName[0]))
  if value > 0 and value <= uint(ord(high(UiRole)))+1:
    return some(UiRole(value-1))

proc inputGroupOf*(window:HWND):HWND {.raises:[].} =
  var current=window
  for depth in 0..64:
    if current==nil:return nil
    if standardRole(current)==some(UiRole.inputGroup):return current
    current=GetParent(current)

proc inputGroupEditor*(group:HWND):HWND {.raises:[].} =
  if group==nil:return nil
  var child=GetWindow(group,5)
  while child!=nil:
    if standardRole(child)==some(UiRole.input):return child
    child=GetWindow(child,2)

proc invalidateInputGroup*(group:HWND):BOOL {.raises:[].} =
  if group==nil:return 1
  if InvalidateRect(group,nil,0)==0:return 0
  # The inset addon HWNDs own a few curved-edge pixels. Invalidate only these
  # local surfaces; the real EDIT keeps its own client/selection paint path.
  var child=GetWindow(group,5)
  while child!=nil:
    if standardRole(child)==some(UiRole.inputGroupAddon) and InvalidateRect(child,nil,0)==0:return 0
    child=GetWindow(child,2)
  1

proc standardVariant(window: HWND): UiVariant {.raises: [].} =
  let value = cast[uint](GetPropW(window, unsafeAddr UiVariantName[0]))
  if value <= uint(ord(high(UiVariant))): return UiVariant(value)
  UiVariant.default

proc standardSize*(window: HWND): UiSize {.raises: [].} =
  let value=(cast[uint](GetPropW(window,unsafeAddr UiStateName[0])) shr 2) and 0xf
  if value<=uint(ord(high(UiSize))):return UiSize(value)
  UiSize.normal

proc standardRatingMark*(window:HWND):RatingMark =
  let value=cast[uint](GetPropW(window,unsafeAddr UiStateName[0])) shr 6
  if value<=uint(ord(high(RatingMark))):RatingMark(value) else:RatingMark.none

proc standardInvalid(window: HWND): bool {.raises: [].} =
  (cast[uint](GetPropW(window, unsafeAddr UiStateName[0])) and 1) != 0

proc setStandardUi*(window: HWND, props: Option[StandardUiProps]): BOOL {.raises: [].} =
  let role = if props.isSome: ord(props.get.role)+1 else: 0
  let variant = if props.isSome: ord(props.get.variant) else: 0
  let flags = if props.isSome: ord(props.get.invalid) or (ord(props.get.loading) shl 1) or (ord(props.get.size) shl 2) or (ord(props.get.ratingMark) shl 6) else: 0
  if SetPropW(window, unsafeAddr UiRoleName[0], cast[HANDLE](role)) == 0: return 0
  if SetPropW(window, unsafeAddr UiVariantName[0], cast[HANDLE](variant)) == 0: return 0
  if SetPropW(window, unsafeAddr UiStateName[0], cast[HANDLE](flags))==0:return 0
  if props.isSome and props.get.opacityPermille.isSome:
    if SetPropW(window,unsafeAddr UiOpacityName[0],cast[HANDLE](props.get.opacityPermille.get)) == 0: return 0
  else:
    discard RemovePropW(window,unsafeAddr UiOpacityName[0])
  if props.isSome and props.get.angleDegrees.isSome:
    if SetPropW(window,unsafeAddr UiAngleName[0],cast[HANDLE](props.get.angleDegrees.get)) == 0: return 0
  else:
    discard RemovePropW(window,unsafeAddr UiAngleName[0])
  1

proc footerColor(theme: NativeTheme): uint32 =
  if theme==shadcnLight: return 0xfafafa
  let p=palette(theme)
  let base=p.surface
  rgb24(composite(srgb(1,1,1,0.012),srgb(
    float64((base shr 16) and 255)/255,
    float64((base shr 8) and 255)/255,float64(base and 255)/255)))

proc plainSurfaceColor(theme: NativeTheme, window: HWND): uint32 =
  let p = palette(theme)
  var current = window
  for depth in 0 .. 64:
    if current == nil: break
    if theme.isPinePaper and standardRole(current)==some(UiRole.inputGroup):
      return theme.semanticStatus.inputBackground
    if theme.isShadcn and standardRole(current)==some(UiRole.cardFooter): return footerColor(theme)
    if theme.hasRuntimeUiTheme and standardRole(current)==some(UiRole.galleryBubble):
      return if standardVariant(current)==UiVariant.secondary:p.accentSoft else:p.panel
    if standardRole(current) in [some(UiRole.card),some(UiRole.alert),some(UiRole.galleryGroupBox)]: return p.surface
    case cast[uint](GetPropW(current, unsafeAddr SurfaceName[0]))
    of 1: return p.surface
    of 2: return p.panel
    of SelectedSurface: return p.accentSoft
    else: discard
    current = GetParent(current)
  p.canvas

proc surfaceColor*(theme: NativeTheme, window: HWND): uint32 =
  ## Exported so an owned surface (the popover panel) paints exactly the color
  ## its children resolve.
  let base=plainSurfaceColor(theme,window)
  if theme==shadcnDark and inputGroupOf(window)!=nil:
    let input=neutralPalette(UiColorMode.dark)[UiColorToken.input]
    return rgb24(composite(srgb(input.r,input.g,input.b,input.a*0.3),
      srgb(float64((base shr 16) and 255)/255,float64((base shr 8) and 255)/255,float64(base and 255)/255)))
  base

proc outerSurface(theme: NativeTheme, window: HWND): uint32 =
  # Only ordinary EDIT/BUTTON outer edges (and the transparent ghost face).
  # Special roles keep their original surface resolver and paint contract.
  let parent = GetParent(window)
  if standardRole(window).isNone:
    let fill = pageFill(parent)
    if fill.isSome: return fill.get
  surfaceColor(theme,parent)

proc roundedSelection(theme: NativeTheme, window: HWND): bool =
  theme.modernGeometry and
    cast[uint](GetPropW(window, unsafeAddr SurfaceName[0])) == SelectedSurface and
    standardRole(window).isNone and staticFill(window).isNone

proc surfaceRgb(theme: NativeTheme, window: HWND): SrgbColor =
  let rgb = surfaceColor(theme, window)
  srgb(float64((rgb shr 16) and 255)/255,
    float64((rgb shr 8) and 255)/255, float64(rgb and 255)/255)

proc editBackground(theme: NativeTheme, window: HWND): uint32 =
  if theme.isPinePaper:
    if IsWindowEnabled(window)==0: return palette(theme).panel
    if semanticVariant(window) in {variantGhost, variantPrimary}: return palette(theme).surface
    return theme.semanticStatus.inputBackground
  if standardRole(window).isNone:
    if not theme.isShadcn: return palette(theme).surface
    if semanticVariant(window) in {variantGhost, variantPrimary}:
      return outerSurface(theme,window)
  if theme.isGallery or theme.isUnifiedTheme:
    let p=palette(theme)
    return if IsWindowEnabled(window)==0: rgb24(theme.uiPalette[UiColorToken.secondary]) else: p.surface
  if inputGroupOf(window)!=nil:return surfaceColor(theme,window)
  let surface = surfaceRgb(theme, GetParent(window))
  if theme == shadcnDark:
    let input = neutralPalette(UiColorMode.dark)[UiColorToken.input]
    return rgb24(composite(srgb(input.r,input.g,input.b,input.a*0.3),surface))
  rgb24(surface)

proc setPrimaryButton*(window: HWND, primary: bool): BOOL {.raises: [].} =
  ## Only a borrowed scalar marker, never an object pointer/resource handle.
  ## The OS removes the window property on HWND destruction.
  SetPropW(window, unsafeAddr PrimaryName[0], cast[HANDLE](if primary: 1 else: 2))

proc classIs(window: HWND, name: string): bool {.raises: [].} =
  var buffer: array[64, WCHAR]
  let size = GetClassNameW(window, addr buffer[0], int32(buffer.len))
  if int(size) != name.len: return false
  for i in 0 ..< name.len:
    var a = int(buffer[i])
    var b = ord(name[i])
    if a in 65..90: a += 32
    if b in 65..90: b += 32
    if a != b: return false
  true

proc drawToggle(theme: NativeTheme, draw: ptr CustomDraw): bool =
  let window = draw.hdr.hwndFrom
  if cast[uint](GetPropW(window, unsafeAddr PrimaryName[0])) != 4: return false
  let dc = draw.hdc
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc, saved)
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  if brush == nil or pen == nil: return false
  discard SelectObject(dc, brush)
  discard SelectObject(dc, pen)
  let p = palette(theme)
  let scale = float64(GetDpiForWindow(window)) / 96
  let enabled = IsWindowEnabled(window) != 0
  let checked = SendMessageW(window, BM_GETCHECK, 0, 0) == 1
  let track = if not enabled: p.line elif checked: p.accent else: p.controlLine
  let outside = if theme.modernGeometry: outerSurface(theme, window) else: p.canvas
  discard SetDCBrushColor(dc, colorRef(outside))
  discard FillRect(dc, addr draw.rc, cast[HBRUSH](brush))
  let height = max(2'i32, int32(round(20*scale)))
  let width = int32(round(36*scale))
  let top = draw.rc.top + max(0'i32, (draw.rc.bottom-draw.rc.top-height) div 2)
  aaFillRoundRect(dc, draw.rc.left, top, draw.rc.left+width, top+height,
      float32(height)/2'f32, track):
    discard RoundRect(dc, draw.rc.left, top, draw.rc.left+width, top+height, height, height)
  let inset = max(1'i32, int32(round(3*scale)))
  let dot = height-2*inset
  let left = draw.rc.left + (if checked: width-dot-inset else: inset)
  let thumb = if enabled and checked: p.onAccent else: p.surface
  if not aaEllipse(dc, left, top+inset, left+dot, top+inset+dot, argb(thumb),
      argb(thumb), fill = true, stroke = false):
    discard SetDCBrushColor(dc, colorRef(thumb))
    discard SetDCPenColor(dc, colorRef(thumb))
    discard RoundRect(dc, left, top+inset, left+dot, top+inset+dot, dot, dot)
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font != nil: discard SelectObject(dc, font)
  discard SetTextColor(dc, colorRef(if enabled: p.ink else: p.muted))
  discard SetBkMode(dc, 1)
  var caption: array[1024, WCHAR]
  var count = GetWindowTextW(window, addr caption[0], int32(caption.len))
  if count > 0 and caption[count-1] in 0xd800'u16..0xdbff'u16: dec count
  var bounds = RECT(left: draw.rc.left+int32(round(48*scale)), top: draw.rc.top,
    right: draw.rc.right, bottom: draw.rc.bottom)
  let uiState = SendMessageW(window, 0x0129, 0, 0)
  var flags = 4'u32 or 0x20 or 0x8000 # vcenter/singleline/ellipsis
  if (uiState and 2) != 0: flags = flags or 0x00100000
  theme.drawCaption(dc, addr caption[0], count, bounds, flags, colorRef(outside))
  if (draw.uItemState and 0x10) != 0 and (uiState and 1) == 0:
    discard SelectObject(dc, GetStockObject(5))
    discard SetDCPenColor(dc, colorRef(p.accent))
    discard RoundRect(dc, draw.rc.left, draw.rc.top, draw.rc.right,
      draw.rc.bottom, 4, 4)
  true

proc standardControlRadius*(theme: NativeTheme): float64 =
  if theme.isPinePaper: PineControlRadius.float64
  elif theme.isGallery or theme.isUnifiedTheme: GalleryControlRadius
  else: UiControlRadius

proc standardFocusColor*(theme: NativeTheme, window: HWND): uint32 =
  # The layered ring applies its own alpha. Use the unblended token for the external ring.
  if theme.modernGeometry:
    return rgb24(theme.uiPalette[if standardInvalid(window): UiColorToken.destructive else: UiColorToken.ring])
  let group=inputGroupOf(window)
  let surface=surfaceRgb(theme,GetParent(if group!=nil:group else:window))
  if standardRole(window) in [some(UiRole.button), some(UiRole.dialogClose),
      some(UiRole.alertDialogCancel), some(UiRole.alertDialogAction),
      some(UiRole.selectTrigger), some(UiRole.popoverTrigger),
      some(UiRole.popoverClose)]:
    return buttonAppearance(theme,standardVariant(window),surface).ring
  if standardRole(window) in [some(UiRole.checkbox),some(UiRole.switch),
      some(UiRole.radioGroupItem)]:
    return checkAppearance(theme,standardRole(window).get,surface,
      invalid=standardInvalid(window)).ring
  let p=theme.uiPalette
  let invalid=standardInvalid(window)
  let base=p[if invalid: UiColorToken.destructive else: UiColorToken.ring]
  if theme.isGallery: return rgb24(base)
  let alpha=if theme.isUnifiedTheme: theme.semanticStatus.focusRingAlpha +
        (if invalid:0.12 else:0.0)
    elif invalid: (if theme==shadcnDark:0.4 else:0.2)
    else: 0.5
  rgb24(composite(srgb(base.r,base.g,base.b,base.a*alpha),surface))

const ButtonPresentationName = [0x4c'u16, 0x65, 0x61, 0x66, 0x2e, 0x42, 0x74, 0x6e, 0]
proc drawButtonIcon(dc: HDC, icon: ButtonIcon, left, top: int32, scale: float64,
    rgb: uint32) {.raises: [].}

proc windowGlyph(window: HWND): ButtonIcon =
  ButtonIcon(cast[uint](GetPropW(window, unsafeAddr ButtonPresentationName[0])) and 0xff)

proc customDrawRect(draw: ptr CustomDraw): RECT =
  draw.rc

when defined(leafProtocolProbes):
  proc customDrawRectForTest*(left, top, right, bottom: int32): RECT =
    var draw: CustomDraw
    draw.rc.left = left
    draw.rc.top = top
    draw.rc.right = right
    draw.rc.bottom = bottom
    customDrawRect(addr draw)

proc drawStandardButton(theme: NativeTheme, draw: ptr CustomDraw): bool =
  let window = draw.hdr.hwndFrom
  let role = standardRole(window)
  if not theme.hasRuntimeUiTheme or role notin [some(UiRole.button),some(UiRole.galleryToggle),some(UiRole.galleryMenuTrigger),some(UiRole.galleryTooltip),
      some(UiRole.galleryCommandItem),some(UiRole.galleryToastClose),some(UiRole.dialogClose), some(UiRole.alertDialogCancel),
      some(UiRole.alertDialogAction), some(UiRole.selectTrigger),
      some(UiRole.popoverTrigger), some(UiRole.popoverClose),some(UiRole.galleryDivider),some(UiRole.galleryWorkspaceDivider),
      some(UiRole.galleryDisclosureTrigger)]: return false
  let saved = SaveDC(draw.hdc)
  if saved == 0: return false
  defer: discard RestoreDC(draw.hdc, saved)
  let dc = draw.hdc
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  if brush == nil or pen == nil: return false
  discard SelectObject(dc,brush)
  discard SelectObject(dc,pen)
  let scale = float64(GetDpiForWindow(window))/96
  if theme.hasRuntimeUiTheme and role in [some(UiRole.galleryDivider),some(UiRole.galleryWorkspaceDivider)]:
    let p=theme.uiPalette
    var rect=customDrawRect(draw)
    let fg=if GetFocus()==window or GetCapture()==window:UiColorToken.ring else:UiColorToken.border
    discard SetDCBrushColor(dc,colorRef(rgb24(p[UiColorToken.secondary])))
    discard FillRect(dc,addr rect,cast[HBRUSH](brush))
    discard SetDCPenColor(dc,colorRef(rgb24(p[fg])))
    let x=(rect.left+rect.right) div 2
    let y=(rect.top+rect.bottom) div 2
    for i in [-1'i32,0,1]:
      let dot=y+i*max(2'i32,int32(round(scale*4)))
      discard MoveToEx(dc,x-1,dot,nil)
      discard LineTo(dc,x+2,dot)
    return true
  # The trigger reuses the outline button surface: the upstream SelectTrigger is
  # a bordered control, not a filled action button.
  let toggle=role==some(UiRole.galleryToggle)
  let selected=toggle and SendMessageW(window,BM_GETCHECK,0,0)==1
  let variant = if toggle or role in [some(UiRole.selectTrigger), some(UiRole.popoverTrigger)]:
      UiVariant.outline
    else: standardVariant(window)
  let trigger = role in [some(UiRole.selectTrigger), some(UiRole.popoverTrigger)]
  let keyboard = GetFocus()==window and (SendMessageW(window,0x0129,0,0) and 1)==0
  let hot = (draw.uItemState and 0x40) != 0 or
    ((theme.isGallery or theme.isUnifiedTheme) and not theme.isPinePaper and
      variant==UiVariant.ghost and keyboard)
  let surface = surfaceRgb(theme,GetParent(window))
  let disabled = IsWindowEnabled(window)==0
  let pressed = (draw.uItemState and 1)!=0
  var colors = if toggle:
      toggleAppearance(theme, surface, selected, hot, disabled, pressed)
    else: buttonAppearance(theme, variant, surface, hot, disabled, pressed)
  if theme.isPinePaper and role == some(UiRole.selectTrigger) and not disabled:
    colors.border = if hot or pressed: theme.semanticStatus.borderStrong else: theme.palette.controlLine
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
  discard FillRect(dc,addr draw.rc,cast[HBRUSH](brush))
  let uiState = SendMessageW(window,0x0129,0,0)
  # The shared owned adornment paints outside the face, across parent clips.
  discard SetDCBrushColor(dc,colorRef(colors.fill))
  discard SetDCPenColor(dc,colorRef(colors.border))
  let radius = int32(round(2 * theme.standardControlRadius * scale))
  var left=draw.rc.left
  var right=draw.rc.right
  var joinedRight=false
  let parent=GetParent(window)
  if standardRole(parent)==some(UiRole.buttonGroup):
    var own:RECT
    if GetWindowRect(window,addr own)!=0:
      # Native sibling order can differ after a logical move. Compare actual
      # adjacent HWND rectangles, not GroupBox bounds (which may stretch).
      var sibling=GetWindow(parent,5) # GW_CHILD
      while sibling!=nil:
        if sibling!=window and standardRole(sibling)==some(UiRole.button):
          var other:RECT
          if GetWindowRect(sibling,addr other)!=0 and other.top==own.top and other.bottom==own.bottom:
            if other.right==own.left:left=draw.rc.left-radius
            if other.left==own.right:
              right=draw.rc.right+radius
              joinedRight=true
        sibling=GetWindow(sibling,2) # GW_HWNDNEXT
  # A ButtonGroup member extends its rounded face past the row edge so the
  # shared seam stays flat. Clipping the anti-aliased pass to this window keeps
  # exactly that geometry; the GDI fallback repeats the original join logic.
  discard IntersectClipRect(dc,draw.rc.left,draw.rc.top,draw.rc.right,draw.rc.bottom)
  if not aaRoundRect(dc,left,draw.rc.top,right,draw.rc.bottom,
      float32(radius)/2'f32,argb(colors.fill),argb(colors.border),1.0'f32):
    discard SetDCBrushColor(dc,colorRef(colors.fill))
    discard SetDCPenColor(dc,colorRef(colors.border))
    discard RoundRect(dc,left,draw.rc.top,right,draw.rc.bottom,radius,radius)
    if joinedRight:
      discard MoveToEx(dc,draw.rc.right-1,draw.rc.top,nil)
      discard LineTo(dc,draw.rc.right-1,draw.rc.bottom)
  elif variant==UiVariant.outline and not theme.isDarkTheme and not theme.modernGeometry and
      IsWindowEnabled(window)!=0 and not selected:
    # A 10% ink rule on the bottom edge: the very light desktop affordance an
    # outline button carries in light mode. Alpha composites over the face.
    let edge=float32(draw.rc.bottom)-1.5'f32
    discard aaPolyline(dc,[(float32(left)+1'f32,edge),
      (float32(right)-1'f32,edge)],argb(0'u32,26'u8),1.0'f32)
  let font = cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
  if font != nil: discard SelectObject(dc,font)
  discard SetBkMode(dc,1)
  discard SetTextColor(dc,colorRef(colors.text))
  var caption: array[1024,WCHAR]
  var count = GetWindowTextW(window,addr caption[0],int32(caption.len))
  if count>0 and caption[count-1] in 0xd800'u16..0xdbff'u16: dec count
  var bounds = RECT(left:draw.rc.left+int32(round((if trigger: 12 else: 4)*scale)),
    top:draw.rc.top,right:draw.rc.right-int32(round((if trigger: 30 else: 4)*scale)),
    bottom:draw.rc.bottom)
  # DT_LEFT is 0: only the trigger drops the centered bit, so its accepted
  # value reads as a form field instead of a centered action button.
  var flags = (if trigger: 0'u32 else: 1'u32) or 4 or 0x20 or 0x8000
  if (uiState and 2)!=0: flags = flags or 0x00100000
  let glyph = if theme.hasRuntimeUiTheme:
      if role==some(UiRole.galleryDisclosureTrigger):
        (if SendMessageW(window,BM_GETCHECK,0,0)==1:ButtonIcon.chevronDown else:ButtonIcon.chevronRight)
      else:windowGlyph(window)
    else:ButtonIcon.none
  if glyph != ButtonIcon.none:
    discard SetDCPenColor(dc,colorRef(colors.text))
    let iconSize = if theme.modernGeometry: NativeButtonIconSize else: GalleryButtonIconSize
    let side = int32(round(iconSize*scale))
    let gap = int32(round(GalleryButtonIconGap*scale))
    let middle = (bounds.top+bounds.bottom-side) div 2
    if standardSize(window).iconOnly:
      drawButtonIcon(dc,glyph,(draw.rc.left+draw.rc.right-side) div 2,middle,
        scale*iconSize/GalleryGlyphSize,colors.text)
      count=0
    else:
      var extent: SIZE
      discard GetTextExtentPoint32W(dc,addr caption[0],count,addr extent)
      let start = max(bounds.left,(bounds.left+bounds.right-side-gap-extent.cx) div 2)
      drawButtonIcon(dc,glyph,start,middle,scale*iconSize/GalleryGlyphSize,
        colors.text)
      bounds.left=start+side+gap
      flags=flags and not 1'u32
  if count>0: theme.drawCaption(dc,addr caption[0],count,bounds,flags,colorRef(colors.fill))
  if trigger:
    # Chevron on the trailing edge: the shared chevronDown glyph from the single
    # icon source, with the original hand-plotted stroke only as fallback.
    let side = int32(round(12*scale))
    let chevronX = draw.rc.right-int32(round(20*scale))
    let chevronY = (draw.rc.top+draw.rc.bottom-side) div 2
    if not aaDrawIcon(dc,ButtonIcon.chevronDown,chevronX,chevronY,
        scale*12/GalleryGlyphSize,colors.text):
      discard SetDCPenColor(dc,colorRef(colors.text))
      let midX = draw.rc.right-int32(round(14*scale))
      let midY = (draw.rc.top+draw.rc.bottom) div 2
      let half = int32(round(4*scale))
      discard MoveToEx(dc,midX-half,midY-int32(round(1.5*scale)),nil)
      discard LineTo(dc,midX,midY+int32(round(2.5*scale)))
      discard LineTo(dc,midX+half,midY-int32(round(1.5*scale)))
  if standardVariant(window)==UiVariant.link and (draw.uItemState and 0x40)!=0:
    # Link is a button visual variant, not an HTML anchor/navigation contract.
    discard SetDCPenColor(dc,colorRef(colors.text))
    let y = draw.rc.bottom-int32(round(8*scale))
    discard MoveToEx(dc,bounds.left,y,nil)
    discard LineTo(dc,bounds.right,y)
  true

const StarPoints=[(8,1),(10,6),(15,6),(11,9),(12,14),(8,11),(4,14),(5,9),(1,6),(6,6),(8,1)]

proc drawRatingMark(theme:NativeTheme,window:HWND,dc:HDC,rect:var RECT,mark:RatingMark):bool =
  let brush=GetStockObject(18)
  let pen=GetStockObject(19)
  let hollow=GetStockObject(5)
  if brush==nil or pen==nil or hollow==nil:return false
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
  discard FillRect(dc,addr rect,cast[HBRUSH](brush))
  discard SelectObject(dc,pen)
  let p=theme.uiPalette
  let enabled=IsWindowEnabled(window)!=0
  let starRgb=rgb24(p[if enabled:UiColorToken.primary else:UiColorToken.mutedForeground])
  let ink=colorRef(starRgb)
  discard SetDCPenColor(dc,ink)
  let filled=mark==RatingMark.filled
  discard SelectObject(dc,if filled:brush else:hollow)
  if filled:discard SetDCBrushColor(dc,ink)
  let scale=min(float64(GetDpiForWindow(window))/96*1.25,
    float64(min(rect.right-rect.left,rect.bottom-rect.top))/18)
  if scale<=0:return true
  let side=int32(round(16*scale))
  let x=(rect.left+rect.right-side) div 2
  let y=(rect.top+rect.bottom-side) div 2
  var stars:seq[(float32,float32)]
  for (px,py) in StarPoints:
    stars.add((float32(x)+float32(px)*float32(scale),
      float32(y)+float32(py)*float32(scale)))
  var points:array[StarPoints.len,POINT]
  for i,(px,py) in StarPoints:
    points[i]=POINT(x:x+int32(round(float64(px)*scale)),y:y+int32(round(float64(py)*scale)))
  # Anti-aliased star with a real filled interior; the GDI polygon remains the
  # fallback so an unmarked or hollow star keeps its exact previous outline.
  if not aaPolyline(dc,stars,argb(starRgb),max(1.0'f32,float32(1.2*scale)),
      closed=true,fill=filled):
    discard Polygon(dc,addr points[0],int32(points.len))
  let state=SendMessageW(window,0x0129,0,0)
  if enabled and GetFocus()==window and (state and 1)==0:
    var focus=RECT(left:rect.left+1,top:rect.top+1,right:rect.right-1,bottom:rect.bottom-1)
    let ring=rgb24(p[UiColorToken.ring])
    if not aaRoundRect(dc,focus.left,focus.top,focus.right,focus.bottom,
        2.5'f32,argb(0'u32,0'u8),argb(ring),1.0'f32,fill=false,stroke=true):
      discard SetDCPenColor(dc,colorRef(ring))
      discard SelectObject(dc,hollow)
      discard RoundRect(dc,focus.left,focus.top,focus.right,focus.bottom,5,5)
  true

proc drawStandardCheck(theme: NativeTheme, draw: ptr CustomDraw): bool =
  let window=draw.hdr.hwndFrom
  let role=standardRole(window)
  if not theme.hasRuntimeUiTheme or role.isNone or
      role.get notin {UiRole.checkbox,UiRole.switch,UiRole.radioGroupItem}:
    return false
  let dc=draw.hdc
  let saved=SaveDC(dc)
  if saved==0:return false
  defer:discard RestoreDC(dc,saved)
  if theme.hasRuntimeUiTheme and role.get==UiRole.radioGroupItem:
    let mark=standardRatingMark(window)
    if mark!=RatingMark.none:
      var rect=customDrawRect(draw)
      return drawRatingMark(theme,window,dc,rect,mark)
  let brush=GetStockObject(18)
  let pen=GetStockObject(19)
  if brush==nil or pen==nil:return false
  discard SelectObject(dc,brush)
  discard SelectObject(dc,pen)
  let scale=float64(GetDpiForWindow(window))/96
  let glyph=checkMetrics(role.get,standardSize(window))
  let nativeState=SendMessageW(window,BM_GETCHECK,0,0)
  let checked=nativeState==1
  let mixed=nativeState==2 and role.get==UiRole.checkbox
  let colors=checkAppearance(theme,role.get,surfaceRgb(theme,GetParent(window)),
    checked=checked or mixed,disabled=IsWindowEnabled(window)==0,invalid=standardInvalid(window))
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
  discard FillRect(dc,addr draw.rc,cast[HBRUSH](brush))
  let width=max(1'i32,int32(round(glyph.width*scale)))
  let height=max(1'i32,int32(round(glyph.height*scale)))
  let left=draw.rc.left
  let top=draw.rc.top+max(0'i32,(draw.rc.bottom-draw.rc.top-height) div 2)
  let uiState=SendMessageW(window,0x0129,0,0)
  var border=colors.border
  if GetFocus()==window and IsWindowEnabled(window)!=0 and (uiState and 1)==0 and
      not standardInvalid(window):
    border=rgb24(theme.uiPalette[UiColorToken.ring])
  let diameter=int32(round(2*glyph.radius*scale))
  aaRoundRectOr(dc,left,top,left+width,top+height,float32(diameter)/2'f32,
      colors.fill,border):
    discard RoundRect(dc,left,top,left+width,top+height,diameter,diameter)
  if role.get==UiRole.radioGroupItem:
    # Neutral radio: a real circle ring with an inner mark, never the tick.
    if checked:
      let dot=max(2'i32,int32(round(6*scale)))
      let x=left+(width-dot) div 2
      let y=top+(height-dot) div 2
      if not aaEllipse(dc,x,y,x+dot,y+dot,argb(colors.mark),argb(colors.mark),
          fill=true,stroke=false):
        discard SetDCBrushColor(dc,colorRef(colors.mark))
        discard SetDCPenColor(dc,colorRef(colors.mark))
        discard RoundRect(dc,x,y,x+dot,y+dot,dot,dot)
  elif role.get==UiRole.switch:
    let dot=max(1'i32,int32(round(glyph.thumb*scale)))
    let inset=max(1'i32,int32(round(scale)))
    let x=left+(if checked:width-dot-inset else:inset)
    let y=top+(height-dot) div 2
    if not aaEllipse(dc,x,y,x+dot,y+dot,argb(colors.mark),argb(colors.mark),
        fill=true,stroke=false):
      discard SetDCBrushColor(dc,colorRef(colors.mark))
      discard SetDCPenColor(dc,colorRef(colors.mark))
      discard RoundRect(dc,x,y,x+dot,y+dot,dot,dot)
  elif mixed:
    discard SetDCPenColor(dc,colorRef(colors.mark))
    let centerY=float32(top)+float32(height)*0.5'f32
    if not aaPolyline(dc,[(float32(left+width div 4),centerY),
        (float32(left+width*3 div 4),centerY)],argb(colors.mark),
        max(1.0'f32,float32(1.6*scale))):
      for offset in 0..<max(1,int(round(2*scale))):
        let y=top+height div 2+int32(offset)-1
        discard MoveToEx(dc,left+width div 4,y,nil)
        discard LineTo(dc,left+width*3 div 4,y)
  elif checked:
    # Local check stroke, no icon asset, allocation or replacement HWND. GDI+
    # rounds the stroke ends; the GDI passes below stay the exact fallback.
    discard SetDCPenColor(dc,colorRef(colors.mark))
    # Normalize to the rounded physical box, including at fractional DPI.
    let x = float32(left)
    let y = float32(top)
    let unit = float32(width) / 16'f32
    let tick=[(x+3.5'f32*unit, y+8'f32*unit),
      (x+6.5'f32*unit,y+11'f32*unit), (x+12.5'f32*unit,y+5'f32*unit)]
    if not aaPolyline(dc,tick,argb(colors.mark),
        max(1.2'f32,float32(1.6*scale))):
      for offset in 0..<max(1,int(round(2*scale))):
        discard MoveToEx(dc,left+int32(round(3*scale)),top+int32(round(8*scale))+int32(offset),nil)
        discard LineTo(dc,left+int32(round(6*scale)),top+int32(round(11*scale))+int32(offset))
        discard LineTo(dc,left+int32(round(12*scale)),top+int32(round(5*scale))+int32(offset))
  let font=cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
  if font!=nil:discard SelectObject(dc,font)
  discard SetBkMode(dc,1)
  discard SetTextColor(dc,colorRef(colors.text))
  var caption:array[1024,WCHAR]
  var count=GetWindowTextW(window,addr caption[0],int32(caption.len))
  if count>0 and caption[count-1] in 0xd800'u16..0xdbff'u16:dec count
  var bounds=RECT(left:left+width+int32(round(8*scale)),top:draw.rc.top,
    right:draw.rc.right,bottom:draw.rc.bottom)
  # Literal labels, not application-defined accelerators. Full caption stays
  # on the stock BUTTON for its native accessible name and TogglePattern.
  theme.drawCaption(dc,addr caption[0],count,bounds,4 or 0x20 or 0x800 or 0x8000,
    colorRef(surfaceColor(theme,GetParent(window))))
  true

proc alertOwner(window: HWND): HWND =
  var current = GetParent(window)
  for depth in 0..64:
    if current == nil: break
    if standardRole(current) == some(UiRole.alert): return current
    current = GetParent(current)

proc alertInk(theme: NativeTheme, window: HWND): uint32 =
  let p = palette(theme)
  let parent = alertOwner(window)
  if parent != nil and standardVariant(parent) == UiVariant.destructive:
    if standardRole(window) == some(UiRole.alertDescription):
      let color = theme.uiPalette[UiColorToken.destructive]
      return rgb24(composite(srgb(color.r,color.g,color.b,0.9),surfaceRgb(theme,parent)))
    return p.danger
  if standardRole(window) == some(UiRole.alertDescription): p.muted else: p.ink

proc drawStandardAlert(theme: NativeTheme, window: HWND, dc: HDC): bool =
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc,saved)
  let brush=GetStockObject(18);let pen=GetStockObject(19)
  if brush==nil or pen==nil:return false
  var bounds:RECT
  if GetClientRect(window,addr bounds)==0:return false
  discard SelectObject(dc,brush);discard SelectObject(dc,pen)
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
  discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
  let p=palette(theme)
  let diameter=int32(round(16*float64(GetDpiForWindow(window))/96))
  aaRoundRectOr(dc,0,0,bounds.right,bounds.bottom,float32(diameter)/2'f32,
      p.surface,p.line):
    discard RoundRect(dc,0,0,bounds.right,bounds.bottom,diameter,diameter)
  true

proc drawStandardCard(theme: NativeTheme, window: HWND): bool =
  if not theme.hasRuntimeUiTheme or standardRole(window) notin [some(UiRole.card),some(UiRole.galleryGroupBox)]: return false
  var paint: PaintStruct
  let dc = BeginPaint(window,addr paint)
  if dc == nil: return false
  defer: discard EndPaint(window,addr paint)
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc,saved)
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  if brush == nil or pen == nil: return false
  discard SelectObject(dc,brush)
  discard SelectObject(dc,pen)
  var rect: RECT
  if GetClientRect(window,addr rect)==0: return false
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
  discard FillRect(dc,addr rect,cast[HBRUSH](brush))
  let p = palette(theme)
  let diameter = int32(round(28*float64(GetDpiForWindow(window))/96))
  aaRoundRectOr(dc,0,0,rect.right,rect.bottom,float32(diameter)/2'f32,
      p.surface,p.line):
    discard RoundRect(dc,0,0,rect.right,rect.bottom,diameter,diameter)
  # Paint a full-bleed footer on the Card itself. Its real child controls stay
  # safely inset from the rounded outline; no new HWND/region/GDI owner needed.
  var child=GetWindow(window,5) # GW_CHILD
  for index in 0..<1024:
    if child==nil: break
    if standardRole(child)==some(UiRole.cardFooter):
      var bounds:RECT
      if GetWindowRect(child,addr bounds)!=0:
        var point=POINT(x:bounds.left,y:bounds.top)
        if ScreenToClient(window,addr point)!=0:
          let top=max(1'i32,point.y-int32(round(16*float64(GetDpiForWindow(window))/96)))
          discard IntersectClipRect(dc,0,top,rect.right,rect.bottom)
          aaFillRoundRect(dc,0,0,rect.right,rect.bottom,float32(diameter)/2'f32,
              footerColor(theme)):
            discard RoundRect(dc,0,0,rect.right,rect.bottom,diameter,diameter)
          if not aaPolyline(dc,[(1'f32,float32(top)+0.5'f32),
              (float32(rect.right)-1'f32,float32(top)+0.5'f32)],
              argb(p.line),1.0'f32):
            discard MoveToEx(dc,1,top,nil)
            discard LineTo(dc,rect.right-1,top)
      break
    child=GetWindow(child,2) # GW_HWNDNEXT
  true

proc setButtonPresentation*(window: HWND, icon: ButtonIcon, leading: bool): BOOL =
  if icon == ButtonIcon.none and not leading:
    discard RemovePropW(window, unsafeAddr ButtonPresentationName[0])
    return 1
  SetPropW(window, unsafeAddr ButtonPresentationName[0],
    cast[HANDLE](ord(icon) or (ord(leading) shl 8)))

proc drawButtonIcon(dc: HDC, icon: ButtonIcon, left, top: int32, scale: float64,
    rgb: uint32) =
  ## One 16x16 glyph from the single platform-neutral geometry source. GDI+
  ## supplies the anti-aliased round-capped stroke; the GDI primitives below
  ## are the exact fallback when the system has no GDI+, so no icon is ever
  ## missing and no second hand-written glyph table exists.
  if icon == ButtonIcon.none or scale <= 0.0: return
  if aaDrawIcon(dc, icon, left, top, scale, rgb): return
  let saved = SaveDC(dc)
  if saved == 0: return
  defer: discard RestoreDC(dc, saved)
  let s = float32(scale)
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  let hollow = GetStockObject(5)
  if brush == nil or pen == nil or hollow == nil: return
  discard SelectObject(dc, pen)
  discard SetDCPenColor(dc, colorRef(rgb))
  proc stroke(points: openArray[IconPoint], closed, filled: bool) =
    if points.len < 2: return
    var vertices = newSeq[POINT](points.len)
    for index, point in points:
      vertices[index] = POINT(x: left + int32(round(point.x*s)),
        y: top + int32(round(point.y*s)))
    if filled and closed and points.len >= 3:
      discard SelectObject(dc, brush)
      discard SetDCBrushColor(dc, colorRef(rgb))
      discard Polygon(dc, addr vertices[0], int32(vertices.len))
      discard SelectObject(dc, pen)
      return
    discard SelectObject(dc, hollow)
    discard MoveToEx(dc, vertices[0].x, vertices[0].y, nil)
    for index in 1 ..< vertices.len:
      discard LineTo(dc, vertices[index].x, vertices[index].y)
    if closed: discard LineTo(dc, vertices[0].x, vertices[0].y)
    discard SelectObject(dc, pen)
  for primitive in iconPrimitives(icon):
    case primitive.kind
    of ipPolyline:
      stroke(primitive.points, false, false)
    of ipPolygon:
      stroke(primitive.points, true, primitive.filled)
    of ipCircle:
      if primitive.r <= 0'f32: continue
      let cx = left + int32(round(primitive.cx*s))
      let cy = top + int32(round(primitive.cy*s))
      let radius = max(1'i32, int32(round(primitive.r*s)))
      if primitive.filled:
        discard SelectObject(dc, brush)
        discard SetDCBrushColor(dc, colorRef(rgb))
      else:
        discard SelectObject(dc, hollow)
      discard Ellipse(dc, cx-radius, cy-radius, cx+radius+1, cy+radius+1)
      discard SelectObject(dc, pen)
    of ipRect:
      if primitive.w <= 0'f32 or primitive.h <= 0'f32: continue
      let x = left + int32(round(primitive.x*s))
      let y = top + int32(round(primitive.y*s))
      let width = int32(round(primitive.w*s))
      let height = int32(round(primitive.h*s))
      if width <= 0 or height <= 0: continue
      if primitive.filled:
        discard SelectObject(dc, brush)
        discard SetDCBrushColor(dc, colorRef(rgb))
      else:
        discard SelectObject(dc, hollow)
      let diameter = int32(round(2*max(0'f32, primitive.rx)*s))
      discard RoundRect(dc, x, y, x+width, y+height, diameter, diameter)
      discard SelectObject(dc, pen)

type BitmapHeader {.importc:"BITMAPINFOHEADER",header:"<windows.h>",bycopy.} = object
  biSize*: DWORD
  biWidth*, biHeight*: int32
  biPlanes*, biBitCount*: uint16
  biCompression*, biSizeImage*: DWORD
type BitmapInfo {.importc:"BITMAPINFO",header:"<windows.h>",bycopy.} = object
  bmiHeader*: BitmapHeader

proc StretchDIBits(dc:HDC,x,y,w,h,sx,sy,sw,sh:int32,bits:pointer,
    info:ptr BitmapInfo,usage:UINT,rop:DWORD): int32
    {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc BeginPath(dc:HDC):BOOL {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc EndPath(dc:HDC):BOOL {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc AbortPath(dc:HDC):BOOL {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc SelectClipPath(dc:HDC,mode:int32):BOOL {.stdcall,dynlib:"gdi32.dll",importc,raises:[].}

proc drawGalleryDisplay(theme: NativeTheme, window: HWND, dc: HDC, role: UiRole)

type GalleryMediaFault* {.pure.} = enum none, clip, blend

when defined(leafProtocolProbes):
  var galleryFaultWindow {.threadvar.}: HWND
  var galleryFaultOperation {.threadvar.}: string
  var galleryFaultMedia {.threadvar.}: GalleryMediaFault

  proc setGalleryPaintFaultForTest*(window:HWND,operation="",media=GalleryMediaFault.none) =
    galleryFaultWindow=window
    galleryFaultOperation=operation
    galleryFaultMedia=media

proc galleryPaintFault(window:HWND,operation:string):bool =
  when defined(leafProtocolProbes):
    window==galleryFaultWindow and operation==galleryFaultOperation
  else:false

proc galleryMediaFault(window:HWND,requested:GalleryMediaFault):GalleryMediaFault =
  when defined(leafProtocolProbes):
    if window==galleryFaultWindow and galleryFaultMedia!=GalleryMediaFault.none:
      return galleryFaultMedia
  requested

proc ValidateRect(window:HWND,rect:ptr RECT):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}

template withGalleryPaintDc(window,message,wp,dc,body:untyped) =
  block:
    let ownedPaint=message==0x000f
    var paint:PaintStruct
    let dc=if not ownedPaint:cast[HDC](wp)
      elif galleryPaintFault(window,"BeginPaint"):nil
      else:BeginPaint(window,addr paint)
    if dc==nil:
      if ownedPaint:
        # No successful BeginPaint to pair with EndPaint. Acknowledge the
        # broken update once; do not let USER32 continually request this paint.
        galleryPaintCleanup(
          requireGalleryPaint(ValidateRect(window,nil)!=0,"ValidateRect"),
          requireGalleryPaint(false,"BeginPaint"))
      else:
        requireGalleryPaint(false,"WM_PRINTCLIENT DC")
    galleryPaintCleanup(
      block:
        if ownedPaint:
          let ended=EndPaint(window,addr paint)!=0
          if not ended or galleryPaintFault(window,"EndPaint"):
            galleryPaintCleanup(
              requireGalleryPaint(ValidateRect(window,nil)!=0,"ValidateRect"),
              requireGalleryPaint(false,"EndPaint")),
      body)

template withGallerySavedDc(window,dc:untyped,scope:static string,body:untyped) =
  block:
    const save="SaveDC (" & scope & ")"
    const restore="RestoreDC (" & scope & ")"
    let saved=if galleryPaintFault(window,save):0'i32 else:SaveDC(dc)
    requireGalleryPaint(saved!=0,save)
    galleryPaintCleanup(
      requireGalleryPaint(not galleryPaintFault(window,restore) and RestoreDC(dc,saved)!=0,restore),
      body)

proc galleryPaintBounds(window:HWND):RECT =
  requireGalleryPaint(GetClientRect(window,addr result)!=0,"GetClientRect")

proc fillGallerySurface(theme:NativeTheme,window:HWND,dc:HDC,bounds:var RECT,brush:HGDIOBJ) =
  requireGalleryPaint(brush!=nil,"DC brush")
  requireGalleryPaint(SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))!=0xffffffff'u32,
    "SetDCBrushColor")
  requireGalleryPaint(FillRect(dc,addr bounds,cast[HBRUSH](brush))!=0,"FillRect")

proc galleryMediaMessage*(theme:NativeTheme,window:HWND,message:UINT,wp:WPARAM,
    props:StandardUiProps,pixels=none(GalleryImagePixels),fault=GalleryMediaFault.none):bool =
  if not theme.hasRuntimeUiTheme or highContrastActive() or message notin [0x000f'u32,0x0318'u32] or
      (props.role!=UiRole.galleryImage and props.bitmap.isNone and props.imageSource.isNone):
    return false
  withGalleryPaintDc(window,message,wp,dc):
    var bounds=galleryPaintBounds(window)
    if bounds.right<=0 or bounds.bottom<=0:return true
    withGallerySavedDc(window,dc,"media"):
      let avatar=props.role==UiRole.galleryAvatar
      fillGallerySurface(theme,window,dc,bounds,GetStockObject(18))
      if pixels.isSome or props.bitmap.isSome:
        let mediaFault=galleryMediaFault(window,fault)
        var rendered=false
        withGallerySavedDc(window,dc,"clip"):
          var ready=IntersectClipRect(dc,0,0,bounds.right,bounds.bottom)>1
          if avatar and ready:
            if BeginPath(dc)!=0:
              ready=Ellipse(dc,0,0,bounds.right,bounds.bottom)!=0 and EndPath(dc)!=0 and SelectClipPath(dc,1)!=0
              if not ready:discard AbortPath(dc)
            else:ready=false
          if ready and mediaFault!=GalleryMediaFault.clip:
            if pixels.isSome:
              let bm=pixels.get
              let pos=if props.imageFit==ImageFit.cover:(0,0,int(bounds.right),int(bounds.bottom))
                else:imagePlacement(bm.width,bm.height,int(bounds.right),int(bounds.bottom),ImageFit.contain)
              rendered=blendGalleryMedia(dc,int32(pos[0]),int32(pos[1]),int32(pos[2]),int32(pos[3]),
                bm,mediaFault==GalleryMediaFault.blend)
            else:
              let bm=props.bitmap.get
              let pos=imagePlacement(bm.width,bm.height,int(bounds.right),int(bounds.bottom),props.imageFit)
              var info:BitmapInfo
              info.bmiHeader.biSize=DWORD(sizeof(BitmapHeader))
              info.bmiHeader.biWidth=int32(bm.width)
              info.bmiHeader.biHeight= -int32(bm.height)
              info.bmiHeader.biPlanes=1
              info.bmiHeader.biBitCount=32
              if pos.width>0 and pos.height>0 and mediaFault!=GalleryMediaFault.blend:
                let count=StretchDIBits(dc,int32(pos.x),int32(pos.y),int32(pos.width),int32(pos.height),0,0,
                  int32(bm.width),int32(bm.height),unsafeAddr bm.pixels[0],addr info,0,0x00cc0020'u32)
                rendered=count!=0 and count!= -1
        # If restoring the clip failed, the exception skips fallback and
        # the independent media save and EndPaint still get one cleanup attempt.
        if rendered:return true
      if avatar:
        drawGalleryDisplay(theme,window,dc,UiRole.galleryAvatar)
      else:
        let font=cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
        if font!=nil:discard SelectObject(dc,font)
        discard SetBkMode(dc,1)
        discard SetTextColor(dc,colorRef(theme.palette.muted))
        var caption:array[256,WCHAR]
        var count=GetWindowTextW(window,addr caption[0],int32(caption.len))
        if count>0 and caption[count-1] in 0xd800'u16..0xdbff'u16:dec count
        if count>0:
          let flags=1'u32 or 4 or 0x20 or 0x800 or 0x8000
          if props.imageSource.isSome or props.bitmap.isSome:
            let failed=newWideCString($cast[WideCString](addr caption[0]) & " · 图片不可用")
            theme.drawCaption(dc,cast[WidePtr](unsafeAddr failed[0]),int32(failed.len),
              bounds,flags,colorRef(surfaceColor(theme,GetParent(window))))
          else:
            theme.drawCaption(dc,addr caption[0],count,bounds,flags,
              colorRef(surfaceColor(theme,GetParent(window))))
  true

proc drawGalleryDisplay(theme: NativeTheme, window: HWND, dc: HDC, role: UiRole) =
  var bounds=galleryPaintBounds(window)
  if bounds.right<=0 or bounds.bottom<=0:return
  withGallerySavedDc(window,dc,"avatar/icon fallback"):
    let brush=GetStockObject(18)
    let pen=GetStockObject(19)
    requireGalleryPaint(brush!=nil and pen!=nil,"avatar/icon fallback brush and pen")
    requireGalleryPaint(SelectObject(dc,brush)!=nil,"avatar/icon fallback SelectObject brush")
    requireGalleryPaint(SelectObject(dc,pen)!=nil,"avatar/icon fallback SelectObject pen")
    let p=theme.uiPalette
    fillGallerySurface(theme,window,dc,bounds,brush)
    if role==UiRole.galleryAvatar:
      discard SetDCBrushColor(dc,colorRef(rgb24(p[UiColorToken.accent])))
      discard SetDCPenColor(dc,colorRef(rgb24(p[UiColorToken.border])))
      discard RoundRect(dc,0,0,bounds.right,bounds.bottom,bounds.right,bounds.bottom)
    let ink=colorRef(rgb24(p[UiColorToken.accentForeground]))
    let glyph=windowGlyph(window)
    if glyph!=ButtonIcon.none:
      let scale=min(float64(GetDpiForWindow(window))/96,
        float64(min(bounds.right,bounds.bottom))/GalleryGlyphSize)
      let side=int32(round(GalleryGlyphSize*scale))
      discard SetDCPenColor(dc,ink)
      drawButtonIcon(dc,glyph,(bounds.right-side) div 2,(bounds.bottom-side) div 2,scale,
        rgb24(p[UiColorToken.accentForeground]))
    elif role==UiRole.galleryAvatar:
      let font=cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
      if font!=nil:discard SelectObject(dc,font)
      discard SetBkMode(dc,1)
      discard SetTextColor(dc,ink)
      let count = GetWindowTextLengthW(window)
      if count <= 0 or count > MaxStringBytes: return
      let caption = newWideCString(int(count) + 1)
      if GetWindowTextW(window,cast[WidePtr](unsafeAddr caption[0]),count+1) <= 0: return
      let initials = newWideCString(avatarInitials($caption))
      discard DrawTextW(dc,cast[WidePtr](unsafeAddr initials[0]),-1,addr bounds, 1 or 4 or 0x20 or 0x800)

proc drawButton(theme: NativeTheme, draw: ptr CustomDraw): bool =
  if draw.dwDrawStage != 1: return false # CDDS_PREPAINT
  if drawStandardButton(theme, draw): return true
  if drawStandardCheck(theme, draw): return true
  let window = draw.hdr.hwndFrom
  if not classIs(window, "Button"): return false
  if (GetWindowLongW(window, GWL_STYLE) and 0xf) == int32(BS_AUTOCHECKBOX):
    return drawToggle(theme, draw)
  if (GetWindowLongW(window, GWL_STYLE) and 0xf) notin [0'i32, 1'i32]: return false
  let dc = draw.hdc
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc, saved)
  let brush = GetStockObject(18) # DC_BRUSH, borrowed
  let pen = GetStockObject(19) # DC_PEN, borrowed
  if brush == nil or pen == nil: return false
  discard SelectObject(dc, brush)
  discard SelectObject(dc, pen)
  let outside = outerSurface(theme,window)
  let hot = (draw.uItemState and 0x40) != 0
  let pressed = (draw.uItemState and 1) != 0
  let disabled = IsWindowEnabled(window) == 0
  let ghost = semanticVariant(window) == variantGhost
  let colors = if ghost:
      ghostButtonColors(theme, outside, hot=hot, pressed=pressed, disabled=disabled)
    else:
      buttonColors(theme, primary=primaryButton(window), hot=hot, pressed=pressed, disabled=disabled)
  # A full-size ghost covers the selected container, including its corners.
  # A nested action, by contrast, sits entirely on the selected face.
  var backdrop = outside
  let parent = GetParent(window)
  if ghost and theme.roundedSelection(parent):
    var panel: RECT
    if GetClientRect(parent, addr panel) != 0 and
        panel.right == draw.rc.right and panel.bottom == draw.rc.bottom:
      backdrop = outerSurface(theme, parent)
  discard SetDCBrushColor(dc, colorRef(backdrop))
  if FillRect(dc, addr draw.rc, cast[HBRUSH](brush)) == 0: return false
  discard SetDCBrushColor(dc, colorRef(colors.fill))
  discard SetDCPenColor(dc, colorRef(colors.border))
  let scale = float64(GetDpiForWindow(window)) / 96.0
  let radiusDip = if theme.buttonPresentation: theme.standardControlRadius
    else: NativeButtonRadius
  let diameter = max(2'i32, int32(round(2 * radiusDip * scale)))
  let radius = if theme.modernGeometry: radiusDip * scale else: radiusDip
  # Anti-aliased face; the GDI round rectangle stays the exact fallback and is
  # still the only path when the system GDI+ library is missing.
  if not aaRoundRect(dc, draw.rc.left, draw.rc.top, draw.rc.right, draw.rc.bottom,
      float32(radius), argb(colors.fill), argb(colors.border), 1.0'f32) and
      RoundRect(dc, draw.rc.left, draw.rc.top, draw.rc.right, draw.rc.bottom,
      diameter, diameter) == 0: return false
  let uiState = SendMessageW(window, 0x0129, 0, 0) # WM_QUERYUISTATE
  if (draw.uItemState and 0x10) != 0 and (uiState and 1) == 0 and
      not (theme.modernGeometry and disabled):
    let inset = max(2'i32, int32(round((if theme.modernGeometry: 2 else: 3) * scale)))
    discard SelectObject(dc, GetStockObject(5)) # NULL_BRUSH
    let focus = if theme.modernGeometry and not primaryButton(window): theme.palette.accent else: colors.text
    discard SetDCPenColor(dc, colorRef(focus))
    if not aaRoundRect(dc, draw.rc.left+inset, draw.rc.top+inset,
        draw.rc.right-inset, draw.rc.bottom-inset,
        float32(if theme.modernGeometry: radius - float64(inset) else: radius),
        argb(0'u32, 0'u8), argb(focus), (if theme.modernGeometry: float32(2 * scale) else: 1.0'f32), fill = false,
        stroke = true):
      discard RoundRect(dc, draw.rc.left+inset, draw.rc.top+inset,
        draw.rc.right-inset, draw.rc.bottom-inset, diameter, diameter)
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font != nil: discard SelectObject(dc, font)
  discard SetBkMode(dc, 1) # TRANSPARENT
  discard SetTextColor(dc, colorRef(colors.text))
  # Bounded display buffer; the full caption remains on the native HWND for
  # accessibility. Avoid splitting a UTF-16 surrogate at the display boundary.
  var caption: array[1024, WCHAR]
  var count = GetWindowTextW(window, addr caption[0], int32(caption.len))
  if count > 0 and caption[count-1] in 0xd800'u16..0xdbff'u16: dec count
  var bounds = draw.rc
  var flags = 4'u32 or 0x20 or 0x8000 # vcenter/singleline/ellipsis
  let presentation = cast[uint](GetPropW(window, unsafeAddr ButtonPresentationName[0]))
  let leading = if theme.buttonPresentation: (presentation and 0x100) != 0
    else: semanticVariant(window) == variantGhost
  let icon = if theme.buttonPresentation: ButtonIcon(presentation and 0xff) else: ButtonIcon.none
  let compactIcon = icon != ButtonIcon.none and not leading
  let inset = max((if compactIcon: 2'i32 else: 4'i32),
    int32(round((if compactIcon: NativeButtonInset / 2 else: NativeButtonInset) * scale)))
  bounds.left += inset; bounds.right -= inset
  let iconSize = NativeButtonIconSize
  let iconGap = if theme.modernGeometry: GalleryButtonIconGap
    elif compactIcon: NativeButtonIconGap / 2 else: NativeButtonIconGap
  let iconSide = int32(round(iconSize * scale))
  let iconSlot = int32(round((iconSize + iconGap) * scale))
  var showIcon = icon != ButtonIcon.none and bounds.right - bounds.left > iconSlot
  if showIcon and (not leading or theme.modernGeometry):
    var extent: SIZE
    if GetTextExtentPoint32W(dc, addr caption[0], count, addr extent) != 0:
      let spare = bounds.right - bounds.left - extent.cx - iconSlot
      # Prefer the full command over its decorative glyph at fractional DPI.
      if theme.modernGeometry and spare < 0: showIcon = false
      elif not leading: bounds.left += max(0'i32, spare div 2)
  if showIcon:
    discard SelectObject(dc, pen)
    discard SetDCPenColor(dc, colorRef(colors.text))
    drawButtonIcon(dc, icon, bounds.left, (bounds.top + bounds.bottom - iconSide) div 2,
      scale * iconSize / GalleryGlyphSize, colors.text)
    bounds.left += iconSlot
  elif not leading:
    flags = flags or 1 # center a text-only button
  if theme.buttonPresentation: flags = flags or 0x800 # DT_NOPREFIX: button labels are literal
  elif (uiState and 2) != 0: flags = flags or 0x00100000 # hide accelerators
  theme.drawCaption(dc, addr caption[0], count, bounds, flags, colorRef(colors.fill))
  true

proc editLineHeight(window: HWND): int32 =
  let dc = GetDC(window)
  if dc == nil: return 0
  defer: discard ReleaseDC(window, dc)
  let saved = SaveDC(dc)
  if saved == 0: return 0
  defer: discard RestoreDC(dc, saved)
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font != nil: discard SelectObject(dc, font)
  var metric: TEXTMETRICW
  if GetTextMetricsW(dc, addr metric) != 0: result = metric.tmHeight

proc drawInputGroupSurface(theme:NativeTheme,window:HWND,dc:HDC):bool =
  let group=inputGroupOf(window)
  if group==nil:return false
  var whole,own:RECT
  if GetWindowRect(group,addr whole)==0 or GetWindowRect(window,addr own)==0:return false
  let saved=SaveDC(dc)
  if saved==0:return false
  defer:discard RestoreDC(dc,saved)
  let brush=GetStockObject(18);let pen=GetStockObject(19)
  if brush==nil or pen==nil:return false
  discard SelectObject(dc,brush);discard SelectObject(dc,pen)
  var bounds=RECT(right:own.right-own.left,bottom:own.bottom-own.top)
  discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(group))))
  discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
  let fill=surfaceColor(theme,group)
  let base=srgb(float64((fill shr 16) and 255)/255,float64((fill shr 8) and 255)/255,float64(fill and 255)/255)
  let palette=theme.uiPalette
  let editor=inputGroupEditor(group)
  let border=if standardInvalid(editor):rgb24(palette[UiColorToken.destructive])
    elif GetFocus()==editor:rgb24(palette[UiColorToken.ring])
    else:rgb24(composite(palette[UiColorToken.input],base))
  let diameter=int32(round(2*theme.standardControlRadius*float64(GetDpiForWindow(group))/96))
  if aaRoundRect(dc,whole.left-own.left,whole.top-own.top,whole.right-own.left,
      whole.bottom-own.top,float32(diameter)/2'f32,argb(fill),argb(border),
      1.0'f32):
    return true
  discard SetDCBrushColor(dc,colorRef(fill));discard SetDCPenColor(dc,colorRef(border))
  RoundRect(dc,whole.left-own.left,whole.top-own.top,whole.right-own.left,whole.bottom-own.top,diameter,diameter)!=0

proc plainEditFill(theme: NativeTheme, window: HWND): uint32 =
  if standardRole(window).isSome: return editBackground(theme,window)
  if IsWindowEnabled(window) == 0: return palette(theme).panel
  styledRgb(window,unsafeAddr FillName[0]).get(editBackground(theme,window))

type EditScrollBarInfo {.bycopy.} = object
  size: DWORD
  bounds: RECT
  lineButton, thumbTop, thumbBottom, reserved: int32
  state: array[6, DWORD]

proc GetScrollBarInfo(window: HWND, id: int32, info: ptr EditScrollBarInfo): BOOL {.
  stdcall, dynlib:"user32.dll", importc, raises:[].}

proc editScrollBarNeeded(window: HWND): bool =
  var info = SCROLLINFO(cbSize: UINT(sizeof(SCROLLINFO)), fMask: SIF_RANGE or SIF_PAGE or SIF_POS)
  if GetScrollInfo(window, SB_VERT, addr info) == 0: return true
  # The stock EDIT reserves the gutter even when the page covers the range.
  let maxPosition = int64(info.nMax) - max(0'i64, int64(info.nPage) - 1)
  info.nMax < info.nMin or maxPosition > int64(info.nMin) or info.nPos != info.nMin

proc drawEditFrame(theme: NativeTheme, window: HWND, nativeScrollBar = false): bool =
  # Keep the rounded frame out of the native client paint and scrollbar.
  var outer, client: RECT
  var origin: POINT
  if GetWindowRect(window, addr outer) == 0 or
      GetClientRect(window, addr client) == 0 or
      ClientToScreen(window, addr origin) == 0: return false
  let dc = GetWindowDC(window)
  if dc == nil: return false
  defer: discard ReleaseDC(window, dc)
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc, saved)
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  if brush == nil or pen == nil: return false
  let x = origin.x - outer.left
  let y = origin.y - outer.top
  discard ExcludeClipRect(dc, x, y, x+client.right, y+client.bottom)
  if nativeScrollBar:
    var bar = EditScrollBarInfo(size: DWORD(sizeof(EditScrollBarInfo)))
    if GetScrollBarInfo(window, -5, addr bar) == 0: return false # OBJID_VSCROLL
    if (bar.state[0] and 0x18000) == 0: # invisible/offscreen
      discard ExcludeClipRect(dc, bar.bounds.left-outer.left, bar.bounds.top-outer.top,
        bar.bounds.right-outer.left, bar.bounds.bottom-outer.top)
  if inputGroupOf(window)!=nil:return drawInputGroupSurface(theme,window,dc)
  discard SelectObject(dc, brush)
  discard SelectObject(dc, pen)
  let p = palette(theme)
  var bounds = RECT(right: outer.right-outer.left, bottom: outer.bottom-outer.top)
  discard SetDCBrushColor(dc, colorRef(outerSurface(theme,window)))
  if FillRect(dc, addr bounds, cast[HBRUSH](brush)) == 0: return false
  let fill = plainEditFill(theme,window)
  discard SetDCBrushColor(dc, colorRef(fill))
  let standard = standardRole(window).isSome
  let standardBorder = if standard:
      (if standardInvalid(window): p.danger
       elif GetFocus()==window: rgb24(theme.uiPalette[UiColorToken.ring])
       else:
         let rgb=editBackground(theme,window)
         let base=srgb(float64((rgb shr 16) and 255)/255,float64((rgb shr 8) and 255)/255,float64(rgb and 255)/255)
         rgb24(composite(theme.uiPalette[UiColorToken.input],base)))
    else: 0'u32
  let border = if theme.modernGeometry and IsWindowEnabled(window) == 0: p.line
    elif standard: standardBorder
    elif semanticVariant(window) == variantDanger: p.danger
    elif GetFocus() == window and theme.isShadcn: rgb24(theme.uiPalette[UiColorToken.ring])
    elif GetFocus() == window: p.accent
    elif semanticVariant(window) in {variantPrimary, variantGhost}: fill
    else: p.controlLine
  discard SetDCPenColor(dc, colorRef(border))
  let radius = if standard or theme.modernGeometry: theme.standardControlRadius else: NativeButtonRadius
  let scale = float64(GetDpiForWindow(window))/96
  let diameter = max(2'i32, int32(round(2*radius*scale)))
  let stroke = if theme.isPinePaper and GetFocus() == window and not standard:
      float32(2 * scale) else: 1.0'f32
  # Anti-aliased frame. GDI+ inherits the device context clip, so the earlier
  # ExcludeClipRect still keeps the real EDIT client untouched; the GDI round
  # rectangle below stays the exact fallback.
  if aaRoundRect(dc, 0, 0, bounds.right, bounds.bottom,
      float32(if theme.modernGeometry: radius * scale else: radius),
      argb(fill), argb(border), stroke):
    return true
  RoundRect(dc, 0, 0, bounds.right, bounds.bottom, diameter, diameter) != 0

proc drawEditText(theme: NativeTheme, window: HWND, dc: HDC): int =
  let saved = SaveDC(dc)
  if saved == 0: return
  defer: discard RestoreDC(dc, saved)
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font == nil or SelectObject(dc, font) == nil: return
  let enabled = IsWindowEnabled(window) != 0
  let ink = if enabled: styledRgb(window, unsafeAddr InkName[0]).get(theme.palette.ink)
    else: theme.palette.muted
  discard SetTextColor(dc, colorRef(ink))
  result = int(paintEdit(captionPainter, window, dc, colorRef(plainEditFill(theme, window))))
  when defined(leafProtocolProbes): editDirectWriteLinesForTest = max(0, result)

proc drawIdleEditCue(theme: NativeTheme, window: HWND, dc: HDC) =
  # Keep the full placeholder on EDIT, along with its native accessibility.
  # Our backend sets EM_SETCUEBANNER with show-when-focused=false.
  var cue: array[1024, WCHAR]
  if SendMessageW(window, 0x1502, cast[WPARAM](addr cue[0]), cue.len) == 0: return
  var count = 0
  while count < cue.len-1 and cue[count] != 0: inc count
  if count > 0 and cue[count-1] in 0xd800'u16..0xdbff'u16: dec count
  if count == 0: return
  let saved = SaveDC(dc)
  if saved == 0: return
  defer: discard RestoreDC(dc, saved)
  let brush = GetStockObject(18)
  if brush == nil: return
  var bounds: RECT
  if GetClientRect(window, addr bounds) == 0: return
  let p = palette(theme)
  discard SetDCBrushColor(dc, colorRef(plainEditFill(theme,window)))
  if FillRect(dc, addr bounds, cast[HBRUSH](brush)) == 0: return
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font != nil: discard SelectObject(dc, font)
  discard SetTextColor(dc, colorRef(p.muted))
  discard SetBkMode(dc, 1)
  theme.drawCaption(dc, addr cue[0], int32(count), bounds, 4 or 0x20 or 0x800 or 0x8000,
    colorRef(plainEditFill(theme,window)))

{.push stdcall, dynlib:"user32.dll", importc, raises:[].}
proc GetUpdateRect(window: HWND, rect: ptr RECT, erase: BOOL): BOOL
proc GetCaretPos(position: ptr POINT): BOOL
proc HideCaret(window: HWND): BOOL
proc ShowCaret(window: HWND): BOOL
{.pop.}

type EditPaintRefresh* = object
  active*: bool
  changesRange, hadScrollBar: bool
  line, firstVisible, lineCount: LRESULT
  caretY: int32

proc unwrappedCaretLine(window: HWND, lineCount: LRESULT): LRESULT =
  var first, last: DWORD
  discard SendMessageW(window, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
  if first != last: return -1
  let line = SendMessageW(window, 0x00c9, WPARAM(first), 0) # EM_LINEFROMCHAR
  if line < 0 or line >= lineCount: return -1
  let start = SendMessageW(window, 0x00bb, WPARAM(line), 0) # EM_LINEINDEX
  if start < 0: return -1
  # Leaf's stock EDIT uses CRLF. A soft wrap has no line delimiter.
  if line + 1 < lineCount:
    let next = SendMessageW(window, 0x00bb, WPARAM(line + 1), 0)
    if next < 0 or next - start - SendMessageW(window, 0x00c1, WPARAM(start), 0) != 2:
      return -1
  if line > 0:
    let previous = SendMessageW(window, 0x00bb, WPARAM(line - 1), 0)
    if previous < 0 or start - previous - SendMessageW(window, 0x00c1, WPARAM(previous), 0) != 2:
      return -1 # EM_LINELENGTH
  line

proc captureEditPaint*(window: HWND, message: UINT, wp: WPARAM): EditPaintRefresh =
  case message
  of WM_KEYDOWN:
    let shortcut = wp in [0x41'u, 0x56'u, 0x58'u, 0x59'u, 0x5a'u] and GetKeyState(0x11) < 0
    if wp notin 0x21'u..0x28'u and wp != 0x2e and not shortcut: return
    result.changesRange = wp == 0x2e or (shortcut and wp != 0x41)
  of WM_CHAR, 0x0106'u32, 0x0109'u32, 0x0286'u32, WM_IME_ENDCOMPOSITION,
      WM_SETTEXT, 0x00c2'u32, EM_UNDO, 0x0300'u32, 0x0302'u32..WM_UNDO:
    result.changesRange = true
  of EM_SETSEL, WM_VSCROLL, WM_MOUSEWHEEL, 0x00b5'u32..0x00b7'u32,
      0x0201'u32..0x0203'u32:
    discard
  else: return
  let style = GetWindowLongW(window, GWL_STYLE)
  if (style and 4) == 0 or IsWindowVisible(window) == 0 or highContrastActive(): return
  if GetFocus() != window and message notin [WM_VSCROLL, WM_MOUSEWHEEL]: return
  result.active = true
  result.line = -1
  if result.changesRange and (style and int32(WS_VSCROLL)) != 0:
    result.hadScrollBar = editScrollBarNeeded(window)
  if message == WM_CHAR and wp >= 32 and wp != 127:
    var caret: POINT
    if GetCaretPos(addr caret) == 0: return
    result.lineCount = SendMessageW(window, 0x00ba, 0, 0)
    result.line = unwrappedCaretLine(window, result.lineCount)
    if result.line < 0: return
    result.caretY = caret.y
    result.firstVisible = SendMessageW(window, 0x00ce, 0, 0)

proc refreshEditPaint*(window: HWND, before: EditPaintRefresh) =
  if IsWindowVisible(window) == 0 or highContrastActive(): return
  var bounds: RECT
  var caret: POINT
  var update: ptr RECT
  # Repaint the caret row for ordinary typing. Native dirty regions still
  # participate, and scroll, wrapped layout, or bulk edits refresh the viewport.
  if before.line >= 0 and GetFocus() == window and
      SendMessageW(window, 0x00ce, 0, 0) == before.firstVisible and
      SendMessageW(window, 0x00ba, 0, 0) == before.lineCount and
      unwrappedCaretLine(window, before.lineCount) == before.line and GetCaretPos(addr caret) != 0 and
      caret.y == before.caretY and GetClientRect(window, addr bounds) != 0:
    let lineHeight = editLineHeight(window)
    if lineHeight > 0 and caret.y >= 0 and caret.y < bounds.bottom:
      bounds.top = caret.y
      bounds.bottom = min(bounds.bottom, caret.y + lineHeight)
      update = addr bounds
  discard RedrawWindow(window, update, nil, 1 or 0x40 or 0x100) # invalidate, no children, update now
  if before.changesRange and (GetWindowLongW(window, GWL_STYLE) and int32(WS_VSCROLL)) != 0:
    if not editScrollBarNeeded(window) or not before.hadScrollBar:
      discard SendMessageW(window, 0x0085, 1, 0) # WM_NCPAINT, whole frame

proc invalidateEditText*(window: HWND, message: UINT) =
  # EDIT can paint synchronously during these messages. Queue a client paint
  # after its own text, selection, scroll and IME updates have finished.
  var mayChangeRange = false
  case message
  of 0x0200'u32, 0x0113'u32, 0x0118'u32: # mouse drag and autoscroll timers
    if GetCapture() != window: return
  of 0x007b'u32, 0x0201'u32..0x0205'u32, # mouse selection and context menu
      WM_HSCROLL, WM_VSCROLL, WM_MOUSEWHEEL, 0x020e'u32,
      EM_SETSEL, 0x00b5'u32..0x00b7'u32, 0x00cc'u32, 0x00cf'u32:
    discard
  of WM_KEYDOWN, WM_CHAR, 0x0106'u32, 0x0109'u32, # WM_SYSCHAR / WM_UNICHAR
      0x000c'u32, WM_SIZE, 0x007d'u32, # text, sizing and style
      0x00b3'u32, 0x00b4'u32, 0x00c2'u32, EM_UNDO,
      0x00cb'u32, 0x00d0'u32, 0x00d3'u32, # tab stops, word break, margins
      0x0300'u32, 0x0302'u32..WM_UNDO, # cut, paste, clear, undo
      WM_IME_STARTCOMPOSITION, WM_IME_COMPOSITION, WM_IME_ENDCOMPOSITION, 0x0286'u32:
    mayChangeRange = true
  else: return
  if IsWindowVisible(window) != 0 and not highContrastActive():
    let style = GetWindowLongW(window, GWL_STYLE)
    if message == WM_KEYDOWN and (style and 4) != 0: return # WM_CHAR or the edit key owns repaint
    if mayChangeRange and ((style and int32(WS_VSCROLL)) != 0 or message == 0x007d):
      # Native range changes can repaint the gutter outside WM_NCPAINT.
      discard RedrawWindow(window, nil, nil, 1 or 0x400) # RDW_INVALIDATE / RDW_FRAME
    else:
      discard InvalidateRect(window, nil, 0)

proc editSkinMessage(theme: NativeTheme, window: HWND, message: UINT,
                     wp: WPARAM, lp: LPARAM, reply: var LRESULT): bool =
  case message
  of 0x0083'u32: # WM_NCCALCSIZE; RECT or NCCALCSIZE_PARAMS.rgrc[0] prefix
    if lp == 0: return false
    let bounds = cast[ptr RECT](lp)
    let scale = float64(GetDpiForWindow(window)) / 96
    let height = bounds.bottom - bounds.top
    let width = bounds.right - bounds.left
    let line = editLineHeight(window)
    if line <= 0 or height < line+2 or width < 4: return false
    let multiline = (GetWindowLongW(window, GWL_STYLE) and 4) != 0
    if multiline:
      discard DefSubclassProc(window, message, wp, lp)
    let vertical = if multiline: max(1'i32, int32(round((if standardRole(window)==some(UiRole.textarea): 8.0 else: 12.0)*scale)))
      else: max(1'i32, (height-line) div 2)
    let horizontal = min((width-1) div 2, max(1'i32, int32(round((if standardRole(window).isSome: 12.0 else: 10.0)*scale))))
    bounds.left += horizontal; bounds.right -= horizontal
    bounds.top += vertical; bounds.bottom -= vertical
    reply = 0
    return true
  of 0x000f'u32, 0x0318'u32: # WM_PAINT / WM_PRINTCLIENT
    let hasText = GetWindowTextLengthW(window) > 0
    if hasText:
      if not theme.isShadcn or captionUsers == 0: return false
      ensureCaptions()
      if captionPainter == nil: return false
    elif GetFocus() == window: return false
    let screenPaint = message == 0x000f and wp == 0
    if screenPaint and GetUpdateRect(window, nil, 0) == 0: return false
    var paint: PaintStruct
    let dc = if screenPaint: BeginPaint(window, addr paint) else: cast[HDC](wp)
    if dc == nil: return false
    defer:
      if screenPaint: discard EndPaint(window, addr paint)
    # BeginPaint hides the caret within the update region until EndPaint.
    # A caller-supplied DC has no such protection.
    let hidden = not screenPaint and GetFocus() == window and HideCaret(window) != 0
    defer:
      if hidden: discard ShowCaret(window)
    let flags = if screenPaint: 4 else: lp # PRF_CLIENT
    reply = DefSubclassProc(window, 0x0318, cast[WPARAM](dc), flags)
    if hasText:
      if drawEditText(theme, window, dc) < 0:
        reply = DefSubclassProc(window, 0x0318, cast[WPARAM](dc), flags)
    else: drawIdleEditCue(theme, window, dc)
    return true
  of 0x0085'u32: # WM_NCPAINT
    if theme.isShadcn and (GetWindowLongW(window, GWL_STYLE) and int32(WS_VSCROLL)) != 0 and
        editScrollBarNeeded(window):
      reply = DefSubclassProc(window, message, wp, lp)
      discard drawEditFrame(theme, window, nativeScrollBar=true)
      return true
    if drawEditFrame(theme, window):
      reply = 0
      return true
  of WM_SETFONT, 0x02e3'u32, 0x031a'u32, 0x001a'u32: # font/DPI/theme/settings
    reply = DefSubclassProc(window, message, wp, lp)
    let current = GetWindowLongW(window, GWL_STYLE)
    let desired = if highContrastActive(): current or int32(WS_BORDER)
      else: current and not int32(WS_BORDER)
    if current != desired:
      discard SetWindowLongPtrW(window, GWL_STYLE, int(desired))
    # Recompute padding using the actual new font/DPI, never hold an HFONT.
    discard SetWindowPos(window, nil, 0, 0, 0, 0, 0x0037)
    discard RedrawWindow(window, nil, nil, 1 or 4 or 0x400) # include frame
    return true
  of 0x0007'u32, 0x0008'u32, 0x000a'u32: # focus/blur/enabled
    reply = DefSubclassProc(window, message, wp, lp)
    let now = if theme.isShadcn and IsWindowVisible(window) != 0 and
      (GetWindowLongW(window, GWL_STYLE) and 4) != 0: 0x100 else: 0
    discard RedrawWindow(window, nil, nil, UINT(1 or 4 or 0x400 or now))
    let group=inputGroupOf(window)
    if group!=nil:discard invalidateInputGroup(group)
    return true
  else: discard
  false

proc drawStandardProgress(theme: NativeTheme, window: HWND, dc: HDC): bool =
  if not theme.hasRuntimeUiTheme or standardRole(window)!=some(UiRole.progress):return false
  let saved=SaveDC(dc)
  if saved==0:return false
  defer:discard RestoreDC(dc,saved)
  let brush=GetStockObject(18);let pen=GetStockObject(19)
  if brush==nil or pen==nil:return false
  discard SelectObject(dc,brush);discard SelectObject(dc,pen)
  var r:RECT
  if GetClientRect(window,addr r)==0:return false
  let surface=surfaceRgb(theme,GetParent(window))
  let primary=theme.uiPalette[UiColorToken.primary]
  let track=composite(srgb(primary.r,primary.g,primary.b,0.2),surface)
  discard SetDCBrushColor(dc,colorRef(rgb24(surface)))
  discard FillRect(dc,addr r,cast[HBRUSH](brush))
  let capsule=float32(r.bottom)/2'f32
  aaFillRoundRect(dc,0,0,r.right,r.bottom,capsule,rgb24(track)):
    discard RoundRect(dc,0,0,r.right,r.bottom,r.bottom,r.bottom)
  let pos=SendMessageW(window,0x0408,0,0)
  let width=int32(round(float64(r.right)*float64(max(0,min(100,pos)))/100))
  if width>0:
    # Clip the filled full capsule at its current percent, preserving a flat
    # moving edge and the outer rounded track, as the upstream overflow clip.
    discard IntersectClipRect(dc,0,0,width,r.bottom)
    aaFillRoundRect(dc,0,0,r.right,r.bottom,capsule,rgb24(primary)):
      discard RoundRect(dc,0,0,r.right,r.bottom,r.bottom,r.bottom)
  true

proc drawProgress(theme: NativeTheme, window: HWND, dc: HDC): bool =
  if drawStandardProgress(theme,window,dc):return true
  let saved = SaveDC(dc)
  if saved == 0: return false
  defer: discard RestoreDC(dc, saved)
  let brush = GetStockObject(18)
  let pen = GetStockObject(19)
  if brush == nil or pen == nil: return false
  discard SelectObject(dc, brush)
  discard SelectObject(dc, pen)
  var bounds: RECT
  if GetClientRect(window, addr bounds) == 0: return false
  let p = palette(theme)
  discard SetDCBrushColor(dc, colorRef(p.canvas))
  discard FillRect(dc, addr bounds, cast[HBRUSH](brush))
  let height = min(bounds.bottom, max(2'i32,
    int32(round(6 * float64(GetDpiForWindow(window)) / 96))))
  let top = (bounds.bottom-height) div 2
  aaFillRoundRect(dc, 0, top, bounds.right, top+height, float32(height)/2'f32,
      p.line):
    discard RoundRect(dc, 0, top, bounds.right, top+height, height, height)
  let low = SendMessageW(window, 0x0407, 1, 0) # PBM_GETRANGE lower
  let high = SendMessageW(window, 0x0407, 0, 0)
  let pos = SendMessageW(window, 0x0408, 0, 0) # PBM_GETPOS, native/UIA value
  if high > low and pos > low:
    let width = int32(round(float64(bounds.right) *
      float64(min(high, pos)-low) / float64(high-low)))
    if width > 0:
      let fill = if IsWindowEnabled(window) == 0: p.muted else: p.accent
      aaFillRoundRect(dc, 0, top, width, top+height, float32(height)/2'f32, fill):
        discard RoundRect(dc, 0, top, width, top+height, height, height)
  true

proc drawStandardDisplay(theme: NativeTheme, window: HWND, dc: HDC): bool =
  let role=standardRole(window)
  if not theme.hasRuntimeUiTheme or role notin [some(UiRole.badge),some(UiRole.kbd),some(UiRole.skeleton),some(UiRole.separator),some(UiRole.spinner),some(UiRole.galleryTag),some(UiRole.galleryIndeterminateProgress)]:return false
  let saved=SaveDC(dc)
  if saved==0:return false
  defer:discard RestoreDC(dc,saved)
  var bounds:RECT
  if GetClientRect(window,addr bounds)==0:return false
  let brush=GetStockObject(18)
  let pen=GetStockObject(19)
  if brush==nil or pen==nil:return false
  discard SelectObject(dc,brush);discard SelectObject(dc,pen)
  let surface=surfaceRgb(theme,GetParent(window))
  if role==some(UiRole.separator):
    let color=rgb24(composite(theme.uiPalette[UiColorToken.border],surface))
    discard SetDCBrushColor(dc,colorRef(color))
    return FillRect(dc,addr bounds,cast[HBRUSH](brush))!=0
  if role==some(UiRole.skeleton):
    let opacity=float64(cast[uint](GetPropW(window,unsafeAddr UiOpacityName[0])))/1000
    let accent=theme.uiPalette[UiColorToken.accent]
    let fill=rgb24(composite(srgb(accent.r,accent.g,accent.b,opacity),surface))
    discard SetDCBrushColor(dc,colorRef(rgb24(surface)))
    discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
    let diameter=int32(round(16.0*float64(GetDpiForWindow(window))/96))
    aaFillRoundRect(dc,0,0,bounds.right,bounds.bottom,float32(diameter)/2'f32,fill):
      discard RoundRect(dc,0,0,bounds.right,bounds.bottom,diameter,diameter)
    return true
  if role==some(UiRole.galleryIndeterminateProgress):
    let p=theme.uiPalette
    let capsule=float32(bounds.bottom)/2'f32
    aaFillRoundRect(dc,0,0,bounds.right,bounds.bottom,capsule,
        rgb24(p[UiColorToken.secondary])):
      discard RoundRect(dc,0,0,bounds.right,bounds.bottom,bounds.bottom,bounds.bottom)
    let phase=float64(cast[uint](GetPropW(window,unsafeAddr UiAngleName[0])))/360
    let length=max(1'i32,bounds.right div 3)
    let offset=int32(round(float64(bounds.right-length)*(1-abs(phase*2-1))))
    aaFillRoundRect(dc,offset,0,offset+length,bounds.bottom,capsule,
        rgb24(p[UiColorToken.primary])):
      discard RoundRect(dc,offset,0,offset+length,bounds.bottom,bounds.bottom,bounds.bottom)
    return true
  if role==some(UiRole.spinner):
    discard SetDCBrushColor(dc,colorRef(rgb24(surface)))
    discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
    let angleVal = cast[uint](GetPropW(window,unsafeAddr UiAngleName[0]))
    let angle = float64(angleVal)
    let scale = float64(GetDpiForWindow(window)) / 96.0
    let cx = (bounds.left + bounds.right) div 2
    let cy = (bounds.top + bounds.bottom) div 2
    let r = max(2'i32, int32(round(6.0 * scale)))
    let penWidth = max(1'i32, int32(round(1.5 * scale)))
    let strokeColor = rgb24(composite(theme.uiPalette[UiColorToken.foreground], surface))
    # GDI+ sweeps the same clockwise 270 degrees with round caps; the GDI arc
    # below keeps its documented clockwise direction flag as the fallback.
    if aaArc(dc, float32(cx), float32(cy), float32(r), float32(angle),
        270.0'f32, argb(strokeColor), float32(penWidth)):
      return true
    let hPen = CreatePen(0, penWidth, colorRef(strokeColor))
    if hPen != nil:
      let oldPen = SelectObject(dc, hPen)
      let startAngle = angle * PI / 180.0
      let endAngle = (angle + 270.0) * PI / 180.0
      let x1 = cx + int32(round(100.0 * cos(startAngle)))
      let y1 = cy + int32(round(100.0 * sin(startAngle)))
      let x2 = cx + int32(round(100.0 * cos(endAngle)))
      let y2 = cy + int32(round(100.0 * sin(endAngle)))
      discard SetArcDirection(dc, 2) # clockwise in screen coordinates: 270, not 90 degrees
      discard Arc(dc, cx - r, cy - r, cx + r + 1, cy + r + 1, x1, y1, x2, y2)
      discard SelectObject(dc, oldPen)
      discard DeleteObject(hPen)
    return true
  let keyboard=role==some(UiRole.kbd)
  let tag=role==some(UiRole.galleryTag)
  let palette=theme.uiPalette
  let colors=if tag:UiPaintColors(fill:rgb24(palette[UiColorToken.secondary]),
      border:rgb24(palette[UiColorToken.border]),text:rgb24(palette[UiColorToken.foreground]))
    elif keyboard:UiPaintColors(fill:rgb24(palette[UiColorToken.muted]),
      border:rgb24(palette[UiColorToken.muted]),text:rgb24(palette[UiColorToken.mutedForeground]))
    else:badgeAppearance(theme,standardVariant(window),surface)
  discard SetDCBrushColor(dc,colorRef(rgb24(surface)))
  discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
  discard SetDCBrushColor(dc,colorRef(colors.fill))
  discard SetDCPenColor(dc,colorRef(colors.border))
  let height=if keyboard or tag:int32(round(12.0*float64(GetDpiForWindow(window))/96))
    else:bounds.bottom-bounds.top
  aaRoundRectOr(dc,bounds.left,bounds.top,bounds.right,bounds.bottom,
      float32(height)/2'f32,colors.fill,colors.border):
    discard RoundRect(dc,bounds.left,bounds.top,bounds.right,bounds.bottom,height,height)
  let font=cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
  if font!=nil:discard SelectObject(dc,font)
  discard SetTextColor(dc,colorRef(colors.text));discard SetBkMode(dc,1)
  var caption:array[1024,WCHAR]
  var count=GetWindowTextW(window,addr caption[0],int32(caption.len))
  if count>0 and caption[count-1] in 0xd800'u16..0xdbff'u16:dec count
  let inset=int32(round((if keyboard:4.0 else:9.0)*float64(GetDpiForWindow(window))/96))
  bounds.left+=inset;bounds.right-=inset
  theme.drawCaption(dc,addr caption[0],count,bounds,1 or 4 or 0x20 or 0x800 or 0x8000,colorRef(colors.fill))
  true

proc GetSysColor(index: int32): DWORD {.stdcall, dynlib:"user32.dll", importc, raises:[].}

proc readingTextMessage*(theme: NativeTheme, window: HWND, message: UINT,
                         wp: WPARAM, role: ReadingRole): bool =
  ## Draw only the text presentation. The actual STATIC retains WM_GETTEXT
  ## and normal accessibility; no HWND is an editable, custom canvas.
  if role == ReadingRole.none or message notin [0x000f'u32, 0x0318'u32]: return false
  var paint: PaintStruct
  let dc = if message == 0x0318: cast[HDC](wp) else: BeginPaint(window, addr paint)
  if dc == nil: return false
  defer:
    if message == 0x000f: discard EndPaint(window, addr paint)
  let saved = SaveDC(dc)
  if saved == 0: return true
  defer: discard RestoreDC(dc, saved)
  var bounds: RECT
  if GetClientRect(window, addr bounds) == 0: return true
  let styled = themeEnabled(theme, highContrastActive())
  let bg = if styled: colorRef(surfaceColor(theme, window)) else: GetSysColor(5)
  let p = if styled: palette(theme) else: NativePalette()
  let ink = if not styled: GetSysColor(8)
    elif role in {ReadingRole.quote,ReadingRole.messageCaption}: colorRef(p.muted) else: colorRef(p.ink)
  let brush = cast[HBRUSH](GetStockObject(18))
  discard SetDCBrushColor(dc, bg)
  discard FillRect(dc, addr bounds, brush)
  let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
  if font != nil: discard SelectObject(dc, font)
  discard SetTextColor(dc, ink)
  discard SetBkMode(dc, 1)
  let count = GetWindowTextLengthW(window)
  if count <= 0: return true
  var value = newSeq[WCHAR](count+1)
  let written = GetWindowTextW(window, addr value[0], count+1)
  if written <= 0: return true
  value.setLen(written)
  let scale = float64(GetDpiForWindow(window)) / 96
  let plan = planReadingText(dc, value, role, bounds.right-bounds.left, scale)
  if role == ReadingRole.quote and plan.left > 2:
    var rule = RECT(left: 1, right: max(2'i32, int32(round(2*scale))+1),
      top: bounds.top+3, bottom: bounds.bottom-3)
    discard SetDCBrushColor(dc, if styled: colorRef(p.controlLine) else: ink)
    discard FillRect(dc, addr rule, brush)
  for i, span in plan.spans:
    let top = int32(i)*plan.step
    if top >= bounds.bottom: break
    if span.count != 0:
      var line = RECT(left: plan.left, right: bounds.right, top: top,
        bottom: min(bounds.bottom, top+plan.step))
      drawCaption(if styled: theme else: systemTheme, dc, addr value[span.start],
        int32(span.count), line, 0x20'u32 or 4'u32 or DT_NOPREFIX, bg)
  true

proc labelMessage*(theme: NativeTheme, window: HWND, message: UINT, wp: WPARAM): bool =
  # Respect the same STATIC styles, parent color request, and accessible
  # caption as the native painter. Dedicated display roles paint separately.
  if not theme.isShadcn or message notin [0x000f'u32, 0x0318'u32] or
      highContrastActive(): return false
  let role = standardRole(window)
  if role.isSome and role.get notin {UiRole.cardTitle, UiRole.cardDescription,
      UiRole.label, UiRole.fieldDescription, UiRole.fieldError, UiRole.emptyTitle,
      UiRole.emptyDescription, UiRole.inputGroupText, UiRole.alertTitle,
      UiRole.alertDescription, UiRole.dialogTitle, UiRole.dialogDescription}: return false
  let count = GetWindowTextLengthW(window)
  if count <= 0 or count > 16384: return false
  var text = newSeq[WCHAR](count + 1)
  let written = GetWindowTextW(window, addr text[0], count + 1)
  if written <= 0: return false
  var bounds: RECT
  if GetClientRect(window, addr bounds) == 0: return false
  let style = GetWindowLongW(window, GWL_STYLE)
  var flags = DT_NOPREFIX
  if (style and 0x1f) in [1'i32,2'i32]: flags = flags or DWORD(style and 3)
  if (style and 0x4000) != 0: flags = flags or 0x8020 # single-line, end ellipsis
  else: flags = flags or 0x10 # word break
  if (style and 0x200) != 0: flags = flags or 4 # vertically centered
  withGalleryPaintDc(window, message, wp, dc):
    withGallerySavedDc(window, dc, "text"):
      let font = cast[HGDIOBJ](SendMessageW(window, WM_GETFONT, 0, 0))
      if font != nil: discard SelectObject(dc, font)
      let brush = cast[HBRUSH](SendMessageW(GetParent(window), SkinCtlColorStatic,
        cast[WPARAM](dc), cast[LPARAM](window)))
      discard FillRect(dc, addr bounds, brush)
      theme.drawCaption(dc, addr text[0], written, bounds, flags, GetBkColor(dc))
  true

proc workbenchSeparatorMessage*(theme: NativeTheme, window: HWND, message: UINT,
                                wp: WPARAM): bool =
  ## A workbench divider is a plain STATIC, not SS_ETCHEDHOR: the latter can
  ## paint an etched frame on the non-client path independently of WM_PAINT.
  if not theme.buttonPresentation or
      message notin [0x000f'u32, 0x0318'u32]: return false
  let highContrast = highContrastActive()
  if theme.isShadcn and not highContrast and standardRole(window) == some(UiRole.separator):
    return false # Standard separators composite the border over their parent.
  var paint: PaintStruct
  let dc = if message == 0x0318: cast[HDC](wp) else: BeginPaint(window, addr paint)
  if dc == nil: return false
  var bounds: RECT
  if GetClientRect(window, addr bounds) != 0:
    let line = if highContrast: GetSysColor(8) # COLOR_WINDOWTEXT
      else: colorRef(palette(theme).line)
    let previous = SetDCBrushColor(dc, line)
    discard FillRect(dc, addr bounds, cast[HBRUSH](GetStockObject(18)))
    discard SetDCBrushColor(dc, previous)
  if message == 0x000f: discard EndPaint(window, addr paint)
  true

proc isRatingGroup(window:HWND, role:Option[UiRole]):bool =
  if role!=some(UiRole.radioGroup):return false
  let child=GetWindow(window,5) # GW_CHILD; the rating group has only marked stock radios.
  child!=nil and standardRatingMark(child)!=RatingMark.none

proc drawRatingGroup(theme:NativeTheme,window:HWND,dc:HDC) =
  withGallerySavedDc(window,dc,"rating group"):
    var bounds:RECT
    if GetClientRect(window,addr bounds)==0:return
    let p=palette(theme)
    let surface=colorRef(surfaceColor(theme,window))
    let brush=GetStockObject(18)
    let pen=GetStockObject(19)
    if brush==nil or pen==nil:return
    discard SelectObject(dc,brush)
    discard SelectObject(dc,pen)
    discard SetDCBrushColor(dc,surface)
    discard FillRect(dc,addr bounds,cast[HBRUSH](brush))
    let font=cast[HGDIOBJ](SendMessageW(window,WM_GETFONT,0,0))
    if font!=nil:discard SelectObject(dc,font)
    var caption:array[1024,WCHAR]
    var count=GetWindowTextW(window,addr caption[0],int32(caption.len))
    if count>0 and caption[count-1] in 0xd800'u16..0xdbff'u16:dec count
    let inset=max(2'i32,int32(round(8*float64(GetDpiForWindow(window))/96)))
    var extent:SIZE
    if count>0:discard GetTextExtentPoint32W(dc,addr caption[0],count,addr extent)
    discard SetDCPenColor(dc,colorRef(p.line))
    discard RoundRect(dc,bounds.left,bounds.top+extent.cy div 2,
      bounds.right,bounds.bottom,1,1)
    var label=RECT(left:bounds.left+inset,top:bounds.top,
      right:min(bounds.right-inset,bounds.left+inset+extent.cx+2),
      bottom:min(bounds.bottom,bounds.top+extent.cy))
    if count>0 and label.right>label.left and label.bottom>label.top:
      discard FillRect(dc,addr label,cast[HBRUSH](brush))
      discard SetBkMode(dc,1)
      discard SetTextColor(dc,colorRef(if IsWindowEnabled(window)==0:p.muted else:p.ink))
      theme.drawCaption(dc,addr caption[0],count,label,0x20 or 0x800 or 0x8000,surface)

proc skinMessage*(theme: NativeTheme, window: HWND, message: UINT,
                  wp: WPARAM, lp: LPARAM, reply: var LRESULT): bool =
  if theme == systemTheme:
    if message == SkinEraseBackground and wp != 0 and
        GetPropW(window,unsafeAddr PageMember[0]) != nil and not highContrastActive():
      let fill = staticFill(window)
      if fill.isSome:
        let dc = cast[HDC](wp)
        var bounds: RECT
        let brush = GetStockObject(18)
        if brush == nil or GetClientRect(window,addr bounds) == 0: return false
        let old = SetDCBrushColor(dc,colorRef(fill.get))
        if old == 0xffffffff'u32: return false
        let ok = FillRect(dc,addr bounds,cast[HBRUSH](brush))
        discard SetDCBrushColor(dc,old)
        if ok != 0: reply = 1; return true
    return message in [SkinCtlColorEdit,SkinCtlColorStatic] and
      systemPlainColors(window,message,wp,lp,reply)
  if message notin [SkinCtlColorEdit, SkinCtlColorStatic,
      SkinCtlColorButton, SkinEraseBackground, SkinNotify, 0x0083'u32, 0x0084'u32,
      0x0085'u32, WM_SETFONT, 0x02e3'u32, 0x031a'u32, 0x001a'u32,
      0x0007'u32, 0x0008'u32, 0x000a'u32, 0x000f'u32, 0x0318'u32]: return false
  # Recalculate non-client geometry even when entering high contrast: the
  # resulting WM_NCCALCSIZE then takes the system path and restores its border.
  let editor = classIs(window, "Edit")
  if editor and message in [WM_SETFONT, 0x02e3'u32, 0x031a'u32, 0x001a'u32] and
      editSkinMessage(theme, window, message, wp, lp, reply): return true
  if not themeEnabled(theme, highContrastActive()): return false
  let visualRole=standardRole(window)
  if message in [SkinEraseBackground, 0x000f'u32, 0x0318'u32] and theme.roundedSelection(window):
    if message == SkinEraseBackground: reply = 1; return true
    withGalleryPaintDc(window, message, wp, dc):
      withGallerySavedDc(window, dc, "selected surface"):
        var bounds = galleryPaintBounds(window)
        let brush = GetStockObject(18)
        discard SelectObject(dc, brush)
        discard SelectObject(dc, GetStockObject(19))
        discard SetDCBrushColor(dc, colorRef(outerSurface(theme, window)))
        discard FillRect(dc, addr bounds, cast[HBRUSH](brush))
        let radius = theme.standardControlRadius * float64(GetDpiForWindow(window)) / 96
        aaFillRoundRect(dc, 0, 0, bounds.right, bounds.bottom, float32(radius), theme.palette.accentSoft):
          let diameter = int32(round(2 * radius))
          discard RoundRect(dc, 0, 0, bounds.right, bounds.bottom, diameter, diameter)
    reply = 0
    return true
  if theme.hasRuntimeUiTheme and message in [SkinEraseBackground,0x000f'u32,0x0318'u32] and
      isRatingGroup(window,visualRole):
    if message==SkinEraseBackground:reply=1;return true
    withGalleryPaintDc(window,message,wp,dc):
      drawRatingGroup(theme,window,dc)
    reply=0;return true
  if theme.hasRuntimeUiTheme and visualRole in [some(UiRole.galleryAvatar),some(UiRole.galleryIcon)] and
      message in [0x000f'u32,0x0318'u32]:
    withGalleryPaintDc(window,message,wp,dc):
      drawGalleryDisplay(theme,window,dc,visualRole.get)
    reply=0;return true
  if theme.hasRuntimeUiTheme and standardRole(window) in [some(UiRole.badge),some(UiRole.kbd),some(UiRole.skeleton),some(UiRole.separator),some(UiRole.spinner),some(UiRole.galleryTag),some(UiRole.galleryIndeterminateProgress)] and
      message in [0x000f'u32,0x0318'u32]:
    if message==0x0318 and wp!=0:
      if drawStandardDisplay(theme,window,cast[HDC](wp)):
        reply=0;return true
    elif message==0x000f:
      var paint:PaintStruct
      let dc=BeginPaint(window,addr paint)
      if dc!=nil:
        discard drawStandardDisplay(theme,window,dc)
        discard EndPaint(window,addr paint)
        reply=0;return true
  if theme.hasRuntimeUiTheme and standardRole(window)==some(UiRole.alert) and message in [0x000f'u32,0x0318'u32]:
    var paint:PaintStruct
    let dc=if message==0x0318:cast[HDC](wp) else:BeginPaint(window,addr paint)
    if dc!=nil:
      discard drawStandardAlert(theme,window,dc)
      if message==0x000f:discard EndPaint(window,addr paint)
      reply=0;return true
  if standardRole(window)==some(UiRole.buttonGroup) and message in [0x000f'u32,0x0318'u32]:
    # Keep the real GroupBox proxy, suppress only its visual caption/frame.
    # At high contrast the earlier theme gate leaves native painting intact.
    var paint:PaintStruct
    let dc=if message==0x0318:cast[HDC](wp) else:BeginPaint(window,addr paint)
    if dc!=nil:
      var bounds:RECT
      if GetClientRect(window,addr bounds)!=0:
        let saved=SaveDC(dc)
        if saved!=0:
          discard SetDCBrushColor(dc,colorRef(surfaceColor(theme,GetParent(window))))
          discard FillRect(dc,addr bounds,cast[HBRUSH](GetStockObject(18)))
          discard RestoreDC(dc,saved)
      if message==0x000f:discard EndPaint(window,addr paint)
      reply=0;return true
  if standardRole(window) in [some(UiRole.inputGroup),some(UiRole.inputGroupAddon),some(UiRole.inputGroupText)] and message==0x0084:
    reply=1;return true # HTCLIENT: addon backgrounds are real focus targets.
  if standardRole(window) in [some(UiRole.inputGroup),some(UiRole.inputGroupAddon)] and message in [0x000f'u32,0x0318'u32]:
    var paint:PaintStruct
    let dc=if message==0x0318:cast[HDC](wp) else:BeginPaint(window,addr paint)
    if dc!=nil:
      discard drawInputGroupSurface(theme,window,dc)
      if message==0x000f:discard EndPaint(window,addr paint)
      reply=0;return true
  if message == 0x000f and drawStandardCard(theme,window):
    reply=0
    return true
  if editor and editSkinMessage(theme, window, message, wp, lp, reply): return true
  # Leave indeterminate/marquee animation to the real system progress control.
  if message in [0x000f'u32, 0x0318'u32] and classIs(window, "msctls_progress32") and
      (GetWindowLongW(window, GWL_STYLE) and int32(PBS_MARQUEE)) == 0:
    if message == 0x0318 and wp != 0: # WM_PRINTCLIENT
      if drawProgress(theme, window, cast[HDC](wp)):
        reply = 0
        return true
    elif message == 0x000f:
      var paint: PaintStruct
      let dc = BeginPaint(window, addr paint)
      if dc != nil:
        discard drawProgress(theme, window, dc)
        discard EndPaint(window, addr paint)
        reply = 0
        return true
  let p = palette(theme)
  case message
  of SkinCtlColorEdit, SkinCtlColorStatic, SkinCtlColorButton:
    let child = cast[HWND](lp)
    if child == nil or GetParent(child) != window: return false
    let editor = classIs(child, "Edit")
    if not editor and not classIs(child, "Static") and not classIs(child, "Button"):
      return false
    let dc = cast[HDC](wp)
    let brush = GetStockObject(18)
    if dc == nil or brush == nil: return false
    let enabled = IsWindowEnabled(child) != 0
    let background = if editor: plainEditFill(theme,child)
      elif enabled: staticFill(child).get(surfaceColor(theme,child))
      else: surfaceColor(theme,child)
    let ink = if IsWindowEnabled(child) == 0: p.muted
      elif theme.hasRuntimeUiTheme and standardRole(child) in [some(UiRole.alertTitle),some(UiRole.alertDescription)]: alertInk(theme,child)
      elif standardRole(child) in [some(UiRole.cardDescription),some(UiRole.fieldDescription),some(UiRole.emptyDescription),some(UiRole.inputGroupText)]: p.muted
      elif standardRole(child)==some(UiRole.fieldError): p.danger
      elif not editor and semanticVariant(child) == variantSecondary: p.muted
      elif not editor and semanticVariant(child) == variantDanger: p.danger
      else: p.ink
    let foreground = if enabled: styledRgb(child,unsafeAddr InkName[0]).get(ink) else: ink
    discard SetTextColor(dc, colorRef(foreground))
    discard SetBkColor(dc, colorRef(background))
    discard SetBkMode(dc, if editor: 2 else: 1)
    discard SetDCBrushColor(dc, colorRef(background))
    reply = cast[LRESULT](brush)
    return true
  of SkinEraseBackground:
    if not classIs(window, "Static") and GetParent(window) != nil: return false
    let dc = cast[HDC](wp)
    let saved = SaveDC(dc)
    if saved == 0: return false
    defer: discard RestoreDC(dc, saved)
    let brush = GetStockObject(18)
    if brush == nil: return false
    var bounds: RECT
    if GetClientRect(window, addr bounds) == 0: return false
    var surface = surfaceColor(theme,window)
    if IsWindowEnabled(window) != 0: surface = staticFill(window).get(surface)
    discard SetDCBrushColor(dc, colorRef(surface))
    if FillRect(dc, addr bounds, cast[HBRUSH](brush)) == 0: return false
    reply = 1
    return true
  of SkinNotify:
    if lp == 0: return false
    let draw = cast[ptr CustomDraw](lp)
    if draw.hdr.code != cast[UINT](-12'i32) or # NM_CUSTOMDRAW
        GetParent(draw.hdr.hwndFrom) != window: return false
    if drawButton(theme, draw):
      reply = 4 # CDRF_SKIPDEFAULT
      return true
  else: discard
  false
