## GDI line geometry for STATIC captions; shared by measuring and drawing.
import std/math
import ../../[styles, reading_wrap]
import ./api

type ReadingPlan* = object
  spans*: seq[ReadingSpan]
  step*, left*: int32

proc GetTextExtentExPointW(dc: HDC, text: WidePtr, count, maxExtent: int32,
    fit, partial: ptr int32, size: ptr SIZE): BOOL
    {.stdcall, dynlib:"gdi32.dll", importc, raises:[].}

proc planReadingText*(dc: HDC, text: seq[WCHAR], role: ReadingRole,
                      width: int32, scale: float64): ReadingPlan =
  let indent = case role
    of ReadingRole.quote: 14.0
    of ReadingRole.listItem: 8.0
    else: 0.0
  result.left = min(max(0'i32, width-1), int32(round(indent*scale)))
  result.step = max(1'i32, int32(round(readingLineDip(role)*scale)))
  var metrics: TEXTMETRICW
  if GetTextMetricsW(dc, addr metrics) != 0:
    result.step = max(result.step, metrics.tmHeight)
  if text.len == 0: return
  result.spans = wrapReading(text, int(width-result.left),
    proc(first, last, available: int): int =
      var size: SIZE
      var count: int32
      if GetTextExtentExPointW(dc, unsafeAddr text[first], int32(last-first),
          int32(available), addr count, nil, addr size) == 0: last-first
      else: int(count))
