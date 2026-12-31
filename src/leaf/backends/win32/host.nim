## Owned Unicode top-level Host. WndProc never calls business or disposes a
## Session; all such work runs after native dispatch at an ordinary Nim boundary.
import std/[tables, unicode, math, atomics, monotimes]
import ../../[core, backend, backend_session, native_layout, windows_dpi, native_theme, frame_clock]
import ./[api, calls, host_state, host_bridge, navigation_input, skin]
export host_bridge

type
  FrameClockQuality* = enum
    frameClockUnused, frameClockHighResolution, frameClockCompatibility
  Win32Host* = ref object
    owner: DWORD
    theme: NativeTheme
    cookie: uint
    window: HWND
    instance: HINSTANCE
    className: seq[WCHAR]
    ownsClass, rooted, counted: bool
    timer, taskTimer: UINT_PTR
    frameTimer: HANDLE
    frameDeadline: int64
    frameIntervalNs: int64
    frameRefreshHz: int
    frameArmed, needsAnimationTick: bool
    frameTimingDirty, monitorDirty, powerSuspended: bool
    destroyingWindow: bool
    monitor: HMonitor
    frameQuality: FrameClockQuality
    taskCookie: uint
    sessionToken: uint64
    needsTaskTick, tasksRetired, animationVisible: bool
    cleanupFailure: ref CatchableError
    calls: Win32Calls
    ctx: HostContext
    close: CloseState
    session: BackendSession
    lease: HostBackendLease
    bridge: HostBackendBridge
    startupScope: proc(): bool {.closure, raises: [].}
    scopeBusy: proc(): bool {.closure, raises: [].}
    safeTick: proc() {.closure.}
    dispatchDepth, pumpDepth, tickDepth, releaseDepth: int
    needsTick, retryDeferred: bool
    errorCount: uint64
    animationPumps: uint64
    pendingError: ref CatchableError
  ExplicitHostCleanup* = object of UiError
    ## A retained native lease needs an explicit owner cleanup attempt, not
    ## automatic close-timer retries (which are still used for ordinary faults).
  Win32RunError* = object of RuntimeCleanupError
    ## Caller retries Host first, then ordinary Runtime close; no destructor retry.
    cleanupHost*: Win32Host
  HostDiagnostics* = object
    liveWindows*, liveRoots*: int
    callbackErrors*: uint64
    pendingClose*: bool
    frameClockQuality*: FrameClockQuality
    frameClockArmed*: bool
    frameRefreshHz*: int
    animationPumps*: uint64

var roots {.threadvar.}: Table[uint, Win32Host]
var liveWindowCount {.threadvar.}: int
var nextCookie: Atomic[uint]

proc reserveCookie(): uint =
  ## Process-wide, non-recycled identity even when OS thread ids are reused.
  ## Limit to a 32-bit cookie so every supported pointer width can carry it.
  var previous = nextCookie.load()
  while true:
    if previous >= uint(high(uint32)): fail("Win32 Host identity exhausted")
    let next = previous + 1
    if nextCookie.compareExchange(previous, next): return next

proc ownerCheck(host: Win32Host) =
  if host == nil: fail("Win32 Host is nil")
  if GetCurrentThreadId() != host.owner:
    fail("Win32 Host must run on its owning UI thread")
proc liveCheck(host: Win32Host) =
  host.ownerCheck()
  if host.window == nil or host.close.complete: fail("Win32 Host window is no longer live")
proc setStartupScope*(host: Win32Host, scopeBusy: proc(): bool {.closure, raises: [].}) =
  host.liveCheck()
  if scopeBusy == nil or host.startupScope != nil or host.lease != nil or host.session != nil:
    fail("startup Scope guard must be configured exactly once before resource claim")
  host.startupScope = scopeBusy
proc claimBackendOwner*(host: Win32Host, bridge: HostBackendBridge): HostBackendLease =
  host.liveCheck()
  if host.startupScope == nil: fail("native owner requires a full startup Scope guard")
  if host.lease != nil or host.session != nil: fail("Host already has a native owner")
  if bridge.capture == nil or bridge.invalidate == nil or bridge.nativeTick == nil or
      bridge.localBusy == nil or bridge.resourcesReleased == nil or
      bridge.matchesSession == nil or bridge.closeStartup == nil:
    fail("incomplete native owner bridge")
  result = HostBackendLease()
  host.bridge = bridge
  host.lease = result
proc releaseBackendOwner*(host: Win32Host, lease: HostBackendLease) =
  host.ownerCheck()
  if lease == nil or lease != host.lease: fail("foreign native owner lease")
  if not host.bridge.resourcesReleased() or (host.session != nil and not host.session.disposed):
    fail("native resources or authoritative Session remain live")
  host.lease = nil
  host.bridge = default(HostBackendBridge)
proc backendOwnerActive*(host: Win32Host, lease: HostBackendLease): bool =
  host.ownerCheck()
  lease != nil and host.lease == lease
proc backendOwnerBound*(host: Win32Host, lease: HostBackendLease, session: BackendSession): bool =
  host.ownerCheck()
  host.window != nil and not host.close.pending and lease != nil and host.lease == lease and
    session != nil and host.session == session and not session.closing and
    not session.disposed and host.bridge.matchesSession(session)
proc nativeError(operation: string) {.noreturn.} =
  fail(operation & " failed: Win32 error " & $lastError())
proc wide(value: string): seq[WCHAR] =
  if value.len > MaxStringBytes: fail("Win32 title exceeds string budget")
  if validateUtf8(value) != -1: fail("Win32 title must be UTF-8")
  if '\0' in value: fail("Win32 text must not contain NUL")
  for rune in value.runes:
    let code = int(rune)
    if code <= 0xffff:
      result.add(WCHAR(code))
    else:
      let pair = code - 0x10000
      result.add(WCHAR(0xd800 + (pair shr 10)))
      result.add(WCHAR(0xdc00 + (pair and 0x3ff)))
  if result.len >= int(high(int32)): fail("Win32 UTF16 length overflows")
  result.add(0)
proc finiteSize(value: float64) =
  if classify(value) in {fcNan, fcInf, fcNegInf} or value <= 0:
    fail("Win32 Host content size must be finite and positive")
proc pixelSize(value, scale: float64): int32 =
  let pixels = round(value * scale)
  if classify(pixels) in {fcNan, fcInf, fcNegInf} or pixels > float64(high(int32) - 4096):
    fail("Win32 Host pixel size overflows")
  int32(max(1.0, pixels))
proc recordError(host: Win32Host) =
  inc host.errorCount
proc captureError(host: Win32Host, error: ref CatchableError) =
  host.recordError()
  if host.pendingError == nil: host.pendingError = error
  elif host.pendingError != error: host.pendingError.msg.add("; native secondary: " & error.msg)
proc checkCallback(host: Win32Host) =
  let error = host.pendingError
  host.pendingError = nil
  if error != nil: raise error
proc busy(host: Win32Host): bool =
  if host.dispatchDepth != 0 or host.tickDepth != 0 or host.releaseDepth != 0 or host.pumpDepth > 1:
    return true
  if host.startupScope != nil and host.startupScope(): return true
  if host.lease != nil and host.bridge.localBusy(): return true
  if host.scopeBusy != nil and host.scopeBusy(): return true
  if host.session != nil:
    let runtime = host.session.runtime
    if runtime.installingUpdate or runtime.installingHook: return true
  false
proc currentTaskSession(host: Win32Host): bool =
  host.session != nil and not host.session.disposed and
    host.sessionToken != 0 and host.session.runtime.committerOwner == host.sessionToken and
    (host.lease == nil or host.bridge.matchesSession(host.session))
proc retireTasks(host: Win32Host) =
  # Metadata only. Never enter executionScope, release the pool pin or join here.
  if not host.tasksRetired and host.currentTaskSession():
    let driver = host.session.runtime.runtimeDriver
    if driver != nil: driver.retireDeferred()
    host.tasksRetired = true
proc disarmTaskTick(host: Win32Host) =
  if host.taskTimer != 0:
    if host.calls.killTimer(host.window, host.taskTimer) == 0: nativeError("KillTimer task")
    host.taskTimer = 0
  host.needsTaskTick = false
proc animationsVisible(host:Win32Host):bool=
  host.window!=nil and not host.powerSuspended and
    IsWindowVisible(host.window)!=0 and IsIconic(host.window)==0
proc queryRefreshHz(host: Win32Host): int =
  var monitorHz = 0
  if host.calls.monitorRefreshRate != nil:
    try: monitorHz = int(host.calls.monitorRefreshRate(host.window))
    except CatchableError: monitorHz = 0
  if validRefreshRate(monitorHz): return monitorHz
  var compositionHz = 0
  if host.calls.compositionRefreshRate != nil:
    try: compositionHz = int(host.calls.compositionRefreshRate())
    except CatchableError: compositionHz = 0
  resolveDisplayRefreshHz(monitorHz, compositionHz)
proc refreshFrameTiming(host: Win32Host) =
  if host.window == nil: return
  var monitor: HMonitor
  if host.monitorDirty or host.frameTimingDirty:
    try:
      if host.calls.monitorFromWindow != nil:
        monitor = host.calls.monitorFromWindow(host.window, 2'u32) # MONITOR_DEFAULTTONEAREST
    except CatchableError:
      monitor = nil
  var force = host.frameTimingDirty
  if host.monitorDirty:
    host.monitorDirty = false
    if host.monitor == nil or monitor != host.monitor:
      host.monitor = monitor
      force = true
  if not force: return
  host.frameTimingDirty = false
  let hz = queryRefreshHz(host)
  if hz == host.frameRefreshHz and host.frameIntervalNs != 0: return
  host.frameRefreshHz = hz
  host.frameIntervalNs = frameIntervalNs(hz)
  host.frameDeadline = 0
  if host.frameArmed and host.frameTimer != nil:
    let now = getMonoTime().ticks
    let deadline = nextFrameDeadline(0, now, host.frameIntervalNs)
    if host.calls.armFrameTimer(host.frameTimer, frameDue100ns(deadline, now)) == 0:
      nativeError("SetWaitableTimerEx frame refresh")
    host.frameDeadline = deadline
proc disarmFrameTick(host:Win32Host) =
  if host.frameArmed:
    if host.calls.cancelFrameTimer(host.frameTimer)==0:nativeError("CancelWaitableTimer frame")
    host.frameArmed=false
  host.frameDeadline=0
  host.needsAnimationTick=false
proc closeFrameClock(host:Win32Host) =
  host.disarmFrameTick()
  if host.frameTimer!=nil:
    if host.calls.closeFrameTimer(host.frameTimer)==0:nativeError("CloseHandle frame")
    host.frameTimer=nil
proc armFrameTick(host:Win32Host) =
  if host.window==nil or host.close.pending or host.close.complete or
      not host.currentTaskSession() or host.session.closing or
      not host.animationsVisible() or not host.session.runtime.animationPumpPending():
    host.disarmFrameTick()
    return
  if not host.frameArmed and (host.frameTimingDirty or host.monitorDirty):
    # Query the monitor cadence before the first waitable timer is armed; the
    # initial 60Hz placeholder must never leak into an observed deadline.
    host.refreshFrameTiming()
  if host.frameArmed:return
  if host.frameTimer==nil:
    host.frameTimer=host.calls.createFrameTimer(true)
    if host.frameTimer==nil:
      # Windows10 pre1803: keep compatibility, expose the weaker capability.
      # Do not mask allocation, permission or other native errors.
      if lastError()!=87:nativeError("CreateWaitableTimerExW high-resolution frame")
      host.frameTimer=host.calls.createFrameTimer(false)
      if host.frameTimer==nil:nativeError("CreateWaitableTimerExW compatibility frame")
      host.frameQuality=frameClockCompatibility
    else:host.frameQuality=frameClockHighResolution
  if host.frameIntervalNs == 0: host.frameIntervalNs = frameIntervalNs(DefaultFrameRefreshHz)
  let now=getMonoTime().ticks
  let deadline=nextFrameDeadline(host.frameDeadline,now,host.frameIntervalNs)
  if host.calls.armFrameTimer(host.frameTimer,frameDue100ns(deadline,now))==0:
    nativeError("SetWaitableTimerEx frame")
  host.frameDeadline=deadline
  host.frameArmed=true
proc armTaskTick(host: Win32Host) =
  if host.window == nil or host.close.pending or host.close.complete or
      not host.currentTaskSession() or host.session.closing:
    host.disarmTaskTick()
    host.disarmFrameTick()
    return
  if not host.session.runtime.taskPumpPending():
    host.disarmTaskTick()
  elif host.taskTimer == 0:
    let timer = host.calls.setTimer(host.window, host.taskCookie, 16, nil)
    if timer == 0: nativeError("SetTimer task")
    host.taskTimer = timer
    if timer == host.timer: fail("task and close timers must have distinct identities")
  host.armFrameTick()

proc delayed(host: Win32Host) =
  if host.window == nil or host.timer != 0 or host.close.complete or
      host.destroyingWindow or host.releaseDepth != 0 or
      host.cleanupFailure of ExplicitHostCleanup:return
  let timer = host.calls.setTimer(host.window, host.cookie, 30, nil)
  if timer == 0: nativeError("SetTimer")
  host.timer = timer
  host.close.posted = true
proc wake(host: Win32Host) =
  host.needsTick = true
  # Release/native destruction can synchronously deliver SHOWWINDOW/MOVE/
  # WINDOWPOSCHANGED messages; those lifecycle wakes must never schedule a new
  # retry timer while the previous one is being unwound.
  if host.window == nil or host.close.complete or host.destroyingWindow or
      host.releaseDepth != 0 or host.close.posted or host.timer != 0: return
  if host.tickDepth != 0 or host.releaseDepth != 0 or host.pumpDepth > 1 or
      (host.scopeBusy != nil and host.scopeBusy()):
    host.delayed()
    return
  if host.calls.postMessage(host.window, WM_HOST_TICK, 0, 0) == 0: nativeError("PostMessageW")
  host.close.posted = true
proc intent(host: Win32Host) =
  if host.cleanupFailure of ExplicitHostCleanup:
    host.cleanupFailure=nil
    host.retryDeferred=false
  host.close.requestClose()
  if host.session != nil: host.session.requestClose()
  host.wake()
proc geometry(host: Win32Host) =
  var rect: RECT
  if host.calls.clientRect(host.window, addr rect) == 0: nativeError("GetClientRect")
  let dpi = host.calls.dpi(host.window)
  if dpi == 0: nativeError("GetDpiForWindow")
  host.ctx.scale = float64(dpi) / 96.0
  host.ctx.contentWidth = float64(max(0'i64, int64(rect.right) - int64(rect.left))) / host.ctx.scale
  host.ctx.contentHeight = float64(max(0'i64, int64(rect.bottom) - int64(rect.top))) / host.ctx.scale

proc windowProc(window: HWND, message: UINT, wp: WPARAM, lp: LPARAM): LRESULT {.stdcall, raises: [].} =
  var host: Win32Host
  try:
    var cookie = cast[uint](GetWindowLongPtrW(window, GWLP_USERDATA))
    if message == WM_NCCREATE:
      let creation = cast[ptr CREATESTRUCTW](lp)
      if creation == nil: return 0
      cookie = cast[uint](creation.lpCreateParams)
    if cookie == 0 or not roots.hasKey(cookie):
      return DefWindowProcW(window, message, wp, lp)
    host = roots[cookie]
    if message == WM_NCCREATE:
      if host.window != nil or not host.rooted: return 0
    elif host.window != window:
      return DefWindowProcW(window, message, wp, lp)
    host.ownerCheck()
    inc host.dispatchDepth
    try:
      var paintReply: LRESULT
      if skinMessage(host.theme, window, message, wp, lp, paintReply): return paintReply
      case message
      of WM_NCCREATE:
        setLastError(0)
        let previous = host.calls.setWindowData(window, GWLP_USERDATA, cast[int](cookie))
        if previous == 0 and lastError() != 0: nativeError("SetWindowLongPtrW")
        host.window = window
        host.counted = true
        inc liveWindowCount
        # Preserve default non-client/window-name initialization after binding.
        return host.calls.defWindowProc(window, message, wp, lp)
      of WM_CLOSE:
        host.intent()
        return 0
      of WM_SIZE:
        host.geometry()
        host.monitorDirty = true
        if host.lease != nil: host.bridge.invalidate(host.ctx, {geometryChanged})
        host.wake()
        return 0
      of 0x0018'u32: # WM_SHOWWINDOW
        # Visibility can change without a resize or input. Wake the ordinary
        # turn so it records the clock boundary and arms or disarms the timer.
        host.wake()
      of 0x007E'u32: # WM_DISPLAYCHANGE: mode or monitor layout changed.
        host.frameTimingDirty = true
        host.monitorDirty = true
        host.wake()
        return 0
      of 0x0218'u32: # WM_POWERBROADCAST: suspend/resume stops active animation time.
        if wp == WPARAM(4): # PBT_APMSUSPEND
          host.powerSuspended = true
        elif wp == WPARAM(6) or wp == WPARAM(7) or wp == WPARAM(18): # RESUME CRITICAL/SUSPEND/AUTOMATIC
          host.powerSuspended = false
          host.frameTimingDirty = true
          host.monitorDirty = true
        host.wake()
        return 1
      of 0x0003'u32, 0x0047'u32: # WM_MOVE / WM_WINDOWPOSCHANGED
        host.monitorDirty = true
        if host.lease != nil and host.session != nil and not host.close.pending and
            host.bridge.matchesSession(host.session):
          discard host.bridge.capture(window, message, wp, lp)
        host.wake()
        return host.calls.defWindowProc(window, message, wp, lp)
      of WM_DPICHANGED:
        if lp != 0:
          let rect = cast[ptr RECT](lp)[]
          let width = int64(rect.right) - int64(rect.left)
          let height = int64(rect.bottom) - int64(rect.top)
          if width <= 0 or height <= 0 or width > high(int32) or height > high(int32):
            fail("WM_DPICHANGED suggested bounds overflow")
          if host.calls.windowPos(window, nil, rect.left, rect.top, int32(width), int32(height),
                                  SWP_NOZORDER or SWP_NOACTIVATE) == 0:
            nativeError("SetWindowPos")
        host.geometry()
        host.frameTimingDirty = true
        host.monitorDirty = true
        if host.lease != nil: host.bridge.invalidate(host.ctx, {geometryChanged, fontChanged, themeChanged})
        host.wake()
        return 0
      of 0x0015'u32: # WM_SYSCOLORCHANGE: stock colors/brushes may have changed.
        if refreshSkin(window) == 0: nativeError("RedrawWindow system colors")
      of WM_SETTINGCHANGE, WM_THEMECHANGED:
        host.frameTimingDirty = true
        syncCaptionTheme(host.theme, window)
        if host.lease != nil: host.bridge.invalidate(host.ctx, {fontChanged, themeChanged})
        if refreshSkin(window) == 0:
          nativeError("RedrawWindow skin setting change")
        host.wake()
      of 0x0021'u32: # WM_MOUSEACTIVATE precedes the popup's focus loss.
        if host.lease != nil and host.session != nil and not host.close.pending and
            host.bridge.matchesSession(host.session):
          discard host.bridge.capture(window, message, wp, lp)
      of 0x0006'u32,0x0046'u32: # ACTIVATE / WINDOWPOSCHANGING
        if host.lease != nil and host.session != nil and not host.close.pending and
            host.bridge.matchesSession(host.session):
          # Visual capture may hide an adornment before owner movement. Keep
          # USER32's default activation/geometry processing and defer all
          # repositioning to a normal native turn, also on pure moves.
          discard host.bridge.capture(window,message,wp,lp)
          host.wake()
      of WM_COMMAND, BackSysKeyDown, BackAppCommand:
        if host.lease != nil and host.session != nil and not host.close.pending and
            host.bridge.matchesSession(host.session) and host.bridge.capture(window, message, wp, lp):
          host.wake()
          return if message == BackAppCommand: 1 else: 0
      of WM_HOST_TICK:
        host.close.posted = host.timer != 0
        host.needsTick = true
        return 0
      of WM_HOST_TASK_TICK:
        host.needsTaskTick = true
        return 0
      of WM_TIMER:
        if host.taskTimer != 0 and wp == host.taskTimer:
          # Periodic timer survives a busy/nested turn; only ordinary code disarms.
          host.needsTaskTick = true
          return 0
        if host.timer != 0 and wp == host.timer:
          if host.calls.killTimer(window, host.timer) == 0: nativeError("KillTimer")
          host.timer = 0
          host.close.posted = false
          host.retryDeferred = false
          host.needsTick = true
          return 0
      of WM_NCDESTROY:
        try:
          discard host.calls.setWindowData(window, GWLP_USERDATA, 0)
        finally:
          # Native lifetime has ended even if the optional userdata clear throws.
          # Never retain/retry a dead HWND or expose it through a borrowed getter.
          host.window = nil
          host.timer = 0 # USER32 has destroyed this window's remaining timers.
          host.taskTimer = 0
          if host.counted:
            dec liveWindowCount
            host.counted = false
          if host.rooted:
            roots.del(cookie)
            host.rooted = false
      else: discard
      return host.calls.defWindowProc(window, message, wp, lp)
    finally:
      dec host.dispatchDepth
  except CatchableError as error:
    if host != nil: host.captureError(error)
    # CatchableError never crosses this ABI. Defects are not claimed recoverable.
    return 0

proc nativeCleanup(host: Win32Host) =
  var cleanupError: ref CatchableError
  try:
    host.disarmTaskTick()
    host.closeFrameClock()
    if host.timer != 0:
      if host.calls.killTimer(host.window, host.timer) == 0: nativeError("KillTimer")
      host.timer = 0
    if host.window != nil:
      host.destroyingWindow = true
      try:
        if host.calls.destroyWindow(host.window) == 0: nativeError("DestroyWindow")
      finally:
        host.destroyingWindow = false
      if host.window != nil: fail("DestroyWindow did not release the owned native window")
    if host.rooted:
      roots.del(host.cookie)
      host.rooted = false
    if host.ownsClass:
      if host.calls.unregisterClass(addr host.className[0], host.instance) == 0:
        nativeError("UnregisterClassW")
      host.ownsClass = false
  except CatchableError as error:
    cleanupError = error
  # A synchronous native callback may have failed during DestroyWindow. Finish
  # the remaining cleanup attempt, then report that exact primary at this Nim
  # boundary. Failed class ownership remains available for explicit owner retry.
  let callbackError = host.pendingError
  host.pendingError = nil
  if callbackError != nil:
    if cleanupError != nil and cleanupError != callbackError:
      callbackError.msg.add("; Host cleanup secondary: " & cleanupError.msg)
    raise callbackError
  if cleanupError != nil: raise cleanupError

proc finish(host: Win32Host) =
  # Only called after actual Session disposal plus all native resources released.
  host.safeTick = nil
  host.scopeBusy = nil
  host.session = nil
  host.startupScope = nil
  host.bridge = default(HostBackendBridge)
  host.calls = default(Win32Calls)
  host.needsTick = false
  host.needsTaskTick = false
  host.cleanupFailure = nil
  host.close.closeSucceeded()

proc release(host: Win32Host) =
  inc host.releaseDepth
  try:
    host.retireTasks()
    host.disarmTaskTick()
    host.disarmFrameTick()
    if host.session != nil:
      host.session.dispose()
      if not host.session.disposed: fail("Session release did not complete")
    elif host.lease != nil:
      host.bridge.closeStartup()
    if host.lease != nil: host.releaseBackendOwner(host.lease)
    host.nativeCleanup()
    host.finish()
  finally:
    dec host.releaseDepth

proc safeTurn(host: Win32Host) =
  host.checkCallback()
  if host.close.pending:
    host.retireTasks()
    try:
      host.disarmTaskTick()
      host.disarmFrameTick()
    except CatchableError as error:
      host.cleanupFailure = error
      host.close.closeFailed()
      raise error
  if host.close.complete or host.busy(): return
  var primary: ref CatchableError
  if host.frameTimingDirty or host.monitorDirty: host.refreshFrameTiming()
  if not host.close.pending and host.lease != nil: host.bridge.nativeTick()
  if not host.close.pending and host.needsTick and host.session != nil and host.safeTick != nil and
      (host.lease == nil or host.bridge.matchesSession(host.session)):
    host.needsTick = false
    inc host.tickDepth
    try:
      host.safeTick()
      if host.session!=nil and host.session.runtime.runtimeDriver!=nil:discard host.session.runtime.flush()
    except CatchableError as error:
      host.recordError()
      primary = error
    finally: dec host.tickDepth
  if not host.close.pending and host.currentTaskSession() and not host.session.closing:
    let visible=host.animationsVisible()
    let visibilityChanged=visible!=host.animationVisible
    let pending=host.session.runtime.animationPumpPending()
    # One sampling boundary per display frame. A visibility boundary or the
    # timer signal samples immediately; queued input/task turns while a frame
    # is already armed only update native state and let that frame coalesce
    # them, so a burst of events cannot advance the clock twice in one frame.
    var animationDue=visibilityChanged
    if visible and not visibilityChanged and pending:
      if host.needsAnimationTick: animationDue=true
      elif not host.frameArmed: animationDue=true
    host.needsAnimationTick=false
    host.animationVisible=visible
    if host.needsTaskTick or host.session.runtime.taskPumpPending():
      host.needsTaskTick = false
      inc host.tickDepth
      try:
        discard host.session.runtime.pumpTasks()
      except CatchableError as error:
        host.recordError()
        if primary == nil: primary = error
        else: primary.msg.add("; task secondary: " & error.msg)
      finally: dec host.tickDepth
    if not host.close.pending and not visibilityChanged and not animationDue and visible:
      # A task/input commit can start the first animation after an idle turn.
      if not host.frameArmed and host.session.runtime.animationPumpPending():
        animationDue=true
    if not host.close.pending and animationDue and not host.session.closing:
      inc host.tickDepth
      inc host.animationPumps
      try:
        discard host.session.runtime.pumpAnimations(float64(getMonoTime().ticks)/1_000_000.0,visible)
      except CatchableError as error:
        host.recordError()
        if primary==nil:primary=error
        else:primary.msg.add("; animation secondary: " & error.msg)
      finally:dec host.tickDepth
    if not host.close.pending: host.armTaskTick()
  else:
    host.disarmTaskTick()
    host.disarmFrameTick()
  if not host.close.pending and host.lease != nil and not host.busy(): host.bridge.nativeTick()
  if host.close.pending and (host.session != nil or host.lease != nil) and not host.busy() and not host.retryDeferred and
      not (host.cleanupFailure of ExplicitHostCleanup):
    try:
      host.release()
    except CatchableError as error:
      host.recordError()
      host.close.closeFailed()
      host.cleanupFailure = error
      host.retryDeferred = true
      if primary != nil: primary.msg.add("; close secondary: " & error.msg)
      if error of ExplicitHostCleanup:
        if primary!=nil:raise primary
        raise error
      # A dead HWND cannot schedule a timer. Owner must explicitly retry cleanup.
      if host.window == nil:
        if primary != nil: raise primary
        raise error
      try: host.delayed()
      except CatchableError as secondary:
        error.msg.add("; retry scheduling: " & secondary.msg)
        if primary != nil: raise primary
        raise error
  if primary != nil: raise primary

proc createHost*(title: string, size: DipSize,
                 calls: Win32Calls = systemWin32Calls(), theme = systemTheme): Win32Host =
  let owner = GetCurrentThreadId()
  let titleW = wide(title)
  finiteSize(size.width); finiteSize(size.height)
  # Preserve a host's chosen awareness; this precedes all HWND acquisition.
  let dpiPolicy = initializeWindowsDpi()
  if dpiPolicy.status == "failed": fail("Windows DPI initialization failed: " & $dpiPolicy.errorCode)
  let dpi = calls.systemDpi()
  if dpi == 0: nativeError("GetDpiForSystem")
  let scale = float64(dpi) / 96.0
  var bounds = RECT(right: pixelSize(size.width, scale), bottom: pixelSize(size.height, scale))
  if calls.adjustRect(addr bounds, WS_OVERLAPPEDWINDOW, 0, 0, dpi) == 0:
    nativeError("AdjustWindowRectExForDpi")
  let width = int64(bounds.right) - int64(bounds.left)
  let height = int64(bounds.bottom) - int64(bounds.top)
  if width <= 0 or height <= 0 or width > high(int32) or height > high(int32):
    fail("Win32 Host frame size overflows")
  let cookie = reserveCookie()
  let host = Win32Host(owner: owner, theme: theme, cookie: cookie, taskCookie: reserveCookie(), calls: calls,
    frameIntervalNs: frameIntervalNs(DefaultFrameRefreshHz), frameTimingDirty: true, monitorDirty: true)
  host.className = wide("LeafHost-" & $owner & "-" & $cookie)
  host.ctx = HostContext(sessionId: uint64(cookie),
                         mountGeneration: 1, scale: scale)
  host.instance = GetModuleHandleW(nil)
  if host.instance == nil: nativeError("GetModuleHandleW")
  try:
    var cls = WNDCLASSEXW(cbSize: UINT(sizeof(WNDCLASSEXW)), style: 3,
      lpfnWndProc: windowProc, hInstance: host.instance,
      hbrBackground: cast[HBRUSH](6), lpszClassName: addr host.className[0])
    if host.calls.registerClass(addr cls) == 0: nativeError("RegisterClassExW")
    host.ownsClass = true
    roots[host.cookie] = host
    host.rooted = true
    # Shadcn erases its own background. Without CLIPCHILDREN a root erase
    # (e.g. resize interleaved with a controlled update) can overwrite already
    # painted native children without giving them another update region.
    # Keep legacy system/matsu window styles unchanged.
    let windowStyle=WS_OVERLAPPEDWINDOW or (if theme.hasRuntimeUiTheme:WS_CLIPCHILDREN else:0'u32)
    let window = host.calls.createWindow(0, addr host.className[0], unsafeAddr titleW[0],
      windowStyle, 0, 0, int32(width), int32(height), nil, nil,
      host.instance, cast[pointer](host.cookie))
    host.checkCallback()
    if window == nil: nativeError("CreateWindowExW")
    if window != host.window: fail("native window did not bind its Host identity")
    host.geometry()
    if host.ctx.contentWidth <= 0 or host.ctx.contentHeight <= 0:
      fail("new Win32 Host has no content")
    syncCaptionTheme(theme, window)
    discard host.calls.showWindow(window, SW_SHOW)
    host.checkCallback()
    result = host
  except CatchableError as primary:
    try: host.nativeCleanup()
    except CatchableError as secondary:
      primary.msg.add("; Host cleanup secondary: " & secondary.msg)
      let failure = newException(Win32RunError, primary.msg)
      failure.parent = primary
      failure.cleanupHost = host
      raise failure
    raise primary

proc nativeTheme*(host: Win32Host): NativeTheme =
  host.ownerCheck()
  host.theme

proc setNativeThemeInternal*(host: Win32Host, theme: NativeTheme) =
  ## Backend transaction only: same-family color change, not an application
  ## mutation from a WndProc. Fonts/geometry/EDIT state remain untouched.
  host.liveCheck()
  if not host.theme.hasRuntimeUiTheme or not theme.hasRuntimeUiTheme or
      not sameThemeFamily(host.theme, theme):
    fail("runtime color mode requires the existing standard theme family")
  if theme == host.theme: return
  host.theme = theme
  syncCaptionTheme(theme, host.window)
  if refreshSkin(host.window) == 0: nativeError("RedrawWindow runtime color mode")

proc context*(host: Win32Host): HostContext =
  host.liveCheck()
  result = host.ctx
  if host.session != nil: result.mountGeneration = host.session.mountGeneration
proc windowHandle*(host: Win32Host): HWND =
  ## Borrowed owner/live-checked parent handle. Never transfer or destroy it.
  host.liveCheck()
  host.window
proc diagnostics*(host: Win32Host): HostDiagnostics =
  host.ownerCheck()
  HostDiagnostics(liveWindows: liveWindowCount, liveRoots: roots.len,
    callbackErrors: host.errorCount, pendingClose: host.close.pending,
    frameClockQuality:host.frameQuality,frameClockArmed:host.frameArmed,
    frameRefreshHz:host.frameRefreshHz,animationPumps:host.animationPumps)
proc bindSession*(host: Win32Host, session: BackendSession,
                  scopeBusy: proc(): bool {.closure, raises: [].}) =
  host.liveCheck()
  if session == nil or scopeBusy == nil: fail("Host binding requires Session and scope activity")
  if host.session != nil: fail("Host already has a Session binding")
  if session.disposed or session.sessionId != host.ctx.sessionId:
    fail("Session is disposed or belongs to another Host context")
  if host.lease != nil and not host.bridge.matchesSession(session):
    fail("Session does not match native owner binding")
  session.runtime.configureTaskPumpInternal(true)
  host.session = session
  host.sessionToken = session.runtime.committerOwner
  host.scopeBusy = scopeBusy
  if host.close.pending: session.requestClose()
  host.armTaskTick()
  host.wake()
proc setSafeTick*(host: Win32Host, tick: proc() {.closure.}) =
  host.liveCheck()
  host.safeTick = tick
  if tick != nil: host.wake()
proc requestClose*(host: Win32Host) =
  host.ownerCheck()
  if host.close.complete: return
  host.intent()
proc destroyHost*(host: Win32Host) =
  host.ownerCheck()
  if host.close.complete: return
  host.close.requestClose()
  if host.session != nil: host.session.requestClose()
  host.retryDeferred = false
  try:
    host.retireTasks()
    host.disarmTaskTick()
    host.disarmFrameTick()
    if host.busy(): fail("Win32 Host release is busy; retry after the full UI scope")
    host.release()
  except CatchableError as error:
    host.recordError()
    host.close.closeFailed()
    host.cleanupFailure = error
    raise error

proc resourcesReleasedInternal*(host: Win32Host): bool =
  host.ownerCheck()
  host.close.complete
proc cleanupFailureInternal*(host: Win32Host): ref CatchableError =
  host.ownerCheck()
  host.cleanupFailure

proc dispatch(host: Win32Host, message: var MSG) =
  # IsDialogMessage searches for a clicked button before dispatching the mouse
  # message or sending focus notifications. Waiting for WM_SETFOCUS can leave
  # USER32 looping when that button is below a non-traversable list viewport.
  let pointerFocus = message.message in [0x0201'u32, 0x0203'u32] and
    host.lease != nil and host.bridge.syncFocusTraversal != nil
  inc host.dispatchDepth
  try:
    if pointerFocus: host.bridge.syncFocusTraversal(message.hwnd)
    if host.lease!=nil and host.bridge.observePointer!=nil and
        message.message in [0x0200'u32,0x02a3'u32,0x00a0'u32,0x02a2'u32]:
      host.bridge.observePointer(message.hwnd,message.message)
    if message.message in [0x0201'u32, 0x0203'u32] and host.lease != nil and
        host.bridge.pointerButton != nil:
      host.bridge.pointerButton(message.hwnd)
    var dialogTarget = host.window
    if host.lease != nil and host.bridge.modalTarget != nil:
      let modal = host.bridge.modalTarget()
      if modal != nil: dialogTarget = modal
    if message.wParam==27 and message.message in [WM_KEYDOWN,0x0104'u32] and
        host.lease!=nil and host.bridge.observeEscape!=nil and message.hwnd!=nil:
      let focus=GetFocus()
      if (message.message==WM_KEYDOWN and focus==message.hwnd and
          (message.hwnd==dialogTarget or IsChild(dialogTarget,message.hwnd)!=0)) or
          # USER32 sends WM_SYSKEYDOWN to the active window when focus is nil.
          (message.message==0x0104 and focus==nil and message.hwnd==dialogTarget and
          dialogTarget==GetForegroundWindow()):
        host.bridge.observeEscape()
    var logicalTab = false
    if message.message == WM_KEYDOWN and message.wParam == 0x09 and
        host.lease != nil and host.bridge.modalScrollable != nil:
      logicalTab = host.bridge.modalScrollable()
    # A scrollable modal keeps the dialog manager out of the Tab key, but the
    # key must still reach the control subclass so its logical order can record
    # the intent. Swallowing it here is what broke production Tab navigation.
    var dialogHandled = false
    if host.window != nil and not logicalTab:
      dialogHandled = host.calls.dialogMessage(dialogTarget, addr message) != 0
    if host.window == nil or not dialogHandled:
      discard host.calls.translateMessage(addr message)
      discard host.calls.dispatchMessage(addr message)
  finally:
    try:
      # A disabled/ignored click need not move focus. Restore from the actual
      # result only after both dialog routing and normal dispatch have finished.
      if pointerFocus and host.lease != nil and host.bridge.syncFocusTraversal != nil:
        host.bridge.syncFocusTraversal(GetFocus())
    finally: dec host.dispatchDepth
  host.checkCallback()

proc pumpQueued*(host: Win32Host): int =
  ## Bounded drain of messages that are already queued, through the production
  ## dispatch. The nested pump branch and tests share this one implementation, so
  ## tests cannot drift into a second, differently-routed pump.
  host.ownerCheck()
  var message: MSG
  for i in 0..<64:
    if host.calls.peekMessage(addr message, nil, 0, 0, PM_REMOVE) == 0: break
    if message.message == WM_QUIT:
      PostQuitMessage(cast[int32](message.wParam))
      return int(cast[int32](message.wParam))
    host.dispatch(message)
  0

proc pump*(host: Win32Host): int =
  host.ownerCheck()
  host.checkCallback()
  if host.close.complete: return 0
  let nested = host.pumpDepth != 0 or host.busy() or
    (host.session == nil and host.lease == nil and host.close.pending)
  inc host.pumpDepth
  var primary: ref CatchableError
  try:
    var message: MSG
    if nested:
      # No blocking nested GetMessage, and no business/close release in this path.
      return host.pumpQueued()
    host.safeTurn()
    while not host.close.complete:
      if host.window == nil:
        fail("Host native cleanup is incomplete; call destroyHost to retry")
      if host.session == nil and host.lease == nil and host.close.pending: return 0
      var status: BOOL
      if host.frameArmed:
        let ready=host.calls.waitFrameMessage(host.frameTimer)
        case ready
        of 0'u32:
          host.frameArmed=false # auto-reset signal consumed by the ordinary pump.
          host.needsAnimationTick=true
          host.safeTurn()
          # Busy/nested scopes may defer business; still schedule a future wait
          # instead of spinning or losing the one-shot wakeup.
          if not host.close.pending and not host.close.complete:host.armTaskTick()
          continue
        of 1'u32:
          # A system/sent-message wake need not leave a queued message.
          # Remove input nonblocking: a Peek-then-GetMessage sequence can race
          # a sent message that consumes the peeked input and blocks the UI.
          let queued=host.calls.peekMessage(addr message,nil,0,0,PM_REMOVE)
          host.checkCallback()
          if queued==0:
            host.safeTurn()
            continue
          status=if message.message==WM_QUIT:0'i32 else:1'i32
        of 0xffffffff'u32:nativeError("MsgWaitForMultipleObjectsEx frame")
        else:fail("unexpected frame wait result")
      else:
        status=host.calls.getMessage(addr message, nil, 0, 0)
      if status == -1: nativeError("GetMessageW")
      if status == 0: return int(cast[int32](message.wParam))
      host.dispatch(message)
      host.safeTurn()
    return 0
  except CatchableError as error:
    primary = error
    raise error
  finally:
    dec host.pumpDepth
    if host.pumpDepth == 0 and host.close.pending and not host.close.complete and
        host.window != nil and (host.session != nil or host.lease != nil):
      try: host.delayed()
      except CatchableError as secondary:
        host.recordError()
        if primary != nil: primary.msg.add("; pump scheduling secondary: " & secondary.msg)
        else: raise secondary
