## Run inside a private X11 session with --log-file/--dump-tree. Uses the
## public component API: redismiss the owner by clicking it, then Escape,
## then Cancel; none of these is permission to run the confirmation.
import leaf
import leaf/components
import leaf/ui as ui
type Model=tuple[opened:bool,dismissals,confirms,cancels:int]
let page=defineComponent[int,State[Model]]("Modal",proc(c:MountContext,p:int):State[Model]=c.state((false,0,0,0)),
  proc(c:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=c.value(m)
    let cancel:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(x.opened,x.dismissals,x.confirms,x.cancels+1))
    let confirm:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(false,x.dismissals,x.confirms+1,x.cancels))
    let dismiss:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(x.dismissals==0,x.dismissals+1,x.confirms,x.cancels))
    let open:Callback=proc(e:Event)=discard m.update(proc(x:Model):Model=(true,x.dismissals,x.confirms,x.cancels))
    host(column(@[ui.button("显示安全确认",open),text("requests=" & $v.dismissals & " confirms=" & $v.confirms & " cancels=" & $v.cancels),
      ui.alertDialog("安全确认",ui.alertDialogCancel("保留",cancel),v.opened,ui.alertDialogAction("执行",confirm),
        description="危险操作必须由用户明确确认",onDismiss=dismiss,width=280)])))
when isMainModule:
  quit run(componentApplication(component(page,0),"Modal fixture",600,400).withNativeTheme(galleryLight))
