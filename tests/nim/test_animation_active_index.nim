import std/unittest
import leaf
import leaf/components
import leaf/[animation, animation_state]
when defined(leafProtocolProbes):
  import leaf/managed_runtime

var childAnim: Animation[float64]
let ReconcileChild = defineComponent[int, int]("ReconcileChild",
  proc(ctx: MountContext, p: int): int =
    childAnim = newAnimationInternal(ctx,
      tween(0.0, 100.0, duration=100.ms, autoplay=false))
    p,
  proc(ctx: ComponentContext, p, m: int): UiDescription =
    host(text("child", key="child-text")))
let ReconcileParent = defineComponent[int, State[int]]("ReconcileParent",
  proc(ctx: MountContext, p: int): State[int] =
    ctx.state(0),
  proc(ctx: ComponentContext, p: int, s: State[int]): UiDescription =
    let n = ctx.value(s)
    hostShell(column(@[]), @[
      host(text($n, key = "parent-n")),
      host(button("both-play", key = "both-play", onClick = proc(e: Event) =
        discard s.update(proc(v: int): int = v + 1)
        childAnim.play())),
      host(button("both-pause", key = "both-pause", onClick = proc(e: Event) =
        discard s.update(proc(v: int): int = v + 1)
        childAnim.pause())),
      host(button("both-restart", key = "both-restart", onClick = proc(e: Event) =
        discard s.update(proc(v: int): int = v + 1)
        childAnim.restart())),
      component(ReconcileChild, 0, key = "child")]))

component StaticLeaf:
  view:
    text "static":
      key: "static"

component MovingLeaf:
  state:
    ticks = 0
  animation:
    x = tween(0.0, 100.0, duration=100.ms, autoplay=true,
      onFinish=proc() = ticks += 1)
  view:
    column:
      text x:
        key: "x"
      text ticks:
        key: "ticks"

component StoppedLeaf:
  animation:
    x = tween(0.0, 100.0, duration=1000.ms, autoplay=false)
  view:
    text "stopped":
      key: "stopped"

component LongMovingLeaf:
  animation:
    x = tween(0.0, 100.0, duration=10000.ms, autoplay=true)
  view:
    text x:
      key: "long-x"

component ActiveControlsLeaf:
  state:
    finishes = 0
  animation:
    x = tween(0.0, 100.0, duration=100.ms, autoplay=true,
      onFinish=proc() = finishes += 1)
  view:
    column:
      text finishes:
        key: "finishes"
      button "pause":
        key: "pause"
        onClick: x.pause()
      button "play":
        key: "play"
        onClick: x.play()
      button "restart":
        key: "restart"
        onClick: x.restart()

proc stoppedRuntime(count: int, moving = false): Runtime =
  var children: seq[UiDescription]
  if moving: children.add(component(LongMovingLeaf, (), key = "moving"))
  for i in 0..<count:
    children.add(component(StoppedLeaf, (), key = "stopped-" & $i))
  newRuntime(componentApplication(hostShell(column(@[]), children), "stopped-index"))

proc mixedRuntime(count: int): Runtime =
  var children = @[component(MovingLeaf, (), key = "moving")]
  for i in 0..<count:
    children.add(component(StaticLeaf, (), key = "static-" & $i))
  let root = hostShell(column(@[]), children)
  newRuntime(componentApplication(root, "active-index"))

suite "managed active animation index":
  test "many static siblings do not change the sampled animation count":
    let rt = mixedRuntime(1200)
    defer: rt.closeRuntime()
    check rt.animationPumpPending
    check rt.pumpAnimations(0).sampledAnimations == 1
    check rt.pumpAnimations(25).sampledAnimations == 1
    check rt.find("x").node.text == "25.0"
    discard rt.pumpAnimations(100)
    check rt.find("x").node.text == "100.0"
    # Finish is delivered in a later ordinary turn, then the registry is idle.
    check rt.animationPumpPending
    check rt.pumpAnimations(101).deliveredFinishes == 1
    check rt.find("ticks").node.text == "1"
    check not rt.animationPumpPending
    check rt.pumpAnimations(200).sampledAnimations == 0

  test "pause resume finish and failed frames keep membership consistent":
    let rt = mixedRuntime(64)
    defer: rt.closeRuntime()
    discard rt.pumpAnimations(0)
    discard rt.pumpAnimations(20)
    var reject = false
    rt.setValidator(proc(snapshot: Snapshot) =
      if reject: raise newException(UiError, "reject frame"))
    reject = true
    expect UiError: discard rt.pumpAnimations(50)
    check rt.animationPumpPending
    check rt.find("x").node.text == "20.0"
    reject = false
    discard rt.pumpAnimations(60)
    check rt.find("x").node.text == "60.0"

  test "pause play rollback finish and restart update the playing index without a view dependency":
    let rt = newRuntime(componentApplication(component(ActiveControlsLeaf, ()), "controls"))
    defer: rt.closeRuntime()
    check rt.animationPumpPending
    check rt.pumpAnimations(0).sampledAnimations == 1
    check rt.pumpAnimations(25).sampledAnimations == 1
    check rt.dispatch("pause", Event(kind: click))
    check not rt.animationPumpPending
    check rt.pumpAnimations(60).sampledAnimations == 0
    check rt.dispatch("play", Event(kind: click))
    check rt.animationPumpPending
    check rt.pumpAnimations(70).sampledAnimations == 1
    var reject = false
    rt.setValidator(proc(snapshot: Snapshot) =
      if reject: raise newException(UiError, "reject control"))
    reject = true
    expect UiError: discard rt.dispatch("pause", Event(kind: click))
    check rt.animationPumpPending
    reject = false
    check rt.pumpAnimations(80).sampledAnimations == 1
    discard rt.pumpAnimations(500)
    check rt.animationPumpPending # finish token waits for the next ordinary turn
    check rt.pumpAnimations(501).deliveredFinishes == 1
    check rt.find("finishes").node.text == "1"
    check not rt.animationPumpPending
    check rt.pumpAnimations(600).sampledAnimations == 0
    check rt.dispatch("restart", Event(kind: click))
    check rt.pumpAnimations(610).sampledAnimations == 1

  test "parent and child same transaction update playback index across rollback finish restart":
    let rt = newRuntime(componentApplication(component(ReconcileParent, 0), "parent-child"))
    defer: rt.closeRuntime()
    check not rt.animationPumpPending
    check rt.dispatch("both-play", Event(kind: click))
    check rt.animationPumpPending
    check rt.pumpAnimations(0).sampledAnimations == 1
    check rt.pumpAnimations(25).sampledAnimations == 1
    check rt.dispatch("both-pause", Event(kind: click))
    check not rt.animationPumpPending
    check rt.pumpAnimations(60).sampledAnimations == 0
    var reject = false
    rt.setValidator(proc(snapshot: Snapshot) =
      if reject: raise newException(UiError, "reject parent-child"))
    reject = true
    expect UiError: discard rt.dispatch("both-play", Event(kind: click))
    check not rt.animationPumpPending
    check rt.pumpAnimations(70).sampledAnimations == 0
    reject = false
    check rt.dispatch("both-play", Event(kind: click))
    check rt.animationPumpPending
    check rt.pumpAnimations(80).sampledAnimations == 1
    discard rt.pumpAnimations(500)
    check not rt.animationPumpPending
    check rt.pumpAnimations(501).sampledAnimations == 0
    check rt.dispatch("both-restart", Event(kind: click))
    check rt.animationPumpPending
    check rt.pumpAnimations(510).sampledAnimations == 1

  test "parent commit pause removes an already playing child from sampled entries":
    let rt = newRuntime(componentApplication(component(ReconcileParent, 0), "stale-pause"))
    defer: rt.closeRuntime()
    rt.batch(proc() = childAnim.play())
    check rt.animationPumpPending
    check rt.pumpAnimations(0).sampledAnimations == 1
    check rt.dispatch("both-pause", Event(kind: click))
    check not rt.animationPumpPending
    check rt.pumpAnimations(10).sampledAnimations == 0

  test "forceRoot same transaction updates playback index and rollback":
    let rt = newRuntime(componentApplication(component(ReconcileParent, 0), "force-parent-child"))
    defer: rt.closeRuntime()
    rt.invalidateRoot()
    rt.batch(proc() = childAnim.play())
    check rt.animationPumpPending
    check rt.pumpAnimations(0).sampledAnimations == 1
    rt.invalidateRoot()
    rt.batch(proc() = childAnim.pause())
    check not rt.animationPumpPending
    check rt.pumpAnimations(10).sampledAnimations == 0
    var reject = false
    rt.setValidator(proc(snapshot: Snapshot) =
      if reject: raise newException(UiError, "reject force root"))
    reject = true
    rt.invalidateRoot()
    expect UiError: rt.batch(proc() = childAnim.play())
    check not rt.animationPumpPending
    check rt.pumpAnimations(20).sampledAnimations == 0
    reject = false
    rt.invalidateRoot()
    rt.batch(proc() = childAnim.play())
    check rt.animationPumpPending
    check rt.pumpAnimations(30).sampledAnimations == 1

  test "many stopped owners stay out of pending and sample work":
    let idle = stoppedRuntime(400)
    defer: idle.closeRuntime()
    check not idle.animationPumpPending
    when defined(leafProtocolProbes):
      animationPendingEntryChecks = 0
    for i in 0..<50:
      check not idle.animationPumpPending
    when defined(leafProtocolProbes):
      check animationPendingEntryChecks == 0
    let rt = stoppedRuntime(400, moving = true)
    defer: rt.closeRuntime()
    when defined(leafProtocolProbes):
      animationPendingEntryChecks = 0
      animationPrepareOwnerChecks = 0
      animationStepEntryChecks = 0
    for i in 0..<50:
      check rt.animationPumpPending
    when defined(leafProtocolProbes):
      check animationPendingEntryChecks == 50
    check rt.pumpAnimations(0).sampledAnimations == 1
    check rt.pumpAnimations(10).sampledAnimations == 1
    when defined(leafProtocolProbes):
      check animationStepEntryChecks == 2
      let before = animationPrepareOwnerChecks
      discard rt.pumpAnimations(20)
      check animationPrepareOwnerChecks - before <= 4
