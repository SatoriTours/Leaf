## Platform-neutral 16x16 linear vector icon definitions (1.5px stroke grid).
## Consumed by Win32 GDI+ anti-aliased rendering (with GDI fallback) and tested on Linux.
import ../styles

type
  IconPrimitiveKind* {.pure.} = enum
    ipPolyline, ipPolygon, ipCircle, ipRect

  IconPoint* = tuple[x, y: float32]

  IconPrimitive* = object
    kind*: IconPrimitiveKind
    points*: seq[IconPoint]
    cx*, cy*, r*: float32
    x*, y*, w*, h*, rx*: float32
    filled*: bool

proc pl(pts: openArray[(float32, float32)]): IconPrimitive =
  result = IconPrimitive(kind: ipPolyline)
  for (x, y) in pts: result.points.add((x, y))

proc pg(pts: openArray[(float32, float32)], filled = false): IconPrimitive =
  result = IconPrimitive(kind: ipPolygon, filled: filled)
  for (x, y) in pts: result.points.add((x, y))

proc ci(cx, cy, r: float32, filled = false): IconPrimitive =
  IconPrimitive(kind: ipCircle, cx: cx, cy: cy, r: r, filled: filled)

proc rc(x, y, w, h: float32, rx = 0.0'f32, filled = false): IconPrimitive =
  IconPrimitive(kind: ipRect, x: x, y: y, w: w, h: h, rx: rx, filled: filled)

proc iconPrimitives*(icon: ButtonIcon): seq[IconPrimitive] =
  ## All coordinates live in a 16x16 logical viewbox designed for 1.5px rounded strokes.
  case icon
  of ButtonIcon.none:
    @[]
  of ButtonIcon.notebook:
    @[rc(3, 2, 10, 12, 1.5), pl([(6'f32, 2'f32), (6, 14)]),
      pl([(8.5'f32, 6'f32), (11, 6)]), pl([(8.5'f32, 9'f32), (11, 9)])]
  of ButtonIcon.star:
    @[pg([(8'f32, 1.8'f32), (9.9, 5.7), (14.2, 6.3), (11.1, 9.3), (11.8, 13.6),
          (8, 11.6), (4.2, 13.6), (4.9, 9.3), (1.8, 6.3), (6.1, 5.7)])]
  of ButtonIcon.archive:
    @[rc(2, 2.5, 12, 3.2, 1.0),
      pl([(3.2'f32, 5.7'f32), (3.2, 13), (12.8, 13), (12.8, 5.7)]),
      pl([(6.2'f32, 9'f32), (9.8, 9)])]
  of ButtonIcon.plus:
    @[pl([(3'f32, 8'f32), (13, 8)]), pl([(8'f32, 3'f32), (8, 13)])]
  of ButtonIcon.dot:
    @[ci(8, 8, 2.5, filled = true)]
  of ButtonIcon.restore:
    @[pl([(2.5'f32, 7.5'f32), (2.5, 13), (13.5, 13), (13.5, 7.5)]),
      pl([(5'f32, 4.5'f32), (8, 1.8), (11, 4.5)]),
      pl([(8'f32, 2'f32), (8, 10)])]
  of ButtonIcon.close:
    @[pl([(3.5'f32, 3.5'f32), (12.5, 12.5)]),
      pl([(12.5'f32, 3.5'f32), (3.5, 12.5)])]
  of ButtonIcon.person:
    @[ci(8, 5, 2.6),
      pl([(2.5'f32, 13.5'f32), (3.5, 11), (6, 9.8), (10, 9.8), (12.5, 11), (13.5, 13.5)])]
  of ButtonIcon.minus:
    @[pl([(3'f32, 8'f32), (13, 8)])]
  of ButtonIcon.chevronDown:
    @[pl([(3.5'f32, 6'f32), (8, 10.5), (12.5, 6)])]
  of ButtonIcon.info:
    @[ci(8, 8, 6.2), pl([(8'f32, 7.2'f32), (8, 11.5)]), ci(8, 4.8, 0.7, filled = true)]
  of ButtonIcon.chevronRight:
    @[pl([(6'f32, 3.5'f32), (10.5, 8), (6, 12.5)])]
  of ButtonIcon.search:
    @[ci(7, 7, 4.5), pl([(10.4'f32, 10.4'f32), (13.8, 13.8)])]
  of ButtonIcon.settings:
    @[ci(8, 8, 2.3),
      pl([(8'f32, 1.8'f32), (8, 3.5)]), pl([(8'f32, 12.5'f32), (8, 14.2)]),
      pl([(1.8'f32, 8'f32), (3.5, 8)]), pl([(12.5'f32, 8'f32), (14.2, 8)]),
      pl([(3.6'f32, 3.6'f32), (4.8, 4.8)]), pl([(11.2'f32, 11.2'f32), (12.4, 12.4)]),
      pl([(12.4'f32, 3.6'f32), (11.2, 4.8)]), pl([(4.8'f32, 11.2'f32), (3.6, 12.4)])]
  of ButtonIcon.trash:
    @[pl([(2.5'f32, 4.2'f32), (13.5, 4.2)]),
      pl([(5.8'f32, 4.2'f32), (5.8, 2.4), (10.2, 2.4), (10.2, 4.2)]),
      pl([(4'f32, 4.2'f32), (4.6, 13.5), (11.4, 13.5), (12, 4.2)]),
      pl([(6.6'f32, 7'f32), (6.6, 11)]), pl([(9.4'f32, 7'f32), (9.4, 11)])]
  of ButtonIcon.edit:
    @[pl([(11'f32, 2.5'f32), (13.5, 5), (5.5, 13), (2.5, 13.5), (3, 10.5), (11, 2.5)])]
  of ButtonIcon.save:
    @[pl([(2.5'f32, 2.5'f32), (11.2, 2.5), (13.5, 4.8), (13.5, 13.5), (2.5, 13.5), (2.5, 2.5)]),
      pl([(5'f32, 2.5'f32), (5, 6), (10.2, 6), (10.2, 2.5)]),
      rc(4.8, 9, 6.4, 4.5, 0.5)]
  of ButtonIcon.check:
    @[pl([(3'f32, 8.2'f32), (6.4, 11.6), (13.2, 4.4)])]
  of ButtonIcon.filter:
    @[pg([(2'f32, 3'f32), (14, 3), (9.5, 8.2), (9.5, 13), (6.5, 11.5), (6.5, 8.2)])]
  of ButtonIcon.sort:
    @[pl([(5'f32, 3'f32), (5, 13)]), pl([(2.8'f32, 5.2'f32), (5, 3), (7.2, 5.2)]),
      pl([(11'f32, 13'f32), (11, 3)]), pl([(8.8'f32, 10.8'f32), (11, 13), (13.2, 10.8)])]
  of ButtonIcon.refresh:
    @[pl([(13.2'f32, 6'f32), (12, 3.6), (9.5, 2.4), (6.4, 2.4), (3.8, 4), (2.6, 6.6),
          (2.8, 9.6), (4.6, 12.2), (7.4, 13.5), (10.5, 13), (12.8, 11)]),
      pl([(13.4'f32, 2.8'f32), (13.4, 6.2), (10, 6.2)])]
  of ButtonIcon.folder:
    @[pg([(2'f32, 3.5'f32), (6.4, 3.5), (7.8, 5.2), (14, 5.2), (14, 13), (2, 13)])]
  of ButtonIcon.file:
    @[pg([(3.5'f32, 2'f32), (9.5, 2), (12.5, 5), (12.5, 14), (3.5, 14)]),
      pl([(9.5'f32, 2'f32), (9.5, 5), (12.5, 5)])]
  of ButtonIcon.sun:
    @[ci(8, 8, 2.8),
      pl([(8'f32, 1.8'f32), (8, 3.3)]), pl([(8'f32, 12.7'f32), (8, 14.2)]),
      pl([(1.8'f32, 8'f32), (3.3, 8)]), pl([(12.7'f32, 8'f32), (14.2, 8)]),
      pl([(3.6'f32, 3.6'f32), (4.7, 4.7)]), pl([(11.3'f32, 11.3'f32), (12.4, 12.4)]),
      pl([(12.4'f32, 3.6'f32), (11.3, 4.7)]), pl([(4.7'f32, 11.3'f32), (3.6, 12.4)])]
  of ButtonIcon.moon:
    @[pg([(12.8'f32, 10.2'f32), (11, 12.6), (8.2, 13.5), (5.2, 12.8), (3.1, 10.6),
          (2.5, 7.6), (3.6, 4.7), (6, 2.9), (7.4, 2.6), (6.6, 4.8), (7.1, 7.3),
          (8.9, 9.2), (11.2, 9.8)])]
  of ButtonIcon.copy:
    @[rc(5.5, 5.5, 8, 8.5, 1.2),
      pl([(3.8'f32, 10.5'f32), (2.5, 10.5), (2.5, 2.5), (10.5, 2.5), (10.5, 3.8)])]
  of ButtonIcon.download:
    @[pl([(8'f32, 2.5'f32), (8, 10.2)]),
      pl([(4.8'f32, 7.2'f32), (8, 10.4), (11.2, 7.2)]),
      pl([(2.5'f32, 11'f32), (2.5, 13.5), (13.5, 13.5), (13.5, 11)])]
  of ButtonIcon.upload:
    @[pl([(8'f32, 10.5'f32), (8, 2.8)]),
      pl([(4.8'f32, 5.8'f32), (8, 2.6), (11.2, 5.8)]),
      pl([(2.5'f32, 11'f32), (2.5, 13.5), (13.5, 13.5), (13.5, 11)])]
  of ButtonIcon.share:
    @[ci(11.8, 3.6, 1.8), ci(4.2, 8, 1.8), ci(11.8, 12.4, 1.8),
      pl([(5.8'f32, 7.1'f32), (10.2, 4.5)]), pl([(5.8'f32, 8.9'f32), (10.2, 11.5)])]
  of ButtonIcon.link:
    @[pl([(6.6'f32, 9.4'f32), (9.4, 6.6)]),
      pl([(6.5'f32, 5.5'f32), (8.6, 3.4), (11.2, 3.4), (12.6, 4.8), (12.6, 7.4), (10.5, 9.5)]),
      pl([(9.5'f32, 10.5'f32), (7.4, 12.6), (4.8, 12.6), (3.4, 11.2), (3.4, 8.6), (5.5, 6.5)])]
  of ButtonIcon.lock:
    @[rc(3, 7, 10, 6.8, 1.4),
      pl([(5.2'f32, 7'f32), (5.2, 4.8), (6.2, 3), (8, 2.4), (9.8, 3), (10.8, 4.8), (10.8, 7)])]
  of ButtonIcon.eye:
    @[pg([(1.8'f32, 8'f32), (4.2, 4.6), (8, 3.6), (11.8, 4.6), (14.2, 8),
          (11.8, 11.4), (8, 12.4), (4.2, 11.4)]),
      ci(8, 8, 2.0)]
  of ButtonIcon.bell:
    @[pl([(3'f32, 11.2'f32), (13, 11.2)]),
      pl([(4.2'f32, 11.2'f32), (4.2, 6.8), (5.4, 4), (8, 3), (10.6, 4), (11.8, 6.8), (11.8, 11.2)]),
      pl([(6.6'f32, 13.2'f32), (8, 14), (9.4, 13.2)])]
  of ButtonIcon.calendar:
    @[rc(2.5, 3.5, 11, 10.5, 1.5),
      pl([(2.5'f32, 6.8'f32), (13.5, 6.8)]),
      pl([(5.5'f32, 2'f32), (5.5, 4.6)]), pl([(10.5'f32, 2'f32), (10.5, 4.6)])]
  of ButtonIcon.clock:
    @[ci(8, 8, 6.0), pl([(8'f32, 4.5'f32), (8, 8), (10.8, 9.6)])]
  of ButtonIcon.home:
    @[pl([(2.2'f32, 7.5'f32), (8, 2.5), (13.8, 7.5)]),
      pl([(3.8'f32, 6.5'f32), (3.8, 13.5), (12.2, 13.5), (12.2, 6.5)]),
      pl([(6.6'f32, 13.5'f32), (6.6, 9.6), (9.4, 9.6), (9.4, 13.5)])]
  of ButtonIcon.menu:
    @[pl([(2.5'f32, 4'f32), (13.5, 4)]),
      pl([(2.5'f32, 8'f32), (13.5, 8)]),
      pl([(2.5'f32, 12'f32), (13.5, 12)])]
  of ButtonIcon.moreHorizontal:
    @[ci(3.8, 8, 1.1, filled = true), ci(8, 8, 1.1, filled = true), ci(12.2, 8, 1.1, filled = true)]
  of ButtonIcon.chevronUp:
    @[pl([(3.5'f32, 10'f32), (8, 5.5), (12.5, 10)])]
  of ButtonIcon.chevronLeft:
    @[pl([(10'f32, 3.5'f32), (5.5, 8), (10, 12.5)])]
  of ButtonIcon.arrowLeft:
    @[pl([(13'f32, 8'f32), (3.2, 8)]), pl([(7'f32, 4'f32), (3, 8), (7, 12)])]
  of ButtonIcon.arrowRight:
    @[pl([(3'f32, 8'f32), (12.8, 8)]), pl([(9'f32, 4'f32), (13, 8), (9, 12)])]
  of ButtonIcon.alertTriangle:
    @[pg([(8'f32, 2.4'f32), (14, 13.2), (2, 13.2)]),
      pl([(8'f32, 6.2'f32), (8, 9.6)]), ci(8, 11.4, 0.7, filled = true)]
  of ButtonIcon.checkCircle:
    @[ci(8, 8, 6.0), pl([(5.2'f32, 8.2'f32), (7.2, 10.2), (11, 6)])]
  of ButtonIcon.xCircle:
    @[ci(8, 8, 6.0), pl([(5.6'f32, 5.6'f32), (10.4, 10.4)]),
      pl([(10.4'f32, 5.6'f32), (5.6, 10.4)])]
  of ButtonIcon.helpCircle:
    @[ci(8, 8, 6.0),
      pl([(6'f32, 6.2'f32), (6.6, 4.8), (8.2, 4.5), (9.8, 5.4), (9.6, 7), (8, 8), (8, 9.2)]),
      ci(8, 11.4, 0.7, filled = true)]
  of ButtonIcon.tag:
    @[pg([(2.5'f32, 2.5'f32), (7.8, 2.5), (13.5, 8.2), (8.2, 13.5), (2.5, 7.8)]),
      ci(5.5, 5.5, 0.9, filled = true)]
  of ButtonIcon.bookmark:
    @[pg([(4'f32, 2.5'f32), (12, 2.5), (12, 13.8), (8, 10.8), (4, 13.8)])]
  of ButtonIcon.sidebar:
    @[rc(2, 2.5, 12, 11, 1.5), pl([(6'f32, 2.5'f32), (6, 13.5)])]
  of ButtonIcon.externalLink:
    @[pl([(9.5'f32, 2.5'f32), (13.5, 2.5), (13.5, 6.5)]),
      pl([(7.5'f32, 8.5'f32), (13.5, 2.5)]),
      pl([(11.5'f32, 9'f32), (11.5, 13.5), (2.5, 13.5), (2.5, 4.5), (7, 4.5)])]
  of ButtonIcon.leaf:
    @[pg([(4'f32, 11.8'f32), (3, 9.8), (3, 7.6), (4, 5.6), (6.1, 3.9),
          (9.2, 2.8), (14, 2), (13.2, 6.8), (12.1, 9.9), (10.4, 12),
          (8.4, 13), (6.2, 13)]),
      pl([(2'f32, 14'f32), (10.5, 5.5)]),
      pl([(6.5'f32, 6.6'f32), (6.5, 9.5), (9.4, 9.5)])]
