## A JS UI thread can deliver accepted lifecycle hooks, not background work.
when not defined(js): {.error: "compile with nim js".}
import leaf
import leaf/components
var hooks: seq[LifecyclePhase]
let Owner = defineComponent[int,State[int]]("BrowserLifecycleOwner",
  proc(ctx:MountContext, p:int):State[int] =
    let value = ctx.state(0)
    ctx.onMount(proc(e:LifecycleContext) =
      doAssert e.acceptedRevision == 1
      hooks.add(e.phase)
      discard value.set(7))
    ctx.onDispose(proc(e:LifecycleContext) = hooks.add(e.phase))
    value,
  proc(ctx:ComponentContext, p:int, value:State[int]):UiDescription =
    host(text($ctx.value(value),key="value")))
let rt = newRuntime(componentApplication(component(Owner,0),"Lifecycle"))
doAssert hooks.len == 0 and rt.taskPumpPending
var refused = false
try: rt.configureTaskPumpInternal(false)
except UiError as e: refused = e.msg == "host does not support task pumping"
doAssert refused and hooks.len == 0 and rt.acceptedRevision == 1
let report = rt.pumpTasks()
doAssert report.callbacks == 1 and report.delivered == 0 and report.failed == 0
doAssert not report.pending and hooks == @[LifecyclePhase.mount]
doAssert rt.find("value").node.text == "7" and rt.acceptedRevision == 2
doAssert rt.pumpTasks().callbacks == 0
rt.closeRuntime()
doAssert hooks == @[LifecyclePhase.mount,LifecyclePhase.dispose]

# No evaluation of work or its arguments, no partial task intent.
static: doAssert not compiles(startTask(default(TaskScope),"key","",nil,nil))


var pastDeclaration = false
let NeedsWorker = defineComponent[int,int]("NeedsWorker",
  proc(ctx:MountContext,p:int):int =
    ctx.onMount(proc(e:LifecycleContext) = hooks.add(e.phase))
    discard ctx.taskScope()
    pastDeclaration = true
    0,
  proc(ctx:ComponentContext,p,model:int):UiDescription = host(text("not accepted")))
var unavailable = false
try: discard newRuntime(componentApplication(component(NeedsWorker,0),"Unsupported"))
except UiError as e: unavailable = e.msg == "Leaf background tasks require a native worker; unavailable on JS"
doAssert unavailable and not pastDeclaration and hooks == @[LifecyclePhase.mount,LifecyclePhase.dispose]
echo "PASS UI pump: accepted mount, State commit, zero work deliveries, dispose; explicit worker scope refused before init continued or hooks ran"
