## One non-activating owned adornment per backend, not a child of a clipped
## layout container. It never owns focus, input, application state or GDI objects.
## All creation/placement occurs at ordinary native turns, not in a WndProc.
##
## Two presentation paths share one HWND: a 32-bit premultiplied ARGB layered
## surface (system GDI+, soft anti-aliased 2.5 DIP ring) and the original
## colour-key GDI ring. USER32 forbids mixing SetLayeredWindowAttributes and
## UpdateLayeredWindow on one HWND, so the mode is chosen once per adornment and
## the colour key is only ever installed when the alpha path is unavailable.
when not defined(windows): {.error: "Focus adornment requires Windows".}
import std/math
import ../../[core,native_theme,backend]
import ./[api,calls,resource_owner,gdiplus_draw]

type
  FocusRing* = ref object
    entry: ResEntry
    calls: Win32Calls
    color: uint32
    inset, radius: int32
    rect: RECT
    shown, layeredReady: bool
    alpha: float64
    alphaMode, colorKey: bool
  PaintStruct {.importc:"PAINTSTRUCT",header:"<windows.h>",bycopy.} = object
    hdc: HDC
    fErase: BOOL
    rcPaint: RECT
    fRestore,fIncUpdate: BOOL
    rgbReserved: array[32,uint8]
  HBITMAP {.importc:"HBITMAP",header:"<windows.h>".} = pointer
  # The field names below are the real Windows SDK (<wingdi.h>) member names:
  # an importc type is only ever emitted under its C name, so a Nim-only field
  # name would generate an access to a member that does not exist in C.
  BlendFunction {.importc:"BLENDFUNCTION",header:"<windows.h>",bycopy.} = object
    BlendOp,BlendFlags,SourceConstantAlpha,AlphaFormat: uint8
  BitmapHeader {.importc:"BITMAPINFOHEADER",header:"<windows.h>",bycopy.} = object
    biSize: DWORD
    biWidth,biHeight: int32
    biPlanes,biBitCount: uint16
    biCompression,biSizeImage: DWORD
    biXPelsPerMeter,biYPelsPerMeter: int32
    biClrUsed,biClrImportant: DWORD
  BitmapInfo {.importc:"BITMAPINFO",header:"<windows.h>",bycopy.} = object
    bmiHeader: BitmapHeader

const
  RingSubclass = 0x4c4652'u
  TransparentKey = 0xff00ff'u32
  UlwAlpha = 2'u32
  AcSrcOver = 0'u8
  AcSrcAlpha = 1'u8
  DibRgbColors = 0'u32
  BiRgb = 0'u32

{.push stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetLayeredWindowAttributes(window: HWND, key: DWORD, alpha: uint8, flags: DWORD): BOOL
proc BeginPaint(window: HWND, paint: ptr PaintStruct): HDC
proc EndPaint(window: HWND, paint: ptr PaintStruct): BOOL
proc FillRect(dc: HDC, rect: ptr RECT, brush: HBRUSH): int32
proc UpdateLayeredWindow(window: HWND, targetDc: HDC, targetPoint: ptr POINT,
  size: ptr SIZE, sourceDc: HDC, sourcePoint: ptr POINT, key: DWORD,
  blend: ptr BlendFunction, flags: DWORD): BOOL
{.pop.}
{.push stdcall,dynlib:"gdi32.dll",importc,raises:[].}
proc GetStockObject(index: int32): HGDIOBJ
proc SaveDC(dc: HDC): int32
proc RestoreDC(dc: HDC, saved: int32): BOOL
proc SetDCBrushColor(dc: HDC, color: DWORD): DWORD
proc SetDCPenColor(dc: HDC, color: DWORD): DWORD
proc RoundRect(dc: HDC, left,top,right,bottom,width,height: int32): BOOL
proc CreateCompatibleDC(dc: HDC): HDC
proc CreateDIBSection(dc: HDC, info: ptr BitmapInfo, usage: UINT,
  bits: ptr pointer, section: HANDLE, offset: DWORD): HBITMAP
proc DeleteDC(dc: HDC): BOOL
{.pop.}

proc windowHandle*(ring: FocusRing): HWND =
  if ring!=nil and ring.entry!=nil and ring.entry.phase!=epEnded:
    cast[HWND](ring.entry.window)
  else: nil

proc failNative(operation: string) {.noreturn.} =
  fail(operation & " focus adornment failed: " & $lastError())

proc ringProc(window: HWND,message: UINT,wp: WPARAM,lp: LPARAM,
    id: UINT_PTR,data: DWORD_PTR): LRESULT {.stdcall,raises:[].} =
  # This resource owner is pinned by Win32Backend for the entire HWND lifetime.
  # Unlike control metadata, this callback stores no business model or closure.
  let ring=cast[FocusRing](data)
  if ring==nil: return DefSubclassProc(window,message,wp,lp)
  case message
  of WM_NCDESTROY:
    let value=DefSubclassProc(window,message,wp,lp)
    noteWindowEnded(ring.entry)
    ring.shown=false
    return value
  of 0x0084'u32: return -1 # HTTRANSPARENT: pass to same-thread underlying HWND
  of 0x0021'u32: return 3  # MA_NOACTIVATE
  of 0x0014'u32: return 1 # painting fills the entire color-keyed client
  of 0x000f'u32:
    # The alpha path supplies its pixels through UpdateLayeredWindow, which
    # makes the window content authoritative; nothing is painted here then.
    if ring.alphaMode: return 0
    var paint: PaintStruct
    let dc=BeginPaint(window,addr paint)
    if dc==nil: return 0
    defer: discard EndPaint(window,addr paint)
    let saved=SaveDC(dc)
    if saved==0: return 0
    defer: discard RestoreDC(dc,saved)
    let brush=GetStockObject(18)
    let pen=GetStockObject(19)
    if brush==nil or pen==nil: return 0
    discard SelectObject(dc,brush)
    discard SelectObject(dc,pen)
    var rect: RECT
    if GetClientRect(window,addr rect)==0: return 0
    discard SetDCBrushColor(dc,colorRef(TransparentKey))
    discard FillRect(dc,addr rect,cast[HBRUSH](brush))
    discard SetDCBrushColor(dc,colorRef(ring.color))
    discard SetDCPenColor(dc,colorRef(ring.color))
    discard RoundRect(dc,0,0,rect.right,rect.bottom,
      ring.radius+2*ring.inset,ring.radius+2*ring.inset)
    discard SetDCBrushColor(dc,colorRef(TransparentKey))
    discard SetDCPenColor(dc,colorRef(TransparentKey))
    discard RoundRect(dc,ring.inset,ring.inset,rect.right-ring.inset,
      rect.bottom-ring.inset,ring.radius,ring.radius)
    return 0
  else: return DefSubclassProc(window,message,wp,lp)

proc premultipliedRingPixel*(rgb: uint32, coverage8,
    strength8: uint8): uint32 {.inline, raises: [].} =
  ## Pure premultiplied-BGRA step for one pixel of the ring's white coverage
  ## mask: alpha8 = clamp(round(coverage * strength), 0, 255) and every channel
  ## is round(channel * alpha8 / 255). alpha8 == 0 stays a fully transparent
  ## 0x00000000 pixel, so nothing outside the stroke can darken the desktop.
  let alpha8 = uint32((int(coverage8)*int(strength8) + 127) div 255)
  if alpha8 == 0'u32: return 0'u32
  let red = (rgb shr 16) and 0xff'u32
  let green = (rgb shr 8) and 0xff'u32
  let blue = rgb and 0xff'u32
  (alpha8 shl 24) or
    (((red*alpha8 + 127'u32) div 255'u32) shl 16) or
    (((green*alpha8 + 127'u32) div 255'u32) shl 8) or
    ((blue*alpha8 + 127'u32) div 255'u32)

proc premultiplyRing(rgb: uint32, alpha: float64, bits: pointer,
    width, height: int32) {.raises: [].} =
  # GDI+ over an HDC writes RGB but no usable alpha into a 32bpp DIB, so the
  # white stroke becomes a coverage mask: coverage * alpha, premultiplied by the
  # single ring colour. Fully transparent pixels stay 0 (no dark fringe).
  # The colour and alpha are the ones of THIS request: reading the cached
  # FocusRing fields here would paint the first present black and a theme
  # switch with the previous colour.
  let count = int64(width)*int64(height)
  if count <= 0 or bits == nil: return
  let pixels = cast[ptr UncheckedArray[uint32]](bits)
  let strength = uint8(round(max(0.0, min(1.0, alpha))*255.0))
  for index in 0'i64 ..< count:
    let coverage = uint8((pixels[int(index)] shr 16) and 0xff'u32)
    pixels[int(index)] = premultipliedRingPixel(rgb, coverage, strength)

proc presentSoftRing(ring: FocusRing, width, height: int32,
    scale: float64, rgb: uint32, inset, radiusPx: int32,
    alpha: float64): bool {.raises: [].} =
  ## Draw the soft ring into a 32bpp top-down DIB and commit it as the layered
  ## window content. Returns false so the caller can install the colour key.
  ## Every pixel and the corner geometry come from the arguments, never from the
  ## FocusRing cache: that cache is only written once a present has succeeded.
  if width <= 0 or height <= 0 or not aaAvailable(): return false
  if ring.windowHandle == nil: return false
  # Validate the surface size in 64-bit before it reaches GDI or zeroMem. The
  # pixel count is bounded by int32.high div 4 so that the *4 byte count cannot
  # overflow: int64(high(int32)) * int64(high(int32)) is already ~4.6e18.
  let pixels = int64(width)*int64(height)
  if pixels <= 0 or pixels > int64(high(int32) div 4): return false
  let byteCount = pixels*4'i64
  var info = BitmapInfo()
  info.bmiHeader.biSize = DWORD(sizeof(BitmapHeader))
  info.bmiHeader.biWidth = width
  info.bmiHeader.biHeight = -height # negative height: top-down scanlines
  info.bmiHeader.biPlanes = 1
  info.bmiHeader.biBitCount = 32
  info.bmiHeader.biCompression = BiRgb
  info.bmiHeader.biSizeImage = 0'u32 # BI_RGB: the image size is implied
  var bits: pointer = nil
  let screen = GetDC(nil)
  if screen == nil: return false
  defer: discard ReleaseDC(nil, screen)
  let memory = CreateCompatibleDC(screen)
  if memory == nil: return false
  defer: discard DeleteDC(memory)
  let bitmap = CreateDIBSection(screen, addr info, DibRgbColors, addr bits, nil, 0)
  if bitmap == nil or bits == nil:
    if bitmap != nil: discard DeleteObject(cast[HGDIOBJ](bitmap))
    return false
  block:
    let previous = SelectObject(memory, cast[HGDIOBJ](bitmap))
    # SelectObject answers NULL and HGDI_ERROR (-1); either means nothing was
    # selected and no pixel may be drawn into this DC.
    if previous == nil or cast[int](previous) == -1:
      discard DeleteObject(cast[HGDIOBJ](bitmap))
      return false
    defer:
      discard SelectObject(memory, previous)
      discard DeleteObject(cast[HGDIOBJ](bitmap))
    zeroMem(bits, int(byteCount))
    let penWidth = max(1.5'f32, float32(2.5*scale))
    let cornerRadius = float32(radiusPx)*0.5'f32 + float32(inset)*0.5'f32
    # Stroke only: the pen carries the opaque white coverage mask, while the
    # fill stays fully transparent so the interior of the ring is never painted.
    if not aaRoundRect(memory, 0, 0, width, height, cornerRadius,
        fillArgb = 0'u32, borderArgb = argb(0xffffff'u32, 255'u8),
        borderWidthPx = penWidth, fill = false, stroke = true): return false
    premultiplyRing(rgb, alpha, bits, width, height)
    var blend = BlendFunction(BlendOp: AcSrcOver, BlendFlags: 0,
      SourceConstantAlpha: 255, AlphaFormat: AcSrcAlpha)
    var source = POINT(x: 0, y: 0)
    var size = SIZE(cx: width, cy: height)
    # No destination point: SetWindowPos already placed the adornment.
    result = UpdateLayeredWindow(ring.windowHandle, screen, nil, addr size,
      memory, addr source, 0'u32, addr blend, UlwAlpha) != 0

proc presentColorKey(ring: FocusRing, color: uint32, inset,
    radius: int32): bool =
  ## Colour-key path: a fully transparent magenta client plus a GDI ring. The
  ## layered attribute is installed at most once and only while this HWND has
  ## never been through UpdateLayeredWindow.
  if ring.windowHandle==nil: return false
  if not ring.layeredReady:
    if SetLayeredWindowAttributes(ring.windowHandle,colorRef(TransparentKey),255,1)==0:
      return false
    # Lock the HWND into the colour-key mode the moment USER32 accepts it: this
    # is what forbids a later UpdateLayeredWindow, so it must hold even when the
    # invalidate below fails and the next turn retries.
    ring.layeredReady=true
    ring.colorKey=true
  # ringProc paints from the cached fields, so this request's parameters must be
  # visible to WM_PAINT before the invalidate. Restore the previous values if the
  # invalidate never reaches the HWND, so a retry still presents these parameters
  # and the equality short-circuit in showFocusRing cannot skip it.
  let previousColor=ring.color
  let previousInset=ring.inset
  let previousRadius=ring.radius
  ring.color=color
  ring.inset=inset
  ring.radius=radius
  if ring.calls.invalidate(ring.windowHandle,nil,1)==0:
    ring.color=previousColor
    ring.inset=previousInset
    ring.radius=previousRadius
    return false
  true

proc failPresentation() {.noreturn.} =
  fail("focus adornment presentation failed: " & $lastError())

proc hideFocusRing*(ring: FocusRing) =
  if ring==nil or ring.windowHandle==nil or not ring.shown: return
  discard ring.calls.showWindow(ring.windowHandle,0)
  ring.shown=false

proc closeFocusRing*(ring: FocusRing) =
  if ring==nil or ring.windowHandle==nil: return
  # Retain the NCDESTROY observer across a failed destroy. Removing it first
  # would leave stale ownership if the host later destroys its owned popup.
  if ring.calls.destroyWindow(ring.windowHandle)==0: failNative("DestroyWindow")
  # NCDESTROY normally records this; the BOOL also covers failed subclass setup.
  noteWindowEnded(ring.entry)
  ring.shown=false

proc showFocusRing*(ring: var FocusRing,owner,anchor: HWND,color: uint32,
    calls=systemWin32Calls(),radiusDip=6.0,anchorWidthDip=0.0,
    anchorHeightDip=0.0,alpha=0.35'f64) =
  if owner==nil or anchor==nil: fail("focus adornment needs live owner and anchor")
  let clampedAlpha=max(0.0,min(1.0,alpha))
  # Publish the owner BEFORE any native allocation: failures remain retryable.
  if ring==nil: ring=FocusRing(calls:calls,entry:newEntry(nil,cast[pointer](owner),NoHandle,0,0,false),alpha:clampedAlpha)
  if ring.windowHandle==nil:
    const cls=[0x53'u16,0x54,0x41,0x54,0x49,0x43,0]
    let window=ring.calls.createWindow(0x080800a0'u32,unsafeAddr cls[0],nil,
      0x80000000'u32,0,0,0,0,owner,nil,GetModuleHandleW(nil),nil)
    if window==nil: failNative("CreateWindowExW")
    setEntryWindow(ring.entry,cast[pointer](window),cast[pointer](owner))
    ring.entry.phase=epOwned
    ring.layeredReady=false
    ring.alphaMode=false
    ring.colorKey=false
  if not ring.entry.subclassed:
    if ring.calls.setSubclass(ring.windowHandle,ringProc,RingSubclass,cast[DWORD_PTR](ring))==0:
      failNative("SetWindowSubclass")
    noteSubclassInstalled(ring.entry,RingSubclass,cast[uint](ringProc))
  var bounds: RECT
  if GetWindowRect(anchor,addr bounds)==0: failNative("GetWindowRect")
  let scale=float64(GetDpiForWindow(anchor))/96
  # Boolean controls retain a caption-inclusive native hit target, but the
  # shadcn focus decoration surrounds only their centered leading glyph.
  # Default zeros leave existing Button/EDIT and resource lifecycle unchanged.
  if anchorWidthDip>0 and anchorHeightDip>0:
    let width=max(1'i32,int32(round(anchorWidthDip*scale)))
    let height=max(1'i32,int32(round(anchorHeightDip*scale)))
    bounds.top+=max(0'i32,(bounds.bottom-bounds.top-height) div 2)
    bounds.right=bounds.left+width
    bounds.bottom=bounds.top+height
  let inset=max(1'i32,int32(round(3*scale)))
  let radius=max(2'i32,int32(round(2*radiusDip*scale)))
  let outer=RECT(left:bounds.left-inset,top:bounds.top-inset,
    right:bounds.right+inset,bottom:bounds.bottom+inset)
  if ring.shown and IsWindowVisible(ring.windowHandle)!=0 and
      ring.rect==outer and ring.color==color and ring.radius==radius and
      ring.inset==inset and ring.alpha==clampedAlpha: return
  if ring.calls.windowPos(ring.windowHandle,nil,outer.left,outer.top,
      outer.right-outer.left,outer.bottom-outer.top,0x0050'u32)==0:
    failNative("SetWindowPos")
  let width=outer.right-outer.left
  let height=outer.bottom-outer.top
  # The presentation path is chosen once per HWND: USER32 forbids mixing
  # SetLayeredWindowAttributes with UpdateLayeredWindow on one window, so a
  # committed mode is never swapped, not even after a single failed present.
  var presented: bool
  if ring.alphaMode:
    presented=presentSoftRing(ring,width,height,scale,color,inset,radius,clampedAlpha)
  elif ring.colorKey:
    presented=presentColorKey(ring,color,inset,radius)
  else:
    presented=presentSoftRing(ring,width,height,scale,color,inset,radius,clampedAlpha)
    if presented:
      ring.alphaMode=true
    else:
      # No mode was committed yet: fall back to the colour key exactly once.
      # presentColorKey commits ring.colorKey with the layered attribute itself,
      # so a failed invalidate still keeps later retries off UpdateLayeredWindow.
      presented=presentColorKey(ring,color,inset,radius)
  if not presented: failPresentation()
  # Cache the adornment state only after the pixels really reached the HWND:
  # a failed present leaves the previous geometry so the next turn retries. The
  # colour-key path already published its paint parameters before WM_PAINT; the
  # values written here are the same ones it committed.
  ring.color=color
  ring.inset=inset
  ring.radius=radius
  ring.alpha=clampedAlpha
  ring.rect=outer
  ring.shown=true
