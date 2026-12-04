## P8b real chart data and keyed native content. No external fetches.
import std/[options,tables]
import leaf/[core,styles]
import leaf/ui as ui
import leaf/ui/[gallery,gallery_image,gallery_visuals]
import ./[model,structured_examples]

const ChartNames=["折线","柱形","面积","饼图","蜡烛"]
const Image=staticRead("preview.png")

proc point(value:float64):ChartDatum = ChartDatum(kind:DatumKind.scalar,value:value)

proc sampleChart*(kind:ChartKind):ChartData =
  result=ChartData(title:ChartNames[ord(kind)] & " · 工作区七日记录",kind:kind,unit:"次")
  for i in 0..<7:
    result.categories.add(ChartCategory(id:"day-" & $i,label:"11 月 " & $(i+16) & " 日",
      time:some(int64((i+16)*86400))))
  var primary=ChartSeries(id:"primary",label:"浏览")
  var secondary=ChartSeries(id:"secondary",label:"变更")
  case kind
  of ChartKind.pie:
    for n in [25.0,14,24,7,3,12,8]:primary.values.add(point(n))
    result.series= @[primary]
  of ChartKind.candle:
    result.title="蜡烛 · 七日开高低收"
    result.unit="点"
    primary.label="本地样例指数"
    for i in 0..<7:
      let opening=float64(i*7+40)
      let close=if i mod 2==0:opening+12 else:opening-7
      primary.values.add(ChartDatum(kind:DatumKind.ohlc,open:opening,close:close,
        high:max(opening,close)+5,low:min(opening,close)-5))
    result.series= @[primary]
  else:
    for i,n in [20.0,34,10,-9,40,31,57]:
      primary.values.add(if i==2:ChartDatum() else:point(n))
    for n in [-5.0,11,16,0,-8,18,33]:secondary.values.add(point(n))
    result.series= @[primary,secondary]

proc p8bExample*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  case id
  of "chart":
    var modes:seq[Node]
    for kind in ChartKind:
      let choice=ui.radioGroupItem($kind,ChartNames[ord(kind)],key="chart-kind-" & $kind)
      if mobile:
        var css=choice.styles
        css["width"]="full"
        modes.add(core.ui(choice.kind,key=choice.key,text=choice.text,styles=css,attributes=choice.attributes))
      else:modes.add(choice)
    let toggle=bindAction(proc(v:var GalleryModel,e:Event)=v.showChartData=not v.showChartData)
    let content=chart(sampleChart(m.chartKind),m.dark,m.showChartData,toggle,key="p8-chart",
      height=(if mobile:174.0 else:248.0))
    result= @[ui.horizontalRadioGroup(modes,$m.chartKind,"图表类型","chart-kinds",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=
        for k in ChartKind:
          if $k==e.value:v.chartKind=k;break)),
      (if mobile:content else:ui.scrollArea(ui.scrollAreaContent(@[content]),160,key="chart-viewport"))]
  of "carousel":
    proc request(intent:CarouselIntent) =
      let apply=bindAction(proc(v:var GalleryModel,e:Event)=
        if v.carouselDisabled or intent.fromId!=v.carouselId:return
        case intent.action
        of CarouselAction.start:v.carouselPlaying=true
        of CarouselAction.pause:v.carouselPlaying=false
        else:
          if not v.carouselReject and intent.target!="":v.carouselId=intent.target)
      apply(Event(kind:change))
    let overview=ui.fieldDescription("轮播内容是调用者传入的原生子树。离开编辑页保留业务草稿，不保留原 EDIT 的 Undo。","carousel-overview")
    let photo=gallery_image.image(Image,"山间本地照片",key="carousel-photo",width=(if mobile:192 else:280),height=(if mobile:102 else:148))
    let editor=ui.field(@[ui.label("本地可编辑说明"),gallery.input(m.carouselDraft,
      bindAction(proc(v:var GalleryModel,e:Event)=v.carouselDraft=e.value),key="carousel-draft")])
    let summary=core.ui(NodeKind.column,children= @[
      ui.fieldDescription("最后一页 · 非循环时不再定时。","carousel-end"),ui.badge("本地内容")],
      styles=style({"gap":"6","width":"full"}))
    result= @[carousel("项目场景",[
      CarouselSlide(id:"overview",label:"原生说明",content:overview),
      CarouselSlide(id:"image",label:"本地图片",content:photo),
      CarouselSlide(id:"draft",label:"编辑草稿",content:editor),
      CarouselSlide(id:"end",label:"最后一页",content:summary)],
      m.carouselId,request,playing=m.carouselPlaying,loop=m.carouselLoop,interval=3500,
      disabled=m.carouselDisabled,key="p8-carousel"),
      ui.checkbox("允许循环",m.carouselLoop,bindAction(proc(v:var GalleryModel,e:Event)=v.carouselLoop=e.checked),
        key="carousel-loop"),
      ui.checkbox("拒绝换页",m.carouselReject,bindAction(proc(v:var GalleryModel,e:Event)=v.carouselReject=e.checked),
        key="carousel-reject"),
      ui.checkbox("禁用轮播导航",m.carouselDisabled,bindAction(proc(v:var GalleryModel,e:Event)=v.carouselDisabled=e.checked),
        key="carousel-disable")]
  else:discard
