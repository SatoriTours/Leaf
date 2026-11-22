## Shared fixture and the cold hand-off budget case body.
##
## `scripts/test_win32.nim` compiles and runs every `tests/windows/test_*.nim`
## in its own process. The body lives here so the ordinary list suite keeps its
## warm coverage and `test_win32_lists_cold.nim` can run the same assertions as
## the only test in a process that created no Win32 window before it.
import ../fixture_app
when not defined(windows): {.error: "Real Win32 list suite requires Windows".}
import std/[unittest, widestrs, algorithm]
import leaf/[core, widgets, backend_session, native_layout,
  ui_thread]
import leaf/backends/win32/[api, calls, host, backend]

var enumerated: seq[HWND]
proc collect(window: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  enumerated.add(window)
  1
proc descendants*(parent: HWND): seq[HWND] =
  enumerated.setLen(0)
  discard EnumChildWindows(parent, collect, 0)
  enumerated
proc nativeText*(window: HWND): string =
  let size = GetWindowTextLengthW(window) + 1
  let value = newWideCString(int(size))
  discard GetWindowTextW(window, cast[WidePtr](unsafeAddr value[0]), size)
  $value
proc nativeClass*(window: HWND): string =
  let value = newWideCString(256)
  discard GetClassNameW(window, cast[WidePtr](unsafeAddr value[0]), 256)
  $value
proc styleOf*(window: HWND): uint32 =
  uint32(GetWindowLongW(window, GWL_STYLE))
proc openHost(): Win32Host = createHost("T2 lists", DipSize(width: 480, height: 320))

type Fixture = tuple[h: Win32Host, win: Win32Backend, s: BackendSession,
                     runtime: Runtime, activity: UiScopeActivity]

proc mounted*(render: proc(): Node, c: Win32Calls = systemWin32Calls()): Fixture =
  let activity = newUiScopeActivity()
  let runtime = newRuntime(guardUiApplication(
    fixtureApplication(render, "T2 lists", 480, 320),
    proc(): uint64 = uint64(GetCurrentThreadId()), activity))
  let h = openHost()
  h.setStartupScope(proc(): bool =
    activity.busy or runtime.installingUpdate or runtime.installingHook)
  let win = newWin32Backend(h, c)
  let session = win.attachWin32Backend(runtime)
  win.bindSession(session)
  h.bindSession(session, proc(): bool = activity.busy)
  (h, win, session, runtime, activity)


const
  RowHeight* = 24.0
  ItemCount* = 200

proc compoundRow(index: int): Node =
  ## One compound row: text + button + checkbox, so the row subtree is not a
  ## single native control.
  row(@[
    text("item " & $index, key = "label"),
    button("act " & $index, key = "button"),
    checkbox("chk " & $index, false, key = "check")], key = "row")

proc listRender*(): Node =
  var keys: seq[string]
  for index in 0 ..< ItemCount: keys.add($index)
  # Explicit finite viewport: 120 DIP / 24 DIP row height = 5 visible rows.
  column(@[virtualList("list", keys, proc(index: int): Node = compoundRow(index),
    rowHeight = RowHeight, overscan = 0,
    styles = style({"height": "120"}))], key = "root")

proc viewports*(h: Win32Host): seq[HWND] =
  for window in descendants(h.windowHandle):
    if (styleOf(window) and WS_VSCROLL) != 0: result.add(window)

proc rowRoots*(viewport: HWND): seq[HWND] =
  ## Row roots are the direct children of the viewport window.
  for window in descendants(viewport):
    if GetParent(window) == viewport: result.add(window)

proc clippedRows*(viewport: HWND): seq[tuple[y: int32, text: string]] =
  ## Row roots that are actually shown inside the viewport client area. Hidden
  ## parked rows and protected rows scrolled out of the clip are not "visible".
  var client: RECT
  check GetClientRect(viewport, addr client) != 0
  for rowWindow in rowRoots(viewport):
    if IsWindowVisible(rowWindow) == 0: continue
    var rect: RECT
    if GetWindowRect(rowWindow, addr rect) == 0: continue
    var corners = [POINT(x: rect.left, y: rect.top), POINT(x: rect.right, y: rect.bottom)]
    discard MapWindowPoints(nil, viewport, addr corners[0], 2)
    if corners[1].y <= 0 or corners[0].y >= client.bottom: continue
    var label = ""
    for child in descendants(rowWindow):
      if GetParent(child) != rowWindow: continue
      let value = nativeText(child)
      if value.len > 0: label = value; break
    result.add((corners[0].y, label))
  result.sort(proc(a, b: tuple[y: int32, text: string]): int = cmp(a.y, b.y))

proc orderedRowTexts*(viewport: HWND): seq[string] =
  for item in clippedRows(viewport): result.add(item.text)

proc hiddenRowRoots*(viewport: HWND): int =
  ## Hidden rows are parked slots or protected rows outside the clip; they are
  ## bounded, not destroyed, and never counted as visible.
  for rowWindow in rowRoots(viewport):
    if IsWindowVisible(rowWindow) == 0: inc result

proc settle*(f: Fixture) =
  ## The production safe turn itself: events -> viewport facts -> bounded drain
  ## -> one geometry pass. The test never substitutes its own ordering.
  f.win.safeListTurn()

proc systemWheelLines*(host: Win32Host): int =
  ## Read-only system policy for one wheel notch, queried with the plain
  ## `SystemParametersInfoW`: the ForDpi variant does not support
  ## `SPI_GETWHEELSCROLLLINES` and would silently report its fallback. Only the
  ## named GET action is used, param and flags are 0, and the user's
  ## configuration is never modified. `host` is kept for call-site stability but
  ## the line count is not a per-DPI quantity.
  discard host
  var lines: UINT = 3
  if SystemParametersInfoW(SPI_GETWHEELSCROLLLINES, 0'u32, addr lines,
      0'u32) == 0:
    return 3
  if int32(lines) == WHEEL_PAGESCROLL: return -1   # page scroll policy
  int(lines)

proc runTurn*(f: Fixture, body: proc()) =
  f.h.setSafeTick(proc() =
    body()
    f.h.requestClose())
  check f.h.pump() == 0

proc userObjects(): DWORD = GetGuiResources(GetCurrentProcess(), 1)  # USER
proc gdiObjects(): DWORD = GetGuiResources(GetCurrentProcess(), 0)   # GDI

proc scrollTo*(port: HWND, code: int) =
  discard SendMessageW(port, WM_VSCROLL, WPARAM(code), 0)

proc visibleRowTexts*(port: HWND): seq[string] =
  for item in clippedRows(port): result.add(item.text)

proc rowWindowOf*(port: HWND, text: string): HWND =
  for rowWindow in rowRoots(port):
    if IsWindowVisible(rowWindow) == 0: continue
    for child in descendants(rowWindow):
      if GetParent(child) == rowWindow and nativeText(child) == text:
        return rowWindow

proc childWindowOf*(port: HWND, rowText, text: string): HWND =
  let rowWindow = rowWindowOf(port, rowText)
  if rowWindow == nil: return nil
  for child in descendants(rowWindow):
    if child != rowWindow and nativeText(child) == text: return child

const
  NodesPerRow = 4          ## compoundRow: row + text + button + checkbox
  VisibleRows* = 5          ## 120 DIP viewport / 24 DIP row height
  PoolBudgetRows = 8       ## RowPool.MaxParkedRows
  ChildBudget = NodesPerRow * (VisibleRows + PoolBudgetRows) + 8
    ## live visible rows + one bounded pool of parked rows + list/host windows.

template runColdHandOffCase*() =
  ## Cold hand-off growth must stay bounded, then repeats stay flat.
  let userBaseline = userObjects()
  let gdiBaseline = gdiObjects()
  let f = mounted(listRender)
  defer: f.h.destroyHost()            # idempotent; also the failure owner
  let hostWindow = f.h.windowHandle   # saved before any close
  let childrenCold = descendants(hostWindow).len
  let createsCold = f.win.diagnostics.creates
  runTurn(f, proc() =
    f.settle()
    let ports = viewports(f.h)
    check ports.len == 1
    if ports.len != 1: return
    let port = ports[0]
    # Cold first hand-off may create one extra frame of rows (prepare must not
    # steal rows that are still visible in the accepted frame).
    let beforeCold = f.win.diagnostics.creates
    scrollTo(port, SB_PAGEDOWN)
    f.settle()
    check int(f.win.diagnostics.creates - beforeCold) <=
      NodesPerRow * (VisibleRows + 1)
    # Warm: repeated same-signature frames must reuse, not create.
    let warmCreates = f.win.diagnostics.creates
    for round in 0 ..< 3:
      scrollTo(port, SB_PAGEDOWN)
      f.settle()
      scrollTo(port, SB_TOP)
      f.settle()
    check int(f.win.diagnostics.creates - warmCreates) <=
      NodesPerRow * (VisibleRows + 1)
    check f.win.diagnostics.reusedRows > 0
    # Bounded native resources across repeated hand-offs: live + one pool +
    # list/host windows, never an unbounded cache of scrolled rows.
    check descendants(hostWindow).len <= ChildBudget
    check f.win.diagnostics.parkedRows <= PoolBudgetRows)
  # Close: only the saved HWND is inspected; live getters must not be called
  # after destroyHost, and no EnumChildWindows on a dead/nil handle.
  let childrenLive = descendants(hostWindow).len
  f.h.destroyHost()
  check f.h.resourcesReleasedInternal()
  check childrenLive <= ChildBudget
  check IsWindow(hostWindow) == 0
  check userObjects() <= userBaseline + 2
  check gdiObjects() <= gdiBaseline + 2

