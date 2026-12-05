## Pure decision table for standard scroll-bar readback (no USER32 calls).
import std/unittest
import leaf/backends/win32/container_bars

suite "standard scroll-bar readback semantics":
  test "a page that covers the range removes the bar instead of scrolling it":
    check barRemovedByPageRange(0, 159, 160) # content fits exactly
    check barRemovedByPageRange(0, 99, 100)
    check barRemovedByPageRange(0, 99, 101) # a plan may round the page up
    check barRemovedByPageRange(10, 49, 40) # non-zero origin
    check barRemovedByPageRange(-20, -1, 20) # negative origin, filter style

  test "a scrollable range keeps its bar and must be read back":
    check not barRemovedByPageRange(0, 159, 120)
    check not barRemovedByPageRange(0, 99, 99)
    check not barRemovedByPageRange(10, 49, 39)
    check not barRemovedByPageRange(-20, -1, 19)
    check not barRemovedByPageRange(low(int32), high(int32), 1)

  test "a write without SIF_PAGE never removes the bar":
    check not barRemovedByPageRange(0, 99, 0)
    check not barRemovedByPageRange(0, 0, 0)

  test "a degenerate request removes the bar":
    check barRemovedByPageRange(0, 0, 1) # the default, never-applied frame
    check barRemovedByPageRange(5, 4, 1)

  test "only an exact readback verifies a bar that still exists":
    check classifyBarReadback(true, true, 0, 159, 120) == barVerified
    check classifyBarReadback(true, false, 0, 159, 120) == barMismatch
    check classifyBarReadback(true, false, 0, 159, 160) == barMismatch

  test "a refused readback is expected only for a removed bar":
    check classifyBarReadback(false, false, 0, 159, 160) == barRemoved
    check classifyBarReadback(false, false, 0, 0, 1) == barRemoved
    check classifyBarReadback(false, false, 0, 159, 120) == barMismatch
    check classifyBarReadback(false, false, 0, 99, 0) == barMismatch
