import std/[unittest, options, math]
import leaf/graphics
import ../../examples/graphics_lab/scene

suite "graphics laboratory frozen scenes":
  test "actual command and segment counts match every frozen stress tier":
    for (count, commands, segments) in [(100,300,132),(1000,3000,1332),(10000,30000,13332)]:
      let scene = newLabScene(count=count)
      let frame = scene.frameAt(0)
      check scene.objectCount == count
      check frame.commandCount == commands
      var actualSegments = 0
      var actualObjects = 0
      for command in frame.commands:
        if command.kind == DrawKind.path: actualSegments += command.path.segmentCount
        if command.kind in {DrawKind.circle, DrawKind.rectangle, DrawKind.path}: inc actualObjects
      check actualObjects == count
      check actualSegments == segments

  test "static geometry is frozen and property motion never changes sealed paths":
    let fixed = newLabScene(count=100, load=LabLoad.staticFrame)
    check fixed.frameAt(0) == fixed.frameAt(0.75)
    let properties = newLabScene(count=100, load=LabLoad.properties)
    let first = properties.frameAt(0)
    let moved = properties.frameAt(0.25)
    check first.commandAt(0).transform != moved.commandAt(0).transform
    check first.commandAt(7).path == moved.commandAt(7).path
    check first.commandAt(1).radius == moved.commandAt(1).radius
    check first.commandAt(1).paint != moved.commandAt(1).paint

  test "dynamic geometry changes real circle rectangle and path commands":
    let scene = newLabScene(count=100, load=LabLoad.geometry)
    let first = scene.frameAt(0)
    let changed = scene.frameAt(0.25)
    check first.commandAt(1).radius != changed.commandAt(1).radius
    check first.commandAt(4).size != changed.commandAt(4).size
    check first.commandAt(7).path != changed.commandAt(7).path

  test "fixed seed is repeatable and changing seed changes the actual scene":
    let first = newLabScene(count=100, seed=123'u32).frameAt(0)
    check first == newLabScene(count=100, seed=123'u32).frameAt(0)
    check first != newLabScene(count=100, seed=124'u32).frameAt(0)

  test "invalid workload parameters and cursors fail before frame construction":
    for count in [0,10001]:
      expect LabError: discard newLabScene(count=count)
    for scale in [-1.0,0.0,Inf,NaN]:
      expect LabError: discard newLabScene(sizeScale=scale)
    for opacity in [-0.1,1.1,Inf,NaN]:
      expect LabError: discard newLabScene(opacity=opacity)
    let scene = newLabScene()
    for phase in [-0.1,1.1,Inf,NaN]:
      expect LabError: discard scene.frameAt(phase)

  test "percentage parsing and paused steps reject invalid values and clamp endpoints":
    check parseCursor(" 25 ") == 0.25
    check parseCursor("100") == 1.0
    for value in ["nan","inf","101","-1","nope",""]:
      expect LabError: discard parseCursor(value)
    check abs(steppedCursor(0)-1.0/120) < 1e-12
    check steppedCursor(1) == 1
    check steppedCursor(0,-0.05) == 0

  test "negative representable percentages cannot underflow into accepted zero":
    expect LabError: discard parseCursor("-1e-323")

  test "default property workloads keep complete primitives inside the view box":
    for count in [16,100]:
      let scene = newLabScene(count=count)
      for step in 0..120:
        for item in scene.sampledItems(float64(step)/120):
          var vertices: seq[Vec2]
          if item.kind==DrawKind.circle:
            vertices = @[item.translation-vec2(item.radius,item.radius),item.translation+vec2(item.radius,item.radius)]
          else:
            let matrix = groupTransform(translate=item.translation,rotate=item.rotation)
            if item.kind==DrawKind.rectangle:
              for x in [-0.5,0.5]:
                for y in [-0.5,0.5]:
                  vertices.add(matrix.transformPoint(vec2(x*item.size.x,y*item.size.y)))
            else:
              for segment in item.path.segments:
                if segment.kind in {PathSegmentKind.moveTo,PathSegmentKind.lineTo}:
                  vertices.add(matrix.transformPoint(segment.first))
          for vertex in vertices:
            # require prevents a viewport regression flooding the test log.
            require vertex.x >= 0 and vertex.x <= 960
            require vertex.y >= 0 and vertex.y <= 540

  test "preallocated producer sampling builds the exact shared scene without resizing":
    for count in [100,1000,10000]:
      for load in LabLoad:
        let scene = newLabScene(count=count,load=load)
        var buffer = newSeq[LabItem](count)
        let address = cast[pointer](addr buffer[0])
        for phase in [0.0,0.125,0.625]:
          scene.sampleIntoInternal(phase,buffer)
          check buffer.len == count
          check cast[pointer](addr buffer[0]) == address
          check scene.frameFromItemsInternal(buffer) == scene.frameAt(phase)

  test "producer buffers reject wrong capacity and bad cursors before mutation":
    let scene = newLabScene(count=100)
    var small = newSeq[LabItem](99)
    expect LabError: scene.sampleIntoInternal(0,small)
    expect LabError: discard scene.frameFromItemsInternal(small)
    var items = newSeq[LabItem](100)
    items[0].id = -123
    for phase in [-0.1,1.1,Inf,NaN]:
      expect LabError: scene.sampleIntoInternal(phase,items)
      check items[0].id == -123

proc referenceTriangle(radius: float64): PathData =
  let builder = newPathBuilder()
  builder.moveTo(vec2(0,-radius))
  builder.lineTo(vec2(radius,radius))
  builder.lineTo(vec2(-radius,radius))
  builder.closePath()
  builder.finishPath()

proc referenceFrame(items: openArray[LabItem]): CanvasFrame =
  let builder = newCanvasBuilder(some(vec2(LabViewWidth, LabViewHeight)), color("#101820"))
  for item in items:
    builder.beginGroup(groupTransform(translate = item.translation, rotate = item.rotation))
    let ink = paint(fill = some(item.fill))
    case item.kind
    of DrawKind.circle: builder.addCircle(vec2(0, 0), item.radius, ink)
    of DrawKind.rectangle: builder.addRect(item.size * -0.5, item.size, paint = ink)
    of DrawKind.path: builder.addPath(item.path, ink)
    else: raise newException(LabError, "unexpected workload primitive")
    builder.endGroup()
  builder.finishFrame()

suite "graphics laboratory optimized sampling contract":
  test "hoisted sampling and builder cache match element-wise reference frames":
    const Count = 300
    let staticScene = newLabScene(count = Count, load = LabLoad.staticFrame)
    var baseItems = newSeq[LabItem](Count)
    staticScene.sampleIntoInternal(0, baseItems)
    for load in [LabLoad.properties, LabLoad.geometry]:
      let scene = newLabScene(count = Count, load = load)
      for cursor in [0.0, 0.125, 0.5, 0.625, 1.0]:
        var items = newSeq[LabItem](Count)
        scene.sampleIntoInternal(cursor, items)
        check referenceFrame(items) == scene.frameAt(cursor)
        var index = 0
        for item in scene.sampledItems(cursor):
          check item == items[index]
          inc index
        check index == Count
        for i in 0..<Count:
          let base = baseItems[i]
          let item = items[i]
          check item.id == base.id and item.kind == base.kind
          case load
          of LabLoad.properties:
            let angle = cursor * 2 * PI
            check item.translation == base.translation + vec2(sin(angle)*base.radius*0.5,
              cos(angle)*base.radius*0.5)
            check item.rotation == (cursor*360).deg
            check item.fill == Color(r: 0.25+0.5*cursor, g: 0.8-0.4*cursor,
              b: 0.6, a: scene.opacity)
            check item.radius == base.radius
            check item.path == base.path
          of LabLoad.geometry:
            let factor = 0.75 + 0.25 * sin(cursor * 2 * PI)
            check item.radius == base.radius * factor
            check item.size == base.size * factor
            check item.translation == base.translation and item.rotation == base.rotation
            check item.fill == base.fill
            if item.kind == DrawKind.path:
              check item.path == referenceTriangle(base.radius * factor)
            else:
              check item.path.isNil
          else: discard

  test "geometry frames preserve old paths and really deform every primitive kind":
    let scene = newLabScene(count = 100, load = LabLoad.geometry)
    let baseScene = newLabScene(count = 100, load = LabLoad.staticFrame)
    var baseItems = newSeq[LabItem](100)
    baseScene.sampleIntoInternal(0, baseItems)
    let first = scene.frameAt(0.25)
    let firstPath = first.commandAt(7).path
    let factor = 0.75 + 0.25 * sin(0.25 * 2 * PI)
    check firstPath == referenceTriangle(baseItems[2].radius * factor)
    check first.commandAt(1).radius == baseItems[0].radius * factor
    check first.commandAt(4).size == baseItems[1].size * factor
    var oldSegments: seq[PathSegment]
    for segment in firstPath.segments: oldSegments.add(segment)
    let second = scene.frameAt(0.625)
    check first.commandAt(7).path == firstPath
    check firstPath != second.commandAt(7).path
    var newSegments: seq[PathSegment]
    for segment in first.commandAt(7).path.segments: newSegments.add(segment)
    check newSegments == oldSegments
    check first.commandCount == 300 and first.pathSegmentCount == 132
