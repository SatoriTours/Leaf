when not defined(windows): {.error: "Adaptive refresh tests require real Windows".}
import std/[unittest, monotimes, times]
import leaf
import leaf/components
import leaf/[native_layout, backend_session, ui_thread, frame_clock]
import leaf/backends/win32/[api, calls, host, backend, canvas]

component LongClock:
  animation:
    x = tween(0.0, 1000.0, duration=10000.ms, autoplay=true)
  view:
    canvas:
      key: "canvas"
      height: 80
      viewBox: (200, 80)
      circle:
        center: (x + 20, 40)
        radius: 10
        fill: "#5ED5B0"

type RefreshFixture = object
  window: Win32Host
  runtime: Runtime
  draws: proc(): uint64 {.closure.}

proc startRefresh(calls: Win32Calls): RefreshFixture =
  let activity = newUiScopeActivity()
  let app = componentApplication(component(LongClock, ()), "Leaf adaptive refresh", 320, 200)
  let rt = newRuntime(guardUiApplication(app, proc(): uint64 = uint64(GetCurrentThreadId()), activity))
  let window = createHost("Leaf adaptive refresh", DipSize(width: 320, height: 200), calls)
  window.setStartupScope(proc(): bool = activity.busy or rt.installingUpdate or rt.installingHook)
  let native = newWin32Backend(window, renderer = CanvasRenderer.software)
  let session = native.attachWin32Backend(rt)
  native.bindSession(session)
  window.bindSession(session, proc(): bool = activity.busy)
  window.setSafeTick(proc() = native.safeListTurn())
  let handle = session.handleFor(rt.find("canvas").id)
  RefreshFixture(window: window, runtime: rt,
    draws: proc(): uint64 = native.canvasDiagnostics(handle).successfulDraws)

suite "real adaptive Win32 display refresh":
  test "window monitor cadence follows mixed screens 60 to 144 to 60 and display changes":
    var monitorOne: array[1, byte]
    var monitorTwo: array[1, byte]
    let firstMonitor = cast[HMonitor](addr monitorOne[0])
    let secondMonitor = cast[HMonitor](addr monitorTwo[0])
    var currentMonitor = firstMonitor
    var firstHz = UINT(60)
    var secondHz = UINT(144)
    var monitorQueries, compositionQueries, armCount = 0
    var invalidDue = false
    var phase = 0
    var captureDue = false
    var capturedDue = 0'i64
    var capturedRates: array[4, int]
    var firstDueAfterMove: array[4, int64]
    var calls = systemWin32Calls()
    let arm = calls.armFrameTimer
    calls.monitorFromWindow = proc(window: HWND, flags: DWORD): HMonitor =
      currentMonitor
    calls.monitorRefreshRate = proc(window: HWND): UINT =
      inc monitorQueries
      if currentMonitor == firstMonitor: firstHz else: secondHz
    calls.compositionRefreshRate = proc(): UINT =
      inc compositionQueries
      UINT(165)
    calls.armFrameTimer = proc(timer: HANDLE, due100ns: int64): BOOL =
      inc armCount
      if due100ns >= 0: invalidDue = true
      if captureDue and due100ns < 0:
        captureDue = false
        capturedDue = -due100ns
        firstDueAfterMove[phase] = capturedDue
      arm(timer, due100ns)
    var window: Win32Host
    var started, phaseStarted: MonoTime
    proc beforeRead() =
      try:
        let elapsed = (getMonoTime() - started).inMilliseconds
        let phaseElapsed = (getMonoTime() - phaseStarted).inMilliseconds
        if phase == 0 and elapsed >= 100:
          capturedRates[0] = window.diagnostics.frameRefreshHz
          currentMonitor = secondMonitor
          captureDue = true
          discard SendMessageW(window.windowHandle, 0x0003'u32, 0, 0) # WM_MOVE across monitors
          phase = 1
          phaseStarted = getMonoTime()
        elif phase == 1 and phaseElapsed >= 100:
          capturedRates[1] = window.diagnostics.frameRefreshHz
          currentMonitor = firstMonitor
          captureDue = true
          discard SendMessageW(window.windowHandle, 0x0003'u32, 0, 0)
          phase = 2
          phaseStarted = getMonoTime()
        elif phase == 2 and phaseElapsed >= 100:
          capturedRates[2] = window.diagnostics.frameRefreshHz
          firstHz = UINT(120)
          captureDue = true
          discard SendMessageW(window.windowHandle, 0x007E'u32, 0, 0) # WM_DISPLAYCHANGE
          phase = 3
          phaseStarted = getMonoTime()
        elif phase == 3 and phaseElapsed >= 100:
          capturedRates[3] = window.diagnostics.frameRefreshHz
          window.requestClose()
          phase = 4
      except Exception as error:
        raise newException(UiError, error.msg)
    let waitFrame = calls.waitFrameMessage
    let get = calls.getMessage
    calls.waitFrameMessage = proc(timer: HANDLE): DWORD =
      beforeRead()
      waitFrame(timer)
    calls.getMessage = proc(message: ptr MSG, hwnd: HWND, first, last: UINT): BOOL =
      beforeRead()
      get(message, hwnd, first, last)
    let f = startRefresh(calls)
    window = f.window
    defer:
      window.destroyHost()
      f.runtime.closeRuntime()
    phase = 0
    check SetTimer(window.windowHandle, 65030, 20, nil) != 0
    started = getMonoTime()
    phaseStarted = started
    check window.pump() == 0
    check capturedRates == [60, 144, 60, 120]
    check window.diagnostics.frameRefreshHz == 120
    check not invalidDue
    check compositionQueries == 0 # valid monitor modes never consult global DWM
    check monitorQueries >= 4 and monitorQueries <= 8
    check armCount > 0
    # Every transition re-arms on a fresh deadline for the new cadence.
    check firstDueAfterMove[1] > 0
    check firstDueAfterMove[1] <= (frameIntervalNs(144) + 99) div 100
    check firstDueAfterMove[2] > (frameIntervalNs(60) div 100) div 2
    check firstDueAfterMove[2] <= (frameIntervalNs(60) + 99) div 100
    check firstDueAfterMove[3] > 0
    check firstDueAfterMove[3] <= (frameIntervalNs(120) + 99) div 100

  test "first frame timer uses injected non-60Hz monitor cadence before any pump":
    var calls = systemWin32Calls()
    let arm = calls.armFrameTimer
    var dues: seq[int64]
    calls.compositionRefreshRate = proc(): UINT = UINT(0)
    calls.monitorRefreshRate = proc(window: HWND): UINT = UINT(144)
    calls.armFrameTimer = proc(timer: HANDLE, due100ns: int64): BOOL =
      dues.add(due100ns)
      arm(timer, due100ns)
    let f = startRefresh(calls)
    defer:
      f.window.destroyHost()
      f.runtime.closeRuntime()
    check f.window.diagnostics.frameRefreshHz == 144
    check dues.len > 0
    check dues[0] < 0
    check -dues[0] <= (frameIntervalNs(144) + 99) div 100
    check -dues[0] > (frameIntervalNs(144) div 100) div 2

  test "DWM cadence is the fallback when the monitor mode is unavailable":
    var monitorQueries, compositionQueries = 0
    var lastDue = 0'i64
    var calls = systemWin32Calls()
    let arm = calls.armFrameTimer
    calls.compositionRefreshRate = proc(): UINT =
      inc compositionQueries
      UINT(144)
    calls.monitorRefreshRate = proc(window: HWND): UINT =
      inc monitorQueries
      UINT(0)
    calls.armFrameTimer = proc(timer: HANDLE, due100ns: int64): BOOL =
      lastDue = due100ns
      arm(timer, due100ns)
    var window: Win32Host
    var started: MonoTime
    let waitFrame = calls.waitFrameMessage
    let get = calls.getMessage
    proc beforeRead() =
      try:
        if (getMonoTime() - started).inMilliseconds >= 80:
          window.requestClose()
      except Exception as error:
        raise newException(UiError, error.msg)
    calls.waitFrameMessage = proc(timer: HANDLE): DWORD =
      beforeRead()
      waitFrame(timer)
    calls.getMessage = proc(message: ptr MSG, hwnd: HWND, first, last: UINT): BOOL =
      beforeRead()
      get(message, hwnd, first, last)
    let f = startRefresh(calls)
    window = f.window
    defer:
      window.destroyHost()
      f.runtime.closeRuntime()
    check SetTimer(window.windowHandle, 65031, 20, nil) != 0
    started = getMonoTime()
    check window.pump() == 0
    check window.diagnostics.frameRefreshHz == 144
    check monitorQueries > 0 and compositionQueries > 0
    check lastDue < 0
    check -lastDue <= (frameIntervalNs(144) + 99) div 100

  test "queued input and tick messages coalesce into one frame sample":
    var calls = systemWin32Calls()
    calls.compositionRefreshRate = proc(): UINT = UINT(165)
    calls.monitorRefreshRate = proc(window: HWND): UINT = UINT(24)
    var window: Win32Host
    var started: MonoTime
    var drawsProbe: proc(): uint64 {.closure.}
    var capturedDraws = 0'u64
    var closing = false
    let waitFrame = calls.waitFrameMessage
    let get = calls.getMessage
    proc beforeRead() =
      try:
        if not closing and (getMonoTime() - started).inMilliseconds >= 22:
          closing = true
          if drawsProbe != nil: capturedDraws = drawsProbe()
          drawsProbe = nil
          window.requestClose()
      except Exception as error:
        raise newException(UiError, error.msg)
    calls.waitFrameMessage = proc(timer: HANDLE): DWORD =
      beforeRead()
      waitFrame(timer)
    calls.getMessage = proc(message: ptr MSG, hwnd: HWND, first, last: UINT): BOOL =
      beforeRead()
      get(message, hwnd, first, last)
    let f = startRefresh(calls)
    window = f.window
    defer:
      window.destroyHost()
      f.runtime.closeRuntime()
    let initial = f.draws()
    drawsProbe = f.draws
    for i in 0..<8:
      check PostMessageW(window.windowHandle, WM_HOST_TICK, 0, 0) != 0
    check SetTimer(window.windowHandle, 65032, 8, nil) != 0 # bounded wake observer
    started = getMonoTime()
    check window.pump() == 0
    check window.diagnostics.animationPumps >= 1
    check window.diagnostics.animationPumps <= 1 # only the initial visibility sample
    check capturedDraws >= initial
