import std/[math,options,sequtils,unittest]
import leaf/[gallery_chart_protocol,gallery_carousel_protocol]

proc point(x:float64):ChartDatum = ChartDatum(kind:DatumKind.scalar,value:x)
proc data(kind:ChartKind,values:seq[ChartDatum]):ChartData =
  result=ChartData(title:"活动",unit:"次",kind:kind,
    series: @[ChartSeries(id:"s",label:"浏览数",values:values)])
  for i in 1..values.len:result.categories.add(ChartCategory(id: $i,label:"第 " & $i & " 期"))

suite "P8b Chart and Carousel":
  test "real gaps split line or area; negative bars still measure against zero":
    let points= @[point(-2),point(-1),ChartDatum(),point(1),point(2)]
    for kind in [ChartKind.line,ChartKind.area]:
      let plan=planChart(data(kind,points))
      check plan.marks.len==2
      check plan.marks.allIt(it.kind==(if kind==ChartKind.line:ChartMarkKind.run else:ChartMarkKind.area))
    let bars=planChart(data(ChartKind.bar,@[point(-4),ChartDatum(),point(2)]))
    check bars.marks.len==2
    if bars.marks.len==2:
      check bars.marks[0].points[^1].y>bars.baseY
      check bars.marks[1].points[^1].y<bars.baseY

  test "huge finite points retain finite ticks; real slices and OHLC are distinguished":
    let p=planChart(data(ChartKind.pie,@[point(1e300),point(1e300),point(0)]))
    check p.marks.len==2
    if p.marks.len==2:check p.marks[0].kind==ChartMarkKind.slice and abs(p.marks[0].fraction-0.5)<0.0001
    let c=planChart(data(ChartKind.candle,@[ChartDatum(kind:DatumKind.ohlc,open:1,close: -1,high:3,low: -5)]))
    check c.marks.len==1
    if c.marks.len==1:check c.marks[0].kind==ChartMarkKind.candle and c.marks[0].points.len==4
    let extreme=planChart(data(ChartKind.bar,@[point(-1e300),point(1e300)]))
    check extreme.ticks.len>=3 and extreme.ticks.allIt(classify(it) notin {fcNan,fcInf,fcNegInf})
    expect ValueError:discard planChart(data(ChartKind.pie,@[point(-1)]))

  test "autoplay is stopped by owner/focus/hover and computes stable accepted target":
    let v=CarouselInfo(ids: @["a","b"],active:"a",playing:true,interval:500)
    check carouselIntent(v,CarouselAction.tick).target=="b"
    check canPlayCarousel(v,true,false,false,true)
    check not canPlayCarousel(v,true,true,false,true)
    check not canPlayCarousel(v,true,false,true,true)
    check not canPlayCarousel(v,true,false,false,false)
    let last=CarouselInfo(ids:v.ids,active:"b",playing:true,interval:500)
    check carouselIntent(last,CarouselAction.tick).fromId==""

  test "typed validation distinguishes missing, all-zero pie, bad windows, and actual OHLC":
    let zero=planChart(data(ChartKind.pie,@[point(0),ChartDatum()]))
    check zero.samples==1 and zero.marks.len==0
    let empty=planChart(data(ChartKind.line,@[]))
    check empty.samples==0 and empty.ticks.len==0
    for v in [Inf,NegInf,NaN,1e302,1e-308]:
      expect ValueError:discard planChart(data(ChartKind.line,@[point(v)]))
    let unquoted=planChart(data(ChartKind.candle,@[ChartDatum()]))
    check unquoted.samples==0 and unquoted.marks.len==0 and unquoted.ticks.len==0
    expect ValueError:discard planChart(data(ChartKind.candle,@[point(7)]))
    expect ValueError:
      discard planChart(data(ChartKind.candle,@[ChartDatum(kind:DatumKind.ohlc,open:7,close:6,high:6,low:1)]))
    var model=data(ChartKind.bar,@[point(-7),point(-7)])
    model.categories[0].time=some(10'i64);model.categories[1].time=some(10'i64)
    expect ValueError:discard planChart(model)
    model.categories[1].time=some(11'i64)
    let negative=planChart(model)
    check negative.ticks.len==5 and negative.marks[0].points[1].y>negative.baseY
    model.categories[1].id=model.categories[0].id
    expect ValueError:discard planChart(model)
    let single=planChart(data(ChartKind.line,@[point(1e-300)]))
    check single.ticks.allIt(classify(it) notin {fcNan,fcInf,fcNegInf})
    check single.marks[0].points.len==1

  test "manual requests can supersede only a pending auto tick, and refusal settles without stale work":
    var gate:CarouselGate
    check gate.claim(true)==CarouselClaim.held
    gate.record(10)
    check gate.claim(true)==CarouselClaim.refused
    check gate.claim(false)==CarouselClaim.supersedesAuto
    gate.record(11)
    gate.settle(10)
    check gate.held and not gate.automatic
    check gate.claim(false)==CarouselClaim.refused
    gate.settle(11)
    check not gate.held and gate.claim(true)==CarouselClaim.held
    gate.record(0)
    check not gate.held
    check carouselDeadline(25,500)==525
    check carouselDeadline(high(uint64)-4,500)==high(uint64)

  test "carousel reorders, removes and restores stable keys without replay or boundary drift":
    let info=CarouselInfo(ids: @["c","b","a"],active:"b",interval:500,loop:true,playing:true)
    check effectiveSlide(info.ids,"b")=="b"
    check effectiveSlide(info.ids,"removed")=="c"
    check effectiveSlide([],"removed")==""
    check carouselIntent(info,CarouselAction.first).target=="c"
    check carouselIntent(info,CarouselAction.last).target=="a"
    check carouselIntent(info,CarouselAction.choose,"c").target=="c"
    check carouselIntent(info,CarouselAction.choose,"old").fromId==""
    var last=info
    last.active="a"
    check carouselIntent(last,CarouselAction.tick).target=="c"
    last.disabled=true
    check not canPlayCarousel(last,true,false,false,true)
    expect ValueError:validateCarousel(CarouselInfo(ids: @["x","x"],active:"x",interval:500))
    expect ValueError:validateCarousel(CarouselInfo(ids: @["x"],active:"x",interval:499))
