## Instrumented fixture only; public CLI pages have no test exports.
import std/[dom,importutils,strutils]
import leaf
import leaf/components
import leaf/[component_state,backend,backend_session,backends/browser_dom]

type M=tuple[value,single:State[string],flag,actions:State[int]]
var model:M
var changes,lineChanges,submits:int
var last,submitted,submitModel,external:string
var phase:CompositionPhase
var refuse=false
let Page=defineComponent[int,M]("BrowserFields",
  proc(ctx:MountContext,p:int):M =
    model=(ctx.state("a😀\r\nb"),ctx.state(""),ctx.state(0),ctx.state(0));model,
  proc(ctx:ComponentContext,p:int,s:M):UiDescription =
    let v=ctx.value(s.value);let flag=ctx.value(s.flag)
    proc change(e:core.Event) =
      inc changes;last=e.value;phase=e.composition
      if e.value=="ignore":return
      if e.value=="throw":raise newException(UiError,"business failure")
      if e.value=="invalid":discard s.flag.set(1)
      discard s.value.set(e.value)
    host(column(@[
      input(v,key=(if flag==2:"other" else:"stable"),multiline=flag in {0,3},resetToken=(if flag==3:1'u64 else:0'u64),
        placeholder=(if v=="boom":"boom" else:"多行提示"),onChange=change),
      input(ctx.value(s.single),key="single",placeholder="单行提示",onChange=(proc(e:core.Event)=
        inc lineChanges
        if e.value!="DENY":discard s.single.set(e.value)),
        onSubmit=(proc(e:core.Event)=
          inc submits;submitted=e.value;submitModel=s.single.readAccepted())),
      input("locked",disabled=true,key="locked",onChange=change),
      button("model",key="model",variant="default",onClick=proc(e:core.Event)=discard s.value.set(external)),
      button("other",key="action-other",variant="default",onClick=proc(e:core.Event)=discard s.actions.update(proc(n:int):int=n+1)),
      button("reset",key="reset",variant="default",onClick=proc(e:core.Event)=discard s.flag.set(3)),
      button("key",key="replace",variant="default",onClick=proc(e:core.Event)=discard s.flag.set(2))])))
let app=componentApplication(component(Page,0),"Browser fields")
let root=document.getElementById("other")
let m=mountDom(root,app)
m.runtime.setValidator(proc(s:Snapshot) =
  if refuse:raise newException(UiError,"validator refuses edit"))
proc rejectingEdit(b:bool) {.exportc.}=refuse=b
proc acceptedEdit():cstring {.exportc.}=cstring(model.value.readAccepted())
proc edits():int {.exportc.}=changes
proc singleEdits():int {.exportc.}=lineChanges
proc submissions():int {.exportc.}=submits
proc submittedValue():cstring {.exportc.}=cstring(submitted)
proc atSubmit():cstring {.exportc.}=cstring(submitModel)
proc configureExternal(v:cstring) {.exportc.}=external= $v
proc otherActions():int {.exportc.}=model.actions.readAccepted()
proc lastPhase():cstring {.exportc.}=cstring($phase)
proc editRevision():cstring {.exportc.}=cstring($m.runtime.acceptedRevision)
proc editGeneration():cstring {.exportc.}=cstring($m.session.mountGeneration)
proc lastChange():cstring {.exportc.}=cstring(last)
proc externalEdit(v:cstring) {.exportc.}=
  external= $v;discard m.runtime.dispatch("model",core.Event(kind:click))
proc rejectReset() {.exportc.} =
  var reason=""
  try:discard m.runtime.dispatch("reset",core.Event(kind:click))
  except UiError as e:reason=e.msg
  doAssert "reset token" in reason
proc otherKey() {.exportc.}=discard m.runtime.dispatch("replace",core.Event(kind:click))
proc editFaulted():bool {.exportc.}=m.session.faulted
proc closeEdit() {.exportc.}=m.close()
var captured:EventEnvelope
proc captureEdit() {.exportc.} =
  privateAccess(BackendSession)
  doAssert m.session.queue.len==1
  captured=m.session.queue[0]
  doAssert captured.event.kind==change and captured.source==sourceUser
proc staleEdit() {.exportc.} =
  doAssert not m.session.enqueue(captured)
  var old=captured
  old.mountGeneration=m.session.mountGeneration
  inc old.sequence
  doAssert not m.session.enqueue(old)

proc checkEditCaps() {.exportc.} =
  for mode in [strict,compatible]:
    for (n,required) in [(input("x",resetToken=1),"reset token"),(input("x\ny"),"line break"),
        (core.ui(NodeKind.input,text="locked",attributes=style({"ui_role":"input","ui_read_only":"true"})),"standard UI role"),
        (core.ui(NodeKind.button,attributes=style({"ui_role":"selectTrigger"})),"standard UI role"),
        (core.ui(NodeKind.input,attributes=style({"ui_role":"textarea","multiline":"true"})),"standard UI role")]:
      let before=root.childNodes.len
      var reason=""
      try:discard mountDom(root,componentApplication(host(n),"Unsupported"),mode)
      except UiError as e:reason=e.msg
      doAssert (required in reason) and before==root.childNodes.len
