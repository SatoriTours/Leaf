## Shared line planning for static native reading text.
import std/unicode
import ./styles

type
  ReadingSpan* = object
    start*, count*: int
  ReadingFit* = proc(first, last, width: int): int {.closure.}
  Scalar = tuple[value, next: int]

proc readingLineDip*(role: ReadingRole): float64 =
  case role
  of ReadingRole.title: 36
  of ReadingRole.heading: 28
  of ReadingRole.messageBody: 18
  of ReadingRole.messageCaption: 16
  else: 27.5

proc scalar8(text: string, start: int): Scalar =
  var i = start
  var value: Rune
  fastRuneAt(text, i, value, true)
  (int(value), i)

proc scalar16(text: openArray[uint16], start: int): Scalar =
  let a = int(text[start])
  if a in 0xd800..0xdbff and start+1 < text.len and text[start+1] in 0xdc00'u16..0xdfff'u16:
    (0x10000 + ((a-0xd800) shl 10) + int(text[start+1])-0xdc00, start+2)
  else:
    (a, start+1)

proc extendsReadingCluster(value: int): bool =
  Rune(value).isCombining or value in 0xfe00..0xfe0f or
    value in 0xe0100..0xe01ef or value in 0x1f3fb..0x1f3ff

template visibleEnd(text, start, limit, decode: untyped): int =
  ## Deliberately bounded rule set, NOT Unicode UAX #29 segmentation.
  ## Nim's isCombining covers its five combining-mark ranges. Also protect
  ## variation selectors, emoji skin tones, and explicit ZWJ sequences.
  ## A hard break always ends a sequence (keep CRLF itself together).
  block:
    var previous = decode(text, start)
    var boundary = previous.next
    while boundary < limit:
      let following = decode(text, boundary)
      if previous.value == 13 and following.value == 10:
        boundary = following.next
        break
      if previous.value in [10, 13] or following.value in [10, 13]: break
      if following.value != 0x200d and previous.value != 0x200d and
          not extendsReadingCluster(following.value): break
      boundary = following.next
      previous = following
    boundary

proc nextReadingBoundary*(text: string, start: int): int =
  ## Advance from a UTF-8 scalar boundary. Same display rules as wrapReading.
  if start >= text.len: return text.len
  visibleEnd(text, start, text.len, scalar8)

proc asciiWord(a: uint16): bool =
  a in uint16('A')..uint16('Z') or a in uint16('a')..uint16('z') or
    a in uint16('0')..uint16('9')

proc wrapReading*(text: openArray[uint16], width: int, fit: ReadingFit): seq[ReadingSpan] =
  ## Measurement and paint share the same boundaries. If a cluster does not
  ## fit, put it on one line anyway rather than splitting or stalling.
  var pos = 0
  while pos < text.len:
    var limit = pos
    while limit < text.len and text[limit] notin [10'u16, 13'u16]: inc limit
    if limit == pos: result.add(ReadingSpan(start: pos))
    var boundaries = @[pos]
    while boundaries[^1] < limit:
      boundaries.add(visibleEnd(text, boundaries[^1], limit, scalar16))
    var i = 0
    while i+1 < boundaries.len:
      let start = boundaries[i]
      let fitEnd = start + clamp(fit(start, limit, max(1, width)), 0, limit-start)
      var stop = i+1
      while stop+1 < boundaries.len and boundaries[stop+1] <= fitEnd:
        inc stop
      if boundaries[stop] < limit and asciiWord(text[boundaries[stop]-1]) and
          asciiWord(text[boundaries[stop]]):
        var word = stop
        while word > i and asciiWord(text[boundaries[word]-1]): dec word
        if word > i: stop = word
      result.add(ReadingSpan(start: start, count: boundaries[stop]-start))
      i = stop
    pos = limit
    if pos < text.len:
      if pos+1 < text.len and text[pos] == 13 and text[pos+1] == 10: inc pos
      inc pos
