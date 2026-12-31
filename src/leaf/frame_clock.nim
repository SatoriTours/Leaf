## Internal monotonic display-frame pacing. No wall clock, polling or catch-up
## frames. The default 120Hz interval is retained for callers/tests that do not
## provide a display rate; hosts pass an adaptive interval from their monitor.
const
  FrameIntervalNs* = 1_000_000_000'i64 div 120
  DefaultFrameRefreshHz* = 60
  MinFrameRefreshHz* = 24
  MaxFrameRefreshHz* = 1000

proc validRefreshRate*(hz: int): bool =
  hz in MinFrameRefreshHz..MaxFrameRefreshHz

proc normalizeRefreshRate*(hz: int): int =
  if validRefreshRate(hz): hz else: DefaultFrameRefreshHz

proc resolveDisplayRefreshHz*(monitorHz, compositionHz: int): int =
  ## Prefer the valid refresh rate of the monitor that owns the window. Fall
  ## back to the DWM composition cadence only when the monitor value is absent
  ## or invalid, then to a conservative 60Hz timer schedule. This selects a
  ## timer interval only; it does not claim vertical-sync presentation.
  if validRefreshRate(monitorHz): return monitorHz
  if validRefreshRate(compositionHz): return compositionHz
  DefaultFrameRefreshHz

proc frameIntervalNs*(refreshHz: int): int64 =
  let hz = normalizeRefreshRate(refreshHz)
  1_000_000_000'i64 div hz

proc nextFrameDeadline*(previous, now: int64,
    intervalNs: int64 = FrameIntervalNs): int64 =
  if previous < 0 or now < 0:
    raise newException(ValueError, "negative frame clock")
  if intervalNs <= 0 or intervalNs > 1_000_000_000'i64:
    raise newException(ValueError, "invalid frame interval")
  if previous > now: return previous
  let steps = if previous == 0: 1'i64 else: (now - previous) div intervalNs + 1
  let base = if previous == 0: now else: previous
  if steps > (high(int64) - base) div intervalNs:
    raise newException(ValueError, "frame deadline exhausted")
  base + steps * intervalNs

proc frameDue100ns*(deadline, now: int64): int64 =
  if deadline < 0 or now < 0:
    raise newException(ValueError, "negative frame clock")
  if deadline <= now: return -1
  let delta = deadline - now
  -(delta div 100 + int64(ord(delta mod 100 != 0)))
