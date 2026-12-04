## Bounded DIP linear layout for native forms (row/column). Pure geometry: no
## platform imports, no Style string parsing and no business render.
##
## The engine implements only the agreed public set: gap/padding, auto/fixed/
## fill dimensions with min/max bounds, explicit grow/shrink weights, align/justify
## and clipping. Win32 can also request pixel-aligned scrolling client boxes. Gallery Toolbar alone
## shares one bounded grid plan between width-constrained measure and arrange.
##
## Measurement contract: `MeasureProc` receives the entity's *effective finite
## local* constraint, not an ancestor's raw size. Preferred/base measurement
## normalizes fixed axes; once width is allocated, that width takes precedence
## when measuring preferred height (including fixed-base growth or shrinkage).
## Padding is deducted from local content. Preferred extents exclude allocated
## fill/grow/stretch space, while height follows the resolved child widths.
## Both passes share these decisions and cache by effective width/height,
## without including phase in the key. Fixed preferred heights respect the same bounds.
import std/[tables, sets, algorithm, math, options]
import ./[core, styles, backend]

type
  DipSize* = object
    width*, height*: float64

  DipRect* = object
    x*, y*, width*, height*: float64

  LayoutBox* = object
    ## `rect` is the allocated box; `clip` is the inherited visible region.
    ## A caller must skip entities whose rect lies fully outside the clip
    ## instead of passing out-of-range coordinates to the platform.
    handle*: NodeHandle
    rect*, clip*: DipRect

  MeasureProc* = proc(entity: MountedEntity, available: DipSize): DipSize {.closure.}

  ConstraintKey = tuple[handle: NodeHandle, width, height: float64]

  ConstraintPhase = enum
    preferredConstraint, allocatedWidthConstraint

  ContainerPlan = object
    widths: seq[float64]
    heights: seq[float64]
    mainTotal: float64
    preferredMainTotal: float64
    preferredCrossMax: float64

  ScrollAxis* = object
    first*, last*, page*, pos*: int ## Pixel offset bounds (inclusive), client extent and position.
  ContainerFrame* = object
    x*, y*: ScrollAxis
    dpi*: int
  ContainerLayout* = ref object
    dpi*, verticalBarPx*, horizontalBarPx*: int
    previous*, frames*: Table[NodeHandle, ContainerFrame]

  LayoutContext = object
    scrolling: ContainerLayout
    children: Table[NodeHandle, seq[MountedEntity]]
    measure: MeasureProc
    cache: Table[ConstraintKey, DipSize]
    visiting: HashSet[NodeHandle]

proc finite(value: float64): float64 =
  ## Any derived geometry that cannot be represented must fail explicitly
  ## instead of returning Inf/NaN to a caller.
  if classify(value) in {fcNan, fcInf, fcNegInf}:
    fail("layout value is not finite")
  value

proc nonNegative(value: float64): float64 =
  let checked = finite(value)
  if checked < 0.0: 0.0 else: checked

proc mainOf(size: DipSize, horizontal: bool): float64 =
  if horizontal: size.width else: size.height

proc crossOf(size: DipSize, horizontal: bool): float64 =
  if horizontal: size.height else: size.width

proc mainDim(entity: MountedEntity, horizontal: bool): Option[Dimension] =
  if horizontal: entity.props.layout.width else: entity.props.layout.height

proc crossDim(entity: MountedEntity, horizontal: bool): Option[Dimension] =
  if horizontal: entity.props.layout.height else: entity.props.layout.width

func bounded(value: float64, minimum, maximum: Option[float64]): float64 =
  # Bounds describe the outer box in DIP. A conflicting minimum wins.
  result = value
  if maximum.isSome: result = min(result, maximum.get)
  if minimum.isSome: result = max(result, minimum.get)

func bounded(layout: LayoutProps, value: float64, width: bool): float64 =
  if width: bounded(value, layout.minWidth, layout.maxWidth)
  else: bounded(value, layout.minHeight, layout.maxHeight)

proc localConstraint(entity: MountedEntity, available: DipSize,
                     phase: ConstraintPhase): DipSize =
  ## Fixed axes constrain the preferred/base phase. Resolved width is already
  ## authoritative in the height measurement phase; do not undo flex allocation.
  result = available
  let width = entity.props.layout.width
  if phase == preferredConstraint and width.isSome and width.get.kind == dkFixed:
    result.width = width.get.value
  let height = entity.props.layout.height
  if height.isSome and height.get.kind == dkFixed: result.height = height.get.value
  result.width = entity.props.layout.bounded(result.width, true)
  result.height = entity.props.layout.bounded(result.height, false)

func toolbarCount(entity:MountedEntity):int =
  if entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.scrollArea:
    entity.props.standardUi.get.toolbarCount
  else:0

proc mainBase(entity: MountedEntity, intrinsic: DipSize, horizontal: bool): float64 =
  ## fixed -> DIP value, fill -> 0 base, auto -> recursive preferred size.
  if not horizontal and entity.toolbarCount>0:return intrinsic.height
  let dim = mainDim(entity, horizontal)
  if dim.isSome and dim.get.kind == dkFill:
    return entity.props.layout.bounded(0.0, horizontal)
  mainOf(intrinsic, horizontal)

proc isFixedCross(entity: MountedEntity, horizontal: bool): bool =
  let dim = crossDim(entity, horizontal)
  dim.isSome and dim.get.kind == dkFixed

proc resolveCross(entity: MountedEntity, intrinsic: DipSize, available: float64,
                  horizontal: bool): float64 =
  if horizontal and entity.toolbarCount>0:return min(intrinsic.height,available)
  let dim = crossDim(entity, horizontal)
  if dim.isSome and dim.get.kind == dkFill: available
  else: crossOf(intrinsic, horizontal)

proc isFillMain(entity: MountedEntity, horizontal: bool): bool =
  let dim = mainDim(entity, horizontal)
  dim.isSome and dim.get.kind == dkFill

proc intersect(a, b: DipRect): DipRect =
  let left = finite(max(a.x, b.x))
  let top = finite(max(a.y, b.y))
  let right = finite(min(a.x + a.width, b.x + b.width))
  let bottom = finite(min(a.y + a.height, b.y + b.height))
  DipRect(x: left, y: top, width: nonNegative(right - left),
    height: nonNegative(bottom - top))

proc shrinkMain(children: seq[MountedEntity], bases: var seq[float64],
                horizontal: bool, available: float64) =
  # Freeze in order of capacity / (base * factor). After each frozen (or
  # proportionally sized) child, only the remaining budget belongs to its peers.
  type Share = object
    index: int
    floor, capacityFraction, factor, fraction, intercept, suffixBase: float64
  var active: seq[Share]
  var space = available
  for i, child in children:
    let layout = child.props.layout
    let base = bases[i]
    let floor = (if horizontal: layout.minWidth else: layout.minHeight).get(0.0)
    let factor = layout.flexShrink.get(0.0)
    if base <= floor or factor == 0:
      space = max(0.0, space - base)
    else:
      active.add Share(index: i, floor: floor, factor: factor,
        capacityFraction: (base - floor) / base)
  if active.len == 0: return
  if space == 0:
    for item in active: bases[item.index] = item.floor
    return
  # Cross-multiply after normalizing factors: neither tiny factors nor huge
  # bases can overflow the sort key. No repeated scans for cascading minima.
  active.sort(proc(a,b: Share): int =
    let scale = max(a.factor, b.factor)
    cmp(a.capacityFraction * (b.factor / scale), b.capacityFraction * (a.factor / scale)))

  var sum, natural: float64
  var exponent = 0
  var sameFactors = true
  for j in countdown(active.high, 0):
    let base = bases[active[j].index]
    let b = frexp(base)
    let f = frexp(active[j].factor)
    let e = b.exp + f.exp
    # Sum base * factor relative to the largest binary exponent in this
    # suffix; the product itself need not be representable as a float64.
    if j == active.high: exponent = e
    if e > exponent:
      sum *= pow(2.0, float64(exponent - e))
      exponent = e
    let weight = b.frac * f.frac * pow(2.0, float64(e - exponent))
    let peers = sum
    sum += weight
    active[j].suffixBase = finite(natural + base)
    sameFactors = sameFactors and active[j].factor == active[^1].factor
    if sameFactors:
      active[j].fraction = base / active[j].suffixBase
    else:
      active[j].fraction = weight / sum
      # base - loss*share = space*share + base*peersShare - peersBase*share.
      # Keep the peer terms separate: loss may round all the way up to base.
      active[j].intercept = base * (peers / sum) - natural * active[j].fraction
    natural = active[j].suffixBase
  for item in active:
    if space >= item.suffixBase: break
    let proposed = space * item.fraction + item.intercept
    bases[item.index] = max(item.floor, min(min(space, bases[item.index]), proposed))
    space = max(0.0, space - bases[item.index])

proc contentIntrinsic(ctx: var LayoutContext, entity: MountedEntity,
                      available: DipSize,
                      phase = preferredConstraint): DipSize
proc allocateMain(ctx: var LayoutContext, entity: MountedEntity,
                  contentSize: DipSize): ContainerPlan

proc allocateMain(ctx: var LayoutContext, entity: MountedEntity,
                  contentSize: DipSize): ContainerPlan =
  ## Shared preferred/base and actual allocation decisions. Preferred totals
  ## do not include consumed remainder or cross fill/stretch, but preferred
  ## heights still follow resolved widths, before either pass publishes sizes.
  let horizontal = entity.kind == NodeKind.row
  let props = entity.props.layout
  let gap = props.gap.get(0.0)
  let align = props.align.get(alignStart)
  let children = ctx.children.getOrDefault(entity.handle)
  let count = children.len
  if count == 0: return
  result.widths = newSeq[float64](count)
  result.heights = newSeq[float64](count)
  var bases = newSeq[float64](count)
  var weights = newSeq[float64](count)
  var totalBase = 0.0
  var totalWeight = 0.0
  var hasGrowLimit, hasShrink: bool

  for index, child in children:
    var weight = 0.0
    if child.props.layout.flexGrow.isSome:
      # An explicit grow value (including 0) always wins; only an absent
      # attribute falls back to the fill default weight of 1.
      weight = child.props.layout.flexGrow.get
    elif isFillMain(child, horizontal):
      weight = 1.0
    weights[index] = weight
    let layout = child.props.layout
    if layout.flexShrink.get(0.0) > 0: hasShrink = true
    if weight > 0 and (if horizontal: layout.maxWidth.isSome else: layout.maxHeight.isSome):
      hasGrowLimit = true
    if horizontal:
      # Main axis is width: base from the intrinsic under the content width.
      let childIntrinsic = contentIntrinsic(ctx, child, contentSize)
      bases[index] = mainBase(child, childIntrinsic, true)
    else:
      # Cross axis is width: resolve it (with stretch) before measuring height.
      let preliminary = contentIntrinsic(ctx, child, contentSize)
      result.preferredCrossMax = finite(max(result.preferredCrossMax,
        preliminary.width))
      var childWidth = resolveCross(child, preliminary, contentSize.width, false)
      if align == alignStretch and not isFixedCross(child, false):
        childWidth = max(childWidth, contentSize.width)
      result.widths[index] = child.props.layout.bounded(nonNegative(childWidth), true)
      let childIntrinsic = contentIntrinsic(ctx, child,
        DipSize(width: result.widths[index], height: contentSize.height),
        allocatedWidthConstraint)
      bases[index] = mainBase(child, childIntrinsic, false)
    totalBase = finite(totalBase + bases[index])
    totalWeight = finite(totalWeight + weight)

  let mainAvailable = mainOf(contentSize, horizontal)
  let gaps = if count > 1: finite(float64(count - 1) * gap) else: 0.0
  result.preferredMainTotal = finite(totalBase + gaps)
  # Without explicit shrink, negative space remains clipped as before.
  var remainder = nonNegative(mainAvailable - totalBase - gaps)
  let split=if horizontal and count==3 and entity.props.standardUi.isSome:
    entity.props.standardUi.get.split else:none(SplitSpec)
  let sizes=if split.isSome:planSplit(split.get,mainAvailable) else:(0.0,0.0,0.0)
  let shrinking = hasShrink and split.isNone and mainAvailable < result.preferredMainTotal
  if shrinking:
    shrinkMain(children, bases, horizontal, nonNegative(mainAvailable - gaps))
  # Freeze children that hit a maximum, then share only their unused space
  # among still-growing siblings. With no maxima the original single pass suffices.
  while hasGrowLimit and split.isNone and remainder > 0 and totalWeight > 0:
    let budget = remainder
    var activeWeight = 0.0
    var froze = false
    for index, child in children:
      let weight = weights[index]
      if weight == 0: continue
      let proposed = finite(bases[index] + budget * (weight / totalWeight))
      let limited = child.props.layout.bounded(proposed, horizontal)
      if limited < proposed:
        remainder = nonNegative(remainder - (limited - bases[index]))
        bases[index] = limited
        weights[index] = 0
        froze = true
      else:
        activeWeight = finite(activeWeight + weight)
    if not froze: break
    totalWeight = activeWeight

  var mainTotal = 0.0
  for index, child in children:
    var childMain = bases[index]
    if totalWeight > 0.0:
      # Normalize before multiplying so an intermediate product cannot overflow.
      childMain = finite(childMain + remainder * (weights[index] / totalWeight))
    if split.isSome:childMain=[sizes[0],sizes[1],sizes[2]][index]
    let main = child.props.layout.bounded(nonNegative(childMain), horizontal)
    if horizontal: result.widths[index] = main else: result.heights[index] = main
    mainTotal = finite(mainTotal + main)
    if index > 0: mainTotal = finite(mainTotal + gap)

  for index, child in children:
    if horizontal:
      # Height follows the final allocated width.
      let finalIntrinsic = contentIntrinsic(ctx, child,
        DipSize(width: result.widths[index], height: contentSize.height),
        allocatedWidthConstraint)
      result.preferredCrossMax = finite(max(result.preferredCrossMax,
        finalIntrinsic.height))
      var childHeight: float64
      if align == alignStretch and not isFixedCross(child, true):
        # Stretch expands auto/fill but never shrinks intrinsic content.
        childHeight = nonNegative(max(finalIntrinsic.height,
          contentSize.height))
      else:
        childHeight = nonNegative(resolveCross(child, finalIntrinsic,
          contentSize.height, true))
      result.heights[index] = child.props.layout.bounded(childHeight, false)
  result.mainTotal = mainTotal
  if shrinking: result.preferredMainTotal = mainTotal

func toolbarRow(entity:MountedEntity):bool =
  entity.kind==NodeKind.row and entity.props.standardUi.isSome and
    entity.props.standardUi.get.role==UiRole.galleryToolbar

proc contentIntrinsic(ctx: var LayoutContext, entity: MountedEntity,
                      available: DipSize, phase: ConstraintPhase): DipSize =
  ## Recursive preferred (intrinsic) size under the effective local constraint.
  ## Leaf sizes come from `measure` once per effective constraint; container
  ## sizes use the plan's preferred totals, never its allocated extents. Fill
  ## starts at its minimum main extent; width-sensitive height uses actual width.
  let effective = localConstraint(entity, available, phase)
  let key: ConstraintKey = (entity.handle, effective.width, effective.height)
  if ctx.cache.hasKey(key): return ctx.cache[key]
  if entity.handle in ctx.visiting: fail("layout cycle detected")
  ctx.visiting.incl(entity.handle)
  if entity.toolbarCount>0:
    let plan=planToolbar(entity.toolbarCount,effective.width)
    result=DipSize(width:effective.width,height:min(effective.height,plan.height))
  elif entity.workspaceMeta.isSome:
    result=DipSize(width:effective.width,height:effective.height)
  elif entity.toolbarRow:
    let plan=planToolbar(ctx.children.getOrDefault(entity.handle).len,effective.width)
    result=DipSize(width:effective.width,height:plan.height)
  elif entity.kind in {NodeKind.column, NodeKind.row, NodeKind.navigation}:
    let horizontal = entity.kind == NodeKind.row
    let padX = entity.props.layout.effectivePaddingX()
    let padY = entity.props.layout.effectivePaddingY()
    let contentSize = DipSize(width: nonNegative(effective.width - 2.0 * padX),
      height: nonNegative(effective.height - 2.0 * padY))
    let plan = allocateMain(ctx, entity, contentSize)
    let mainPad = if horizontal: padX else: padY
    let crossPad = if horizontal: padY else: padX
    let mainExtent = finite(plan.preferredMainTotal + 2.0 * mainPad)
    let crossExtent = finite(plan.preferredCrossMax + 2.0 * crossPad)
    if horizontal:
      result = DipSize(width: nonNegative(mainExtent), height: nonNegative(crossExtent))
    else:
      result = DipSize(width: nonNegative(crossExtent), height: nonNegative(mainExtent))
  elif entity.props.layout.width.isSome and
      entity.props.layout.width.get.kind == dkFixed and
      entity.props.layout.height.isSome and
      entity.props.layout.height.get.kind == dkFixed:
    # Neither intrinsic axis participates in allocation. Do not acquire native
    # measurement resources for content that cannot change the preferred size.
    result = DipSize(width: nonNegative(effective.width),
      height: nonNegative(effective.height))
  else:
    let measured = ctx.measure(entity, effective)
    result = DipSize(width: nonNegative(measured.width),
      height: nonNegative(measured.height))
  let layout = entity.props.layout
  if layout.width.isSome and layout.width.get.kind == dkFixed:
    result.width = effective.width
  if layout.height.isSome and layout.height.get.kind == dkFixed and entity.toolbarCount == 0:
    result.height = effective.height
  result.width = layout.bounded(result.width, true)
  result.height = layout.bounded(result.height, false)
  ctx.visiting.excl(entity.handle)
  ctx.cache[key] = result

proc hiddenBoxes(ctx:var LayoutContext,entity:MountedEntity,at:DipRect,
                 result:var seq[LayoutBox]) =
  result.add(LayoutBox(handle:entity.handle,rect:at,clip:at))
  for child in ctx.children.getOrDefault(entity.handle):
    ctx.hiddenBoxes(child,at,result)

proc dipToPixel(value: float64, dpi: int): int
proc arrangeChildren(ctx: var LayoutContext, entity: MountedEntity, rect, clip: DipRect,
                     result: var seq[LayoutBox], probe: bool, dx, dy: float64)

proc arrange(ctx: var LayoutContext, entity: MountedEntity, slot, clip: DipRect,
             result: var seq[LayoutBox], probe = false) =
  var rect = slot
  let props = entity.props.layout
  rect.width = props.bounded(rect.width, true)
  rect.height = props.bounded(rect.height, false)
  result.add LayoutBox(handle: entity.handle, rect: rect, clip: clip)
  if entity.kind notin {NodeKind.column, NodeKind.row, NodeKind.navigation}: return
  # A hidden or scrolling child contributes its own box, not its clipped descendants.
  if probe and not props.visibleOverflow: return
  let scroll = ctx.scrolling
  if probe or scroll == nil or not props.scrollOverflow:
    ctx.arrangeChildren(entity, rect, clip, result, probe, 0, 0)
    return

  let dpi = scroll.dpi
  if dpi <= 0 or scroll.verticalBarPx <= 0 or scroll.horizontalBarPx <= 0:
    fail("invalid native container scrollbar metrics")
  let scale = float64(dpi) / 96.0
  let padX = props.effectivePaddingX()
  let padY = props.effectivePaddingY()
  let old = scroll.previous.getOrDefault(entity.handle)
  # Evaluate the four finite client sizes, starting with no bars. No deduction
  # from an already reduced client, no resize feedback loop.
  template px(v: float64): int = dipToPixel(v, dpi)
  let left = px(rect.x)
  let top = px(rect.y)
  let outerRight = px(rect.x + rect.width)
  let outerBottom = px(rect.y + rect.height)
  for mask in 0..3:
    var client = rect
    if (mask and 1) != 0: client.height = max(0.0, rect.height - float64(scroll.horizontalBarPx)/scale)
    if (mask and 2) != 0: client.width = max(0.0, rect.width - float64(scroll.verticalBarPx)/scale)
    var exposed: seq[LayoutBox]
    ctx.arrangeChildren(entity, client, clip, exposed, true, 0, 0)
    # USER32 removes whole pixels from the rounded outer HWND, not from
    # its unrounded DIP edges (especially important across a negative origin).
    let right = max(left, outerRight - (if (mask and 2) != 0: scroll.verticalBarPx else: 0))
    let bottom = max(top, outerBottom - (if (mask and 1) != 0: scroll.horizontalBarPx else: 0))
    var frame = ContainerFrame(dpi: dpi)
    frame.x.page = max(1, right - left)
    frame.y.page = max(1, bottom - top)
    for box in exposed:
      let r = box.rect
      frame.x.first = min(frame.x.first, px(r.x - padX) - left)
      frame.y.first = min(frame.y.first, px(r.y - padY) - top)
      frame.x.last = max(frame.x.last, px(r.x + r.width + padX) - right)
      frame.y.last = max(frame.y.last, px(r.y + r.height + padY) - bottom)
    if ((mask and 1) != 0) != (frame.x.first < frame.x.last) or
        ((mask and 2) != 0) != (frame.y.first < frame.y.last): continue
    for axis in [addr frame.x, addr frame.y]:
      if axis.last + axis.page - 1 > int(high(int32)) or axis.first < int(low(int32)) or
          axis.last - axis.first + axis.page > int(high(int32)):
        fail("container scroll range exceeds native limits")
    if old.dpi > 0:
      template rescale(v: int): int = int(round(float64(v) * float64(dpi) / float64(old.dpi)))
      frame.x.pos = clamp(rescale(old.x.pos), frame.x.first, frame.x.last)
      frame.y.pos = clamp(rescale(old.y.pos), frame.y.first, frame.y.last)
    scroll.frames[entity.handle] = frame
    ctx.arrangeChildren(entity, client, clip, result, false,
      float64(frame.x.pos)/scale, float64(frame.y.pos)/scale)
    return
  fail("container overflow has no consistent scrollbar geometry")

proc arrangeChildren(ctx: var LayoutContext, entity: MountedEntity, rect, clip: DipRect,
                     result: var seq[LayoutBox], probe: bool, dx, dy: float64) =
  let horizontal = entity.kind == NodeKind.row
  let props = entity.props.layout
  let padX = props.effectivePaddingX()
  let padY = props.effectivePaddingY()
  let gap = props.gap.get(0.0)
  let align = props.align.get(alignStart)
  let contentRect = DipRect(
    x: finite(rect.x + padX),
    y: finite(rect.y + padY),
    width: nonNegative(rect.width - 2.0 * padX),
    height: nonNegative(rect.height - 2.0 * padY))
  let childClip = if props.visibleOverflow: clip else: intersect(clip, contentRect)
  let children = ctx.children.getOrDefault(entity.handle)
  let count = children.len
  if count == 0: return
  if entity.workspaceMeta.isSome:
    let plan=planWorkspace(entity.workspaceMeta.get,rect.width,rect.height)
    for child in children:
      let piece=child.workspacePiece
      if piece.isNone:fail("untyped workspace child")
      let box=plan.workspaceBox(piece.get)
      if box.w<=0 or box.h<=0:
        ctx.hiddenBoxes(child,DipRect(x:rect.x+box.x,y:rect.y+box.y),result)
      else:
        let slot=DipRect(x:rect.x+box.x,y:rect.y+box.y,width:box.w,height:box.h)
        ctx.arrange(child,slot,intersect(slot,clip),result)
    return
  if entity.toolbarRow:
    let plan=planToolbar(count,rect.width)
    if plan.columns==0:return
    let clip=intersect(rect,clip)
    for index,child in children:
      arrange(ctx,child,DipRect(
        x:rect.x+float64(index mod plan.columns)*(plan.cellWidth+ToolbarGapDip),
        y:rect.y+float64(index div plan.columns)*(ToolbarButtonHeightDip+ToolbarGapDip),
        width:plan.cellWidth,height:ToolbarButtonHeightDip),clip,result)
    return
  let contentSize = DipSize(width: contentRect.width, height: contentRect.height)
  let plan = allocateMain(ctx, entity, contentSize)

  let mainAvailable = mainOf(contentSize, horizontal)
  let leftover = nonNegative(mainAvailable - plan.mainTotal)
  var offset = 0.0
  var gapAdd = 0.0
  case props.justify.get(justifyStart)
  of justifyStart: discard
  of justifyEnd: offset = leftover
  of justifyCenter: offset = leftover / 2.0
  of justifyBetween:
    if count > 1: gapAdd = leftover / float64(count - 1)
  of justifyAround:
    gapAdd = leftover / float64(count)
    offset = gapAdd / 2.0
  of justifyEvenly:
    gapAdd = leftover / float64(count + 1)
    offset = gapAdd

  var cursor = finite((if horizontal: contentRect.x else: contentRect.y) + offset)
  let crossAvailable = crossOf(contentSize, horizontal)
  for index, child in children:
    let childWidth = plan.widths[index]
    let childHeight = plan.heights[index]
    let childMain = if horizontal: childWidth else: childHeight
    var childRect: DipRect
    if horizontal:
      childRect.x = cursor
      childRect.width = childWidth
      childRect.height = childHeight
      case align
      of alignStart, alignStretch: childRect.y = contentRect.y
      of alignEnd: childRect.y = finite(contentRect.y + crossAvailable - childHeight)
      of alignCenter:
        childRect.y = finite(contentRect.y + (crossAvailable - childHeight) / 2.0)
    else:
      childRect.y = cursor
      childRect.height = childHeight
      childRect.width = childWidth
      case align
      of alignStart, alignStretch: childRect.x = contentRect.x
      of alignEnd: childRect.x = finite(contentRect.x + crossAvailable - childWidth)
      of alignCenter:
        childRect.x = finite(contentRect.x + (crossAvailable - childWidth) / 2.0)
    cursor = finite(cursor + childMain)
    if index < count - 1: cursor = finite(cursor + gap + gapAdd)
    childRect.x -= dx
    childRect.y -= dy
    arrange(ctx, child, childRect, childClip, result, probe)

proc resolveRoot(dim: Option[Dimension], available: float64): float64 =
  ## The root occupies the finite content area; only an explicit fixed size
  ## overrides it. auto/fill never recurse to an unbounded size.
  if dim.isNone: return available
  if dim.get.kind == dkFixed: dim.get.value else: available

proc buildChildren(ctx: var LayoutContext,
                   entities: Table[NodeHandle, MountedEntity]) =
  ## One sibling index for a whole layout pass: never rebuilt per row.
  for entity in entities.values:
    ctx.children.mgetOrPut(entity.parent, @[]).add(entity)
  var parents: seq[NodeHandle]
  for parent in ctx.children.keys: parents.add(parent)
  for parent in parents:
    ctx.children[parent].sort(proc(a, b: MountedEntity): int = cmp(a.index, b.index))

proc layoutScrolledTree*(entities: Table[NodeHandle, MountedEntity], content: DipSize,
                 measure: MeasureProc, scrolling: ContainerLayout): seq[LayoutBox] =
  ## Lay out the accepted entity tree inside a finite content area. Returns a
  ## pre-order sequence (parent before children) of allocated boxes.
  if measure == nil: fail("layoutTree requires a measure proc")
  let contentSize = DipSize(width: nonNegative(content.width),
    height: nonNegative(content.height))
  var root: MountedEntity
  var found = false
  for entity in entities.values:
    if entity.parent == NoHandle:
      if found: fail("layout requires a single root entity")
      root = entity
      found = true
  if not found: fail("layout requires a root entity")

  var ctx = LayoutContext(measure: measure, scrolling: scrolling)
  if scrolling != nil: scrolling.frames.clear()
  ctx.buildChildren(entities)

  let width = root.props.layout.bounded(
    nonNegative(resolveRoot(root.props.layout.width, contentSize.width)), true)
  var height=nonNegative(resolveRoot(root.props.layout.height,contentSize.height))
  if root.toolbarCount>0:
    height=min(min(height,contentSize.height),planToolbar(root.toolbarCount,width).height)
  let rootRect=DipRect(x:0,y:0,width:width,height:height)
  let rootClip = DipRect(x: 0, y: 0, width: contentSize.width,
    height: contentSize.height)
  var boxes: seq[LayoutBox]
  arrange(ctx, root, rootRect, rootClip, boxes)
  boxes

proc layoutTree*(entities: Table[NodeHandle, MountedEntity], content: DipSize,
                 measure: MeasureProc): seq[LayoutBox] =
  layoutScrolledTree(entities, content, measure, nil)

type
  LayoutScope* = object
    ## Reusable layout context for repeated subtree calls (for example one
    ## native row per list viewport). The sibling index, the handle index and
    ## the measurement cache are built once, so laying out many rows never
    ## rebuilds or rescans the whole entity table. Callers own the scope; a
    ## changed entity table needs a new one. This is an internal reuse seam, not
    ## a second layout engine.
    ctx: LayoutContext
    byHandle: Table[NodeHandle, MountedEntity]

proc initLayoutScope*(entities: Table[NodeHandle, MountedEntity],
                      measure: MeasureProc): LayoutScope =
  if measure == nil: fail("layout scope requires a measure proc")
  result.ctx.measure = measure
  result.ctx.buildChildren(entities)
  for entity in entities.values: result.byHandle[entity.handle] = entity

proc findEntity(scope: LayoutScope, root: NodeHandle): MountedEntity =
  ## O(1) lookup in the scope's own handle index; no per-row rescan.
  if root == NoHandle: return
  scope.byHandle.getOrDefault(root)

proc measureSubtree*(scope: var LayoutScope, root: NodeHandle,
                     available: DipSize): DipSize =
  ## Preferred size of one accepted subtree inside a finite local constraint.
  ## The root does not have to be the table root and its parent is irrelevant.
  let node = scope.findEntity(root)
  if node.handle == NoHandle: fail("layout subtree root is not in the table")
  let size = DipSize(width: nonNegative(available.width),
    height: nonNegative(available.height))
  result = contentIntrinsic(scope.ctx, node, size)

proc validateRect(rect: DipRect, what: string) =
  ## Subtree geometry inputs must be finite and non-negative; finite negative
  ## offsets stay legal because scrolled-out boxes are clipped, not rejected.
  for value in [rect.x, rect.y, rect.width, rect.height]:
    if classify(value) in {fcNan, fcInf, fcNegInf}:
      fail(what & " is not finite")
  if rect.width < 0.0 or rect.height < 0.0:
    fail(what & " extent is negative")

proc layoutSubtree*(scope: var LayoutScope, root: NodeHandle, rect,
                    clip: DipRect): seq[LayoutBox] =
  ## Lay out one accepted subtree into `rect`, clipped by `clip`. The root needs
  ## no parentless identity, so a list row or a nested list can be laid out as
  ## its own finite viewport without re-rooting the accepted tree.
  validateRect(rect, "layout rect")
  validateRect(clip, "layout clip")
  let node = scope.findEntity(root)
  if node.handle == NoHandle: fail("layout subtree root is not in the table")
  var boxes: seq[LayoutBox]
  arrange(scope.ctx, node, rect, clip, boxes)
  boxes

proc layoutUniformRow*(scope: var LayoutScope, root: NodeHandle, slot,
                       viewport: DipRect): seq[LayoutBox] =
  # Constraints may enlarge the HWND, but not its fixed-height list slot.
  validateRect(viewport, "list viewport")
  scope.layoutSubtree(root, slot, intersect(slot, viewport))

proc measureSubtree*(entities: Table[NodeHandle, MountedEntity], root: NodeHandle,
                     available: DipSize, measure: MeasureProc): DipSize =
  ## Convenience wrapper: builds one scope for a single subtree measurement.
  var scope = initLayoutScope(entities, measure)
  scope.measureSubtree(root, available)

proc layoutSubtree*(entities: Table[NodeHandle, MountedEntity], root: NodeHandle,
                    rect, clip: DipRect, measure: MeasureProc): seq[LayoutBox] =
  ## Convenience wrapper: builds one scope for a single subtree layout.
  var scope = initLayoutScope(entities, measure)
  scope.layoutSubtree(root, rect, clip)

proc dipToPixel(value: float64, dpi: int): int =
  if classify(value) in {fcNan, fcInf, fcNegInf}: fail("non-finite pixel edge")
  let scaled = value * float64(dpi) / 96.0
  if scaled < float64(low(int32)) or scaled > float64(high(int32)):
    fail("pixel edge out of range")
  int(round(scaled))

proc pixelEdges*(rect: DipRect, dpi: int): tuple[left, top, right, bottom: int] =
  ## Shared-boundary rounding: the right/bottom edges round the summed extent,
  ## so adjacent boxes never accumulate a rounding gap.
  if dpi <= 0: fail("invalid dpi")
  result.left = dipToPixel(rect.x, dpi)
  result.top = dipToPixel(rect.y, dpi)
  result.right = dipToPixel(rect.x + rect.width, dpi)
  result.bottom = dipToPixel(rect.y + rect.height, dpi)