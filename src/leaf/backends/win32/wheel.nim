## Vertical wheel policy and motion in DIP, independent of USER32.
func wheelStep*(lines: uint32, line, page: float64): float64 =
  # SPI_GETWHEELSCROLLLINES returns UINT, including UINT_MAX for a page.
  if lines == high(uint32): max(line, page)
  else: float64(lines) * line

type WheelRun* = object
  shift, lower, upper: float64

func startWheelRun*(reach: float64): WheelRun =
  WheelRun(upper: reach)

proc addWheelDelta*(run: var WheelRun, delta, reach: float64) =
  # Compose clamp(x + delta, 0, reach) for each packet. Keeping both
  # endpoints preserves a reversal at either edge, even when a preceding
  # keyboard or scrollbar intent has yet to determine the starting offset.
  run.shift += delta
  run.lower = clamp(run.lower + delta, 0.0, reach)
  run.upper = clamp(run.upper + delta, 0.0, reach)

func wheelTarget*(run: WheelRun, offset: float64): float64 =
  clamp(offset + run.shift, run.lower, run.upper)
