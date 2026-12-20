## Windows native gallery. Use the Leaf CLI toolchain for v6 and PMv2.
import leaf
import leaf/[gallery_message_protocol,gallery_question_protocol,native_theme]
import ./[model, view, catalog]
import leaf/ui as standard
import leaf/ui/gallery

type GalleryProps = tuple[model:GalleryModel,mobile:bool,phoneP2:bool,phoneActions:bool,phoneDisclosure:bool,phoneP5Navigation:bool,phoneP5Layouts:bool,phoneP6Data:bool,phoneP7:bool,phoneP8Documents:bool,phoneP8Visuals:bool,phoneP8Workspace:bool,phoneNamedInputs:bool,phoneRangeColor:bool,phoneCalendar:bool,phoneSelect:bool]
type GalleryMount=ref object
  state:State[GalleryModel]
  questions:QuestionnaireGate
  history:MessageHistoryGate
  router:ComponentRouter
  current:GalleryModel

proc actions(m:GalleryMount):GalleryAction =
  result=proc(edit:proc(v:var GalleryModel,e:Event)):Callback =
    result=proc(e:Event)=
      discard m.state.update(proc(old:GalleryModel):GalleryModel =
        result=old
        edit(result,e))

const perPage=5
proc categoryRoute(category:string,page:int):string = category & "-" & $page

proc phoneRouter(ctx:MountContext,m:GalleryMount,p2,actions,disclosure,p5Navigation,p5Layouts,p6Data,p7,p8Documents,p8Visuals,p8Workspace,namedInputs,rangeColor,calendars,selects:bool):ComponentRouter =
  var routes:seq[Route]
  var pages:seq[ComponentPageDefinition]
  proc add(id:string,build:proc():UiDescription) =
    routes.add(Route(name:id,path:"/" & id,page:id,view:"main"))
    pages.add(ComponentPageDefinition(name:id,views: @["main"],retention:PageRetention.disposeOnLeave,
      build:proc(view:string):UiDescription=build()))
  proc push(id:string):Callback = result=proc(e:Event)=discard m.router.push(id)
  proc replace(id:string):Callback = result=proc(e:Event)=discard m.router.replace(id)
  let back=proc(e:Event)=discard m.router.pop()
  proc screen(title:string,kids:seq[Node]):UiDescription =
    host(core.ui(NodeKind.column,children= @[standard.cardTitle(title)] & kids,
      styles=style({"width":"full","padding":"12","gap":"8"})))
  add("quick",proc():UiDescription=
    galleryDescription(m.current,m.actions,m.questions,m.history,true,
      (if p2:back else:replace("catalog"))))
  add("catalog",proc():UiDescription=
    var kids:seq[Node]
    for c in categories:
      kids.add(gallery.button(c,push(categoryRoute(c,0)),key="nav-" & c))
    kids.add(gallery.button("P1 快速浏览",proc(e:Event)=
      discard m.state.update(proc(old:GalleryModel):GalleryModel=old.selectDemo("button"))
      if p2:discard m.router.push("quick")
      else:discard m.router.replace("quick"),key="quick"))
    screen("组件目录",kids))
  proc openDemo(id,c:string):Callback =
    result=proc(e:Event)=
      discard m.state.update(proc(old:GalleryModel):GalleryModel=
        result=old.selectDemo(id)
        result.category=c
        if id=="date-picker":result.dateOpen=false
        if id=="select":result.workspaceOpen=false
        if id=="combobox":result.searchOpen=false;result.showAllCities=false
        if id=="carousel":result.carouselPlaying=false
        if id=="message-scroller":
          # The previous native viewport was disposed on leaving this route.
          result.unread=0
          if result.history.state==MessageHistoryState.loading:
            result.history.state=MessageHistoryState.ready)
      discard m.router.push("sample")
  proc categoryPage(c:string,page:int):proc():UiDescription =
    result=proc():UiDescription=
      let entries=itemsIn(c)
      var kids= @[gallery.button("返回目录",back,key="directory-back")]
      for i in page*perPage..<min((page+1)*perPage,entries.len):
        let entry=entries[i]
        let available=entry.id in p1Ids or (p2 and entry.id in p2Ids) or
          (actions and entry.id in p4ActionIds) or (disclosure and entry.id in p5DisclosureIds) or
          (p5Navigation and entry.id in p5NavigationIds) or (p5Layouts and entry.id in p5LayoutIds) or (p6Data and entry.id in p6DataIds) or (p7 and entry.id in p7Ids) or (p8Documents and entry.id in p8DocumentIds) or (p8Visuals and entry.id in p8VisualIds) or (p8Workspace and entry.id in p8WorkspaceIds) or (namedInputs and entry.id in namedInputIds) or (rangeColor and entry.id in rangeColorIds) or (calendars and entry.id in calendarIds) or (selects and entry.id in selectIds)
        kids.add(gallery.button(entry.zh & " · " & entry.name & (if available:"" else:" · 未接通"),
          (if available:openDemo(entry.id,c) else:nil),key="entry-" & entry.id,disabled=not available))
      if page>0:kids.add(gallery.button("上一页",replace(categoryRoute(c,page-1)),key="catalog-prev"))
      if (page+1)*perPage<entries.len:
        kids.add(gallery.button("下一页",replace(categoryRoute(c,page+1)),key="catalog-next"))
      screen(c & " · " & $(page+1) & "/" & $((entries.len+perPage-1) div perPage),kids)
  for c in categories:
    for i in 0..<(itemsIn(c).len+perPage-1) div perPage:
      add(categoryRoute(c,i),categoryPage(c,i))
  add("sample",proc():UiDescription=
    galleryDescription(m.current,m.actions,m.questions,m.history,true,back,true))
  newComponentRouter(ctx,routes,pages,initial=(if p2:"catalog" else:"quick"))

let Gallery=defineComponent[GalleryProps,GalleryMount]("NativeComponentGallery",
  proc(ctx:MountContext,p:GalleryProps):GalleryMount =
    let history=newMessageHistoryGate()
    result=GalleryMount(state:ctx.state(p.model,snapshot=snapshotGallery),
      questions:newQuestionnaireGate(),history:history)
    if p.mobile:result.router=phoneRouter(ctx,result,p.phoneP2,p.phoneActions,p.phoneDisclosure,p.phoneP5Navigation,p.phoneP5Layouts,p.phoneP6Data,p.phoneP7,p.phoneP8Documents,p.phoneP8Visuals,p.phoneP8Workspace,p.phoneNamedInputs,p.phoneRangeColor,p.phoneCalendar,p.phoneSelect)
    let holder=result
    ctx.onDispose(proc(_:LifecycleContext)=
      holder.router=default(ComponentRouter)
      history.closeHistoryGate()),
  proc(ctx:ComponentContext,p:GalleryProps,m:GalleryMount):UiDescription =
    m.current=ctx.value(m.state)
    if p.mobile:
      var page=renderNavigation(ctx,m.router)
      if (p.phoneP5Layouts and m.current.demo in p5LayoutIds) or
          (p.phoneP6Data and m.current.demo in p6DataIds) or (p.phoneP7 and m.current.demo in p7Ids) or
          (p.phoneP8Documents and m.current.demo in p8DocumentIds) or
          (p.phoneP8Visuals and m.current.demo in p8VisualIds) or
          (p.phoneP8Workspace and m.current.demo in p8WorkspaceIds) or
          (p.phoneNamedInputs and m.current.demo in namedInputIds) or
          (p.phoneRangeColor and m.current.demo in rangeColorIds) or
          (p.phoneCalendar and m.current.demo in calendarIds) or
          (p.phoneSelect and m.current.demo in selectIds):
        # The native navigation shell otherwise sizes to its children's intrinsic width.
        let shell=page.hostNode
        page=hostShell(core.ui(NodeKind.navigation,key=shell.key,
          navigation=shell.navigationProps,onBack=shell.handler(back),styles=style({"width":"full"})),page.children)
      standard.theme((if m.current.dark:UiColorMode.dark else:UiColorMode.light),
        page,key="gallery-root")
    else:galleryDescription(m.current,m.actions,m.questions,m.history))

proc galleryApplication*(initial=initialModel(),mobile=false,phoneP2=true,phoneActions=true,phoneDisclosure=false,phoneP5Navigation=false,phoneP5Layouts=false,phoneP6Data=false,phoneP7=false,phoneP8Documents=false,phoneP8Visuals=false,phoneP8Workspace=false,phoneNamedInputs=false,phoneRangeColor=false,phoneCalendar=false,phoneSelect=false):Application =
  app(component(Gallery,(initial,mobile,phoneP2,phoneActions,phoneDisclosure,phoneP5Navigation,phoneP5Layouts,phoneP6Data,phoneP7,phoneP8Documents,phoneP8Visuals,phoneP8Workspace,phoneNamedInputs,phoneRangeColor,phoneCalendar,phoneSelect)), title = "Leaf · 原生组件画廊", width = 900, height = 640)
    .withNativeTheme(galleryLight)

when defined(windows) and not defined(leafHeadlessOnly):
  import ./gallery_recovery_win32
  export gallery_recovery_win32

when defined(android):
  from leaf/backends/android/ffi import androidFactoryHasP2, androidFactoryHasActions, androidFactoryHasDisclosure, androidFactoryHasP5Navigation, androidFactoryHasP5Layouts, androidFactoryHasP6Data, androidFactoryHasP7, androidFactoryHasP8Documents, androidFactoryHasP8Visuals, androidFactoryHasP8Workspace,androidFactoryHasNamedInputs,androidFactoryHasRangeColor,androidFactoryHasCalendar,androidFactoryHasSelect
  registerAndroidApplication(proc():Application=galleryApplication(mobile=true,
    phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
    phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
    phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7(),phoneP8Documents=androidFactoryHasP8Documents(),phoneP8Visuals=androidFactoryHasP8Visuals(),phoneP8Workspace=androidFactoryHasP8Workspace(),phoneNamedInputs=androidFactoryHasNamedInputs(),phoneRangeColor=androidFactoryHasRangeColor(),phoneCalendar=androidFactoryHasCalendar(),phoneSelect=androidFactoryHasSelect()))
else:
  proc runGallery*(initial=initialModel()):int =
    when defined(windows) and not defined(leafHeadlessOnly):
      launchGalleryWin32(proc():int=run(galleryApplication(initial)))
    else:run(galleryApplication(initial))

  when isMainModule:
    quit runGallery()
