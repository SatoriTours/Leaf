## System in-box GDI+ (gdiplus.dll) anti-aliased vector drawing for the Win32
## skin. The flat C API is bound at runtime with LoadLibraryW/GetProcAddress, so
## there is no import library, no third-party dependency and no link-time
## requirement. When the library or one of its entry points is missing every
## export answers false and the caller keeps painting with its existing GDI
## path: anti-aliasing is a quality upgrade, never a startup requirement.
##
## Every created Graphics/Path/Brush/Pen is released with defer, so a partial
## failure cannot leak a GDI+ handle.
when not defined(windows): {.error: "Win32 GDI+ drawing requires Windows".}
import std/[atomics, exitprocs, math]
import ../../styles
import ../../ui/icon_paths
import ./api

type
  GpStatus = int32
  PointF {.bycopy.} = object
    x*, y*: float32
  StartupInput {.bycopy.} = object
    ## GdiplusStartupInput, in declaration order.
    version*: uint32
    debugCallback*: pointer
    suppressBackgroundThread*: int32
    suppressExternalCodecs*: int32
  GdiplusApi = object
    ## Flat GDI+ entry points, resolved once. Nil fields never happen after a
    ## successful bind: one missing symbol marks the library unavailable.
    # GpStatus WINAPI GdiplusStartup(ULONG_PTR *token,
    #   const GdiplusStartupInput *input, GdiplusStartupOutput *output)
    startup: proc(token: ptr uint, input: ptr StartupInput, output: pointer):
      GpStatus {.stdcall, raises: [].}
    shutdown: proc(token: uint) {.stdcall, raises: [].}
    createFromHdc: proc(dc: HDC, graphics: ptr pointer): GpStatus
      {.stdcall, raises: [].}
    deleteGraphics: proc(graphics: pointer): GpStatus {.stdcall, raises: [].}
    setSmoothingMode: proc(graphics: pointer, mode: int32): GpStatus
      {.stdcall, raises: [].}
    setPixelOffsetMode: proc(graphics: pointer, mode: int32): GpStatus
      {.stdcall, raises: [].}
    createPath: proc(fillMode: int32, path: ptr pointer): GpStatus
      {.stdcall, raises: [].}
    deletePath: proc(path: pointer): GpStatus {.stdcall, raises: [].}
    addPathArc: proc(path: pointer, x, y, width, height, startAngle,
      sweepAngle: float32): GpStatus {.stdcall, raises: [].}
    addPathLine: proc(path: pointer, x1, y1, x2, y2: float32): GpStatus
      {.stdcall, raises: [].}
    closePathFigure: proc(path: pointer): GpStatus {.stdcall, raises: [].}
    createSolidFill: proc(color: uint32, brush: ptr pointer): GpStatus
      {.stdcall, raises: [].}
    deleteBrush: proc(brush: pointer): GpStatus {.stdcall, raises: [].}
    createPen1: proc(color: uint32, width: float32, unit: int32,
      pen: ptr pointer): GpStatus {.stdcall, raises: [].}
    deletePen: proc(pen: pointer): GpStatus {.stdcall, raises: [].}
    setPenStartCap: proc(pen: pointer, cap: int32): GpStatus {.stdcall, raises: [].}
    setPenEndCap: proc(pen: pointer, cap: int32): GpStatus {.stdcall, raises: [].}
    setPenLineJoin: proc(pen: pointer, join: int32): GpStatus
      {.stdcall, raises: [].}
    fillPath: proc(graphics, brush, path: pointer): GpStatus
      {.stdcall, raises: [].}
    drawPath: proc(graphics, pen, path: pointer): GpStatus {.stdcall, raises: [].}
    fillEllipse: proc(graphics, brush: pointer, x, y, width, height: float32): GpStatus
      {.stdcall, raises: [].}
    drawEllipse: proc(graphics, pen: pointer, x, y, width, height: float32): GpStatus
      {.stdcall, raises: [].}
    drawLines: proc(graphics, pen: pointer, points: ptr PointF, count: int32): GpStatus
      {.stdcall, raises: [].}
    drawArc: proc(graphics, pen: pointer, x, y, width, height, startAngle,
      sweepAngle: float32): GpStatus {.stdcall, raises: [].}
    fillPolygon: proc(graphics, brush: pointer, points: ptr PointF, count,
      fillMode: int32): GpStatus {.stdcall, raises: [].}
    drawPolygon: proc(graphics, pen: pointer, points: ptr PointF, count: int32): GpStatus
      {.stdcall, raises: [].}

const
  StatusOk = 0'i32
  SmoothingModeHighQuality = 4'i32
  SmoothingModeAntiAlias8x8 = 5'i32
  PixelOffsetModeHalf = 4'i32
  LineCapRound = 2'i32
  LineJoinRound = 2'i32
  UnitPixel = 2'i32
  FillModeAlternate = 0'i32
  # "gdiplus.dll" as static data: no heap string, usable from raises: [] procs.
  LibraryName = [0x67'u16, 0x64, 0x69, 0x70, 0x6c, 0x75, 0x73, 0x2e, 0x64,
    0x6c, 0x6c, 0]

proc LoadLibraryW(name: WidePtr): HINSTANCE
  {.stdcall, dynlib: "kernel32.dll", importc, raises: [].}
proc GetProcAddress(module: HINSTANCE, name: cstring): pointer
  {.stdcall, dynlib: "kernel32.dll", importc, raises: [].}
proc FreeLibrary(module: HINSTANCE): BOOL
  {.stdcall, dynlib: "kernel32.dll", importc, raises: [].}
proc Sleep(milliseconds: DWORD)
  {.stdcall, dynlib: "kernel32.dll", importc, raises: [].}

const
  ## Lock-free one-shot publication states of the GDI+ binding.
  GpUndecided = 0'i32
  GpInitializing = 1'i32
  GpReady = 2'i32
  GpUnavailable = 3'i32

var
  gpApi: GdiplusApi
  gpState: Atomic[int32]
  gpToken: uint

proc gpStateLoad(): int32 {.inline, raises: [].} =
  ## Atomic read with acquire semantics: no binding write can move past it.
  gpState.load(moAcquire)

proc gpStateClaim(): bool {.inline, raises: [].} =
  ## 0 -> 1: exactly one thread performs GdiplusStartup for the process.
  var expected = GpUndecided
  gpState.compareExchange(expected, GpInitializing, moAcquireRelease, moAcquire)

proc gpStatePublish(state: int32) {.inline, raises: [].} =
  ## Release the binding: gpApi/gpToken are visible to every later reader.
  gpState.store(state, moRelease)

proc shutdownGdiplus() {.noconv.} =
  ## Process exit only: the token stays valid for every drawing call before it.
  if gpStateLoad() == GpReady and gpApi.shutdown != nil:
    gpApi.shutdown(gpToken)
    gpStatePublish(GpUnavailable)

proc bindApi(module: HINSTANCE): bool =
  var api: GdiplusApi
  var missing = false
  template bindProc(field: untyped, name: static string) =
    api.field = cast[typeof(api.field)](GetProcAddress(module, name))
    if api.field == nil: missing = true
  bindProc(startup, "GdiplusStartup")
  bindProc(shutdown, "GdiplusShutdown")
  bindProc(createFromHdc, "GdipCreateFromHDC")
  bindProc(deleteGraphics, "GdipDeleteGraphics")
  bindProc(setSmoothingMode, "GdipSetSmoothingMode")
  bindProc(setPixelOffsetMode, "GdipSetPixelOffsetMode")
  bindProc(createPath, "GdipCreatePath")
  bindProc(deletePath, "GdipDeletePath")
  bindProc(addPathArc, "GdipAddPathArc")
  bindProc(addPathLine, "GdipAddPathLine")
  bindProc(closePathFigure, "GdipClosePathFigure")
  bindProc(createSolidFill, "GdipCreateSolidFill")
  bindProc(deleteBrush, "GdipDeleteBrush")
  bindProc(createPen1, "GdipCreatePen1")
  bindProc(deletePen, "GdipDeletePen")
  bindProc(setPenStartCap, "GdipSetPenStartCap")
  bindProc(setPenEndCap, "GdipSetPenEndCap")
  bindProc(setPenLineJoin, "GdipSetPenLineJoin")
  bindProc(fillPath, "GdipFillPath")
  bindProc(drawPath, "GdipDrawPath")
  bindProc(fillEllipse, "GdipFillEllipse")
  bindProc(drawEllipse, "GdipDrawEllipse")
  bindProc(drawLines, "GdipDrawLines")
  bindProc(drawArc, "GdipDrawArc")
  bindProc(fillPolygon, "GdipFillPolygon")
  bindProc(drawPolygon, "GdipDrawPolygon")
  if missing: return false
  gpApi = api
  true

proc initializeGdiplus(): bool {.raises: [].} =
  ## Runs exactly once per process, claimed by gpStateClaim().
  let module = LoadLibraryW(unsafeAddr LibraryName[0])
  if module == nil: return false
  if not bindApi(module):
    discard FreeLibrary(module)
    return false
  var input = StartupInput(version: 1)
  var token: uint = 0
  if gpApi.startup(addr token, addr input, nil) != StatusOk:
    gpApi = GdiplusApi()
    # A failed start must not leak the module handle for the process lifetime.
    discard FreeLibrary(module)
    return false
  gpToken = token
  # Registered only after a real token exists, so the exit hook can never call
  # GdiplusShutdown with an uninitialised token.
  try:
    addExitProc(shutdownGdiplus)
  except CatchableError:
    discard # GDI+ still works; the OS reclaims the token at process end.
  true

proc ensureGdiplus(): bool {.raises: [].} =
  ## Lazy, cached and thread safe: one thread performs the binding plus
  ## GdiplusStartup and publishes it through an interlocked state, every other
  ## thread observes the finished state instead of racing a second startup.
  ## A failure is remembered so a missing system library is never probed twice.
  var state = gpStateLoad()
  if state == GpReady: return true
  if state == GpUnavailable: return false
  if state == GpUndecided:
    if gpStateClaim():
      let ok = initializeGdiplus()
      gpStatePublish(if ok: GpReady else: GpUnavailable)
      return ok
  # Another thread owns the initialisation: yield until it publishes instead of
  # drawing with a half-bound API. Bounded, because a wedged claim must not
  # stall painting forever; the GDI fallback still paints correctly.
  for _ in 0 ..< 2000:
    state = gpStateLoad()
    if state != GpInitializing: break
    Sleep(0)
  gpStateLoad() == GpReady

proc argb*(rgb: uint32, alpha: uint8 = 255'u8): uint32 {.inline, raises: [].} =
  ## Opaque-or-translucent ARGB from a 0xRRGGBB colour.
  (uint32(alpha) shl 24) or (rgb and 0x00ffffff'u32)

proc aaAvailable*(): bool {.raises: [].} =
  ## True when the system GDI+ flat API is loaded and started. Callers use it
  ## only for decisions they cannot express through a false draw result.
  ensureGdiplus()

proc openGraphics(dc: HDC): pointer {.raises: [].} =
  if dc == nil or not ensureGdiplus(): return nil
  var graphics: pointer = nil
  if gpApi.createFromHdc(dc, addr graphics) != StatusOk or graphics == nil:
    return nil
  # Prefer 8x8 coverage on GDI+ 1.1. The original library accepts 8x4.
  if gpApi.setSmoothingMode(graphics, SmoothingModeAntiAlias8x8) != StatusOk:
    discard gpApi.setSmoothingMode(graphics, SmoothingModeHighQuality)
  discard gpApi.setPixelOffsetMode(graphics, PixelOffsetModeHalf)
  graphics

proc addRoundRectPath(path: pointer, x, y, width, height,
    radius: float32): bool {.raises: [].} =
  if width <= 0'f32 or height <= 0'f32: return false
  if radius <= 0.5'f32:
    # GdipAddPathArc rejects a zero-diameter arc: a square path keeps the
    # radius-free case pixel exact instead of failing.
    discard gpApi.addPathLine(path, x, y, x + width, y)
    discard gpApi.addPathLine(path, x + width, y, x + width, y + height)
    discard gpApi.addPathLine(path, x + width, y + height, x, y + height)
    discard gpApi.addPathLine(path, x, y + height, x, y)
    discard gpApi.closePathFigure(path)
    return true
  let diameter = radius*2'f32
  discard gpApi.addPathArc(path, x, y, diameter, diameter, 180'f32, 90'f32)
  discard gpApi.addPathLine(path, x + radius, y, x + width - radius, y)
  discard gpApi.addPathArc(path, x + width - diameter, y, diameter, diameter,
    270'f32, 90'f32)
  discard gpApi.addPathLine(path, x + width, y + radius, x + width,
    y + height - radius)
  discard gpApi.addPathArc(path, x + width - diameter, y + height - diameter,
    diameter, diameter, 0'f32, 90'f32)
  discard gpApi.addPathLine(path, x + width - radius, y + height, x + radius,
    y + height)
  discard gpApi.addPathArc(path, x, y + height - diameter, diameter, diameter,
    90'f32, 90'f32)
  discard gpApi.closePathFigure(path)
  true

proc paintRoundRect(graphics: pointer, left, top, right, bottom, radius,
    borderWidth: float32, fillArgb, borderArgb: uint32, doFill,
    doStroke: bool): bool {.raises: [].} =
  var path: pointer = nil
  if gpApi.createPath(FillModeAlternate, addr path) != StatusOk or path == nil:
    return false
  defer: discard gpApi.deletePath(path)
  if not addRoundRectPath(path, left, top, right - left, bottom - top, radius):
    return false
  result = true
  if doFill:
    block:
      var brush: pointer = nil
      if gpApi.createSolidFill(fillArgb, addr brush) != StatusOk or brush == nil:
        return false
      defer: discard gpApi.deleteBrush(brush)
      if gpApi.fillPath(graphics, brush, path) != StatusOk: result = false
  if doStroke:
    block:
      var pen: pointer = nil
      if gpApi.createPen1(borderArgb, max(0.5'f32, borderWidth), UnitPixel,
          addr pen) != StatusOk or pen == nil: return false
      defer: discard gpApi.deletePen(pen)
      if gpApi.drawPath(graphics, pen, path) != StatusOk: result = false

proc aaRoundRect*(dc: HDC, left, top, right, bottom: int32, radiusPx: float32,
    fillArgb, borderArgb: uint32, borderWidthPx = 1.0'f32, fill = true,
    stroke = true): bool {.raises: [].} =
  ## Anti-aliased rounded rectangle. The stroked geometry is inset by half the
  ## pen width so a 1px border stays inside the caller rectangle instead of
  ## being clipped, and the radius is clamped to half the shorter side.
  if not fill and not stroke: return false
  if right <= left or bottom <= top: return false
  let graphics = openGraphics(dc)
  if graphics == nil: return false
  defer: discard gpApi.deleteGraphics(graphics)
  # An opaque matching border is the same solid silhouette. Stroking the
  # inset fill again would double-blend its curved edge.
  let outline = stroke and not (fill and fillArgb == borderArgb and (fillArgb shr 24) == 255)
  let inset = if outline: max(0'f32, borderWidthPx)*0.5'f32 else: 0'f32
  let x = float32(left) + inset
  let y = float32(top) + inset
  let width = float32(right - left) - inset*2'f32
  let height = float32(bottom - top) - inset*2'f32
  if width <= 0'f32 or height <= 0'f32: return false
  var radius = radiusPx - inset
  let limit = min(width, height)*0.5'f32
  if radius > limit: radius = limit
  if radius < 0'f32: radius = 0'f32
  paintRoundRect(graphics, x, y, x + width, y + height, radius, borderWidthPx,
    fillArgb, borderArgb, fill, outline)

proc aaEllipse*(dc: HDC, left, top, right, bottom: int32, fillArgb,
    borderArgb: uint32, borderWidthPx = 1.0'f32, fill = true,
    stroke = true): bool {.raises: [].} =
  if not fill and not stroke: return false
  if right <= left or bottom <= top: return false
  let graphics = openGraphics(dc)
  if graphics == nil: return false
  defer: discard gpApi.deleteGraphics(graphics)
  # An opaque matching border is the same solid silhouette. Stroking the
  # inset fill again would double-blend its curved edge.
  let outline = stroke and not (fill and fillArgb == borderArgb and (fillArgb shr 24) == 255)
  let inset = if outline: max(0'f32, borderWidthPx)*0.5'f32 else: 0'f32
  let x = float32(left) + inset
  let y = float32(top) + inset
  let width = float32(right - left) - inset*2'f32
  let height = float32(bottom - top) - inset*2'f32
  if width <= 0'f32 or height <= 0'f32: return false
  result = true
  if fill:
    block:
      var brush: pointer = nil
      if gpApi.createSolidFill(fillArgb, addr brush) != StatusOk or brush == nil:
        return false
      defer: discard gpApi.deleteBrush(brush)
      if gpApi.fillEllipse(graphics, brush, x, y, width, height) != StatusOk:
        result = false
  if outline:
    block:
      var pen: pointer = nil
      if gpApi.createPen1(borderArgb, max(0.5'f32, borderWidthPx), UnitPixel,
          addr pen) != StatusOk or pen == nil: return false
      defer: discard gpApi.deletePen(pen)
      if gpApi.drawEllipse(graphics, pen, x, y, width, height) != StatusOk:
        result = false

proc aaPolyline*(dc: HDC, points: openArray[(float32, float32)], argb: uint32,
    widthPx: float32, closed = false, fill = false): bool {.raises: [].} =
  ## Round-capped anti-aliased polyline; closed joins the last point back to
  ## the first and, with fill, paints the enclosed area (stars, badges).
  if points.len < 2: return false
  let graphics = openGraphics(dc)
  if graphics == nil: return false
  defer: discard gpApi.deleteGraphics(graphics)
  var vertices = newSeq[PointF](points.len)
  for i, point in points:
    vertices[i] = PointF(x: point[0], y: point[1])
  result = true
  if fill and closed and points.len >= 3:
    block:
      var brush: pointer = nil
      if gpApi.createSolidFill(argb, addr brush) != StatusOk or brush == nil:
        return false
      defer: discard gpApi.deleteBrush(brush)
      if gpApi.fillPolygon(graphics, brush, addr vertices[0],
          int32(vertices.len), FillModeAlternate) != StatusOk: result = false
  block:
    var pen: pointer = nil
    if gpApi.createPen1(argb, max(0.5'f32, widthPx), UnitPixel, addr pen) !=
        StatusOk or pen == nil: return false
    defer: discard gpApi.deletePen(pen)
    discard gpApi.setPenStartCap(pen, LineCapRound)
    discard gpApi.setPenEndCap(pen, LineCapRound)
    discard gpApi.setPenLineJoin(pen, LineJoinRound)
    let status =
      if closed: gpApi.drawPolygon(graphics, pen, addr vertices[0],
        int32(vertices.len))
      else: gpApi.drawLines(graphics, pen, addr vertices[0],
        int32(vertices.len))
    if status != StatusOk: result = false

proc aaArc*(dc: HDC, cx, cy, radiusPx, startDeg, sweepDeg: float32,
    argb: uint32, widthPx: float32): bool {.raises: [].} =
  ## Round-capped anti-aliased circular arc, used by the spinner.
  if radiusPx <= 0'f32: return false
  let graphics = openGraphics(dc)
  if graphics == nil: return false
  defer: discard gpApi.deleteGraphics(graphics)
  block:
    var pen: pointer = nil
    if gpApi.createPen1(argb, max(0.5'f32, widthPx), UnitPixel, addr pen) !=
        StatusOk or pen == nil: return false
    defer: discard gpApi.deletePen(pen)
    discard gpApi.setPenStartCap(pen, LineCapRound)
    discard gpApi.setPenEndCap(pen, LineCapRound)
    result = gpApi.drawArc(graphics, pen, cx - radiusPx, cy - radiusPx,
      radiusPx*2'f32, radiusPx*2'f32, startDeg, sweepDeg) == StatusOk

proc aaDrawIcon*(dc: HDC, icon: ButtonIcon, left, top: int32, scale: float64,
    rgb: uint32, alpha: uint8 = 255'u8): bool {.raises: [].} =
  ## One 16x16 icon from the single platform-neutral geometry source
  ## (icon_paths.iconPrimitives), stroked with round caps on a 16 * scale grid.
  ## Returns false for none, an empty definition or a GDI+ failure, so the
  ## caller can fall back to its GDI polyline path.
  let primitives = iconPrimitives(icon)
  if primitives.len == 0 or scale <= 0.0 or classify(float32(scale)) in
      {fcNan, fcInf, fcNegInf}: return false
  let graphics = openGraphics(dc)
  if graphics == nil: return false
  defer: discard gpApi.deleteGraphics(graphics)
  let factor = float32(scale)
  let originX = float32(left)
  let originY = float32(top)
  # 1.5 device pixels at 100%: thin enough for a 16px grid, never a hairline.
  let strokeWidth = max(1.2'f32, float32(1.5*scale))
  let ink = argb(rgb, alpha)
  result = true
  block:
    var pen: pointer = nil
    if gpApi.createPen1(ink, strokeWidth, UnitPixel, addr pen) != StatusOk or
        pen == nil: return false
    defer: discard gpApi.deletePen(pen)
    discard gpApi.setPenStartCap(pen, LineCapRound)
    discard gpApi.setPenEndCap(pen, LineCapRound)
    discard gpApi.setPenLineJoin(pen, LineJoinRound)
    for primitive in primitives:
      case primitive.kind
      of ipPolyline:
        if primitive.points.len < 2: continue
        var vertices = newSeq[PointF](primitive.points.len)
        for i, point in primitive.points:
          vertices[i] = PointF(x: originX + point.x*factor,
            y: originY + point.y*factor)
        if gpApi.drawLines(graphics, pen, addr vertices[0],
            int32(vertices.len)) != StatusOk: result = false
      of ipPolygon:
        if primitive.points.len < 3: continue
        var vertices = newSeq[PointF](primitive.points.len)
        for i, point in primitive.points:
          vertices[i] = PointF(x: originX + point.x*factor,
            y: originY + point.y*factor)
        if primitive.filled:
          block:
            var brush: pointer = nil
            if gpApi.createSolidFill(ink, addr brush) != StatusOk or
                brush == nil: return false
            defer: discard gpApi.deleteBrush(brush)
            if gpApi.fillPolygon(graphics, brush, addr vertices[0],
                int32(vertices.len), FillModeAlternate) != StatusOk:
              result = false
        if gpApi.drawPolygon(graphics, pen, addr vertices[0],
            int32(vertices.len)) != StatusOk: result = false
      of ipCircle:
        if primitive.r <= 0'f32: continue
        let cx = originX + primitive.cx*factor
        let cy = originY + primitive.cy*factor
        let radius = primitive.r*factor
        if primitive.filled:
          block:
            var brush: pointer = nil
            if gpApi.createSolidFill(ink, addr brush) != StatusOk or
                brush == nil: return false
            defer: discard gpApi.deleteBrush(brush)
            if gpApi.fillEllipse(graphics, brush, cx - radius, cy - radius,
                radius*2'f32, radius*2'f32) != StatusOk: result = false
        if gpApi.drawEllipse(graphics, pen, cx - radius, cy - radius,
            radius*2'f32, radius*2'f32) != StatusOk: result = false
      of ipRect:
        if primitive.w <= 0'f32 or primitive.h <= 0'f32: continue
        let x = originX + primitive.x*factor
        let y = originY + primitive.y*factor
        if not paintRoundRect(graphics, x, y, x + primitive.w*factor,
            y + primitive.h*factor, max(0'f32, primitive.rx*factor),
            strokeWidth, ink, ink, primitive.filled, true): result = false
