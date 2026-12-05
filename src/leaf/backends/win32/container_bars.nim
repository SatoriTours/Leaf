## Win32 standard scroll-bar post-conditions, without USER32 access.
##
## SetScrollInfo does not promise that a bar survives the write: a bar whose
## page covers its whole range is removed, and Windows may still answer
## GetScrollInfo for the removed bar with a meaningless tuple (a real run
## reported nPage 0 with a stale nMax). The surviving WS_HSCROLL/WS_VSCROLL
## style bit is therefore the authoritative fact: a plan that keeps a bar is
## verified by an exact readback, a plan that drops one by that bit alone.

type
  BarExpectation* = enum
    barMustRemain ## the plan still needs this bar to exist
    barMustVanish ## the plan's page covers the range, so Windows removes it

  BarObservation* = object
    windowValid*: bool ## IsWindow after the write
    styleQueryFailed*: bool ## GetWindowLongW failed, so nothing is known
    stylePresent*: bool ## the axis style bit (WS_HSCROLL/WS_VSCROLL) is set
    readback*: bool ## GetScrollInfo succeeded for a still-present bar
    matches*: bool ## that readback returned exactly the written fields

  BarFailure* = enum
    barAccepted
    barWindowGone ## the control HWND is no longer valid
    barStyleUnreadable ## GetWindowLongW failed; no post-condition is claimable
    barExpectationUnmet ## must remain but is gone, or must vanish but is visible
    barStateDiffers ## a remaining bar refused or misreported its written state

func barRemovedByPageRange*(nMin, nMax: int32, nPage: uint32): bool =
  ## True when the plan's own page covers its range: SetScrollInfo removes the
  ## bar, and its stored fields stop describing the plan. nPage 0 means no page
  ## was written, which never removes a bar.
  if nPage == 0: return false
  let span = int64(nMax) - int64(nMin) + 1
  if span <= 0: return true # degenerate range: nothing can be scrolled
  int64(nPage) >= span

func barExpectation*(nMin, nMax: int32, nPage: uint32): BarExpectation =
  ## What the write asks for, independent of anything the API reports back.
  if barRemovedByPageRange(nMin, nMax, nPage): barMustVanish else: barMustRemain

func classifyBar*(expectation: BarExpectation,
    observed: BarObservation): BarFailure =
  ## Judge one post-write observation against the plan's expectation.
  if not observed.windowValid: return barWindowGone
  if observed.styleQueryFailed: return barStyleUnreadable
  case expectation
  of barMustVanish:
    if observed.stylePresent: barExpectationUnmet else: barAccepted
  of barMustRemain:
    if not observed.stylePresent: barExpectationUnmet
    elif not observed.readback: barStateDiffers
    elif not observed.matches: barStateDiffers
    else: barAccepted

func describeBarFailure*(failure: BarFailure): string =
  case failure
  of barAccepted: "accepted"
  of barWindowGone: "control HWND is no longer valid"
  of barStyleUnreadable: "GetWindowLongW failed for the scroll style"
  of barExpectationUnmet: "scroll bar exists against the plan's page range"
  of barStateDiffers: "present scroll bar does not report the written state"
