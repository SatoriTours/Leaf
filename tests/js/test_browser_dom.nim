## Browser-side probes import the *actual* entry. The normal entry exports no JS
## debugging functions. Browser input (including the fault tests) comes via CDP.
from ../../examples/browser_counter/main import counterMount
from ../../examples/counter import counterApp
import std/[dom, strutils, importutils]
import leaf
import leaf/components
import leaf/[backend, backend_session, backends/browser_dom]

let m = counterMount
proc revision(): cstring {.exportc.} = cstring($m.runtime.acceptedRevision)
proc generation(): cstring {.exportc.} = cstring($m.session.mountGeneration)
proc queued(): int {.exportc.} = m.session.queuedEvents
proc addHandle(): cstring {.exportc.} = cstring($m.session.handleFor(m.runtime.find("add").id))
proc closeCounter() {.exportc.} = m.close()
# Look at the actual recorded fact while the harness holds its microtask.
# This is test-only visibility, not a second producer or drain implementation.
var captured: EventEnvelope
proc captureClick(): cstring {.exportc.} =
  privateAccess(BackendSession)
  doAssert m.session.queue.len == 1
  captured = m.session.queue[0]
  doAssert captured.handle == m.session.handleFor(m.runtime.find("add").id)
  doAssert captured.session == m.session.sessionId and captured.event.kind == click
  doAssert captured.source == sourceUser and captured.bindingGeneration != 0
  doAssert captured.observedRevision == m.runtime.acceptedRevision
  cstring("session=" & $captured.session & " mount=" & $captured.mountGeneration &
    " binding=" & $captured.bindingGeneration & " handle=" & $captured.handle &
    " seq=" & $captured.sequence & " observedRevision=" & $captured.observedRevision)
proc staleRejected() {.exportc.} =
  doAssert m.session.mountGeneration != captured.mountGeneration
  doAssert not m.session.enqueue(captured)
  var oldBinding = captured
  oldBinding.mountGeneration = m.session.mountGeneration
  doAssert not m.session.enqueue(oldBinding)
  doAssert m.session.queuedEvents == 0

var refuse: bool
var refusals: int
m.runtime.setValidator(proc(s:Snapshot) =
  if refuse:
    inc refusals
    raise newException(UiError,"reject DOM counter candidate"))
proc rejecting(b:bool) {.exportc.} = refuse = b
proc rejected():int {.exportc.} = refusals

proc checkStrict() {.exportc.} =
  let root = document.getElementById("leaf-root")
  let before = root.childNodes.len
  var denied = false
  try: discard mountDom(root,counterApp(),strict)
  except UiError as e: denied = "variant" in e.msg
  doAssert denied and root.childNodes.len == before
  let issues = m.session.capabilityIssues
  doAssert issues.len == 2
  for issue in issues: doAssert issue.property == "variant"
  for mode in [strict,compatible]:
    for kind in [column,spinner]:
      var reason = ""
      let bad = host(ui(kind,text="not an ordinary untitled group"))
      try: discard mountDom(root,componentApplication(bad,"Unsupported"),mode)
      except UiError as e: reason = e.msg
      doAssert (if kind == column: "titled containers" in reason else: "control spinner" in reason)
      doAssert root.childNodes.len == before

const literal = "<em>not markup & not a child</em>"
let Fixture = defineComponent[int,State[int]]("DOM order and capability rejection",
  proc(ctx:MountContext,p:int):State[int] = ctx.state(0),
  proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription =
    let value = ctx.value(s)
    let advance = button("reorder",key="toggle",variant="default",
      onClick=proc(e:core.Event) = discard s.set(if value == 0: 1 else: 0))
    let invalid = button("invalid",key="reject",variant="default",
      onClick=proc(e:core.Event) = discard s.set(2))
    let a = text(literal,key="a")
    let b = text("new",key="b")
    let c = text("old",key="c")
    case value
    of 0: host(column(@[advance,a,c,invalid]))
    of 1: host(column(@[a,b,advance,invalid]))
    else:
      # A non-button click is valid core syntax, unsupported by this backend.
      host(column(@[ui(NodeKind.text,key="a",text="should not appear",
        onClick=proc(e:core.Event)=discard)])))
var fixture: DomMount
proc openFixture() {.exportc.} =
  fixture = mountDom(document.getElementById("other"),componentApplication(component(Fixture,0),"Fixture"))
proc fixtureRevision(): cstring {.exportc.} = cstring($fixture.runtime.acceptedRevision)
proc closeFixture() {.exportc.} = fixture.close()
