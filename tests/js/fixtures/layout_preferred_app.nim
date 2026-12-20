import leaf
import leaf/components
import leaf/app_resources
const phrase="wrap here at this word and then another word"
proc scene*(short:bool,change:Callback=nil):core.Node =
  let words=if short:"hi" else:phrase
  column(@[row(@[text(words),text(words)]),button("change",key="change",variant="default",onClick=change)],
    styles=style({"width":"full","height":"160","max_width":"100"}))
type M=State[bool]
let page=defineComponent[int,M]("PreferredWidth",
  proc(ctx:MountContext,p:int):M=ctx.state(false),
  proc(ctx:ComponentContext,p:int,s:M):UiDescription =
    host(scene(ctx.value(s),proc(e:core.Event)=discard s.set(true))))
proc projectDemoApp*(resources:HostResources=nil):Application =
  componentApplication(component(page,0),"Preferred width",100,160)
