## Fixture exports inspect the real runtime; public projects have no test API.
import std/[dom, importutils, options, strutils]
import leaf
import leaf/components
import leaf/[component_state, backend, backend_session, backends/browser_dom]

type Model=tuple[flag,lock:State[bool]]
var models:array[2,Model]
var changes:array[2,seq[bool]]
var policy:int
let Page=defineComponent[int,Model]("Boolean fields",
  proc(ctx:MountContext,i:int):Model =
    models[i]=(ctx.state(false),ctx.state(false))
    models[i],
  proc(ctx:ComponentContext,i:int,s:Model):UiDescription =
    let checked=ctx.value(s.flag)
    proc receive(e:core.Event) =
      doAssert e.kind==change and e.value=="" and e.checkState.isNone
      changes[i].add(e.checked)
      if policy==1:return
      if policy==2:raise newException(UiError,"handler refused")
      discard s.flag.set(e.checked)
    var fields= @[
      checkbox((if checked:"已选 <i>字面</i>" else:"选择"),checked,receive,key="flag",
        disabled=ctx.value(s.lock)),
      switch("",false,key="no-handler",disabled=ctx.value(s.lock)),
      button("model",variant="default",key="model",onClick=proc(e:core.Event)=discard s.flag.update(proc(v:bool):bool=not v)),
      button("lock",variant="default",key="lock",onClick=proc(e:core.Event)=discard s.lock.update(proc(v:bool):bool=not v))]
    if i==1 and checked:swap(fields[0],fields[1])
    host(column(fields)))
var mounts:array[2,DomMount]
for i,id in ["leaf-root","other"]:
  mounts[i]=mountDom(document.getElementById(cstring(id)),componentApplication(component(Page,i),"Checks"))
mounts[0].runtime.setValidator(proc(s:Snapshot) =
  if policy==3:raise newException(UiError,"validator refused"))
proc modelAction(i:int) {.exportc.} =
  discard mounts[i].runtime.dispatch("model",core.Event(kind:click))
proc boolFaulted(i:int):bool {.exportc.}=mounts[i].session.faulted
proc strategy(n:int) {.exportc.}=policy=n
proc accepted(i:int):bool {.exportc.}=models[i].flag.readAccepted()
proc facts(i:int):cstring {.exportc.} =
  var s=""
  for b in changes[i]:s.add(if b:'1' else:'0')
  cstring(s)
proc rev(i:int):cstring {.exportc.}=cstring($mounts[i].runtime.acceptedRevision)
proc epoch():cstring {.exportc.}=cstring($mounts[0].session.mountGeneration)
proc closeBool(i:int) {.exportc.}=mounts[i].close()
var old:EventEnvelope
proc captureBool():cstring {.exportc.} =
  privateAccess(BackendSession)
  let s=mounts[0].session
  doAssert s.queue.len==1
  old=s.queue[0]
  doAssert old.handle==s.handleFor(mounts[0].runtime.find("flag").id)
  doAssert old.session==s.sessionId and old.mountGeneration==s.mountGeneration and old.bindingGeneration!=0
  doAssert old.observedRevision==mounts[0].runtime.acceptedRevision and old.source==sourceUser
  doAssert old.event.kind==change and old.event.checkState.isNone
  cstring("checked=" & $old.event.checked & " seq=" & $old.sequence & " rev=" & $old.observedRevision)
proc staleBool() {.exportc.} =
  let s=mounts[0].session
  doAssert not s.enqueue(old)
  var previous=old
  previous.mountGeneration=s.mountGeneration
  inc previous.sequence,20
  doAssert not s.enqueue(previous)
proc checkBoolCaps() {.exportc.} =
  let hostEl=document.getElementById("parking")
  for mode in [strict,compatible]:
    for attrs in [style({"checked":"false","radio_value":"x"}),
        style({"checked":"true","button_icon":"star"}),
        style({"ui_role":"galleryToggle","checked":"true","button_icon":"star"}),
        style({"ui_role":"checkbox","check_state":"mixed"}),
        style({"ui_role":"checkbox","checked":"false"})]:
      var reason=""
      try:discard mountDom(hostEl,componentApplication(host(core.ui(NodeKind.checkbox,text="unsupported",attributes=attrs)),"Unsupported"),mode)
      except UiError as e:reason=e.msg
      doAssert ("plain boolean control" in reason or "standard UI role" in reason) and
        hostEl.childNodes.len==0, reason
