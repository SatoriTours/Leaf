## Caller-owned chart data and carousel selection over the native Gallery.
import std/[json,jsonutils,math,options,tables]
import ../[core,styles,gallery_chart_protocol,gallery_carousel_protocol]
import ../gallery_message_protocol
import ../ui as standard
import ./gallery_data
export gallery_chart_protocol, gallery_carousel_protocol

type
  CarouselSlide* = object
    id*,label*:string
    content*:Node
  CarouselRequest* = proc(intent:CarouselIntent) {.closure.}

proc wrapText(text,key:string):Node =
  core.ui(NodeKind.text,key=key,text=text,styles=style({"width":"full"}),
    attributes=style({"reading_role":"paragraph"}))

proc chart*(data:ChartData,dark=false,showData=false,onToggleData:Callback=nil,key="chart",height=248.0):Node =
  if key=="" or classify(height) in {fcNan,fcInf,fcNegInf} or height notin 120.0..800.0:
    fail("invalid Gallery chart viewport")
  let plan=planChart(data)
  let frame=chartFrame(plan,defaultChartInk(dark))
  var children= @[wrapText(data.title,"chart-title")]
  var legend="横轴：类别编号 · 单位：" & (if data.unit=="":"无量纲" else:data.unit)
  if data.kind==ChartKind.pie:legend="扇区编号对应数据行 · 单位：" & (if data.unit=="":"无量纲" else:data.unit)
  for i,s in data.series:legend.add(" · " & $(i+1) & " " & s.label)
  children.add(wrapText(legend,"chart-legend"))
  if onToggleData!=nil:
    children.add(standard.button(if showData:"隐藏明细" else:"查看图表数据",onToggleData,key="chart-data-toggle"))
  if showData or onToggleData==nil:
    var details:seq[DataRow]
    var ratios:Table[int,float64]
    if data.kind==ChartKind.pie:
      for mark in plan.marks:ratios[mark.category]=mark.fraction
    for i,series in data.series:
      for j,category in data.categories:
        let id= $series.id.len & ":" & series.id & category.id
        let whenText=if category.time.isSome:" · 时间 " & $category.time.get else:""
        let d=data.series[i].values[j]
        let share=if data.kind==ChartKind.pie and d.kind==DatumKind.scalar and plan.marks.len>0:
          " · " & chartNumber(100*ratios.getOrDefault(j)) & "%"
          else:""
        details.add(DataRow(id:id,cells: @[series.label & " · " & $(j+1) & " " & category.label & whenText,
          describeDatum(data,i,j) & share]))
    if details.len>0:
      children.add(gallery_data.list(data.title & " · 原始数值",details,"",nil,
        key="chart-data",height=124,selectRows=false,details=true))
  children.add(core.ui(NodeKind.canvasHost,key="chart-canvas",text=data.title,canvas=some(frame),
    styles=style({"width":"full","height": $height}),
    attributes=style({"ui_role":"galleryChartCanvas","ui_chart": $data.toJson()})))
  children.add(wrapText((if plan.marks.len==0:"无可绘制数据；" else:"") & $data.categories.len &
    " 类 · " & $data.series.len & " 系列 · " & $plan.samples & " 有值 · " &
    $(data.categories.len*data.series.len-plan.samples) & " 缺值","chart-summary"))
  core.ui(NodeKind.column,key=key,children=children,styles=style({"gap":"8","width":"full"}))

proc carousel*(label:string,slides:openArray[CarouselSlide],active:string,request:CarouselRequest,
    playing=false,loop=false,interval=4_000,disabled=false,key="carousel"):Node =
  if not readable(label,256) or key=="" or slides.len>MaxCarouselSlides:
    fail("invalid Gallery carousel name or slide count")
  var ids:seq[string]
  for slide in slides:
    if slide.content==nil or not readable(slide.label,192):
      fail("carousel slide needs a named Node")
    ids.add(slide.id)
  let current=effectiveSlide(ids,active)
  let info=CarouselInfo(ids:ids,active:current,playing:playing,loop:loop,
    disabled:disabled or request==nil,interval:interval)
  validateCarousel(info)
  proc emit(intent:CarouselIntent) =
    if request!=nil and intent.fromId!="" and carouselIntent(info,intent.action,intent.target)==intent:
      request(intent)
  proc receive(e:Event) =
    if e.kind==change and e.carouselIntent.isSome:emit(e.carouselIntent.get)
  proc button(caption,id:string,action:CarouselAction,argument="",width="auto"):Node =
    let intent=carouselIntent(info,action,argument)
    proc invoke(e:Event) =
      if e.kind==click:emit(intent)
    let settings=CarouselButton(action:action,target:argument)
    core.ui(NodeKind.button,key=id,text=caption,onClick=invoke,disabled=intent.fromId=="",
      styles=style({"width":width,"height":"36"}),
      attributes=style({"ui_role":"button","ui_carousel_button": $settings.toJson()}))
  proc row(key:string,children:seq[Node]):Node =
    core.ui(NodeKind.row,key=key,children=children,styles=style({"gap":"8","width":"full"}))
  let position=ids.find(current)
  var children= @[wrapText(label,"carousel-title")]
  if position>=0:
    let slide=slides[position]
    children.add(wrapText("第 " & $(position+1) & " / " & $ids.len & " 页 · " & slide.label,"carousel-current"))
    children.add(core.ui(NodeKind.column,key="slide-" & slide.id,children= @[slide.content],
      styles=style({"width":"full"})))
  else:children.add(wrapText("暂无轮播内容","carousel-current"))
  children.add(row("carousel-commands",@[button("上一页","carousel-prev",CarouselAction.previous),
    button("下一页","carousel-next",CarouselAction.next),
    button(if info.playing:"暂停" else:"开始播放","carousel-play",
      (if info.playing:CarouselAction.pause else:CarouselAction.start))]))
  if position>=0:
    var indicators:seq[Node]
    let low=min(max(0,position-1),max(0,ids.len-3))
    for i in low..<min(ids.len,low+3):
      indicators.add(button("第 " & $(i+1) & " 页","indicator-" & ids[i],CarouselAction.choose,ids[i],width="56"))
    children.add(row("carousel-indicators",indicators))
  core.ui(NodeKind.column,key=key,children=children,onChange=receive,
    styles=style({"gap":"8","width":"full"}),
    attributes=style({"ui_role":"galleryCarousel","ui_carousel": $info.toJson()}))
