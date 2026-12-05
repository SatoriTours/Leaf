## Pure decision table for Win32 scroll-bar post-conditions (no USER32 calls).
import std/unittest
import leaf/backends/win32/container_bars

proc observed(windowValid = true, styleQueryFailed = false, stylePresent = true,
    readback = true, matches = true): BarObservation =
  BarObservation(windowValid: windowValid, styleQueryFailed: styleQueryFailed,
    stylePresent: stylePresent, readback: readback, matches: matches)

suite "standard scroll-bar post-conditions":
  test "a page that covers the range asks for removal":
    check barExpectation(0, 159, 160) == barMustVanish # content fits exactly
    check barExpectation(0, 99, 100) == barMustVanish
    check barExpectation(0, 99, 101) == barMustVanish # a plan may round up
    check barExpectation(10, 49, 40) == barMustVanish
    check barExpectation(-20, -1, 20) == barMustVanish
    check barExpectation(0, 0, 1) == barMustVanish # the never-applied frame
    check barExpectation(5, 4, 1) == barMustVanish

  test "a scrollable range asks for the bar to remain":
    check barExpectation(0, 159, 120) == barMustRemain
    check barExpectation(0, 99, 99) == barMustRemain
    check barExpectation(10, 49, 39) == barMustRemain
    check barExpectation(-20, -1, 19) == barMustRemain
    check barExpectation(low(int32), high(int32), 1) == barMustRemain
    check barExpectation(0, 99, 0) == barMustRemain # no page was written

  test "removal is accepted only when the axis style bit is really gone":
    check classifyBar(barMustVanish, observed(stylePresent = false, readback = false,
      matches = false)) == barAccepted
    # The real Windows run answered the removed bar with nPage 0 and a stale
    # nMax; those fields are meaningless once the style bit is gone.
    check classifyBar(barMustVanish, observed(stylePresent = false, readback = true,
      matches = false)) == barAccepted

  test "a bar that should be gone but is still visible is a failure":
    check classifyBar(barMustVanish, observed(stylePresent = true, matches = false)) ==
      barExpectationUnmet
    check classifyBar(barMustVanish, observed(stylePresent = true, matches = true)) ==
      barExpectationUnmet

  test "a bar that must remain is verified by its exact written state":
    check classifyBar(barMustRemain, observed()) == barAccepted
    check classifyBar(barMustRemain, observed(readback = false, matches = false)) ==
      barStateDiffers # a refused readback of a live bar is a real rejection
    check classifyBar(barMustRemain, observed(matches = false)) == barStateDiffers
    check classifyBar(barMustRemain, observed(stylePresent = false)) == barExpectationUnmet

  test "an unreadable window or style never counts as acceptance":
    for expectation in [barMustRemain, barMustVanish]:
      check classifyBar(expectation, observed(windowValid = false)) == barWindowGone
      check classifyBar(expectation,
        observed(styleQueryFailed = true)) == barStyleUnreadable

  test "every failure class explains itself":
    check describeBarFailure(barAccepted) == "accepted"
    for failure in [barWindowGone, barStyleUnreadable, barExpectationUnmet, barStateDiffers]:
      check describeBarFailure(failure).len > 0
