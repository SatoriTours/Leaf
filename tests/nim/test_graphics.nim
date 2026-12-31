import std/[unittest, options, math, strutils]
import leaf/graphics

suite "owned Canvas graphics":
  test "colors, vectors and group order have explicit typed semantics":
    check color("#5ED5B0").a == 1.0'f32
    check abs(color("#ffffff80").a - 128.0'f32 / 255.0'f32) < 0.0001'f32
    expect GraphicsError: discard color("red")
    expect GraphicsError: discard color("#12345z")
    check vec2(1, 2) + vec2(3, 4) == vec2(4, 6)
    let transform = groupTransform(translate = vec2(10, 20), rotate = 90.deg, scale = vec2(2, 3))
    let p = transform.transformPoint(vec2(1, 0))
    check abs(p.x - 10) < 0.000001
    check abs(p.y - 22) < 0.000001
    check transform.inverse.isSome
    check groupTransform(scale = vec2(0, 1)).inverse.isNone

  test "a frame owns typed shapes, paths and Unicode text":
    let path = newPathBuilder()
    path.moveTo(vec2(0, 0))
    path.curveTo(vec2(10, 0), vec2(10, 10), vec2(20, 10))
    path.closePath()
    let geometry = path.finishPath()
    let builder = newCanvasBuilder(viewBox = some(vec2(640, 360)), background = color("#101820"))
    builder.addRect(vec2(24, 24), vec2(592, 312), radius = 16)
    builder.beginGroup(groupTransform(translate = vec2(20, 20)), some(rectangle(0, 0, 100, 100)))
    builder.addCircle(vec2(40, 40), 20)
    builder.endGroup()
    builder.addPath(geometry, paint(fill = none(Color), stroke = some(color("#5ED5B0")), strokeWidth = 3))
    builder.addText("Leaf 中文 ✓", vec2(48, 48), 16)
    let frame = builder.finishFrame()
    check frame.commandCount == 6
    check frame.pathSegmentCount == 3
    check frame.viewBox.get == vec2(640, 360)
    check frame.ownedBytes > 0
    var kinds: seq[DrawKind]
    for command in frame.commands: kinds.add(command.kind)
    check kinds == @[DrawKind.rectangle, DrawKind.beginGroup, DrawKind.circle,
      DrawKind.endGroup, DrawKind.path, DrawKind.text]
    expect GraphicsError: builder.addCircle(vec2(0, 0), 5)
    expect GraphicsError: path.lineTo(vec2(3, 3))

  test "invalid geometry, paint, Unicode and unbalanced scopes fail before sealing":
    let builder = newCanvasBuilder()
    expect GraphicsError: builder.addCircle(vec2(NaN, 0), 1)
    expect GraphicsError: builder.addCircle(vec2(0, 0), -1)
    expect GraphicsError: builder.addRect(vec2(0, 0), vec2(-1, 20))
    expect GraphicsError: builder.addText("\xff", vec2(0, 0), 16)
    expect GraphicsError: builder.endGroup()
    let path = newPathBuilder()
    expect GraphicsError: path.lineTo(vec2(1, 2))
    path.moveTo(vec2(0, 0))
    path.lineTo(vec2(1, 2))
    expect GraphicsError: builder.addPath(path.finishPath(), paint(fill = none(Color)))
    builder.beginGroup(groupTransform())
    expect GraphicsError: discard builder.finishFrame()
    builder.endGroup()
    check builder.finishFrame().commandCount == 2

  test "finite quotas reject without truncating or poisoning the frame":
    let limits = CanvasLimits(maxCommands: 2, maxPathSegments: 2, maxBytes: MaxCanvasFrameBytes, maxDepth: 1)
    let builder = newCanvasBuilder(limits = limits)
    builder.addCircle(vec2(0, 0), 1)
    builder.addCircle(vec2(2, 2), 1)
    expect GraphicsError: builder.addCircle(vec2(4, 4), 1)
    check builder.finishFrame().commandCount == 2
    let groups = newCanvasBuilder(limits = limits)
    groups.beginGroup(groupTransform())
    expect GraphicsError: groups.beginGroup(groupTransform())
    groups.endGroup()
    check groups.finishFrame().commandCount == 2

  test "viewBox contain uses the same invertible coordinate map":
    let box = some(vec2(640, 360))
    let map = canvasTransform(box, vec2(800, 600))
    check map.transformPoint(vec2(0, 0)) == vec2(0, 75)
    check map.transformPoint(vec2(640, 360)) == vec2(800, 525)
    check map.inverse.get.transformPoint(vec2(400, 300)) == vec2(320, 180)
    expect GraphicsError: discard canvasTransform(box, vec2(0, 600))

  test "interaction metadata is owned, budgeted and capped before publishing":
    let b = newCanvasBuilder()
    for index in 0..<10_001:
      b.addCircle(vec2(index, 0), 1)
      if index < 10_000:
        b.addInteractionInternal(CanvasInteraction(commandIndex: index, key: $index,
          eventMask: 1, hitTest: true))
      else:
        expect GraphicsError:
          b.addInteractionInternal(CanvasInteraction(commandIndex: index, key: $index,
            eventMask: 1, hitTest: true))
    let frame = b.finishFrame()
    var count = 0
    for entry in frame.interactions: inc count
    check count == 10_000
    let duplicate = newCanvasBuilder()
    duplicate.addCircle(vec2(0, 0), 1)
    duplicate.addInteractionInternal(CanvasInteraction(commandIndex: 0, key: "opaque-id", eventMask: 1, hitTest: true))
    duplicate.addCircle(vec2(10, 0), 1)
    expect GraphicsError:
      duplicate.addInteractionInternal(CanvasInteraction(commandIndex: 1, key: "opaque-id", eventMask: 1, hitTest: true))


suite "Canvas ordered finite guards":
  test "signed zeros subnormals and finite double extrema remain legal neutral values":
    for value in [0.0,-0.0,1e-320,-1e-320,1e308,-1e308]:
      let b=newCanvasBuilder()
      b.addCircle(vec2(value,value),abs(value))
      b.beginGroup(Matrix3x2(xx:1,yy:1,dx:value,dy:value))
      b.endGroup()
      check b.finishFrame().commandCount==3
  test "nonfinite channels coordinates and dimensions fail before any append":
    for value in [NaN,Inf,NegInf]:
      let b=newCanvasBuilder()
      expect GraphicsError:b.addCircle(vec2(value,0),1)
      expect GraphicsError:b.addCircle(vec2(0,0),value)
      expect GraphicsError:b.beginGroup(Matrix3x2(xx:value,yy:1))
      expect GraphicsError:b.addCircle(vec2(0,0),1,paint(fill=some(Color(r:float32(value),g:0,b:0,a:1))))
      check b.finishFrame().commandCount==0

proc mixedFrame(): CanvasFrame =
  let b = newCanvasBuilder(viewBox = some(vec2(200, 120)), background = color("#101820"))
  b.setFocusableInternal(true)
  let path = newPathBuilder()
  path.moveTo(vec2(0, 0)); path.lineTo(vec2(40, 0)); path.lineTo(vec2(0, 40)); path.closePath()
  b.beginGroup(groupTransform(translate = vec2(10, 10)), some(rectangle(0, 0, 100, 80)))
  b.addPath(path.finishPath(), paint(fill = some(color("#5ED5B0"))))
  b.endGroup()
  b.addCircle(vec2(100, 60), 10, paint(fill = some(color("#5ED5B0"))))
  b.addText("Leaf 中文", vec2(20, 90), 14)
  b.addInteractionInternal(CanvasInteraction(commandIndex: 1, key: "shape",
    eventMask: 4, hitTest: true))
  b.addInteractionInternal(CanvasInteraction(commandIndex: 3, key: "dot",
    eventMask: 0, hitTest: true))
  b.addTransitionInternal(CanvasTransitionDefinition(commandIndex: 3, identity: "dot",
    properties: {CanvasProperty.radius}, durationMs: 1000))
  b.finishFrame()

suite "Canvas immutable incremental frames":

  test "sparse replacement shares validated storage and equals full rebuild":
    let base = mixedFrame()
    let circle = base.commandAt(3).withCanvasScalarInternal(CanvasProperty.radius, 18)
    let path = base.commandAt(1).withCanvasColorInternal(CanvasProperty.fill, color("#FFB86C"))
    let derived = base.replaceCanvasCommandsSparseInternal(@[
      CanvasCommandChange(index: 3, command: circle),
      CanvasCommandChange(index: 1, command: path)])
    check base.commandAt(3).radius == 10
    check derived.commandAt(3).radius == 18
    check base.commandAt(1).paint.fill.get == color("#5ED5B0")
    check derived.commandAt(1).paint.fill.get == color("#FFB86C")
    check derived.commandCount == base.commandCount
    check derived.pathSegmentCount == base.pathSegmentCount
    check derived.ownedBytes == base.ownedBytes
    check derived.viewBox == base.viewBox
    check derived.background == base.background
    check derived.focusable
    var interactions: seq[CanvasInteraction]
    for entry in derived.interactions: interactions.add(entry)
    check interactions.len == 2 and interactions[0].key == "shape"
    var transitions = 0
    for definition in derived.transitionDefinitionsInternal:
      inc transitions
      check definition.identity == "dot"
    check transitions == 1
    var iteration: seq[CanvasCommand]
    for command in derived.commands: iteration.add(command)
    check iteration.len == derived.commandCount
    for index in 0..<derived.commandCount:
      check iteration[index] == derived.commandAt(index)
    var rebuilt: seq[CanvasCommand]
    for command in base.commands: rebuilt.add(command)
    rebuilt[1] = path
    rebuilt[3] = circle
    let full = base.replaceCanvasCommandsInternal(rebuilt)
    check derived == full
    check derived != base
    check framePreparationChangesInternal(base, derived).get == @[1, 3]
    let later = derived.replaceCanvasCommandsSparseInternal(@[
      CanvasCommandChange(index: 3, command:
        derived.commandAt(3).withCanvasScalarInternal(CanvasProperty.radius, 24))])
    check derived.commandAt(3).radius == 18
    check later.commandAt(3).radius == 24
    check framePreparationChangesInternal(derived, later).get == @[3]

  test "sparse replacement validates changed commands without poisoning prior frames":
    let base = mixedFrame()
    let before = base.commandAt(3)
    expect GraphicsError:
      discard base.replaceCanvasCommandsSparseInternal(@[
        CanvasCommandChange(index: 3, command: base.commandAt(4))])
    expect GraphicsError:
      discard base.replaceCanvasCommandsSparseInternal(@[
        CanvasCommandChange(index: 99, command: before)])
    expect GraphicsError:
      discard base.replaceCanvasCommandsSparseInternal(@[
        CanvasCommandChange(index: 3, command:
          before.withCanvasScalarInternal(CanvasProperty.radius, -1))])
    check base.commandAt(3) == before
    check base.replaceCanvasCommandsSparseInternal(@[]).commandAt(3) == before

  test "native preparation diff rejects unrelated roots and changed resources":
    let base = mixedFrame()
    let text = base.commandAt(4).withCanvasVectorInternal(CanvasProperty.position, vec2(30, 80))
    let movedText = base.replaceCanvasCommandsSparseInternal(@[
      CanvasCommandChange(index: 4, command: text)])
    check framePreparationChangesInternal(base, movedText).get == @[4]
    let group = base.commandAt(0).withCanvasTransformInternal(vec2(20, 20), 0.deg, vec2(1, 1))
    let movedGroup = base.replaceCanvasCommandsSparseInternal(@[
      CanvasCommandChange(index: 0, command: group)])
    check framePreparationChangesInternal(base, movedGroup).get == @[0]
    var rebuilt: seq[CanvasCommand]
    for command in base.commands: rebuilt.add(command)
    let separateRoot = base.replaceCanvasCommandsInternal(rebuilt)
    check framePreparationChangesInternal(base, separateRoot).isNone

proc denseBase(): CanvasFrame =
  let builder = newCanvasBuilder(viewBox = some(vec2(200, 120)), background = color("#101820"))
  for index in 0..<100:
    builder.addCircle(vec2(float64(index mod 10)*10, float64(index div 10)*10), 1)
  builder.addInteractionInternal(CanvasInteraction(commandIndex: 0, key: "first",
    eventMask: 4, hitTest: true))
  builder.addTransitionInternal(CanvasTransitionDefinition(commandIndex: 1, identity: "t",
    properties: {CanvasProperty.radius}, durationMs: 1000))
  builder.finishFrame()

suite "Canvas sparse override boundary":
  test "dense overrides fall back to a full sealed frame with the same metadata":
    let base = denseBase()
    proc change(index: int, radius: float64): CanvasCommandChange =
      CanvasCommandChange(index: index, command:
        base.commandAt(index).withCanvasScalarInternal(CanvasProperty.radius, radius))
    var sparseChanges: seq[CanvasCommandChange]
    for index in 0..<25: sparseChanges.add(change(index, 2))
    let sparse = base.replaceCanvasCommandsSparseInternal(sparseChanges)
    check sparse.commandAt(24).radius == 2 and base.commandAt(24).radius == 1
    check framePreparationChangesInternal(base, sparse).get.len == 25
    check sparse.ownedBytes == base.ownedBytes
    check sparse.frameBudgetBytesInternal > sparse.ownedBytes
    var sparseSeq: seq[CanvasCommand]
    for command in base.commands: sparseSeq.add(command)
    for index in 0..<25: sparseSeq[index] = change(index, 2).command
    check sparse == base.replaceCanvasCommandsInternal(sparseSeq)
    var denseChanges: seq[CanvasCommandChange]
    for index in 0..<26: denseChanges.add(change(index, 2))
    let dense = base.replaceCanvasCommandsSparseInternal(denseChanges)
    check dense.commandAt(25).radius == 2 and base.commandAt(25).radius == 1
    check framePreparationChangesInternal(base, dense).isNone
    check dense.frameBudgetBytesInternal == dense.ownedBytes
    var denseSeq: seq[CanvasCommand]
    for command in base.commands: denseSeq.add(command)
    for index in 0..<26: denseSeq[index] = change(index, 2).command
    check dense == base.replaceCanvasCommandsInternal(denseSeq)
    var interactions = 0
    for entry in dense.interactions:
      check entry.key == "first"
      inc interactions
    check interactions == 1
    var transitions = 0
    for definition in dense.transitionDefinitionsInternal:
      check definition.identity == "t"
      inc transitions
    check transitions == 1

suite "Canvas retained sparse budget boundaries":
  test "near-limit base plus metadata stays accounted when a large text shrinks":
    const BigLen = 1_000_000
    let bigText = repeat('a', BigLen)
    let builder = newCanvasBuilder(viewBox = some(vec2(100, 100)))
    for i in 0..<15: builder.addText(bigText, vec2(0, float64(i)), 10)
    for i in 0..<15:
      builder.addInteractionInternal(CanvasInteraction(commandIndex: i, key: "i" & $i,
        eventMask: 0, hitTest: true))
    builder.addTransitionInternal(CanvasTransitionDefinition(commandIndex: 0, identity: "t",
      properties: {CanvasProperty.fill}, durationMs: 100))
    let base = builder.finishFrame()
    check base.ownedBytes > 15_000_000 and base.ownedBytes <= MaxCanvasFrameBytes
    let tinyBuilder = newCanvasBuilder()
    tinyBuilder.addText("x", vec2(0, 0), 10)
    let tiny = tinyBuilder.finishFrame()
    let derived = base.replaceCanvasCommandsSparseInternal([
      CanvasCommandChange(index: 0, command: tiny.commandAt(0))])
    check derived.ownedBytes < base.ownedBytes
    check derived.frameBudgetBytesInternal >= base.ownedBytes
    check derived.frameBudgetBytesInternal > derived.ownedBytes
    check base.commandAt(0).text.len == BigLen
    check derived.commandAt(0).text == "x"
    check derived.viewBox == base.viewBox and derived.background == base.background
    check not derived.focusable
    var interactions = 0
    for entry in derived.interactions:
      check entry.key == "i" & $interactions
      inc interactions
    check interactions == 15
    var transitions = 0
    for definition in derived.transitionDefinitionsInternal:
      check definition.identity == "t"
      inc transitions
    check transitions == 1

  test "increase then decrease checks final logical quota and dense fallback":
    const MaxLen = 1_048_576
    let bigText = repeat('a', MaxLen)
    let builder = newCanvasBuilder()
    builder.addText("x", vec2(0, 0), 10)
    for i in 1..<16: builder.addText(bigText, vec2(0, float64(i)), 10)
    let base = builder.finishFrame()
    check base.ownedBytes <= MaxCanvasFrameBytes
    let bigReplacement = repeat('b', MaxLen)
    let mediumReplacement = repeat('c', 1_000_000)
    let replBuilder = newCanvasBuilder()
    replBuilder.addText(bigReplacement, vec2(0, 0), 10)
    replBuilder.addText(mediumReplacement, vec2(0, 1), 10)
    let repl = replBuilder.finishFrame()
    let fontLen = repl.commandAt(0).font.len
    let commandBytes = sizeof(CanvasCommand)
    let tinyBytes = commandBytes + 1 + fontLen
    let bigBytes = commandBytes + MaxLen + fontLen
    let mediumBytes = commandBytes + 1_000_000 + fontLen
    check base.ownedBytes + (bigBytes - tinyBytes) > MaxCanvasFrameBytes
    let expected = base.ownedBytes + (bigBytes - tinyBytes) + (mediumBytes - bigBytes)
    check expected <= MaxCanvasFrameBytes
    let result = base.replaceCanvasCommandsSparseInternal([
      CanvasCommandChange(index: 0, command: repl.commandAt(0)),
      CanvasCommandChange(index: 1, command: repl.commandAt(1))])
    check result.ownedBytes == expected
    check result.frameBudgetBytesInternal == result.ownedBytes
    check framePreparationChangesInternal(base, result).isNone
    check base.commandAt(0).text == "x"
    check base.commandAt(1).text.len == MaxLen
    check result.commandAt(0).text.len == MaxLen
    check result.commandAt(1).text == mediumReplacement

  test "rotating sparse overrides from one root and returning to base stays equal":
    let builder = newCanvasBuilder(some(vec2(200, 120)))
    for i in 0..<8:
      builder.addCircle(vec2(20 + float64(i) * 20, 60), 10)
    let base = builder.finishFrame()
    var budgets: seq[int]
    var previous = base
    for i in 0..<8:
      let frame = base.replaceCanvasCommandsSparseInternal([
        CanvasCommandChange(index: i, command:
          base.commandAt(i).withCanvasScalarInternal(CanvasProperty.radius, 16))])
      check frame.commandAt(i).radius == 16
      check base.commandAt(i).radius == 10
      check framePreparationChangesInternal(previous, frame).get.len > 0
      budgets.add(frame.frameBudgetBytesInternal)
      previous = frame
    for budget in budgets: check budget == budgets[0]
    let reverted = previous.replaceCanvasCommandsSparseInternal([
      CanvasCommandChange(index: 7, command: base.commandAt(7))])
    check reverted == base
    check framePreparationChangesInternal(previous, reverted).get == @[7]

suite "Canvas builder command reservation bounds":
  test "reservation validates nil sealed negative and instance quotas":
    let missing: CanvasBuilder = nil
    expect GraphicsError: missing.reserveCanvasCommandsInternal(1)
    let invalid = newCanvasBuilder()
    expect GraphicsError: invalid.reserveCanvasCommandsInternal(-1)
    expect GraphicsError: invalid.reserveCanvasCommandsInternal(MaxCanvasCommands + 1)
    invalid.reserveCanvasCommandsInternal(0)
    let sealed = newCanvasBuilder()
    sealed.addCircle(vec2(0, 0), 1)
    check sealed.finishFrame().commandCount == 1
    expect GraphicsError: sealed.reserveCanvasCommandsInternal(1)
    let smallCommands = newCanvasBuilder(limits = CanvasLimits(maxCommands: 2,
      maxPathSegments: 10, maxBytes: MaxCanvasFrameBytes, maxDepth: 2))
    expect GraphicsError: smallCommands.reserveCanvasCommandsInternal(3)
    smallCommands.reserveCanvasCommandsInternal(2)
    smallCommands.addCircle(vec2(0, 0), 1)
    smallCommands.addCircle(vec2(1, 0), 1)
    check smallCommands.finishFrame().commandCount == 2
    let byteLimit = sizeof(CanvasCommand) * 3
    let smallBytes = newCanvasBuilder(limits = CanvasLimits(maxCommands: 100,
      maxPathSegments: 10, maxBytes: byteLimit, maxDepth: 2))
    expect GraphicsError: smallBytes.reserveCanvasCommandsInternal(4)
    smallBytes.reserveCanvasCommandsInternal(3)
    for i in 0..<3: smallBytes.addCircle(vec2(i, 0), 1)
    check smallBytes.finishFrame().commandCount == 3

  test "reservation leaves non-empty builder commands intact":
    let builder = newCanvasBuilder()
    builder.addCircle(vec2(1, 2), 3)
    builder.addCircle(vec2(4, 5), 6)
    builder.reserveCanvasCommandsInternal(4)
    check builder.commandCount == 2
    builder.reserveCanvasCommandsInternal(0)
    let frame = builder.finishFrame()
    check frame.commandCount == 2
    check frame.commandAt(0).radius == 3 and frame.commandAt(1).radius == 6
