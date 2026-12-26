## Shared fixture and the cold hand-off budget case body.
##
## `scripts/test_win32.nim` compiles and runs every `tests/windows/test_*.nim`
## in its own process. The body lives here so the ordinary list suite keeps its
## warm coverage and `test_win32_lists_cold.nim` can run the same assertions as
## the only test in a process that created no Win32 window before it.
import ../fixture_app
when not defined(windows): {.error: "Real Win32 list suite requires Windows".}
import std/[unittest, widestrs, algorithm, sequtils, strutils]
import leaf/[core, widgets, backend_session, native_layout,
  ui_thread]
import leaf/backends/win32/[api, calls, host, backend]
import ./cold_platform_control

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
  if lines == cast[UINT](WHEEL_PAGESCROLL): return -1   # page scroll policy
  int(lines)

type
  FailureSink* = ref object
    ## Collects explicit failures across the closures the cold case uses. A ref
    ## keeps the closures capture-safe while the decision stays in the test
    ## scope, where unittest can mark the test FAILED.
    items*: seq[string]

proc noteFailure*(sink: FailureSink, condition: bool, message: string) =
  if not condition: sink.items.add(message)

proc runTurn*(f: Fixture, sink: FailureSink, body: proc()) =
  f.h.setSafeTick(proc() =
    body()
    f.h.requestClose())
  noteFailure(sink, f.h.pump() == 0, "host pump returned a non-zero code")

proc runTurn*(f: Fixture, body: proc()) =
  ## Compatibility overload for the untouched warm suite: identical behaviour to
  ## before this refactor (its failures keep their pre-existing reporting).
  let ignored = FailureSink()
  runTurn(f, ignored, body)
  for failure in ignored.items:
    echo "warm_failure: ", failure
    check false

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
  ColdGrowthBudget* = 2     ## approved per-resource allowance over the platform

proc exerciseListFrame*(f: Fixture, hostWindow: HWND, sink: FailureSink) =
  ## One full scroll/hand-off frame with the frozen row-topology assertions.
  ## Conditions are unchanged; each one reports into the caller's failure list
  ## so a failure cannot be printed as "Check failed" under an outer [OK].
  runTurn(f, sink, proc() =
    f.settle()
    let ports = viewports(f.h)
    noteFailure(sink, ports.len == 1,
      "viewport count " & $ports.len & " (expected 1)")
    if ports.len != 1: return   # never touch an unverified viewport handle
    let port = ports[0]
    let beforeCold = f.win.diagnostics.creates
    scrollTo(port, SB_PAGEDOWN)
    f.settle()
    noteFailure(sink,
      int(f.win.diagnostics.creates - beforeCold) <= NodesPerRow * (VisibleRows + 1),
      "cold hand-off created " & $(f.win.diagnostics.creates - beforeCold) &
        " row nodes (budget " & $(NodesPerRow * (VisibleRows + 1)) & ")")
    let warmCreates = f.win.diagnostics.creates
    for round in 0 ..< 3:
      scrollTo(port, SB_PAGEDOWN)
      f.settle()
      scrollTo(port, SB_TOP)
      f.settle()
    noteFailure(sink,
      int(f.win.diagnostics.creates - warmCreates) <= NodesPerRow * (VisibleRows + 1),
      "warm scroll created " & $(f.win.diagnostics.creates - warmCreates) & " row nodes")
    noteFailure(sink, f.win.diagnostics.reusedRows > 0,
      "no parked row was reused")
    noteFailure(sink, descendants(hostWindow).len <= ChildBudget,
      "visible children " & $descendants(hostWindow).len & " exceed " & $ChildBudget)
    noteFailure(sink, f.win.diagnostics.parkedRows <= PoolBudgetRows,
      "parked rows " & $f.win.diagnostics.parkedRows & " exceed " & $PoolBudgetRows))

proc runColdHandOffCase*() =
  ## Warm-process case: one extra full mount in an already-initialised process.
  ## The frozen +2 allowance applies here because the platform's own first-use
  ## cost was paid before this case started. Cold processes use
  ## `runColdPlatformRelativeCase` instead.
  let warmSink = FailureSink()
  let before = sampleResources()
  check before.ok
  if not before.ok:
    echo "warm resource sampling failed: ", before.reason
  else:
    let f = mounted(listRender)
    defer: f.h.destroyHost()            # idempotent; also the failure owner
    let hostWindow = f.h.windowHandle   # saved before any close
    exerciseListFrame(f, hostWindow, warmSink)
    # Close: only the saved HWND is inspected; live getters must not be called
    # after destroyHost, and no EnumChildWindows on a dead/nil handle.
    let childrenLive = descendants(hostWindow).len
    f.h.destroyHost()
    check f.h.resourcesReleasedInternal()
    check childrenLive <= ChildBudget
    check IsWindow(hostWindow) == 0
    for failure in warmSink.items:
      echo "warm_failure: ", failure
      check false
    let after = sampleResources()
    check after.ok
    if not after.ok:
      echo "warm post-close sampling failed: ", after.reason
    else:
      check after.user - before.user <= 2
      check after.gdi - before.gdi <= 2

type
  ClosedCycle* = object
    afterUser*: int
    afterGdi*: int
    childrenLive*: int

proc closeCycle(f: Fixture, hostWindow: HWND,
                sink: FailureSink): ClosedCycle =
  ## Full close with the frozen protocol/window assertions. The HWND is the one
  ## captured before the turn; every condition reports into the caller's list,
  ## and a failed sample still yields -1 sentinels that no budget consumes.
  result.childrenLive = descendants(hostWindow).len
  f.h.destroyHost()
  noteFailure(sink, f.h.resourcesReleasedInternal(),
    "host close protocol did not complete")
  noteFailure(sink, result.childrenLive <= ChildBudget,
    "children after close " & $result.childrenLive & " exceed " & $ChildBudget)
  noteFailure(sink, IsWindow(hostWindow) == 0,
    "host window survived the close")
  let sample = sampleResources()
  if not sample.ok:
    sink.items.add("cycle close sampling failed: " & sample.reason)
    result.afterUser = -1
    result.afterGdi = -1
    return
  result.afterUser = sample.user
  result.afterGdi = sample.gdi

proc runColdPlatformRelativeCase*(): seq[string] =
  ## Approved cold guard. Returns the failure messages; the caller asserts them
  ## in the test's own lexical scope, so a failed measurement can never be
  ## reported as "[OK] with exit 1".
  ##
  ## The platform control keeps the first cycle's delta as the only budget. When
  ## its second cycle grew, the control itself observes two further cycles and
  ## only accepts a settled platform; later cycles never widen the allowance.
  ## Leaf's own cold baseline stays before any mount, and its three closed
  ## cycles may not grow over the first close.
  let parserIssue = parserSelfCheck()
  echo "cold_budget parser_self_check=", (if parserIssue.len == 0: "ok" else: parserIssue)
  if parserIssue.len > 0:
    result.add("parser self-check: " & parserIssue)
    return
  let control = measureColdPlatformControl()
  if not control.ok:
    result.add("cold_platform_control invalid: " & control.reason)
    return
  let baseline = sampleResources()
  if not baseline.ok:
    result.add("leaf cold baseline sampling failed: " & baseline.reason)
    return
  let sink = FailureSink()
  var closed: seq[ClosedCycle]
  for cycle in 1 .. 3:
    let f = mounted(listRender)
    defer: f.h.destroyHost()   # idempotent; releases even if the turn throws
    # Captured before the turn: after close the live getter must not be used.
    let hostWindow = f.h.windowHandle
    exerciseListFrame(f, hostWindow, sink)
    let after = closeCycle(f, hostWindow, sink)
    if after.afterUser < 0 or after.afterGdi < 0:
      result.add("cycle " & $cycle & " ended without a valid resource reading")
      result.add(sink.items)
      return
    closed.add(after)
    if cycle > 1:
      if after.afterUser > closed[0].afterUser:
        result.add("leaf cycle " & $cycle & " USER " & $after.afterUser &
          " grew over the first close " & $closed[0].afterUser)
      if after.afterGdi > closed[0].afterGdi:
        result.add("leaf cycle " & $cycle & " GDI " & $after.afterGdi &
          " grew over the first close " & $closed[0].afterGdi)
  result.add(sink.items)
  let leafUser = closed[0].afterUser - baseline.user
  let leafGdi = closed[0].afterGdi - baseline.gdi
  echo "cold_budget baseline_user=", baseline.user, " baseline_gdi=", baseline.gdi,
    " platform_settled=", control.settled,
    " platform_before_user=", control.beforeUser, " platform_before_gdi=", control.beforeGdi,
    " platform_after_user=", control.afterUser, " platform_after_gdi=", control.afterGdi,
    " platform_second_after_user=", control.secondAfterUser,
    " platform_second_after_gdi=", control.secondAfterGdi,
    " platform_delta_user=", control.userDelta, " platform_delta_gdi=", control.gdiDelta,
    " leaf_delta_user=", leafUser, " leaf_delta_gdi=", leafGdi,
    " excess_user=", leafUser - control.userDelta,
    " excess_gdi=", leafGdi - control.gdiDelta,
    " cycle_after_user=", closed.mapIt(it.afterUser).join(","),
    " cycle_after_gdi=", closed.mapIt(it.afterGdi).join(",")
  if leafUser < 0:
    result.add("leaf USER delta is negative: " & $leafUser)
  if leafGdi < 0:
    result.add("leaf GDI delta is negative: " & $leafGdi)
  if leafUser - control.userDelta > ColdGrowthBudget:
    result.add("leaf USER excess " & $(leafUser - control.userDelta) &
      " over budget " & $ColdGrowthBudget)
  if leafGdi - control.gdiDelta > ColdGrowthBudget:
    result.add("leaf GDI excess " & $(leafGdi - control.gdiDelta) &
      " over budget " & $ColdGrowthBudget)
