import ../fixture_app
from ../../examples/counter import counterApp
import std/[unittest, tables, options, math, unicode, strutils]
import leaf/[core, widgets, styles, backend, backend_session, native_layout, graphics, select_protocol, popover_protocol, overlay_protocol]
import leaf/[native_theme,host_session, host_protocol, native_host_adapter]
import leaf/backends/headless
import leaf/backends/win32/[capabilities, visible_layout]

proc ent(handle: uint64, parent: uint64, kind: NodeKind, index: int,
         layout: LayoutProps = default(LayoutProps)): MountedEntity =
  MountedEntity(handle: NodeHandle(handle), parent: NodeHandle(parent),
    nodeId: "n" & $handle, kind: kind, index: index,
    props: NormalizedProps(layout: layout))

proc fixedDim(value: float64): Option[Dimension] =
  some(Dimension(kind: dkFixed, value: value))

proc fillDim(): Option[Dimension] = some(Dimension(kind: dkFill))

proc autoDim(): Option[Dimension] = some(Dimension(kind: dkAuto))

proc zeroMeasure(entity: MountedEntity, available: DipSize): DipSize =
  DipSize(width: 0, height: 0)

proc makeHost(): HostContext =
  HostContext(sessionId: 7, mountGeneration: 1, contentWidth: 300,
    contentHeight: 200, scale: 1.0)

suite "Bounded DIP linear layout":
  test "row allocation with fixed and weighted fills":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0,
      LayoutProps(padding: some(5.0), gap: some(5.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10)))
    entities[NodeHandle(3)] = ent(3, 1, text, 1,
      LayoutProps(width: fillDim(), flexGrow: some(2.0)))
    entities[NodeHandle(4)] = ent(4, 1, text, 2, LayoutProps(width: fillDim()))
    let boxes = layoutTree(entities, DipSize(width: 120, height: 40), zeroMeasure)
    check boxes.len == 4
    check boxes[0].handle == NodeHandle(1)
    check boxes[0].rect == DipRect(x: 0, y: 0, width: 120, height: 40)
    check boxes[1].rect.width == 10
    check boxes[2].rect.width == 60
    check boxes[3].rect.width == 30
    check boxes[1].rect.x == 5
    check boxes[2].rect.x == 20
    check boxes[3].rect.x == 85

  test "capped row growth gives remaining width to the next fill":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignStretch)))
    nodes[NodeHandle(2)] = ent(2, 1, column, 0, LayoutProps(width: fillDim(),
      flexGrow: some(3.0), maxWidth: some(40.0), maxHeight: some(30.0),
      align: some(alignStretch)))
    nodes[NodeHandle(3)] = ent(3, 2, text, 0, LayoutProps(width: fillDim(),
      maxWidth: some(32.0), height: fixedDim(2), minHeight: some(14.0)))
    nodes[NodeHandle(4)] = ent(4, 1, text, 1, LayoutProps(width: fillDim()))
    let boxes = layoutTree(nodes, DipSize(width: 120, height: 80), zeroMeasure)
    check boxes[1].rect == DipRect(width: 40, height: 30)
    check boxes[2].rect == DipRect(width: 32, height: 14)
    check boxes[3].rect == DipRect(x: 40, width: 80, height: 80)
    check pixelEdges(boxes[2].rect, 144) == (0, 0, 48, 21)

  test "column fill minima reserve space and capped growth leaves justify space":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(justify: some(justifyEnd)))
    nodes[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(height: fillDim(),
      minHeight: some(20.0), maxHeight: some(30.0), width: fixedDim(20), maxWidth: some(0.0)))
    nodes[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(height: fillDim(), maxHeight: some(15.0)))
    let boxes = layoutTree(nodes, DipSize(width: 50, height: 80), zeroMeasure)
    check boxes[1].rect == DipRect(y: 35, width: 0, height: 30)
    check boxes[2].rect == DipRect(y: 65, height: 15)
    let tight = layoutTree(nodes, DipSize(width: 50, height: 10), zeroMeasure)
    check tight[1].rect.height == 20
    check tight[2].rect.y == 20 and tight[2].rect.height == 0

  test "subtree bounds constrain measurement before wrapping, with minimum winning conflicts":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(width: fixedDim(90),
      maxWidth: some(40.0), padding: some(4.0), minHeight: some(50.0),
      maxHeight: some(10.0)))
    nodes[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(minWidth: some(32.0)))
    let measure = proc(e: MountedEntity, available: DipSize): DipSize =
      check available.width == 32
      DipSize(width: 5, height: 36)
    var scope = initLayoutScope(nodes, measure)
    let size = DipSize(width: 200, height: 15)
    check scope.measureSubtree(NodeHandle(1), size) == DipSize(width: 40, height: 50)
    let viewport = DipRect(width: 200, height: 15)
    for boxes in [layoutTree(nodes, size, measure),
        scope.layoutSubtree(NodeHandle(1), viewport, viewport)]:
      check boxes[0].rect == DipRect(width: 40, height: 50)
      check boxes[0].clip == viewport
      check boxes[1].rect == DipRect(x: 4, y: 4, width: 32, height: 36)

  test "nested column inside a row":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0,
      LayoutProps(padding: some(4.0), gap: some(6.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(50)))
    entities[NodeHandle(3)] = ent(3, 1, column, 1,
      LayoutProps(width: fillDim(), gap: some(2.0)))
    entities[NodeHandle(4)] = ent(4, 3, text, 0, LayoutProps(height: fixedDim(10)))
    entities[NodeHandle(5)] = ent(5, 3, text, 1, LayoutProps(height: fixedDim(20)))
    let boxes = layoutTree(entities, DipSize(width: 200, height: 100), zeroMeasure)
    check boxes.len == 5
    check boxes[1].rect.x == 4
    check boxes[1].rect.width == 50
    check boxes[2].rect.x == 60
    check boxes[2].rect.width == 136
    check boxes[2].rect.height == 32
    check boxes[3].rect.y == 4
    check boxes[3].rect.height == 10
    check boxes[4].rect.y == 16
    check boxes[4].rect.height == 20

  test "empty and single child containers":
    var empty: Table[NodeHandle, MountedEntity]
    empty[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(padding: some(3.0)))
    let emptyBoxes = layoutTree(empty, DipSize(width: 50, height: 20), zeroMeasure)
    check emptyBoxes.len == 1
    check emptyBoxes[0].rect == DipRect(x: 0, y: 0, width: 50, height: 20)

    var single: Table[NodeHandle, MountedEntity]
    single[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(padding: some(3.0)))
    single[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(30)))
    let singleBoxes = layoutTree(single, DipSize(width: 50, height: 20), zeroMeasure)
    check singleBoxes.len == 2
    check singleBoxes[1].rect.x == 3
    check singleBoxes[1].rect.width == 30

  test "visible descendants can return from an offscreen parent but not pass a hidden ancestor":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0)
    nodes[NodeHandle(2)] = ent(2, 1, row, 0, LayoutProps(width: fixedDim(95), height: fixedDim(50)))
    nodes[NodeHandle(3)] = ent(3, 2, text, 0, LayoutProps(width: fixedDim(120)))
    nodes[NodeHandle(4)] = ent(4, 2, column, 1, LayoutProps(width: fixedDim(10),
      height: fixedDim(18), align: some(alignEnd), overflow: some(overflowVisible)))
    nodes[NodeHandle(5)] = ent(5, 4, row, 0, LayoutProps(width: fixedDim(55),
      height: fixedDim(10), overflow: some(overflowVisible)))
    nodes[NodeHandle(6)] = ent(6, 5, button, 0,
      LayoutProps(width: fixedDim(60), height: fixedDim(25)))
    let boxes = layoutTree(nodes, DipSize(width: 180, height: 80), zeroMeasure)
    check boxes[3].rect.x == 120
    check boxes[5].rect == DipRect(x: 75, width: 60, height: 25)
    check boxes[5].clip == DipRect(width: 95, height: 50)
    nodes[NodeHandle(4)].props.layout.overflow = some(overflowHidden)
    check layoutTree(nodes, DipSize(width: 180, height: 80), zeroMeasure)[5].clip.width == 0

  test "USER32 carrier includes nested clipped footprints but not holes at 144 DPI":
    var nodes: Table[NodeHandle, MountedEntity]
    let visible = LayoutProps(overflow: some(overflowVisible))
    nodes[NodeHandle(1)] = ent(1, 0, row, 0, visible)
    nodes[NodeHandle(2)] = ent(2, 1, column, 0, visible)
    nodes[NodeHandle(3)] = ent(3, 2, button, 0)
    let clip = DipRect(width: 80, height: 64)
    let boxes = @[LayoutBox(handle: NodeHandle(1), rect: DipRect(width: 8, height: 8), clip: clip),
      LayoutBox(handle: NodeHandle(2), rect: DipRect(x: 90, width: 8, height: 8), clip: clip),
      LayoutBox(handle: NodeHandle(3), rect: DipRect(x: 10.5, y: 20, width: 90, height: 16), clip: clip)]
    let plan = visibleCarriers(boxes, nodes, 144)
    check plan[NodeHandle(2)].bounds == (16, 30, 120, 54)
    check plan[NodeHandle(1)].bounds == (0, 0, 120, 54)
    check plan[NodeHandle(1)].parts.len == 2
    check (0, 0, 12, 12) in plan[NodeHandle(1)].parts
    check (16, 30, 120, 54) in plan[NodeHandle(1)].parts

  test "gap larger than the space does not shrink children":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0,
      LayoutProps(padding: some(2.0), gap: some(30.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10)))
    entities[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: fixedDim(10)))
    let boxes = layoutTree(entities, DipSize(width: 20, height: 10), zeroMeasure)
    check boxes[1].rect.width == 10
    check boxes[2].rect.width == 10
    check boxes[1].rect.x == 2
    check boxes[2].rect.x == 42

  test "negative remainder does not shrink":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(20)))
    entities[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: fixedDim(20)))
    let boxes = layoutTree(entities, DipSize(width: 30, height: 10), zeroMeasure)
    check boxes[1].rect.width == 20
    check boxes[2].rect.width == 20
    check boxes[1].rect.x == 0
    check boxes[2].rect.x == 20

  test "row shrink uses factor times base, freezes minima, and remeasures at allocated width":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0)
    nodes[NodeHandle(2)] = ent(2, 1, row, 0, LayoutProps(gap: some(5.0)))
    nodes[NodeHandle(3)] = ent(3, 2, text, 0, LayoutProps(width: fixedDim(80),
      minWidth: some(35.0), flexShrink: some(2.0)))
    nodes[NodeHandle(4)] = ent(4, 2, text, 1, LayoutProps(width: fixedDim(40),
      flexShrink: some(1.0)))
    nodes[NodeHandle(5)] = ent(5, 2, text, 2, LayoutProps(width: fixedDim(10),
      flexShrink: some(0.0)))
    nodes[NodeHandle(6)] = ent(6, 1, text, 1)
    let measure = proc(e: MountedEntity, a: DipSize): DipSize =
      DipSize(height: (if e.handle == NodeHandle(3) and a.width < 60: 24.0 else: 8.0))
    # Base+gaps=140. First split 50 in ratio 4:1; then freeze 35 and give
    # the rest to the second child. The final box cannot consume either gap.
    for (available, w1, w2, height) in [(160, 80, 40, 8), (90, 40, 30, 24),
        (70, 35, 15, 24), (20, 35, 0, 24)]:
      let boxes = layoutTree(nodes, DipSize(width: float64(available), height: 80), measure)
      check abs(boxes[2].rect.width - float64(w1)) < 1e-9
      check abs(boxes[3].rect.width - float64(w2)) < 1e-9
      check abs(boxes[4].rect.x - float64(w1+w2+10)) < 1e-9
      check boxes[4].rect.width == 10
      check boxes[1].rect.height == float64(height)
      check boxes[5].rect.y == float64(height)

  test "column shrink freezes successive floors before charging the last peer":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(gap: some(5.0)))
    for i, base in [80.0, 40.0, 40.0]:
      let h = uint64(i+2)
      nodes[NodeHandle(h)] = ent(h, 1, text, i, LayoutProps(height: fixedDim(base),
        minHeight: some([75.0, 30.0, 0.0][i]), flexShrink: some([2.0, 1.0, 1.0][i])))
    let boxes = layoutTree(nodes, DipSize(width: 20, height: 130), zeroMeasure)
    check boxes[1].rect.height == 75
    check boxes[2].rect == DipRect(y: 80, height: 30)
    check boxes[3].rect == DipRect(y: 115, height: 15)

  test "uniform list slots remain authoritative while children shrink inside the row":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 9, row, 0, LayoutProps(minHeight: some(60.0), flexShrink: some(4.0)))
    for i in 0..1:
      let h = uint64(i+2)
      nodes[NodeHandle(h)] = ent(h, 1, text, i, LayoutProps(width: fixedDim(80), flexShrink: some(1.0)))
    var scope = initLayoutScope(nodes, zeroMeasure)
    let slot = DipRect(y: 32, width: 100, height: 32)
    let boxes = scope.layoutUniformRow(NodeHandle(1), slot, DipRect(width: 100, height: 96))
    check boxes[0].rect.height == 60 and boxes[0].clip == slot
    check boxes[1].rect.width == 50 and boxes[2].rect.x == 50

  test "a near-total loss still allocates the remaining finite space":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, row, 0)
    nodes[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fixedDim(1e300), flexShrink: some(2.0)))
    nodes[NodeHandle(3)] = ent(3, 1, text, 1,
      LayoutProps(width: fixedDim(1), flexShrink: some(1.0)))
    let boxes = layoutTree(nodes, DipSize(width: 100, height: 10), zeroMeasure)
    check abs(boxes[1].rect.width - 99.5) < 1e-9
    check abs(boxes[2].rect.width - 0.5) < 1e-9

  test "split positions do not follow child shrink factors":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, row, 0)
    nodes[NodeHandle(1)].props.standardUi = some(StandardUiProps(split: some(
      SplitSpec(ratio: 500, minimum: 200, maximum: 800))))
    for i in 0..<3:
      let h = uint64(i+2)
      nodes[NodeHandle(h)] = ent(h, 1, text, i, LayoutProps(width: fixedDim(100),
        flexShrink: some(float64(i))))
    let boxes = layoutTree(nodes, DipSize(width: 100, height: 20), zeroMeasure)
    check boxes[1].rect.width == 44
    check boxes[2].rect.width == 12
    check boxes[3].rect.x == 56 and boxes[3].rect.width == 44

  test "large finite shrink products and many column children":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, column, 0)
    for i in 0..<1024:
      let h = uint64(i+2)
      nodes[NodeHandle(h)] = ent(h, 1, text, i, LayoutProps(
        height: fixedDim(1e300), flexShrink: some(1e100)))
    let boxes = layoutTree(nodes, DipSize(width: 50, height: 512e300), zeroMeasure)
    require boxes.len == 1025
    for i in 1..<boxes.len:
      check abs(boxes[i].rect.height / 1e300 - 0.5) < 1e-9

  test "around and evenly add only positive space to the declared gap on either axis":
    for kind in [row, column]:
      for justify in [justifyAround, justifyEvenly]:
        var nodes: Table[NodeHandle, MountedEntity]
        nodes[NodeHandle(1)] = ent(1, 0, kind, 0, LayoutProps(
          padding: some(2.0), gap: some(6.0), justify: some(justify)))
        let outer = DipSize(width: 90, height: 90)
        check layoutTree(nodes, outer, zeroMeasure).len == 1
        nodes[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10), height: fixedDim(10)))
        let only = layoutTree(nodes, outer, zeroMeasure)[1].rect
        check (if kind == row: only.x else: only.y) == 40
        nodes[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: fixedDim(10), height: fixedDim(10)))
        for available in [90.0, 30.0, 20.0]:
          let boxes = layoutTree(nodes, DipSize(width: available, height: available), zeroMeasure)
          let first = if kind == row: boxes[1].rect.x else: boxes[1].rect.y
          let second = if kind == row: boxes[2].rect.x else: boxes[2].rect.y
          if available == 90:
            check first == (if justify == justifyAround: 17.0 else: 22.0)
            check second == (if justify == justifyAround: 63.0 else: 58.0)
          else:
            check first == 2 and second == 18

  test "justify between uses positive remainder only":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(justify: some(justifyBetween)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10)))
    entities[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: fixedDim(10)))
    entities[NodeHandle(4)] = ent(4, 1, text, 2, LayoutProps(width: fixedDim(10)))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 10), zeroMeasure)
    check boxes[1].rect.x == 0
    check boxes[2].rect.x == 45
    check boxes[3].rect.x == 90

    # A single child never divides by zero.
    var one: Table[NodeHandle, MountedEntity]
    one[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(justify: some(justifyBetween)))
    one[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10)))
    let oneBoxes = layoutTree(one, DipSize(width: 100, height: 10), zeroMeasure)
    check oneBoxes[1].rect.x == 0

  test "cross fixed and stretch":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignStretch)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fixedDim(10), height: fixedDim(20)))
    entities[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: fixedDim(10)))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 50), zeroMeasure)
    check boxes[1].rect.height == 20
    check boxes[2].rect.height == 50

  test "cross align end and center":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignEnd)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fixedDim(10), height: fixedDim(20)))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 50), zeroMeasure)
    check boxes[1].rect.y == 30
    var center: Table[NodeHandle, MountedEntity]
    center[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignCenter)))
    center[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fixedDim(10), height: fixedDim(20)))
    let centerBoxes = layoutTree(center, DipSize(width: 100, height: 50), zeroMeasure)
    check centerBoxes[1].rect.y == 15

  test "auto uses recursive preferred measurement":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: autoDim()))
    var sizes: Table[uint64, DipSize]
    sizes[2] = DipSize(width: 42, height: 12)
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      sizes.getOrDefault(uint64(entity.handle), DipSize(width: 0, height: 0))
    let boxes = layoutTree(entities, DipSize(width: 200, height: 50), measure)
    check boxes[1].rect.width == 42
    check boxes[1].rect.height == 12

  test "zero sized content keeps identity and finite geometry":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(gap: some(4.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(10)))
    let boxes = layoutTree(entities, DipSize(width: 0, height: 0), zeroMeasure)
    # The zero-size result must still contain both entities in identity order.
    check boxes.len == 2
    check boxes[0].handle == NodeHandle(1)
    check boxes[1].handle == NodeHandle(2)
    check boxes[0].rect == DipRect(x: 0, y: 0, width: 0, height: 0)
    check boxes[0].clip.width == 0
    check boxes[0].clip.height == 0
    check boxes[1].rect.width == 10
    for box in boxes:
      check box.rect.width >= 0
      check box.rect.height >= 0
      check box.clip.width >= 0
      check box.clip.height >= 0
      check classify(box.rect.x) notin {fcNan, fcInf, fcNegInf}
      check classify(box.rect.y) notin {fcNan, fcInf, fcNegInf}
      check classify(box.rect.width) notin {fcNan, fcInf, fcNegInf}
      check classify(box.rect.height) notin {fcNan, fcInf, fcNegInf}

  test "10000 large fixed children accumulate without overflow":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(gap: some(1000.0)))
    for index in 0..<10_000:
      entities[NodeHandle(uint64(index + 2))] = ent(uint64(index + 2), 1, text,
        index, LayoutProps(width: fixedDim(1_000_000)))
    let boxes = layoutTree(entities, DipSize(width: 1000, height: 100), zeroMeasure)
    check boxes.len == 10_001
    for box in boxes:
      check classify(box.rect.x) notin {fcNan, fcInf, fcNegInf}
      check classify(box.rect.width) notin {fcNan, fcInf, fcNegInf}
    # The clip stays bounded by the finite content.
    check boxes[10_000].clip.width == 1000
    check boxes[10_000].clip.height == 100

  test "measure is cached per distinct effective constraint":
    var keys: seq[(uint64, float64, float64)]
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(gap: some(2.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: autoDim()))
    entities[NodeHandle(3)] = ent(3, 1, text, 1, LayoutProps(width: autoDim()))
    entities[NodeHandle(4)] = ent(4, 1, column, 2, LayoutProps(width: autoDim()))
    entities[NodeHandle(5)] = ent(5, 4, text, 0, LayoutProps(height: autoDim()))
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      keys.add((uint64(entity.handle), available.width, available.height))
      DipSize(width: 5, height: 3)
    let boxes = layoutTree(entities, DipSize(width: 100, height: 50), measure)
    # The same effective constraint is measured once within one layout call.
    var seen: seq[(uint64, float64, float64)]
    for key in keys:
      check key notin seen
      seen.add(key)
    check keys.len >= 3
    check boxes[1].rect.width == 5
    check boxes[2].rect.width == 5
    check boxes[3].rect.width == 5

  test "layout order follows the authoritative sibling index":
    proc render(): Node =
      column(@[
        button("a", key = "a", styles = style({"width": "40", "height": "20"})),
        button("b", key = "b", styles = style({"width": "40", "height": "20"})),
        button("c", key = "c", styles = style({"width": "40", "height": "20"}))], key = "root")
    let runtime = newRuntime(fixtureApplication(render, "layout", 300, 200))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let rootHandle = session.handleFor(runtime.find("root").id)
    let boxes = layoutTree(session.acceptedEntities,
      DipSize(width: 300, height: 200), zeroMeasure)
    check boxes.len == 4
    let childHandles = recording.childrenOf(rootHandle)
    check childHandles.len == 3
    for index in 0..<3:
      check boxes[index + 1].handle == childHandles[index]
      if index > 0:
        # A column stacks children vertically in authoritative sibling order.
        check boxes[index].rect.y < boxes[index + 1].rect.y
    dispose(session)

  test "pixel edges round shared boundaries without gaps":
    check pixelEdges(DipRect(x: 0, y: 0, width: 120, height: 40), 96) ==
      (left: 0, top: 0, right: 120, bottom: 40)
    check pixelEdges(DipRect(x: 0, y: 0, width: 120, height: 40), 144) ==
      (left: 0, top: 0, right: 180, bottom: 60)
    check pixelEdges(DipRect(x: 0, y: 0, width: 120, height: 40), 192) ==
      (left: 0, top: 0, right: 240, bottom: 80)
    let first = pixelEdges(DipRect(x: 0, y: 0, width: 1.5, height: 1), 96)
    let second = pixelEdges(DipRect(x: 1.5, y: 0, width: 1.5, height: 1), 96)
    check first.right == second.left
    check first.right == 2

  test "pixel edges reject non-finite and out of range values":
    expect UiError:
      discard pixelEdges(DipRect(x: 0, y: 0, width: NaN, height: 1), 96)
    expect UiError:
      discard pixelEdges(DipRect(x: 0, y: 0, width: 1e12, height: 1), 96)

suite "Win32 capability boundary":
  test "win32 declares the bounded supported set":
    let caps = win32Capabilities()
    check cfInputReset in caps.controls
    check caps.kinds == {NodeKind.column, NodeKind.row, NodeKind.text,
      NodeKind.button, NodeKind.input, NodeKind.checkbox, NodeKind.toggle,
      NodeKind.progress, NodeKind.tag, NodeKind.separator, NodeKind.spinner,
      NodeKind.virtualList, NodeKind.navigation, NodeKind.canvasHost}
    check NodeKind.virtualList in caps.kinds
    check NodeKind.navigation in caps.kinds
    check caps.layouts == {lfGap, lfPadding, lfWidth, lfHeight, lfFlexGrow,
      lfAlign, lfJustify, lfOverflow, lfMinMax, lfFlexShrink}
    check caps.alignments == {alignStart, alignEnd, alignCenter, alignStretch}
    check caps.justifications == {justifyStart, justifyEnd, justifyCenter,
      justifyBetween, justifyAround, justifyEvenly}
    check caps.overflows == {overflowHidden, overflowVisible}
    check caps.decorations == {}
    check caps.variants == {variantDefault}

  test "Canvas capability accepts a typed frame without claiming extra decorations":
    let frame = newCanvasBuilder().finishFrame()
    let drawing = canvasNodeInternal(frame, styles = style({"height": "200", "width": "full"}))
    check checkCapabilities(mount(drawing), win32Capabilities(), strict).len == 0

  test "win32 accepts native lists and rejects unsupported required layout values":
    let caps = win32Capabilities()
    check checkCapabilities(mount(virtualList("l", @["a"],
      proc(index: int): Node = text("r"))), caps, compatible).len == 0
    check checkCapabilities(mount(column(@[], styles = style({"min_width": "10",
      "max_width": "80", "min_height": "5", "max_height": "40"}))), caps, strict).len == 0
    for justify in ["around", "evenly"]:
      check checkCapabilities(mount(row(@[], styles = style({"flex_shrink": "1",
        "justify": justify}))), caps, strict).len == 0
    check checkCapabilities(mount(row(@[], styles = style({"overflow": "scroll"}))),
      caps, strict).len == 0
    let visible = style({"overflow": "visible"})
    check checkCapabilities(mount(row(@[], styles=visible)), caps, strict).len == 0
    var limited = caps
    limited.layouts.excl(lfMinMax)
    limited.layouts.excl(lfFlexShrink)
    limited.plainContainerScroll = false
    expect UiError: discard checkCapabilities(mount(column(@[], styles=style({"min_width":"10"}))), limited, strict)
    expect UiError: discard checkCapabilities(mount(row(@[], styles=style({"flex_shrink":"1"}))), limited, strict)
    expect UiError: discard checkCapabilities(mount(row(@[], styles=style({"overflow":"scroll"}))), limited, strict)
    let separate = column(@[row(@[], styles=visible),
      virtualList("separate", @["x"], proc(i: int): Node = text("x"))])
    check checkCapabilities(mount(separate), caps, strict).len == 0
    for bad in [button("not a container", styles=visible),
        column(@[], styles=style({"overflow":"visible","background":"#ffffff"})),
        column(@[virtualList("special", @["a"], proc(i:int):Node = text("row"))], styles=visible)]:
      expect UiError: discard checkCapabilities(mount(bad), caps, compatible)
    let supported = mount(row(@[button("b", key = "b", variant = "default")], styles = style({
      "gap": "4", "padding": "2", "justify": "between", "overflow": "hidden",
      "width": "full", "flex_grow": "1", "align": "stretch"})))
    check checkCapabilities(supported, caps, strict).len == 0

  test "ordinary scrolling is scoped; unsupported decorations keep compatible semantics":
    let scroll = style({"overflow":"scroll"})
    let caps = win32Capabilities()
    var unscoped = caps
    unscoped.plainContainerScroll = false
    expect UiError: discard checkCapabilities(mount(row(@[], styles=scroll)), unscoped)
    let list = virtualList("items", @["x"], proc(i:int):Node = text("row"))
    for mode in [strict, compatible]:
      for bad in [text("leaf",styles=scroll), virtualList("l", @["x"], proc(i:int):Node = text("row"), styles=scroll),
          row(@[list],styles=scroll), core.ui(NodeKind.column,text="caption",styles=scroll)]:
        expect UiError: discard checkCapabilities(mount(bad), caps, mode)
    check checkCapabilities(mount(column(@[row(@[],styles=scroll),list])), caps, strict).len == 0
    let fill = style({"overflow":"scroll","background":"#123456"})
    check checkCapabilities(mount(row(@[],styles=fill)), caps, strict).len == 0
    unscoped.overflows.incl(overflowScroll) # Global scroll alone never opts a host into scroll+fill.
    check checkCapabilities(mount(row(@[],styles=fill)), unscoped, compatible).len == 1
    let radius = mount(row(@[],styles=style({"overflow":"scroll","radius":"4"})))
    check checkCapabilities(radius, caps, compatible).len == 1
    expect UiError: discard checkCapabilities(radius, caps, strict)

  test "raw typed edits cannot introduce an owned popup under an untouched scrolling ancestor":
    for mode in [compatible,strict]:
      let rec = newRecordingBackend(win32Capabilities(shadcnLight))
      let consumer = nativeHostConsumer(rec.backend, sessionId=19, mode=mode)
      let a = NodeHandle(1); let b = NodeHandle(2)
      var owner = HostOp(kind:HostOpKind.create,handle:a,nodeId:"page",nodeKind:NodeKind.column)
      owner.props.normalized = normalizeProps(column(@[],styles=style({"overflow":"scroll"})))
      var child = HostOp(kind:HostOpKind.create,handle:b,parent:a,nodeId:"child",nodeKind:NodeKind.row)
      consumer.prepare(HostBatch(sessionId:19,nextRevision:1,ops: @[owner,child,
        HostOp(kind:HostOpKind.setChildren,handle:a,children: @[b])]))
      consumer.apply(); consumer.accept(1)
      child.kind = HostOpKind.update
      child.props.popover = some(PopoverProps(name:"panel"))
      let wire = HostBatch(sessionId:19,nextRevision:2,ops: @[child])
      var reason = ""
      try: consumer.prepare(wire)
      except UiError as e: reason = e.msg
      check "special native domain" in reason and rec.prepareCalls == 1
      consumer.discardPrepared()
      var accepted: MountedEntity
      require consumer.entityQuery(b,accepted)
      check accepted.popover.isNone

  test "typed row updates compute actual client axes after shrink, preserve key and clamp offsets":
    var w = "20"
    var h = "20"
    var overflow = "scroll"
    var shrink = "0"
    var invalid = false
    let rt = newRuntime(fixtureApplication(proc(): Node =
      let child = if invalid: virtualList("list", @["x"], proc(i:int):Node = text("row"))
        else: button("child", key="kid", variant="default", styles=style({"width":w,"height":h,"flex_shrink":shrink}))
      row(@[child],key="owner",styles=style({"width":"100","height":"80","overflow":overflow}))))
    let recorder = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt, recorder.backend, makeHost(), strict)
    defer: dispose(session)
    let owner = session.handleFor(rt.find("owner").id)
    let kid = session.handleFor(rt.find("kid").id)
    let state = ContainerLayout(dpi:144, verticalBarPx:15, horizontalBarPx:18)
    proc layout():seq[LayoutBox] =
      state.previous = state.frames
      layoutScrolledTree(session.acceptedEntities, DipSize(width:100,height:80),zeroMeasure,state)
    for step in [(20,20,0,0),(130,20,45,0),(20,100,0,30),(130,100,60,48),
        (95,100,8,48),(130,72,60,6)]:
      w = $step[0]; h = $step[1]
      discard rt.refresh()
      let boxes = layout()
      check boxes[1].handle == kid and boxes[0].handle == owner
      check state.frames[owner].x.last == step[2]
      check state.frames[owner].y.last == step[3]
    state.frames[owner].x.pos = 42
    state.frames[owner].y.pos = 4
    w = "120"
    require rt.refresh()
    check layout()[1].rect.x == -28
    let prepared = recorder.prepareCalls
    let rev = rt.acceptedRevision
    invalid = true
    expect UiError: discard rt.refresh()
    check rt.acceptedRevision == rev and recorder.prepareCalls == prepared
    check layout()[1].rect.x == -28
    invalid = false; h = "40"; w = "110"
    require rt.refresh()
    check layout()[1].rect.x == -10 # smaller range, not reset to zero
    overflow = "hidden"; w = "111" # Two independent native setters in one update.
    let restored = recorder.restoreCalls
    let oldRevision = rt.acceptedRevision
    recorder.failApplyAt = 2
    expect UiError: discard rt.refresh()
    check recorder.restoreCalls == restored+1 and rt.acceptedRevision == oldRevision
    check recorder.entities[owner].props.layout.scrollOverflow
    check layout()[1].rect.x == -10
    recorder.failApplyAt = 0
    require rt.refresh()
    check layout()[1].rect.x == 0 and state.frames.len == 0
    overflow = "scroll"
    require rt.refresh()
    check layout()[1].rect.x == 0
    shrink = "1"
    require rt.refresh()
    check layout()[1].rect.width == 100 and state.frames[owner].x.last == 0

  test "inner scroll bounds and clipping stay local; visible descendants contribute their exposed bounds":
    var nodes: Table[NodeHandle, MountedEntity]
    let root = NodeHandle(1); let inner = NodeHandle(2)
    nodes[root] = ent(1,0,column,0,LayoutProps(overflow:some(overflowScroll)))
    nodes[inner] = ent(2,1,row,0,LayoutProps(width:fixedDim(110),height:fixedDim(50),
      overflow:some(overflowScroll)))
    nodes[NodeHandle(3)] = ent(3,2,column,0,LayoutProps(width:fixedDim(200),height:fixedDim(40)))
    let state = ContainerLayout(dpi:96, verticalBarPx:10,horizontalBarPx:10)
    proc layout():seq[LayoutBox] =
      state.previous = state.frames
      layoutScrolledTree(nodes,DipSize(width:100,height:80),zeroMeasure,state)
    discard layout()
    check state.frames[root].x.last == 10 and state.frames[inner].x.last == 90
    state.frames[root].x.pos = 8; state.frames[inner].x.pos = 30
    let boxes = layout()
    check boxes[1].rect.x == -8 and boxes[2].rect.x == -38
    check boxes[2].clip == DipRect(width:100,height:40)
    nodes[inner].props.layout.overflow = some(overflowVisible)
    discard layout()
    check inner notin state.frames and state.frames[root].x.last == 100

  test "cross-axis end alignment can reveal the negative side at the new DPI":
    var nodes: Table[NodeHandle, MountedEntity]
    let owner = NodeHandle(1)
    nodes[owner] = ent(1,0,column,0,LayoutProps(overflow:some(overflowScroll),
      align:some(alignEnd), padding:some(4.0)))
    nodes[NodeHandle(2)] = ent(2,1,text,0,LayoutProps(width:fixedDim(120),height:fixedDim(20)))
    let state = ContainerLayout(dpi:96,verticalBarPx:11,horizontalBarPx:12)
    proc layout(): LayoutBox =
      state.previous = state.frames
      layoutScrolledTree(nodes,DipSize(width:100,height:80),zeroMeasure,state)[1]
    check layout().rect.x == -24 and state.frames[owner].x.first == -28
    state.frames[owner].x.pos = -28
    state.dpi = 144
    state.verticalBarPx = 17; state.horizontalBarPx = 18
    let child = layout()
    check child.rect.x == 4 and child.clip == DipRect(x:4,y:4,width:92,height:60)
    check state.frames[owner].x.pos == -42 and state.frames[owner].x.last == 0

  test "typed host layout-only updates add, replace and remove bounds without remount":
    var phase = 0
    let rt = newRuntime(fixtureApplication(proc(): Node =
      var bounds = style({"width": "48", "height": "24"})
      if phase == 1:
        bounds["min_width"] = "56"
        bounds["max_height"] = "12"
      elif phase == 2:
        bounds["max_width"] = "32"
        bounds["min_height"] = "36"
      column(@[text("stable", key="child", styles=bounds)], key="root")))
    let recording = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt, recording.backend, makeHost())
    defer: dispose(session)
    let handle = session.handleFor(rt.find("child").id)
    for step, expected in [DipRect(width: 48, height: 24), DipRect(width: 56, height: 12),
        DipRect(width: 32, height: 36), DipRect(width: 48, height: 24)]:
      phase = step
      if step > 0: require rt.refresh()
      check session.handleFor(rt.find("child").id) == handle
      let boxes = layoutTree(session.acceptedEntities, DipSize(width: 120, height: 80),
        zeroMeasure)
      check boxes[1].handle == handle
      check boxes[1].rect == expected

  test "typed updates change justification and shrink without replacing child handles":
    var stage = 0
    let rt = newRuntime(fixtureApplication(proc(): Node =
      row(@[text("a", key="a", styles=style({"width":"60",
          "flex_shrink": (if stage == 2: "1" else: "0")})),
        text("b", key="b", styles=style({"width":"40"}))], key="root",
        styles=style({"justify": (if stage == 0: "around" else: "evenly")}))))
    let recording = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt, recording.backend, makeHost(), strict)
    defer: dispose(session)
    let handle = session.handleFor(rt.find("a").id)
    for step, available in [160.0, 160.0, 80.0, 80.0]:
      stage = step
      if step > 0: require rt.refresh()
      let boxes = layoutTree(session.acceptedEntities, DipSize(width: available, height: 20), zeroMeasure)
      check boxes[1].handle == handle
      check boxes[1].rect.x == [15.0, 20.0, 0.0, 0.0][step]
      check boxes[1].rect.width == (if step == 2: 40.0 else: 60.0)
      check boxes[2].rect.x == [105.0, 100.0, 40.0, 60.0][step]

  test "visible candidate domain and decorations are refused before native prepare":
    var stage = 0
    let rt = newRuntime(fixtureApplication(proc(): Node =
      let target = if stage == 1: virtualList("list", @["x"], proc(i: int): Node = text("x"))
        else: text("stable", key="label")
      let bounds = if stage == 2: style({"overflow":"visible", "radius":"3"})
        elif stage == 3: style({"overflow":"hidden"})
        else: style({"overflow":"visible"})
      column(@[row(@[target], key="carrier", styles=bounds)], key="page")))
    let recorder = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt, recorder.backend, makeHost())
    defer: dispose(session)
    let before = recorder.prepareCalls
    let id = session.handleFor(rt.find("carrier").id)
    for rejected in [1, 2]:
      stage = rejected
      expect UiError: discard rt.refresh()
      check recorder.prepareCalls == before
      check session.acceptedEntities[id].props.layout.visibleOverflow
    stage = 3
    require rt.refresh()
    check session.handleFor(rt.find("carrier").id) == id
    check not session.acceptedEntities[id].props.layout.visibleOverflow

  test "visible owner checks actual caption even when native labels are absent":
    var title = "Caption"
    var overflow = "visible"
    proc page(): Node =
      core.ui(NodeKind.row, key="owner", text=title, styles=style({"overflow":overflow}),
        children= @[button("Named child"), input("Editable child")])
    let caps = win32Capabilities()
    expect UiError: discard checkCapabilities(mount(page()), caps)
    check checkCapabilities(mount(page()), fullCapabilities()).len == 0
    var labels = normalizeProps(row(@[], styles=style({"overflow":"visible"})))
    for accessibilityOnly in [false, true]:
      labels.control.label = some(if accessibilityOnly: "" else: "Control")
      labels.accessibility.label = some(if accessibilityOnly: "Accessible" else: "")
      expect UiError: discard checkTypedCapabilities("owner", NodeKind.row, labels, caps)
    let create = newRecordingBackend(caps)
    let invalid = newRuntime(fixtureApplication(page))
    expect UiError: discard attachBackend(invalid, create.backend, makeHost())
    check create.prepareCalls == 0 and create.applyCalls == 0

    overflow = "hidden"
    let rt = newRuntime(fixtureApplication(page))
    let recorder = newRecordingBackend(caps)
    let session = attachBackend(rt, recorder.backend, makeHost())
    defer: dispose(session)
    let h = session.handleFor(rt.find("owner").id)
    proc rejected() =
      let rev = rt.acceptedRevision
      let prepared = recorder.prepareCalls
      let applied = recorder.applyCalls
      expect UiError: discard rt.refresh()
      check rt.acceptedRevision == rev
      check recorder.prepareCalls == prepared and recorder.applyCalls == applied
    overflow = "visible"
    rejected()
    check not session.acceptedEntities[h].props.layout.visibleOverflow
    title = "" # Remove title and enable visible in the same accepted revision.
    require rt.refresh()
    check session.acceptedEntities[h].props.layout.visibleOverflow
    title = "New caption" # text-only edit: normalized layout and labels unchanged.
    rejected()
    overflow = "hidden"
    require rt.refresh()
    check session.handleFor(rt.find("owner").id) == h

  test "recovery create keeps every typed operation field from the accepted entity":
    # Mapping sentinel, not a mountable tree. Populate every optional payload so
    # a missing assignment cannot pass via the default none.
    let e = MountedEntity(handle:NodeHandle(8), parent:NodeHandle(3), index:2,
      surfaceBoundary:true, nodeId:"accepted", kind:NodeKind.column, props:normalizeProps(column(@[], styles=style({"width":"32"}))),
      navigation:some(HostNavigationProps()), canvas:some(newCanvasBuilder().finishFrame()),
      list:some(HostListProps()), row:some(NativeRowBinding(itemKey:"r")),
      overlay:some(OverlayProps()), select:some(SelectProps(label:"Choice")),
      popover:some(PopoverProps(name:"Panel", open:true)))
    let op = e.toUpdateOp(opCreate)
    check op.kind == opCreate and op.nodeKind == e.kind and op.surfaceBoundary
    check op.handle == e.handle and op.parent == e.parent and op.index == e.index
    check op.nodeId == e.nodeId and op.props == e.props and op.row == e.row
    check op.canvas == e.canvas and op.navigation == e.navigation and op.list == e.list
    check op.overlay == e.overlay and op.select == e.select and op.popover == e.popover

  test "a visible owner inside a recycled row cannot borrow its page carrier":
    var nodes: Table[NodeHandle, MountedEntity]
    nodes[NodeHandle(1)] = ent(1, 0, virtualList, 0)
    nodes[NodeHandle(2)] = ent(2, 1, row, 0)
    nodes[NodeHandle(2)].row = some(NativeRowBinding(listHandle: NodeHandle(1)))
    nodes[NodeHandle(3)] = ent(3, 2, column, 0, LayoutProps(overflow: some(overflowVisible)))
    expect UiError: discard visibleMembers(nodes)

  test "plain native fonts preserve supported fields and degrade only unsupported fields":
    let caps = win32Capabilities()
    let font = style({"font_size":"23.5","weight":"semibold"})
    for n in [text("T", styles=font), input("I", styles=font),
        input("multi", multiline=true, styles=font), button("B", styles=font, variant="default"),
        checkbox("X",false,styles=font),core.ui(NodeKind.checkbox,text="unchecked",styles=font)]:
      check checkCapabilities(mount(n), caps, strict).len == 0
      let props = normalizeProps(n)
      check effectiveProps(caps,props,some(n.kind)).decoration == props.decoration
    for n in [column(@[], styles=font), switch("X", false, styles=font),
        core.ui(NodeKind.text, text="body", styles=font, attributes=style({"reading_role":"paragraph"}))]:
      check checkCapabilities(mount(n),caps).len == 2
      expect UiError: discard checkCapabilities(mount(n),caps,strict)
    let modern = win32Capabilities(shadcnLight)
    for attrs in [style({"ui_role":"input"}), style({"ui_role":"textarea","multiline":"true"})]:
      let standard = core.ui(NodeKind.input, styles=font, attributes=attrs)
      check checkCapabilities(mount(standard),modern).len == 2
      expect UiError: discard checkCapabilities(mount(standard),modern,strict)
      check effectiveProps(modern,normalizeProps(standard),some(NodeKind.input)).decoration == default(DecorationProps)
    for size in ["0","0.1","257","1000000"]:
      let d = style({"font_size":size,"weight":"bold"})
      for n in [text("T",styles=d), input("multi",styles=d,multiline=true)]:
        let issues = checkCapabilities(mount(n),caps)
        check issues.len == 1 and issues[0].property == "font_size"
        expect UiError: discard checkCapabilities(mount(n),caps,strict)
        let filtered = effectiveProps(caps,normalizeProps(n),some(n.kind)).decoration
        check filtered.fontSize.isNone and filtered.weight == some(weightBold)
        check checkCapabilities(mount(n),fullCapabilities(),strict).len == 0

  test "stock checkbox font cannot leak to radio, tri-state, icon or raw variant":
    let font=style({"font_size":"23.5","weight":"bold"})
    let caps=win32Capabilities(workbenchDark)
    for attrs in [style({"ui_role":"checkbox","checked":"true"}),
        style({"ui_role":"checkbox","check_state":"mixed"}),
        style({"ui_role":"radioGroupItem","radio_value":"r","checked":"true"}),
        style({"radio_value":"r","checked":"true"})]:
      let n=core.ui(NodeKind.checkbox,text="excluded",attributes=attrs,styles=font)
      check checkCapabilities(mount(n),caps).len==2
      expect UiError:discard checkCapabilities(mount(n),caps,strict)
      check effectiveProps(caps,normalizeProps(n),some(n.kind)).decoration==default(DecorationProps)
    var props=normalizeProps(checkbox("C",true,styles=font))
    props.control.variant=some(variantDanger)
    let filtered=effectiveProps(caps,props,some(NodeKind.checkbox))
    check filtered.control.variant.isNone and filtered.decoration==default(DecorationProps)
    let icon=core.ui(NodeKind.checkbox,text="icon",styles=font,attributes=style({"button_icon":"star"}))
    require normalizeHostProps(icon,hostCompatible).normalized.control.buttonIcon==ButtonIcon.none
    let rt=newRuntime(fixtureApplication(proc():Node=icon))
    let rec=newRecordingBackend(caps)
    expect UiError:discard attachBackend(rt,rec.backend,makeHost(),compatible)
    check rec.prepareCalls==0

  test "native checkbox caption font follows accepted create, update, recovery and removal":
    for mode in [compatible,strict]:
      var font=style({"font_size":"1","weight":"normal"})
      let rt=newRuntime(fixtureApplication(proc():Node=checkbox("Caption",true,key="box",styles=font)))
      let rec=newRecordingBackend(win32Capabilities())
      let s=attachBackend(rt,rec.backend,makeHost(),mode)
      defer:dispose(s)
      let h=s.handleFor(rt.find("box").id)
      let original=rec.entities[h].props
      require original.decoration==DecorationProps(fontSize:some(1.0),weight:some(weightNormal))
      font=style({"font_size":"257","weight":"medium"})
      if mode==strict:
        let prepared=rec.prepareCalls
        expect UiError:discard rt.refresh()
        check rec.prepareCalls==prepared and rec.entities[h].props==original
      else:
        require rt.refresh()
        check rec.entities[h].props.decoration==DecorationProps(weight:some(weightMedium))
      let accepted=s.acceptedEntities[h].props
      let rev=rt.acceptedRevision
      font=style({"font_size":"256","weight":"bold"})
      rec.onSetter=proc(target:NodeHandle) =
        require target==h and rec.entities[target].props.decoration.fontSize==some(256.0)
        raise newException(UiError,"after actual caption setter")
      expect UiError:discard rt.refresh()
      check rec.restoreCalls==1 and not s.faulted and rt.acceptedRevision==rev
      check rec.entities[h].props==accepted and s.acceptedEntities[h].toUpdateOp(opCreate).props==accepted
      rec.onSetter=nil
      require rt.refresh()
      check rec.entities[h].props.decoration==DecorationProps(fontSize:some(256.0),weight:some(weightBold))
      font=default(Styles)
      require rt.refresh()
      check s.handleFor(rt.find("box").id)==h and rec.entities[h].props.control==original.control
      check rec.entities[h].props.decoration==default(DecorationProps)

  test "a directly bound list row checkbox cannot acquire stock caption styling on the wire":
    for mode in [strict,compatible]:
      let rec=newRecordingBackend(win32Capabilities())
      let c=nativeHostConsumer(rec.backend,41,mode=mode)
      let a=NodeHandle(1);let b=NodeHandle(2)
      let binding=some(NativeRowBinding(listHandle:a,sourceGeneration:1,itemIndex:0,itemKey:"c"))
      let child=HostOp(kind:HostOpKind.create,handle:b,parent:a,nodeId:"bound",nodeKind:NodeKind.checkbox,row:binding,
        props:normalizeHostProps(checkbox("C",true,styles=style({"weight":"medium"})),nativeStrict))
      let wire=HostBatch(sessionId:41,nextRevision:1,ops: @[
        HostOp(kind:HostOpKind.create,handle:a,nodeId:"list",nodeKind:NodeKind.virtualList,
          props:HostProps(list:some(HostListProps(sourceGeneration:1,itemCount:1,heightMode:HostHeightMode.uniform,rowHeight:20,estimate:20)))),
        child,HostOp(kind:HostOpKind.setChildren,handle:a,children: @[b])])
      if mode==strict:
        var reason=""
        try:c.prepare(wire)
        except UiError as e:reason=e.msg
        check "rejected weight" in reason and rec.prepareCalls==0
      else:
        c.prepare(wire);c.apply();c.accept(1)
        var e:MountedEntity
        require c.entityQuery(b,e)
        let replay=e.toUpdateOp(opCreate)
        check replay.row==binding and replay.props.decoration.weight.isNone

  test "font pixels are rounded per DPI without zero-height or out-of-range LOGFONT":
    check fontPixelHeight(23.5,96) == -24 and fontPixelHeight(23.5,144) == -35
    for size in [NaN, Inf, 0.0, 0.49, 257.0]:
      expect UiError: discard fontPixelHeight(size,96)
    expect UiError: discard fontPixelHeight(1.0,1)
    expect UiError: discard fontPixelHeight(256.0,1000000)

  test "typed font updates preserve handle and degrade invalid size without dropping valid weight":
    for multi in [false,true]:
      var phase = 0
      let rt = newRuntime(fixtureApplication(proc(): Node =
        let font = case phase
          of 0: style({"font_size":"17","weight":"medium"})
          of 1: style({"font_size":"0","weight":"bold"})
          else: default(Styles)
        input("editable", key="edit", multiline=multi, styles=font)))
      let recorder = newRecordingBackend(win32Capabilities())
      let session = attachBackend(rt,recorder.backend,makeHost())
      defer: dispose(session)
      let h = session.handleFor(rt.find("edit").id)
      check session.acceptedEntities[h].props.decoration.fontSize == some(17.0)
      phase = 1
      require rt.refresh()
      let d = session.acceptedEntities[h].props.decoration
      check d.fontSize.isNone and d.weight == some(weightBold)
      phase = 2
      require rt.refresh()
      check session.handleFor(rt.find("edit").id) == h
      check session.acceptedEntities[h].props.decoration == default(DecorationProps)

  test "strict multiline stock EDIT font updates restore accepted fields on failure":
    var font = style({"font_size":"1","weight":"medium"})
    let value = "body 😀\r\nline"
    let rt = newRuntime(fixtureApplication(proc(): Node =
      input(value, multiline=true, resetToken=7, key="edit", styles=font)))
    let rec = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt,rec.backend,makeHost(),strict)
    defer: dispose(session)
    let h = session.handleFor(rt.find("edit").id)
    let original = rec.entities[h].props
    check original.decoration.fontSize == some(1.0) and original.decoration.weight == some(weightMedium)
    let rev = rt.acceptedRevision
    font = style({"font_size":"257","weight":"bold"})
    expect UiError: discard rt.refresh()
    check rt.acceptedRevision == rev and rec.entities[h].props == original
    font["font_size"] = "256"
    rec.onSetter = proc(target:NodeHandle) =
      check rec.entities[target].props.decoration.fontSize == some(256.0)
      raise newException(UiError,"after updating EDIT")
    expect UiError: discard rt.refresh()
    check rec.restoreCalls == 1 and not session.faulted
    check rt.acceptedRevision == rev and rec.entities[h].props == original
    rec.onSetter = nil
    require rt.refresh()
    check rec.entities[h].props.decoration == DecorationProps(fontSize:some(256.0),weight:some(weightBold))
    font = default(Styles)
    require rt.refresh()
    check rec.entities[h].props.decoration == default(DecorationProps)
    check rec.entities[h].props.control == original.control
    check session.handleFor(rt.find("edit").id) == h

  test "counter keeps its real count and footer colors through typed Add":
    let rt = newRuntime(counterApp())
    let recorder = newRecordingBackend(win32Capabilities())
    let session = attachBackend(rt,recorder.backend,makeHost())
    defer: dispose(session)
    let h = session.handleFor(rt.find("count").id)
    let ink = some(Rgba(r:0x93,g:0xc5,b:0xfd,a:255))
    check session.acceptedEntities[h].props.decoration.color == ink
    var found = false
    for e in session.acceptedEntities.values:
      if e.props.accessibility.label.get("") == "界面和业务逻辑由 Nim 定义":
        found = true
        check e.props.decoration.color == some(Rgba(r:0x9c,g:0xa3,b:0xaf,a:255))
    require found
    require rt.dispatch("add",Event(kind:click))
    check rt.find("count").node.text == "1" and session.handleFor(rt.find("count").id) == h
    check session.acceptedEntities[h].props.decoration.color == ink

  test "native colors restrict owner and alpha without dropping an opaque peer":
    let both = style({"color":"#000","background":"#FFFFFFFF"})
    let caps = win32Capabilities(shadcnLight)
    for n in [text("x",styles=both),input("x",styles=both),input("x",multiline=true,styles=both)]:
      check checkCapabilities(mount(n),caps,strict).len == 0
      check effectiveProps(caps,normalizeProps(n),some(n.kind)).decoration == normalizeProps(n).decoration
    for n in [button("x",variant="default",styles=both),
        core.ui(NodeKind.text,text="para",styles=both,attributes=style({"reading_role":"paragraph"})),
        core.ui(NodeKind.input,styles=both,attributes=style({"ui_role":"input"}))]:
      check checkCapabilities(mount(n),caps).len == 2
      expect UiError: discard checkCapabilities(mount(n),caps,strict)
    let extra = text("x",styles=style({"color":"#fff","opacity":"0.5","border_color":"#abc"}))
    check checkCapabilities(mount(extra),caps).len == 2
    let filtered = effectiveProps(caps,normalizeProps(extra),some(NodeKind.text)).decoration
    check filtered.color.isSome and filtered.opacity.isNone and filtered.borderColor.isNone
    for badInk in [false,true]:
      let n = text("x",styles=style({"color":(if badInk:"#00112280" else:"#010203"),
        "background":(if badInk:"#040506" else:"#ffffff00")}))
      let issues = checkCapabilities(mount(n),caps)
      check issues.len == 1 and issues[0].property == (if badInk:"color" else:"background")
      expect UiError: discard checkCapabilities(mount(n),caps,strict)
      let d = effectiveProps(caps,normalizeProps(n),some(n.kind)).decoration
      check d.color.isNone == badInk and d.background.isSome == badInk
      check checkCapabilities(mount(n),fullCapabilities(),strict).len == 0

  test "Win32 plain container fill is opaque, scoped, and not global decoration":
    let fill = style({"background":"#000"})
    let caps = win32Capabilities()
    for n in [column(@[],styles=fill),row(@[],styles=fill)]:
      check checkCapabilities(mount(n),caps,strict).len == 0
      check effectiveProps(caps,normalizeProps(n),some(n.kind)).decoration.background == some(Rgba(a:255))
      var other = caps
      other.plainContainerBackground = false
      expect UiError: discard checkCapabilities(mount(n),other,strict)
    let tinted = row(@[],styles=style({"background":"#000","color":"#fff"}))
    let issues = checkCapabilities(mount(tinted),caps,compatible)
    require issues.len == 1
    check issues[0].property == "color"
    for n in [row(@[],styles=style({"background":"#000000aa"})),
        core.ui(NodeKind.column,text="title",styles=fill),
        core.ui(NodeKind.row,attributes=style({"variant":"secondary"}),styles=fill),
        core.ui(NodeKind.column,attributes=style({"ui_role":"card"}),styles=fill)]:
      expect UiError: discard checkCapabilities(mount(n),win32Capabilities(shadcnLight),strict)
    for mode in [compatible,strict]:
      expect UiError:
        discard checkCapabilities(mount(row(@[],styles=style({"background":"#000","overflow":"visible"}))),caps,mode)

  test "compatible drops only the fill on a titled or variant owner, not the plain sibling":
    let fill = style({"background":"#000"})
    for n in [core.ui(NodeKind.row,key="bad",text="caption",styles=fill),
        core.ui(NodeKind.column,key="bad",styles=fill,attributes=style({"variant":"danger"}))]:
      let page=column(@[n,row(@[],key="good",styles=fill)])
      let rt=newRuntime(fixtureApplication(proc():Node=page))
      let rec=newRecordingBackend(win32Capabilities())
      let session=attachBackend(rt,rec.backend,makeHost(),compatible)
      defer:dispose(session)
      let bad=session.acceptedEntities[session.handleFor(rt.find("bad").id)]
      check bad.surfaceBoundary and bad.props.decoration.background.isNone
      check rec.entities[session.handleFor(rt.find("good").id)].props.decoration.background==some(Rgba(a:255))

  test "ordinary workbench surface is a ghost palette input, not selected metadata":
    let caps=win32Capabilities(workbenchDark)
    let page=row(@[button("Action",variant="ghost")],styles=style({"background":"#363636"}))
    check checkCapabilities(mount(page),caps,strict).len==0
    let d=effectiveProps(caps,normalizeProps(page),some(NodeKind.row))
    check d.control.variant.isNone and d.standardUi.isNone
    check d.decoration.background==some(Rgba(r:0x36,g:0x36,b:0x36,a:255))
    check ghostButtonColors(workbenchDark,0x363636).fill==0x363636
    check ghostButtonColors(workbenchDark,0x363636,hot=true).fill==0x444444
    check ghostButtonColors(workbenchDark,0x363636,hot=true,disabled=true).fill==0x363636

  test "initial compatible snapshot cannot turn an unowned radio row into an ordinary painted owner":
    let n=core.ui(NodeKind.row,attributes=style({"radio_value":"x"}),styles=style({"background":"#def"}))
    check normalizeHostProps(n,hostCompatible).normalized.control.radioValue.isNone
    let rt=newRuntime(fixtureApplication(proc():Node = n))
    let rec=newRecordingBackend(win32Capabilities(shadcnLight))
    expect UiError: discard attachBackend(rt,rec.backend,makeHost(),compatible)
    check rec.prepareCalls==0

  test "typed row roots and owned popup surfaces never receive ordinary fill":
    for domain in 0..3:
      for mode in [strict,compatible]:
        let rec = newRecordingBackend(win32Capabilities(shadcnLight))
        let consumer = nativeHostConsumer(rec.backend,sessionId=17,mode=mode)
        let a=NodeHandle(1); let b=NodeHandle(2)
        var parent=HostOp(kind:HostOpKind.create,handle:a,nodeId:"owner",nodeKind:NodeKind.column)
        var child=HostOp(kind:HostOpKind.create,handle:b,parent:a,nodeId:"surface",nodeKind:NodeKind.row)
        child.props.normalized=normalizeProps(row(@[],styles=style({"background":"#000"})))
        case domain
        of 0:
          parent.nodeKind=NodeKind.virtualList
          parent.props.list=some(HostListProps(sourceGeneration:1,itemCount:1,
            heightMode:HostHeightMode.uniform,rowHeight:20,estimate:20))
          child.row=some(NativeRowBinding(listHandle:a,sourceGeneration:1,itemIndex:0,itemKey:"x"))
        of 1: child.props.overlay=some(defaultOverlayProps(overlayDialog))
        of 2: child.props.select=some(SelectProps(label:"choose",options: @[SelectOption(key:"a",label:"A")]))
        else: child.props.popover=some(PopoverProps(name:"panel"))
        let wire=HostBatch(sessionId:17,nextRevision:1,ops: @[parent,child,
          HostOp(kind:HostOpKind.setChildren,handle:a,children: @[b])])
        if mode==strict:
          var reason=""
          try: consumer.prepare(wire)
          except UiError as e: reason=e.msg
          check "rejected background" in reason and rec.prepareCalls==0
        else:
          consumer.prepare(wire)
          consumer.apply()
          consumer.accept(1)
          var accepted:MountedEntity
          require consumer.entityQuery(b,accepted)
          let replay=accepted.toUpdateOp(opCreate)
          check replay.props.decoration.background.isNone
          check replay.row==child.row and replay.overlay==child.props.overlay
          check replay.select==child.props.select and replay.popover==child.props.popover

  test "typed page fill rechecks raw ancestor title and filtered variant; removal restores the declaration":
    for mode in [compatible,strict]:
      var phase = 0
      let rt = newRuntime(fixtureApplication(proc():Node =
        let kids = @[row(@[text("peer")],key="inner",styles=style({"background":"#000"}))]
        core.ui(NodeKind.column,key="outer",children=kids,
          text=(if phase==1:"title" else:""),
          attributes=(if phase==2:style({"variant":"danger"}) else:default(Styles)))))
      let rec = newRecordingBackend(win32Capabilities())
      let s = attachBackend(rt,rec.backend,makeHost(),mode)
      defer: dispose(s)
      let inner = s.handleFor(rt.find("inner").id)
      let outer = s.handleFor(rt.find("outer").id)
      check s.acceptedEntities[inner].props.decoration.background == some(Rgba(a:255))
      for next in [1,2]:
        phase = next
        let before = rec.prepareCalls
        if mode == strict:
          expect UiError: discard rt.refresh()
          check before == rec.prepareCalls
        else:
          require rt.refresh()
          check rec.entities[inner].props.decoration.background.isNone
          check s.acceptedEntities[outer].toUpdateOp(opCreate).surfaceBoundary
          var sawWrite = false
          phase = 0
          rec.onSetter = proc(h:NodeHandle) =
            if h == inner:
              sawWrite = true
              check rec.entities[h].props.decoration.background == some(Rgba(a:255))
              raise newException(UiError,"partial page fill update")
          expect UiError: discard rt.refresh()
          require sawWrite and not s.faulted
          check rec.entities[inner].props.decoration.background.isNone
          check s.acceptedEntities[outer].toUpdateOp(opCreate).surfaceBoundary
          rec.onSetter = nil
        phase = 0
        require rt.refresh()
        check rec.entities[inner].props.decoration.background == some(Rgba(a:255))
        check s.handleFor(rt.find("inner").id) == inner

  test "typed EDIT changes remove only the rejected color and never remount":
    for mode in [compatible, strict]:
      var phase = 0
      let rt = newRuntime(fixtureApplication(proc(): Node =
        let d = case phase
          of 0: style({"color":"#abc","background":"#000"})
          of 1: style({"color":"#123456fe","background":"#102030"})
          else: default(Styles)
        input("field",key="e",styles=d)))
      let rec = newRecordingBackend(win32Capabilities())
      let session = attachBackend(rt,rec.backend,makeHost(),mode)
      defer: dispose(session)
      let h = session.handleFor(rt.find("e").id)
      let rev = rt.acceptedRevision
      let calls = rec.prepareCalls
      let before = session.acceptedEntities[h].props.decoration
      phase = 1
      if mode == strict:
        expect UiError: discard rt.refresh()
        check rt.acceptedRevision == rev and rec.prepareCalls == calls
        check session.acceptedEntities[h].props.decoration == before
      else:
        require rt.refresh()
        let accepted = session.acceptedEntities[h].props.decoration
        check accepted.color.isNone and accepted.background == some(Rgba(r:16,g:32,b:48,a:255))
      phase = 2
      require rt.refresh()
      check session.handleFor(rt.find("e").id) == h
      check session.acceptedEntities[h].props.decoration == default(DecorationProps)

  test "win32 decorations degrade in compatible and reject in strict":
    let caps = win32Capabilities()
    let node = mount(column(@[], styles = style({
      "background": "#ffffff", "radius": "4"})))
    let issues = checkCapabilities(node, caps, compatible)
    require issues.len == 1
    check issues[0].property == "radius"
    expect UiError:
      discard checkCapabilities(node, caps, strict)

  test "win32 variant boundary and switch checkbox mapping":
    let caps = win32Capabilities()
    check checkCapabilities(mount(button("b", key = "b", variant = "default")),
      caps, strict).len == 0
    # The widget default variant is `primary`, which Win32 does not specially
    # support: it degrades with a structured issue in compatible mode.
    let primaryIssues = checkCapabilities(mount(button("b", key = "b")),
      caps, compatible)
    check primaryIssues.len == 1
    check primaryIssues[0].property == "variant"
    expect UiError:
      discard checkCapabilities(mount(button("b", key = "b")), caps, strict)
    expect UiError:
      discard checkCapabilities(mount(button("b", key = "b", variant = "danger")),
        caps, strict)
    let issues = checkCapabilities(mount(button("b", key = "b", variant = "danger")),
      caps, compatible)
    check issues.len == 1
    check issues[0].property == "variant"
    # A switch is the native checkbox/check mapping, not a decoration.
    check checkCapabilities(mount(switch("s", true, key = "s")), caps,
      strict).len == 0
    check checkCapabilities(mount(checkbox("c", true, key = "c")), caps,
      strict).len == 0
suite "MeasureProc local constraint and finite geometry":
  proc entityOf(handle, parent: uint64, index: int, node: Node): MountedEntity =
    MountedEntity(handle: NodeHandle(handle), parent: NodeHandle(parent),
      nodeId: "n" & $handle, kind: node.kind, index: index,
      props: normalizeProps(node))

  proc widthHeightMeasure(widths: ref seq[float64],
                          narrowLimit = 20.0): MeasureProc =
    result = proc(entity: MountedEntity, available: DipSize): DipSize =
      widths[].add(available.width)
      let label = entity.props.accessibility.label.get("")
      let natural = float64(runeLen(label)) * 10.0
      let height = if available.width <= narrowLimit: 30.0 else: 10.0
      DipSize(width: min(natural, available.width), height: height)

  test "fixed width column measures its text under the local width":
    var widths = new(seq[float64])
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.column, styles = style({"width": "20"})))
    entities[NodeHandle(3)] = entityOf(3, 2, 0,
      ui(NodeKind.text, text = "你好😀世界"))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100),
      widthHeightMeasure(widths))
    check boxes.len == 3
    check boxes[1].rect.width == 20
    check boxes[1].rect.height == 30
    check boxes[2].rect.height == 30
    check 20.0 in widths[]
    check 100.0 notin widths[]

  test "nested padding narrows the measured constraint":
    var widths = new(seq[float64])
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.column, styles = style({"width": "20", "padding": "5"})))
    entities[NodeHandle(3)] = entityOf(3, 2, 0,
      ui(NodeKind.text, text = "你好😀世界"))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100),
      widthHeightMeasure(widths))
    check 10.0 in widths[]
    check 20.0 notin widths[]
    # 30 content + 2 * 5 padding.
    check boxes[1].rect.height == 40

  test "fill allocated width re-measures the leaf height":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(80)))
    entities[NodeHandle(3)] = entityOf(3, 1, 1,
      ui(NodeKind.text, text = "你好😀世界", styles = style({"width": "full"})))
    let narrow = layoutTree(entities, DipSize(width: 100, height: 100),
      widthHeightMeasure(new(seq[float64])))
    check narrow[2].rect.width == 20
    check narrow[2].rect.height == 30
    let wide = layoutTree(entities, DipSize(width: 200, height: 100),
      widthHeightMeasure(new(seq[float64])))
    check wide[2].rect.width == 120
    check wide[2].rect.height == 10

  test "fixed height is not overridden by measurement":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "full", "height": "50"})))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100),
      widthHeightMeasure(new(seq[float64])))
    check boxes[1].rect.height == 50

  test "stretch never shrinks a larger intrinsic cross":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignStretch)))
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "你好😀世界", styles = style({"width": "full"})))
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      DipSize(width: available.width, height: 30.0)
    let boxes = layoutTree(entities, DipSize(width: 100, height: 10), measure)
    check boxes[1].rect.height == 30

  test "explicit zero grow is distinct from default fill":
    var zero: Table[NodeHandle, MountedEntity]
    zero[NodeHandle(1)] = ent(1, 0, row, 0)
    zero[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "full", "flex_grow": "0"})))
    check layoutTree(zero, DipSize(width: 100, height: 20), zeroMeasure)[1].rect.width == 0

    var default: Table[NodeHandle, MountedEntity]
    default[NodeHandle(1)] = ent(1, 0, row, 0)
    default[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "full"})))
    check layoutTree(default, DipSize(width: 100, height: 20), zeroMeasure)[1].rect.width == 100

    var fixed: Table[NodeHandle, MountedEntity]
    fixed[NodeHandle(1)] = ent(1, 0, row, 0)
    fixed[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "10", "flex_grow": "0"})))
    check layoutTree(fixed, DipSize(width: 100, height: 20), zeroMeasure)[1].rect.width == 10

    var growFixed: Table[NodeHandle, MountedEntity]
    growFixed[NodeHandle(1)] = ent(1, 0, row, 0)
    growFixed[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "10", "flex_grow": "2"})))
    check layoutTree(growFixed, DipSize(width: 100, height: 20), zeroMeasure)[1].rect.width == 100

    var justify: Table[NodeHandle, MountedEntity]
    justify[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(justify: some(justifyEnd)))
    justify[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "10", "flex_grow": "0"})))
    check layoutTree(justify, DipSize(width: 100, height: 20), zeroMeasure)[1].rect.x == 90

  test "huge finite weighted fill stays finite":
    var huge: Table[NodeHandle, MountedEntity]
    huge[NodeHandle(1)] = ent(1, 0, row, 0)
    huge[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fillDim(), flexGrow: some(2.0)))
    let boxes = layoutTree(huge, DipSize(width: 1e308, height: 20), zeroMeasure)
    check boxes.len == 2
    for box in boxes:
      check classify(box.rect.width) notin {fcNan, fcInf, fcNegInf}
      check classify(box.rect.x) notin {fcNan, fcInf, fcNegInf}
    check boxes[1].rect.width == 1e308

  test "derived placement that cannot be represented raises UiError":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(align: some(alignEnd)))
    entities[NodeHandle(2)] = ent(2, 1, column, 0, LayoutProps(
      width: fixedDim(1.7e308), padding: some(1e308), align: some(alignEnd)))
    entities[NodeHandle(3)] = ent(3, 2, column, 0, LayoutProps(
      width: fixedDim(1.7e308), align: some(alignEnd)))
    entities[NodeHandle(4)] = ent(4, 3, text, 0)
    expect UiError:
      discard layoutTree(entities, DipSize(width: 100, height: 20), zeroMeasure)

  test "nested fill and explicit positive grow matrix":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(gap: some(10.0)))
    entities[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(20)))
    entities[NodeHandle(3)] = ent(3, 1, column, 1,
      LayoutProps(width: fillDim(), height: fillDim(), flexGrow: some(1.0),
        gap: some(4.0)))
    entities[NodeHandle(4)] = ent(4, 3, text, 0, LayoutProps(height: fixedDim(5)))
    entities[NodeHandle(5)] = ent(5, 3, text, 1,
      LayoutProps(height: fillDim(), flexGrow: some(3.0)))
    let boxes = layoutTree(entities, DipSize(width: 120, height: 60), zeroMeasure)
    # 120 - 20(fixed) - 10(gap) = 90 remainder, single weight 1 -> column width 90.
    check boxes[2].rect.width == 90
    # Column content height 60: 5 fixed + 4 gap leaves 51 for the grow-3 fill.
    check boxes[3].rect.height == 5
    check boxes[4].rect.height == 51

  test "auto height ancestor follows the final allocated width":
    var widths = new(seq[float64])
    var labels = new(seq[string])
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, column, 0)
    entities[NodeHandle(2)] = ent(2, 1, row, 0, LayoutProps(width: fillDim()))
    entities[NodeHandle(3)] = ent(3, 2, text, 0, LayoutProps(width: fixedDim(80)))
    entities[NodeHandle(4)] = entityOf(4, 2, 1,
      ui(NodeKind.text, text = "你好😀世界", styles = style({"width": "full"})))
    entities[NodeHandle(5)] = ent(5, 1, text, 1, LayoutProps(height: fixedDim(5)))
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      if entity.handle == NodeHandle(4):
        labels[].add(entity.props.accessibility.label.get(""))
        widths[].add(available.width)
        DipSize(width: min(50.0, available.width),
          height: (if available.width <= 20.0: 30.0 else: 10.0))
      else:
        DipSize()
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check boxes.len == 5
    check labels[].len > 0
    for label in labels[]: check label == "你好😀世界"
    # root column, auto-height row, fixed80 text, fill text, trailing sibling
    check boxes[1].handle == NodeHandle(2)
    check boxes[1].rect.width == 100
    check boxes[1].rect.height == 30
    check boxes[3].rect.width == 20
    check boxes[3].rect.height == 30
    check boxes[3].clip.height == 30
    # The trailing sibling sits below the real row height, not the stale 10.
    check boxes[4].handle == NodeHandle(5)
    check boxes[4].rect.y == 30
    check 20.0 in widths[]

  test "fixed width constraint is normalized before measuring and caching auto height":
    var constraints: seq[(uint64, float64, float64)]
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "20"})))
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      constraints.add((uint64(entity.handle), available.width, available.height))
      DipSize(width: 5, height: 3)
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check boxes[1].rect.width == 20
    check boxes[1].rect.height == 3
    # Auto height still needs measurement under the effective local width.
    check constraints.len == 1
    check constraints[0] == (2'u64, 20.0, 100.0)

  test "a new layout call does not reuse the previous cache":
    var calls = 0
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = entityOf(2, 1, 0,
      ui(NodeKind.text, text = "x", styles = style({"width": "20"})))
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      inc calls
      DipSize(width: 5, height: 3)
    discard layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check calls == 1
    discard layoutTree(entities, DipSize(width: 200, height: 100), measure)
    check calls == 2

  test "column stretch expands auto and fill but never shrinks intrinsic":
    let small = proc(entity: MountedEntity, available: DipSize): DipSize =
      DipSize(width: 5, height: 3)
    var auto: Table[NodeHandle, MountedEntity]
    auto[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(align: some(alignStretch)))
    auto[NodeHandle(2)] = ent(2, 1, text, 0)
    check layoutTree(auto, DipSize(width: 100, height: 100), small)[1].rect.width == 100

    var fill: Table[NodeHandle, MountedEntity]
    fill[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(align: some(alignStretch)))
    fill[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fillDim()))
    check layoutTree(fill, DipSize(width: 100, height: 100), small)[1].rect.width == 100

    var fixed: Table[NodeHandle, MountedEntity]
    fixed[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(align: some(alignStretch)))
    fixed[NodeHandle(2)] = ent(2, 1, text, 0, LayoutProps(width: fixedDim(20)))
    check layoutTree(fixed, DipSize(width: 100, height: 100), small)[1].rect.width == 20

    var large: Table[NodeHandle, MountedEntity]
    large[NodeHandle(1)] = ent(1, 0, column, 0, LayoutProps(align: some(alignStretch)))
    large[NodeHandle(2)] = ent(2, 1, text, 0)
    let largeMeasure = proc(entity: MountedEntity, available: DipSize): DipSize =
      DipSize(width: 150, height: 3)
    check layoutTree(large, DipSize(width: 100, height: 100),
      largeMeasure)[1].rect.width == 150

    # Row stretch control remains intact.
    var rowAuto: Table[NodeHandle, MountedEntity]
    rowAuto[NodeHandle(1)] = ent(1, 0, row, 0, LayoutProps(align: some(alignStretch)))
    rowAuto[NodeHandle(2)] = ent(2, 1, text, 0)
    check layoutTree(rowAuto, DipSize(width: 100, height: 100), small)[1].rect.height == 100


suite "Preferred bases and allocated width measurement phases":
  test "auto column height excludes allocated fill while explicit dimensions opt in":
    let small = proc(entity: MountedEntity, available: DipSize): DipSize =
      DipSize(width: 5, height: 3)
    for height in [autoDim(), fillDim(), fixedDim(10)]:
      var entities: Table[NodeHandle, MountedEntity]
      entities[NodeHandle(1)] = ent(1, 0, row, 0)
      entities[NodeHandle(2)] = ent(2, 1, column, 0, LayoutProps(height: height))
      entities[NodeHandle(3)] = ent(3, 2, text, 0, LayoutProps(height: fixedDim(10)))
      entities[NodeHandle(4)] = ent(4, 2, text, 1, LayoutProps(height: fillDim()))
      let boxes = layoutTree(entities, DipSize(width: 100, height: 100), small)
      check boxes.len == 4
      check boxes[1].handle == NodeHandle(2)
      check boxes[2].rect.height == 10
      if height.get.kind == dkFill:
        check boxes[1].rect.height == 100
        check boxes[3].rect.height == 90
      else:
        check boxes[1].rect.height == 10
        check boxes[3].rect.height == 0

  test "internal stretch cannot enlarge an auto column preferred width":
    let small = proc(entity: MountedEntity, available: DipSize): DipSize =
      DipSize(width: 5, height: 3)
    for width in [autoDim(), fillDim()]:
      var entities: Table[NodeHandle, MountedEntity]
      entities[NodeHandle(1)] = ent(1, 0, row, 0)
      entities[NodeHandle(2)] = ent(2, 1, column, 0,
        LayoutProps(width: width, align: some(alignStretch)))
      entities[NodeHandle(3)] = ent(3, 2, text, 0)
      let boxes = layoutTree(entities, DipSize(width: 100, height: 100), small)
      check boxes.len == 3
      let expectedWidth = if width.get.kind == dkFill: 100.0 else: 5.0
      check boxes[1].rect.width == expectedWidth
      check boxes[2].rect.width == expectedWidth
      check boxes[1].rect.height == 3

  test "grown fixed text uses allocated width and caches each effective constraint once":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = MountedEntity(handle: NodeHandle(2), parent: NodeHandle(1),
      nodeId: "utf", kind: text, index: 0, props: normalizeProps(ui(NodeKind.text,
        text = "你好😀世界", styles = style({"width": "10", "flex_grow": "2"}))))
    var keys: seq[(uint64, float64, float64)]
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      check entity.props.accessibility.label.get("") == "你好😀世界"
      keys.add((uint64(entity.handle), available.width, available.height))
      DipSize(width: min(50.0, available.width),
        height: (if available.width <= 20: 30.0 else: 10.0))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check boxes.len == 2
    check boxes[1].rect.width == 100
    check boxes[1].rect.height == 10
    check keys == @[(2'u64, 10.0, 100.0), (2'u64, 100.0, 100.0)]
    keys.setLen(0)
    let second = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check second[1].rect.height == 10
    check keys == @[(2'u64, 10.0, 100.0), (2'u64, 100.0, 100.0)]

  test "fixed-size leaves never enter native intrinsic measurement":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = ent(2, 1, text, 0,
      LayoutProps(width: fixedDim(20), height: fixedDim(50)))
    var keys: seq[(uint64, float64, float64)]
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      keys.add((uint64(entity.handle), available.width, available.height))
      DipSize(width: 5, height: 3)
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check boxes[1].rect.width == 20
    check boxes[1].rect.height == 50
    check keys.len == 0

  test "grown fixed container propagates its allocated width to UTF preferred height":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0)
    entities[NodeHandle(2)] = ent(2, 1, column, 0,
      LayoutProps(width: fixedDim(10), flexGrow: some(2.0), align: some(alignStretch)))
    entities[NodeHandle(3)] = MountedEntity(handle: NodeHandle(3), parent: NodeHandle(2),
      nodeId: "utf", kind: text, index: 0, props: normalizeProps(ui(NodeKind.text,
        text = "你好😀世界")))
    var keys: seq[(uint64, float64, float64)]
    let measure = proc(entity: MountedEntity, available: DipSize): DipSize =
      check entity.props.accessibility.label.get("") == "你好😀世界"
      let key = (uint64(entity.handle), available.width, available.height)
      check key notin keys
      keys.add(key)
      DipSize(width: min(50.0, available.width),
        height: (if available.width <= 20: 30.0 else: 10.0))
    let boxes = layoutTree(entities, DipSize(width: 100, height: 100), measure)
    check boxes.len == 3
    check boxes[1].rect.width == 100
    check boxes[1].rect.height == 10
    check boxes[2].rect.width == 100
    check boxes[2].rect.height == 10
    check (3'u64, 100.0, 100.0) in keys

  test "a 700 DIP row with justify end gives its trailing button a real size":
    ## Pure layout reproduction of the dialog fixture row: the row itself is
    ## uncompressible, the trailing action keeps its own 120x36 box at the right
    ## end. This is the contract the scroll case depends on.
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = ent(1, 0, row, 0,
      LayoutProps(width: fixedDim(700.0), height: fixedDim(44.0),
        justify: some(justifyEnd)))
    entities[NodeHandle(2)] = ent(2, 1, button, 0,
      LayoutProps(width: fixedDim(120.0), height: fixedDim(36.0)))
    let boxes = layoutTree(entities, DipSize(width: 351.0, height: 71.0), zeroMeasure)
    check boxes.len == 2
    let rowBox = boxes[0]
    let buttonBox = boxes[1]
    echo "ROW row=" & $rowBox.rect.width & " button=" & $buttonBox.rect.width &
      "x" & $buttonBox.rect.height & " at " & $buttonBox.rect.x
    check rowBox.rect.width == 700.0
    check buttonBox.rect.width == 120.0
    check buttonBox.rect.height == 36.0
    check buttonBox.rect.x == 580.0