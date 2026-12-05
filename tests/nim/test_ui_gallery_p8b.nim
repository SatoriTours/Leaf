import std/[options,sequtils,strutils,unittest]
import leaf
import leaf/[backend,graphics,host_protocol,styles]
import leaf/backends/win32/capabilities
import leaf/ui as standard
import leaf/ui/gallery_visuals
import ../../examples/component_gallery/[main,model,catalog,visual_examples]

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for kid in n.children:
    let found= kid.find(key)
    if found!=nil:return found

proc fire(n:Node,key:string,event=Event(kind:click)) =
  let node=n.find(key)
  require node!=nil
  if node.handler(event.kind)!=nil:node.handler(event.kind)(event)

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc send(r:Runtime,key:string,event=Event(kind:click)) =
  discard r.dispatch(key,event)

proc verify(n:MountedNode,theme:NativeTheme) =
  let p=nativeStrict
  let props=normalizeHostProps(n.node,p)
  discard checkTypedCapabilities(n.id,n.node.kind,props.normalized,win32Capabilities(theme),strict)
  for child in n.children:child.verify(theme)

suite "P8b public visual hosts":
  test "Chart renders five different native frame types and shares data with a readonly list":
    for kind in ChartKind:
      let data=sampleChart(kind)
      let node=chart(data)
      let visual=node.find("chart-canvas")
      check visual.kind==NodeKind.canvasHost and not visual.canvasFrame.get.focusable
      check normalizeProps(visual).standardUi.get.chart.get==data
      check node.find("chart-legend").text.contains(data.unit)
      check node.find("chart-data")!=nil
      let list=normalizeProps(node.find("items")).standardUi.get.data.get
      check list.rows.len==data.categories.len*data.series.len and not list.selectRows
      var rects,lines,paths,filledPaths:int
      for command in visual.canvasFrame.get.commands:
        case command.kind
        of DrawKind.rectangle:inc rects
        of DrawKind.line:inc lines
        of DrawKind.path:
          inc paths
          if command.paint.fill.isSome:inc filledPaths
        else:discard
      case kind
      of ChartKind.line:check paths>0 and filledPaths==0
      of ChartKind.bar:check rects>0 and paths==0
      of ChartKind.area:check paths>0 and filledPaths==paths
      of ChartKind.pie:check paths==data.categories.len and filledPaths==paths and lines==0
      of ChartKind.candle:check lines>=data.categories.len+5 and rects==data.categories.len
    expect UiError:discard chart(sampleChart(ChartKind.line),height=0)

  test "Carousel public controls share accepted ID and reject stale or disabled intents":
    let slides=[
      CarouselSlide(id:"one",label:"第一页",content:standard.input("草稿",key="first-draft")),
      CarouselSlide(id:"two",label:"第二页",content:standard.fieldDescription("我的图片说明",key="second")),
      CarouselSlide(id:"three",label:"第三页",content:standard.badge("结束",key="third"))]
    var asked:seq[CarouselIntent]
    let request:CarouselRequest=proc(intent:CarouselIntent)=asked.add(intent)
    let old=carousel("概览",slides,"one",request,key="gallery-slide")
    check old.find("first-draft")!=nil and old.find("second")==nil
    check old.find("carousel-prev").disabled
    old.fire("carousel-next")
    check asked[^1]==CarouselIntent(action:CarouselAction.next,fromId:"one",target:"two")
    check old.find("first-draft")!=nil
    let accepted=carousel("概览",slides,"two",request,playing=true,key="gallery-slide")
    check accepted.find("first-draft")==nil and accepted.find("second")!=nil
    accepted.fire("gallery-slide",Event(kind:change,carouselIntent:some(asked[0])))
    check asked.len==1
    accepted.fire("gallery-slide",Event(kind:change,carouselIntent:some(
      CarouselIntent(action:CarouselAction.tick,fromId:"two",target:"three"))))
    check asked.len==2 and asked[^1].target=="three"
    accepted.fire("carousel-play")
    check asked[^1].action==CarouselAction.pause
    let disabled=carousel("概览",slides,"one",request,disabled=true)
    disabled.fire("carousel-next")
    check asked.len==3 and disabled.find("carousel-play").disabled
    let empty=carousel("概览",[],"two",request)
    check empty.find("carousel-current").text=="暂无轮播内容"
    check empty.find("carousel-next").disabled
    let removed=carousel("概览",[slides[2],slides[1]],"one",request)
    check removed.find("third")!=nil
    expect ValueError:discard carousel("概览",[slides[0],slides[0]],"one",request)

  test "production Chart modes and Carousel drafts use caller-owned state":
    let c=demo("chart")
    try:
      c.find("gallery-root").verify(galleryLight)
      for kind in ChartKind:
        c.send("chart-kind-" & $kind,Event(kind:change,checked:true))
        check normalizeProps(c.find("chart-canvas").node).standardUi.get.chart.get.kind==kind
      c.send("chart-data-toggle")
      check c.find("chart-data").node.key=="chart-data"
      c.send("window-theme")
      c.find("gallery-root").verify(galleryDark)
    finally:c.closeRuntime()
    let r=demo("carousel")
    try:
      r.find("gallery-root").verify(galleryLight)
      r.send("carousel-next")
      check r.find("carousel-photo").node.key=="carousel-photo"
      r.send("carousel-next")
      r.send("carousel-draft",Event(kind:change,value:"原生草稿"))
      r.send("carousel-reject",Event(kind:change,checked:true))
      r.send("carousel-next")
      check r.find("carousel-draft").node.text=="原生草稿"
      r.send("carousel-reject",Event(kind:change,checked:false))
      r.send("carousel-next")
      expect UiError:discard r.find("carousel-draft")
      r.send("carousel-prev")
      check r.find("carousel-draft").node.text=="原生草稿"
    finally:r.closeRuntime()
