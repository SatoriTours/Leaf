when not defined(windows): {.error: "Win32 partial invalidation tests require real Windows".}
import std/unittest
import leaf
import leaf/components
import leaf/[native_layout, backend_session, ui_thread]
import leaf/backends/win32/[api, host, backend, canvas]

proc UpdateWindow(window: HWND): BOOL {.stdcall, dynlib: "user32.dll", importc, raises: [].}

component DualCanvasPage:
  state:
    caption = "aa"
    radius = 12.0
    tall = false
  view:
    column:
      text caption:
        key: "caption"
      canvas:
        key: "first"
        height: (if tall: 140 else: 100)
        viewBox: (120, 100)
        circle:
          key: "first-dot"
          center: (60, 50)
          radius: radius
          fill: "#5ED5B0"
      canvas:
        key: "second"
        height: 100
        viewBox: (120, 100)
        rect:
          key: "second-box"
          position: (10, 10)
          size: (100, 80)
          fill: "#223344"
      button "layout":
        key: "layout"
        onClick: caption = (if caption == "aa": "bb" else: "aa")
      button "draw":
        key: "draw"
        onClick: radius += 2.0
      button "resize":
        key: "resize"
        onClick: tall = not tall

suite "Win32 targeted Canvas invalidation":
  test "unrelated layout and pure visual changes do not repaint other canvases":
    let baseline = canvasResourceCounts()
    let activity = newUiScopeActivity()
    let runtime = newRuntime(guardUiApplication(
      componentApplication(component(DualCanvasPage, ()), "Partial invalidation", 360, 430),
      proc(): uint64 = uint64(GetCurrentThreadId()), activity))
    let window = createHost("Partial invalidation", DipSize(width: 360, height: 430))
    window.setStartupScope(proc(): bool = activity.busy or runtime.installingUpdate)
    let win = newWin32Backend(window, renderer = CanvasRenderer.software)
    let session = win.attachWin32Backend(runtime)
    let first = session.handleFor(runtime.find("first").id)
    let second = session.handleFor(runtime.find("second").id)
    defer:
      window.destroyHost()
      runtime.closeRuntime()
      check canvasResourceCounts() == baseline
    check win.canvasDiagnostics(first).successfulDraws > 0
    check win.canvasDiagnostics(second).successfulDraws > 0
    let layouts = win.diagnostics.layouts
    let firstDraws = win.canvasDiagnostics(first).successfulDraws
    let secondDraws = win.canvasDiagnostics(second).successfulDraws

    check runtime.dispatch("layout", Event(kind: click))
    check win.diagnostics.layouts > layouts
    check win.canvasDiagnostics(first).successfulDraws == firstDraws
    check win.canvasDiagnostics(second).successfulDraws == secondDraws

    let afterLayout = win.diagnostics.layouts
    check runtime.dispatch("draw", Event(kind: click))
    check win.diagnostics.layouts == afterLayout
    check win.canvasDiagnostics(first).successfulDraws > firstDraws
    check win.canvasDiagnostics(second).successfulDraws == secondDraws

    let firstAfterDraw = win.canvasDiagnostics(first).successfulDraws
    check runtime.dispatch("resize", Event(kind: click))
    check win.diagnostics.layouts > afterLayout
    check win.canvasDiagnostics(first).successfulDraws > firstAfterDraw
    check win.canvasDiagnostics(second).successfulDraws == secondDraws

    # System exposure still paints only the exposed canvas through WM_PAINT.
    when defined(leafProtocolProbes):
      let exposed = win.canvasDiagnostics(first).successfulDraws
      let firstWindow = win.canvasWindowForTest(first)
      check firstWindow != nil
      check InvalidateRect(firstWindow, nil, 0) != 0
      check UpdateWindow(firstWindow) != 0
      check win.canvasDiagnostics(first).successfulDraws > exposed
      check win.canvasDiagnostics(second).successfulDraws == secondDraws

  test "turns without command editors never scan ordinary controls":
    let activity = newUiScopeActivity()
    let runtime = newRuntime(guardUiApplication(
      componentApplication(component(DualCanvasPage, ()), "Editor scan", 360, 430),
      proc(): uint64 = uint64(GetCurrentThreadId()), activity))
    let window = createHost("Editor scan", DipSize(width: 360, height: 430))
    window.setStartupScope(proc(): bool = activity.busy or runtime.installingUpdate)
    let win = newWin32Backend(window, renderer = CanvasRenderer.software)
    let session = win.attachWin32Backend(runtime)
    defer:
      window.destroyHost()
      runtime.closeRuntime()
    discard session
    when defined(leafProtocolProbes):
      for i in 0..<5:
        win.safeListTurn()
      check win.diagnostics.commandEditorVisits == 0
