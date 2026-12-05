## Standard scroll-bar readback semantics, without USER32 access.
##
## A standard bar whose page already covers the whole range is removed instead
## of scrolled, and Windows refuses to report a removed bar through
## GetScrollInfo. That refusal is the state the plan asked for, not evidence
## that the write failed; a bar that still exists must report exactly the
## range and position that were written.

type
  BarReadback* = enum
    barVerified ## GetScrollInfo reported exactly the requested bar state
    barRemoved ## the page covers the range, so the bar no longer exists
    barMismatch ## the bar exists but reports another state, or cannot be read

func barRemovedByPageRange*(nMin, nMax: int32, nPage: uint32): bool =
  ## True when the plan's own page covers its range: SetScrollInfo hides the
  ## bar and GetScrollInfo then fails. nPage 0 means no page was written, which
  ## never removes a bar.
  if nPage == 0: return false
  let span = int64(nMax) - int64(nMin) + 1
  if span <= 0: return true # degenerate range: nothing can be scrolled
  int64(nPage) >= span

func classifyBarReadback*(readback, matches: bool,
    nMin, nMax: int32, nPage: uint32): BarReadback =
  ## Classify one post-write readback. `readback` is GetScrollInfo's success,
  ## `matches` whether it returned the exact requested fields.
  if readback:
    if matches: barVerified else: barMismatch
  elif barRemovedByPageRange(nMin, nMax, nPage): barRemoved
  else: barMismatch
