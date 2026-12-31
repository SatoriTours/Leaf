import std/[unittest, options]
import leaf/[core, styles, backend, graphics]
import leaf/backends/win32/layout_state

proc entity(kind = NodeKind.text, fixed = false): MountedEntity =
  result = MountedEntity(kind: kind, handle: NodeHandle(2), parent: NodeHandle(1))
  result.props.control.label = some("old")
  if fixed:
    result.props.layout.width = some(Dimension(kind: dkFixed, value: 80))
    result.props.layout.height = some(Dimension(kind: dkFixed, value: 24))

suite "Win32 layout invalidation":
  test "only a delta with no native operations or child orders can skip native work":
    var batch = UpdateBatch(revision: 2)
    check not batch.revisionOnly
    batch.isDelta = true
    check batch.revisionOnly
    batch.finalOrders.add(HostChildOrder(parent: NodeHandle(1)))
    check not batch.revisionOnly
    batch.finalOrders.setLen(0)
    for kind in [opCreate, opUpdate, opMove, opRemove]:
      batch.ops = @[UpdateOp(kind: kind)]
      check not batch.revisionOnly

  test "fixed leaf content changes do not invalidate geometry":
    for kind in [NodeKind.text, NodeKind.button, NodeKind.input, NodeKind.checkbox,
        NodeKind.toggle, NodeKind.progress, NodeKind.canvasHost]:
      let old = entity(kind, true)
      var next = old
      next.props.control.label = some("a much longer 中文 label")
      next.props.control.value = some("new")
      next.props.control.checked = some(true)
      next.props.control.progress = some(42.0)
      check not layoutAffected(old, next)

  test "opaque ink and background updates repaint without invalidating intrinsic sizes":
    for kind in [NodeKind.text,NodeKind.input]:
      let before = entity(kind)
      var after = before
      after.props.decoration.color = some(Rgba(r:255,a:255))
      after.props.decoration.background = some(Rgba(b:255,a:255))
      check not layoutAffected(before,after) and not layoutAffected(after,before)
      after = before
      after.props.decoration.borderColor = some(Rgba(g:255,a:255))
      after.props.decoration.radius = some(12.0)
      after.props.decoration.borderWidth = some(2.0)
      after.props.decoration.opacity = some(0.5)
      check not layoutAffected(before,after)
      after = before
      after.props.decoration.fontSize = some(32.0)
      check layoutAffected(before,after)

  test "auto content is measured but progress and callback changes are paint only":
    let old = entity()
    var next = old
    next.props.control.label = some("longer")
    check layoutAffected(old, next)
    next = old
    next.props.accessibility.label = some("fallback")
    check layoutAffected(old, next)
    next = old
    next.props.control.hasClick = true
    check not layoutAffected(old, next)
    let progress = entity(NodeKind.progress)
    next = progress
    next.props.control.progress = some(50.0)
    check not layoutAffected(progress, next)

  test "shared pure visual changes skip layout while other edits stay conservative":
    var spinner=entity(NodeKind.tag)
    spinner.props.standardUi=some(StandardUiProps(role:UiRole.spinner,angleDegrees:some(10)))
    var spinnerNext=spinner
    spinnerNext.props.standardUi.get.angleDegrees=some(50)
    check not layoutAffected(spinner,spinnerNext)
    spinnerNext.props.control.label=some("changed")
    check layoutAffected(spinner,spinnerNext)
    var pulse=entity(NodeKind.tag)
    pulse.props.standardUi=some(StandardUiProps(role:UiRole.skeleton,opacityPermille:some(500)))
    var pulseNext=pulse
    pulseNext.props.standardUi.get.opacityPermille=some(1000)
    check not layoutAffected(pulse,pulseNext)
    pulseNext.props.layout.width=some(Dimension(kind:dkFixed,value:80))
    check layoutAffected(pulse,pulseNext)

  test "animated Gallery progress keeps angle-only updates off the layout path":
    var old=entity(NodeKind.tag)
    old.props.standardUi=some(StandardUiProps(role:UiRole.galleryIndeterminateProgress,angleDegrees:some(10)))
    var next=old
    next.props.standardUi.get.angleDegrees=some(50)
    check not layoutAffected(old,next)
    next.props.standardUi.get.role=UiRole.spinner
    check layoutAffected(old,next)

  test "trackbar value changes do not force native geometry":
    var old=entity(NodeKind.tag)
    let interval=DecimalRange(minimum:0,maximum:100,step:5)
    old.props.standardUi=some(StandardUiProps(role:UiRole.gallerySlider,slider:some((interval,65))))
    var next=old
    next.props.standardUi.get.slider.get.value=70
    check not layoutAffected(old,next)
    next.props.standardUi.get.slider.get.range.maximum=120
    check layoutAffected(old,next)

  test "Canvas frame contents are independent of fixed or automatic geometry":
    for fixed in [false, true]:
      var old = entity(NodeKind.canvasHost, fixed)
      old.canvas = some(newCanvasBuilder(background = color("#000000")).finishFrame())
      var next = old
      next.canvas = some(newCanvasBuilder(background = color("#FFFFFF")).finishFrame())
      check not layoutAffected(old, next)
      check not layoutAffected(old, old)
      next.props.layout.height = some(Dimension(kind: dkFixed, value: 96))
      check layoutAffected(old, next)

  test "layout, font role, structure and list metadata remain conservative":
    let old = entity(NodeKind.text, true)
    var next = old
    next.props.layout.width = some(Dimension(kind: dkFixed, value: 100))
    check layoutAffected(old, next)
    next = old
    next.parent = NodeHandle(3)
    check layoutAffected(old, next)
    next = old
    next.props.control.variant = some(variantPrimary)
    check layoutAffected(old, next)
    let list = entity(NodeKind.virtualList, true)
    next = list
    next.props.control.label = some("changed list")
    check layoutAffected(list, next)
