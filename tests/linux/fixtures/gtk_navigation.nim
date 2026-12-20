## X11 fixture for checked focus, scrolling and unmount. No gallery routes.
import leaf
import leaf/components
import leaf/ui as ui
import leaf/ui/gallery_navigation
type Model=tuple[value,last:string,count:int,shown:bool]
let page=defineComponent[int,State[Model]]("Navigation",proc(c:MountContext,p:int):State[Model]=c.state(("first","",0,true)),
  proc(c:ComponentContext,p:int,m:State[Model]):UiDescription =
    let v=c.value(m)
    let toggle:Callback=proc(e:Event)=discard m.update(proc(a:Model):Model=(a.value,a.last,a.count,not a.shown))
    var children= @[ui.button("显示或卸载",toggle),text("执行：" & v.last & "/" & $v.count)]
    if v.shown:
      children.add(tabs("页面",[
        TabPage(item:NavigationChoice(id:"first",label:"First"),panel:text("First content")),
        TabPage(item:NavigationChoice(id:"skip",label:"Blocked",disabled:true),panel:text("Blocked content")),
        TabPage(item:NavigationChoice(id:"last",label:"Last"),panel:text("Last content"))],v.value,
        proc(id:string)=discard m.update(proc(a:Model):Model=(id,a.last,a.count,a.shown))))
      var tools:seq[ToolAction]
      for i in 0..11:tools.add(ToolAction(id: $i,label:"Tool " & $i,disabled:i==10))
      children.add(toolbar("工具栏",tools,proc(id:string,pressed:bool)=
        discard m.update(proc(a:Model):Model=(a.value,id,a.count+1,a.shown))))
    host(column(children)))
when isMainModule:quit run(componentApplication(component(page,0),"Navigation fixture",300,360).withNativeTheme(galleryLight))
