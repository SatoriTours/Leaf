when not defined(windows): {.error: "Win32 Canvas cache tests require real Windows".}
import std/[unittest, options, math, strutils]
import leaf
import leaf/[graphics, native_layout]
import leaf/backends/win32/[api, host, canvas]

proc GetPixel(dc: HDC, x, y: int32): DWORD {.stdcall, dynlib: "gdi32.dll", importc, raises: [].}
proc Sleep(milliseconds: DWORD) {.stdcall, dynlib: "kernel32.dll", importc, raises: [].}
proc SetForegroundWindow(window: HWND): BOOL {.stdcall, dynlib: "user32.dll", importc, raises: [].}

const
  BackgroundColor = DWORD(0x00201810) # COLORREF for #101820
  ShapeColor = DWORD(0x00B0D55E) # COLORREF for #5ED5B0

proc groupedFrame(offset: float64, alpha = 1.0, singleCircle = false,
    radius = 18.0): CanvasFrame =
  let b = newCanvasBuilder(some(vec2(200, 120)), color("#101820"))
  b.beginGroup(groupTransform(translate = vec2(offset, 12)))
  if singleCircle:
    b.addCircle(vec2(30, 30), radius, paint(fill = some(Color(r: 0.37, g: 0.84, b: 0.69, a: alpha))))
  else:
    b.addRect(vec2(4, 4), vec2(72, 52), 8, paint(fill = some(color("#1B2936"))))
    b.addCircle(vec2(36, 30), 16, paint(fill = some(color("#5ED5B0"))))
  b.endGroup()
  b.finishFrame()

proc quietFrame(): CanvasFrame =
  let b = newCanvasBuilder(some(vec2(200, 120)), color("#101820"))
  b.addCircle(vec2(100, 60), 24, paint(fill = some(color("#5ED5B0"))))
  b.finishFrame()

proc transformFrame(tx: float64, scale = 1.0, alpha = 1.0): CanvasFrame =
  let base = color("#5ED5B0")
  let ink = Color(r: base.r, g: base.g, b: base.b, a: float32(alpha))
  let b = newCanvasBuilder(some(vec2(200, 120)), color("#101820"))
  b.beginGroup(groupTransform(translate = vec2(tx, 60), scale = vec2(scale, scale)))
  b.addCircle(vec2(0, 0), 12, paint(fill = some(ink)))
  b.endGroup()
  b.finishFrame()

proc guarded(surface: CanvasSurface, frame: CanvasFrame) =
  surface.prepareFrame(frame)
  check surface.presentPrepared()
  surface.acceptPrepared()

proc screenPixel(window: HWND, clientX, clientY: int32): DWORD =
  var point = POINT(x: clientX, y: clientY)
  check ClientToScreen(window, addr point) != 0
  let screen = GetDC(nil)
  check screen != nil
  try: GetPixel(screen, point.x, point.y)
  finally: discard ReleaseDC(nil, screen)

proc waitScreenPixel(window: HWND, clientX, clientY: int32, expected: DWORD): bool =
  for attempt in 0..<40:
    if screenPixel(window, clientX, clientY) == expected: return true
    Sleep(10)
  false

proc clientMetrics(window: HWND): tuple[width, height: int32] =
  var rect: RECT
  check GetClientRect(window, addr rect) != 0
  (rect.right - rect.left, rect.bottom - rect.top)

proc openCacheSurface(window: Win32Host): tuple[surface: CanvasSurface, testSoftware: bool] =
  let attempt = newCanvasSurfaceAttemptForTest(window.windowHandle, CanvasRenderer.hardware)
  if attempt.status >= 0 and attempt.surface != nil:
    return (attempt.surface, false)
  if attempt.status == CanvasHardwareUnavailableStatus:
    echo "D2D_HARDWARE_UNAVAILABLE: running cache contract on the test-only D2D software target"
    return (newCanvasSurfaceCachedSoftwareForTest(window.windowHandle), true)
  raise newException(UiError,
    "unexpected Direct2D hardware target failure: HRESULT 0x" &
    toHex(cast[uint32](attempt.status), 8))

when defined(leafProtocolProbes):
  suite "Win32 Canvas cache and composition contract":
    test "static scene cache reuses full-target pixels without replaying commands":
      let baseline = canvasResourceCounts()
      let window = createHost("Canvas cache static", DipSize(width: 260, height: 180))
      let opened = openCacheSurface(window)
      let surface = opened.surface
      defer:
        surface.close()
        window.destroyHost()
        check canvasResourceCounts() == baseline
      discard SetForegroundWindow(window.windowHandle)
      let metrics = clientMetrics(window.windowHandle)
      let frame = quietFrame()
      guarded(surface, frame)
      let centerX = metrics.width div 2
      let centerY = metrics.height div 2
      check waitScreenPixel(window.windowHandle, centerX, centerY, ShapeColor)
      check waitScreenPixel(window.windowHandle, 2, 2, BackgroundColor)
      let first = surface.diagnostics()
      check first.directDraws >= 1
      check surface.paintAccepted()
      check surface.paintAccepted()
      let cached = surface.diagnostics()
      check cached.cacheMisses > first.cacheMisses
      check cached.cacheHits >= 2
      check canvasResourceCounts().cacheTargets >= 1
      check waitScreenPixel(window.windowHandle, centerX, centerY, ShapeColor)
      check waitScreenPixel(window.windowHandle, 2, 2, BackgroundColor)

    test "translate scale and opacity composite with pixel and cache-size checks":
      let baseline = canvasResourceCounts()
      let window = createHost("Canvas cache composite", DipSize(width: 280, height: 200))
      let opened = openCacheSurface(window)
      let surface = opened.surface
      defer:
        surface.close()
        window.destroyHost()
        check canvasResourceCounts() == baseline
      discard SetForegroundWindow(window.windowHandle)
      let metrics = clientMetrics(window.windowHandle)
      let scale = min(float64(metrics.width) / 200.0, float64(metrics.height) / 120.0)
      let centerX = metrics.width div 2
      let centerY = metrics.height div 2
      let offset = proc(designX: float64): int32 =
        int32(round(float64(centerX) + (designX - 100.0) * scale))
      guarded(surface, transformFrame(100.0))
      check waitScreenPixel(window.windowHandle, centerX, centerY, ShapeColor)
      let beforeTransform = surface.diagnostics()
      guarded(surface, transformFrame(120.0))
      let transformed = surface.diagnostics()
      check transformed.compositeDraws > beforeTransform.compositeDraws
      check transformed.cacheMisses > beforeTransform.cacheMisses
      # Local bitmap uses ceil pixel extent, rounded to the exact destination bounds.
      check transformed.cacheItemWidth == int32(ceil(24.0 * scale + 3.0))
      check transformed.cacheItemHeight == int32(ceil(24.0 * scale + 3.0))
      let newX = offset(120.0)
      check waitScreenPixel(window.windowHandle, newX, centerY, ShapeColor)
      check waitScreenPixel(window.windowHandle, centerX, centerY, BackgroundColor)
      # Scale up: a point outside the old radius becomes covered in the same cache.
      guarded(surface, transformFrame(120.0, scale = 1.5))
      let scaled = surface.diagnostics()
      check scaled.compositeDraws > transformed.compositeDraws
      let edgeX = offset(135.0)
      check waitScreenPixel(window.windowHandle, edgeX, centerY, ShapeColor)
      # Uniform opacity on a single painted primitive uses normalized bitmap opacity.
      guarded(surface, transformFrame(120.0, scale = 1.5, alpha = 0.5))
      Sleep(30)
      let blended = screenPixel(window.windowHandle, newX, centerY)
      check blended != ShapeColor
      check blended != BackgroundColor
      let beforeOpacityHit = surface.diagnostics()
      guarded(surface, transformFrame(120.0, scale = 1.5, alpha = 0.25))
      let opacityHit = surface.diagnostics()
      check opacityHit.compositeDraws > beforeOpacityHit.compositeDraws
      check opacityHit.cacheMisses == beforeOpacityHit.cacheMisses
      Sleep(30)
      let faint = screenPixel(window.windowHandle, newX, centerY)
      check faint != ShapeColor and faint != BackgroundColor and faint != blended

    test "bounded cache skips over-capacity work instead of thrashing evictions":
      let baseline = canvasResourceCounts()
      let window = createHost("Canvas cache quota", DipSize(width: 260, height: 180))
      let opened = openCacheSurface(window)
      let surface = opened.surface
      defer:
        surface.close()
        window.destroyHost()
        check canvasResourceCounts() == baseline
      for i in 0..<28:
        let offset = float64((i mod 4) * 30)
        let radius = 10.0 + float64(i)
        guarded(surface, groupedFrame(offset, singleCircle = true, radius = radius))
        guarded(surface, groupedFrame(offset + 7, singleCircle = true, radius = radius))
      let counts = canvasResourceCounts()
      check counts.cacheTargets <= 24
      check counts.cacheBitmaps <= 24
      # Once full, repeating a new over-capacity working set must not evict/recreate.
      let missesAtFull = surface.diagnostics().cacheMisses
      let targetsAtFull = counts.cacheTargets
      guarded(surface, groupedFrame(10, singleCircle = true, radius = 99.0))
      for i in 0..<4:
        guarded(surface, groupedFrame(20 + float64(i), singleCircle = true, radius = 99.0))
      check surface.diagnostics().cacheMisses == missesAtFull
      check canvasResourceCounts().cacheTargets == targetsAtFull
      # Device loss clears all compatible cache surfaces and repaints accepted once.
      let beforeLoss = surface.diagnostics()
      let generation = surface.frameId
      surface.failNextDrawForTest(cast[int32](0x8899000C'u32))
      surface.handlePaint(busy = false)
      check surface.needsRebuild
      check surface.frameId == generation
      surface.recoverOnce()
      check not surface.needsRebuild
      check not surface.diagnostics().faulted
      check surface.frameId == generation + 1
      check canvasResourceCounts().cacheTargets == 0
      check surface.diagnostics().drawAttempts > beforeLoss.drawAttempts

    test "test cached software charges cache metadata and text frames bypass cache":
      let baseline = canvasResourceCounts()
      let window = createHost("Canvas cache budget", DipSize(width: 240, height: 160))
      defer:
        window.destroyHost()
        check canvasResourceCounts() == baseline
      let b = newCanvasBuilder(some(vec2(200, 120)), color("#101820"))
      b.addText("Leaf text", vec2(20, 20), 16, color("#FFFFFF"))
      let textFrame = b.finishFrame()
      let formal = newCanvasSurface(window.windowHandle, CanvasRenderer.software)
      formal.prepareFrame(textFrame)
      check formal.presentPrepared()
      formal.acceptPrepared()
      let formalBytes = formal.diagnostics.ownedDataBytes
      formal.close()
      let cached = newCanvasSurfaceCachedSoftwareForTest(window.windowHandle)
      cached.prepareFrame(textFrame)
      check cached.presentPrepared()
      cached.acceptPrepared()
      check cached.diagnostics.ownedDataBytes > formalBytes
      check cached.paintAccepted()
      check cached.paintAccepted()
      let diagnostics = cached.diagnostics()
      check diagnostics.cacheHits == 0
      check diagnostics.cacheMisses == 0
      check diagnostics.cacheItemWidth == 0
      check canvasResourceCounts().cacheTargets == 0
      cached.close()

    test "formal software renderer keeps direct replay and no cache resources":
      let baseline = canvasResourceCounts()
      let window = createHost("Canvas cache software", DipSize(width: 240, height: 160))
      let surface = newCanvasSurface(window.windowHandle, CanvasRenderer.software)
      defer:
        surface.close()
        window.destroyHost()
        check canvasResourceCounts() == baseline
      guarded(surface, groupedFrame(20))
      check surface.paintAccepted()
      check surface.paintAccepted()
      let diagnostics = surface.diagnostics()
      check diagnostics.cacheHits == 0
      check diagnostics.cacheMisses == 0
      check diagnostics.compositeDraws == 0
      check diagnostics.directDraws >= 3
      check canvasResourceCounts().cacheTargets == 0
      check canvasResourceCounts().cacheBitmaps == 0
