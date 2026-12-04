## A single validated Chart plan feeds Canvas and the native data alternative.
import std/[math,options,sets,strutils]
import ./[graphics,gallery_message_protocol]

const
  MaxChartCategories* = 128
  MaxChartSeries* = 6
  MaxChartSlots* = 512
  ChartWidth* = 600.0
  ChartHeight* = 284.0
  PlotLeft = 114.0
  PlotTop = 15.0
  PlotWidth = 466.0
  PlotHeight = 232.0

type
  ChartKind* {.pure.} = enum line, bar, area, pie, candle
  DatumKind* {.pure.} = enum missing, scalar, ohlc
  ChartDatum* = object
    kind*:DatumKind
    value*:float64                 ## Only for scalar.
    open*,high*,low*,close*:float64 ## Only for OHLC. Inactive fields must be zero.
  ChartCategory* = object
    id*,label*:string
    time*:Option[int64]
  ChartSeries* = object
    id*,label*:string
    values*:seq[ChartDatum]
  ChartData* = object
    title*,unit*:string
    kind*:ChartKind
    categories*:seq[ChartCategory]
    series*:seq[ChartSeries]
  ChartMarkKind* {.pure.} = enum run, bar, area, slice, candle
  ChartMark* = object
    kind*:ChartMarkKind
    series*,category*:int
    points*:seq[Vec2]
    fraction*,angle*:float64
  ChartPlan* = object
    data*:ChartData
    marks*:seq[ChartMark]
    baseY*,band*:float64
    ticks*:seq[float64]
    samples*:int
  ChartInk* = object
    paper*,text*,grid*:Color
    series*:array[MaxChartSeries,Color]

func labelOk(value:string,limit:int,empty=false):bool =
  readable(value,limit,empty) and '\n' notin value and '\r' notin value

func validNumber(value:float64):bool =
  value==0 or abs(value) in 1e-300..1e300

func validateChart*(data:ChartData) =
  if not labelOk(data.title,256) or not labelOk(data.unit,96,true) or
      data.categories.len>MaxChartCategories or data.series.len>MaxChartSeries or
      data.categories.len*data.series.len>MaxChartSlots:
    raise newException(ValueError,"invalid chart labels or size budget")
  if data.kind in {ChartKind.pie,ChartKind.candle} and data.series.len>1:
    raise newException(ValueError,"pie and candle accept one series")
  var ids, captions:HashSet[string]
  var clock:Option[int64]
  let hasTime=data.categories.len>0 and data.categories[0].time.isSome
  for c in data.categories:
    if not labelOk(c.id,60) or not labelOk(c.label,160) or c.id in ids or c.label in captions:
      raise newException(ValueError,"invalid or repeated chart category")
    ids.incl(c.id)
    captions.incl(c.label)
    if c.time.isSome!=hasTime or (clock.isSome and c.time.get<=clock.get):
      raise newException(ValueError,"chart time categories must all be strictly increasing")
    clock=c.time
  ids.clear()
  captions.clear()
  for series in data.series:
    if not labelOk(series.id,60) or not labelOk(series.label,160) or series.id in ids or
        series.label in captions or series.values.len!=data.categories.len:
      raise newException(ValueError,"invalid chart series name or length")
    ids.incl(series.id)
    captions.incl(series.label)
    for p in series.values:
      if p.kind!=DatumKind.scalar and p.value!=0:
        raise newException(ValueError,"inactive scalar field")
      if p.kind!=DatumKind.ohlc and (p.open!=0 or p.high!=0 or p.low!=0 or p.close!=0):
        raise newException(ValueError,"inactive OHLC fields")
      if p.kind==DatumKind.missing:continue
      if data.kind==ChartKind.candle:
        if p.kind!=DatumKind.ohlc or not validNumber(p.high) or not validNumber(p.low) or
            not validNumber(p.open) or not validNumber(p.close) or
            p.high<max(p.open,p.close) or p.low>min(p.open,p.close):
          raise newException(ValueError,"invalid OHLC candle")
      elif p.kind!=DatumKind.scalar or not validNumber(p.value) or
          (data.kind==ChartKind.pie and p.value<0):
        raise newException(ValueError,"invalid chart scalar")

proc planChart*(data:ChartData):ChartPlan =
  validateChart(data)
  result.data=data
  var maxMagnitude=0.0
  var minValue=Inf
  var maxValue=NegInf
  for series in data.series:
    for p in series.values:
      case p.kind
      of DatumKind.missing:continue
      of DatumKind.scalar:
        minValue=min(minValue,p.value)
        maxValue=max(maxValue,p.value)
      of DatumKind.ohlc:
        minValue=min(minValue,p.low)
        maxValue=max(maxValue,p.high)
      inc result.samples
  if result.samples==0:return
  maxMagnitude=max(abs(minValue),abs(maxValue))
  let scale=if maxMagnitude==0:1.0 else:maxMagnitude
  if data.kind==ChartKind.pie:
    var sum=0.0
    for p in data.series[0].values:
      if p.kind==DatumKind.scalar:sum+=p.value/scale
    if sum==0:return
    var angle= -PI/2
    for i,p in data.series[0].values:
      if p.kind!=DatumKind.scalar or p.value==0:continue
      let fraction=(p.value/scale)/sum
      if fraction==0:continue # Below even representable angular resolution.
      result.marks.add(ChartMark(kind:ChartMarkKind.slice,category:i,fraction:fraction,angle:angle))
      angle+=fraction*2*PI
    return
  var lo=minValue/scale
  var hi=maxValue/scale
  if data.kind in {ChartKind.area,ChartKind.bar}:
    lo=min(0.0,lo)
    hi=max(0.0,hi)
  let padding=if hi==lo:0.5 else:(hi-lo)*0.08
  lo-=padding
  hi+=padding
  let domain=hi-lo
  proc y(v:float64):float64 = PlotTop+PlotHeight*(1.0-(v/scale-lo)/domain)
  result.baseY=y(clamp(0.0,lo*scale,hi*scale))
  for i in 0..4:result.ticks.add((hi-domain*float64(i)/4)*scale)
  let band=PlotWidth/float64(data.categories.len)
  result.band=band
  for s,series in data.series:
    var run:seq[Vec2]
    template flush =
      if run.len>0:
        let kind=if data.kind==ChartKind.area:ChartMarkKind.area else:ChartMarkKind.run
        result.marks.add(ChartMark(kind:kind,series:s,points:run))
        run= @[]
    for i,p in series.values:
      if p.kind==DatumKind.missing:
        flush()
        continue
      let x=PlotLeft+band*(float64(i)+0.5)
      case data.kind
      of ChartKind.line,ChartKind.area:run.add(vec2(x,y(p.value)))
      of ChartKind.bar:
        let part=0.8*band/float64(data.series.len)
        let left=x-0.4*band+part*float64(s)+0.1*part
        result.marks.add(ChartMark(kind:ChartMarkKind.bar,series:s,category:i,
          points: @[vec2(left,result.baseY),vec2(left+0.8*part,y(p.value))]))
      of ChartKind.candle:
        result.marks.add(ChartMark(kind:ChartMarkKind.candle,category:i,
          points: @[vec2(x,y(p.high)),vec2(x,y(p.open)),vec2(x,y(p.close)),vec2(x,y(p.low))]))
      of ChartKind.pie:discard
    flush()

proc chartNumber*(value:float64):string =
  if value==0:return "0"
  if abs(value)<0.001 or abs(value)>=100000:
    return formatFloat(value,ffScientific,4)
  result=formatFloat(value,ffDecimal,4)
  trimZeros(result)

proc describeDatum*(data:ChartData,series,category:int):string =
  let d=data.series[series].values[category]
  let suffix=if data.unit=="":"" else:" " & data.unit
  case d.kind
  of DatumKind.missing:"缺值"
  of DatumKind.scalar: $d.value & suffix
  of DatumKind.ohlc:
    "开 " & $d.open & " · 高 " & $d.high & " · 低 " & $d.low & " · 收 " & $d.close & suffix

proc defaultChartInk*(dark=false):ChartInk =
  result.paper=color(if dark:"#1c232d" else:"#ffffff")
  result.text=color(if dark:"#e7edf6" else:"#202631")
  result.grid=color(if dark:"#526073" else:"#acb7c5")
  let palette=if dark:["#8db8ff","#ffb472","#73e1ba","#c9aeff","#faa5c8","#f6dd81"]
    else:["#245de7","#ab4a0b","#0d775a","#713ebe","#a32163","#825b00"]
  for i,entry in palette:result.series[i]=color(entry)

proc chartFrame*(plan:ChartPlan,ink:ChartInk):CanvasFrame =
  let b=newCanvasBuilder(viewBox=some(vec2(ChartWidth,ChartHeight)),background=ink.paper)
  if plan.marks.len==0:
    b.addText("无可绘制数据",vec2(224,124),20,ink.text)
    return b.finishFrame()
  if plan.data.kind!=ChartKind.pie:
    for i,v in plan.ticks:
      let y=PlotTop+PlotHeight*float64(i)/4
      b.addText(chartNumber(v),vec2(4,y-7),13,ink.text)
      b.addLine(vec2(PlotLeft,y),vec2(PlotLeft+PlotWidth,y),ink.grid)
    if plan.data.kind in {ChartKind.area,ChartKind.bar}:
      b.addLine(vec2(PlotLeft,plan.baseY),vec2(PlotLeft+PlotWidth,plan.baseY),ink.text,1.4)
    let stride=max(1,(plan.data.categories.len+9) div 10)
    for i in countup(0,plan.data.categories.high,stride):
      let x=PlotLeft+plan.band*(float64(i)+0.5)
      b.addText($(i+1),vec2(x-8,PlotTop+PlotHeight+10),13,ink.text)
  for mark in plan.marks:
    let hue=ink.series[(if mark.kind==ChartMarkKind.slice:mark.category mod ink.series.len else:mark.series)]
    let stroke=paint(none(Color),some(hue),2.0)
    case mark.kind
    of ChartMarkKind.run,ChartMarkKind.area:
      let p=mark.points
      if p.len>1:
        let path=newPathBuilder()
        path.moveTo(p[0])
        for q in p[1..^1]:path.lineTo(q)
        if mark.kind==ChartMarkKind.area:
          path.lineTo(vec2(p[^1].x,plan.baseY))
          path.lineTo(vec2(p[0].x,plan.baseY))
          path.closePath()
          let fill=Color(r:hue.r,g:hue.g,b:hue.b,a:0.28)
          b.addPath(path.finishPath(),paint(some(fill),some(hue),2.0))
        else:b.addPath(path.finishPath(),stroke)
      for q in p:
        case mark.series
        of 0:b.addCircle(q,2.8,paint(some(hue)))
        of 1:b.addRect(vec2(q.x-2.8,q.y-2.8),vec2(5.6,5.6),paint=paint(some(hue)))
        of 2:b.addCircle(q,3.4,paint(some(ink.paper),some(hue),1.3))
        of 3:
          b.addLine(vec2(q.x-4,q.y),vec2(q.x+4,q.y),hue,1.8)
          b.addLine(vec2(q.x,q.y-4),vec2(q.x,q.y+4),hue,1.8)
        of 4:
          let diamond=newPathBuilder()
          diamond.moveTo(vec2(q.x,q.y-4))
          for v in [vec2(q.x+4,q.y),vec2(q.x,q.y+4),vec2(q.x-4,q.y)]:diamond.lineTo(v)
          diamond.closePath()
          b.addPath(diamond.finishPath(),paint(some(ink.paper),some(hue),1.3))
        else:
          b.addLine(vec2(q.x-3,q.y-3),vec2(q.x+3,q.y+3),hue,1.8)
          b.addLine(vec2(q.x+3,q.y-3),vec2(q.x-3,q.y+3),hue,1.8)
    of ChartMarkKind.bar:
      let a=mark.points[0];let z=mark.points[1]
      if a.y==z.y:b.addLine(a,z,hue,1.6)
      else:b.addRect(vec2(a.x,min(a.y,z.y)),vec2(z.x-a.x,abs(z.y-a.y)),paint=paint(some(hue)))
    of ChartMarkKind.candle:
      let p=mark.points
      let width=min(plan.band*0.56,32.0)
      b.addLine(p[0],p[3],hue,2)
      if p[1].y==p[2].y:
        b.addLine(vec2(p[1].x-width/2,p[1].y),vec2(p[1].x+width/2,p[1].y),hue,2)
      else:
        let bullish=p[2].y<p[1].y
        b.addRect(vec2(p[1].x-width/2,min(p[1].y,p[2].y)),vec2(width,abs(p[1].y-p[2].y)),
          paint=paint(some(if bullish:ink.paper else:hue),some(hue),1.6))
    of ChartMarkKind.slice:
      const center=Vec2(x:300,y:136)
      const radius=108.0
      let sweep=mark.fraction*2*PI
      let steps=max(2,int(ceil(mark.fraction*96)))
      let path=newPathBuilder()
      path.moveTo(center)
      for i in 0..steps:
        let a=mark.angle+sweep*float64(i)/float64(steps)
        path.lineTo(vec2(center.x+cos(a)*radius,center.y+sin(a)*radius))
      path.closePath()
      b.addPath(path.finishPath(),paint(some(hue),some(ink.paper),1.2))
      if mark.fraction>=0.07:
        let a=mark.angle+sweep/2
        let at=vec2(center.x+cos(a)*74,center.y+sin(a)*74)
        b.addRect(vec2(at.x-10,at.y-9),vec2(24,19),paint=paint(some(ink.paper)))
        b.addText($(mark.category+1),vec2(at.x-6,at.y-8),14,ink.text)
  b.finishFrame()
