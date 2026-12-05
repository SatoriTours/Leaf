import std/[options,sequtils,strutils,unittest]
import leaf/[core,graphics,styles]
import leaf/ui/gallery_visuals

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let match=child.find(key)
    if match!=nil:return match

proc candle(points:seq[ChartDatum]):ChartData =
  result=ChartData(title:"行情",unit:"点",kind:ChartKind.candle,
    series: @[ChartSeries(id:"price",label:"报价",values:points)])
  for i in 0..<points.len:result.categories.add(ChartCategory(id: $i,label:"第 " & $(i+1) & " 日"))

suite "P8b review regressions":
  test "public candle chart shows the shared empty frame with all missing or no series":
    var cases= @[candle(@[]),candle(@[ChartDatum()]),candle(@[ChartDatum(),ChartDatum(),ChartDatum()])]
    var noSeries=candle(@[ChartDatum()])
    noSeries.series.setLen(0)
    cases.add(noSeries)
    for data in cases:
      try:
        let widget=chart(data)
        let plan=planChart(data)
        check plan.samples==0 and plan.ticks.len==0 and plan.marks.len==0
        check widget.find("chart-summary").text.contains("无可绘制数据")
        for command in widget.find("chart-canvas").canvasFrame.get.commands:
          check command.kind==DrawKind.text and command.text=="无可绘制数据"
        if data.series.len>0 and data.categories.len>0:
          let values=normalizeProps(widget.find("items")).standardUi.get.data.get
          check values.rows.len==data.categories.len
          check values.rows.allIt(it.cells[1]=="缺值")
      except ValueError as e:
        checkpoint e.msg
        check false

  test "missing sessions leave gaps and only valid OHLC becomes a candle":
    let down=ChartDatum(kind:DatumKind.ohlc,open:7,high:8,low:5,close:6)
    let up=ChartDatum(kind:DatumKind.ohlc,open:6,high:10,low:4,close:9)
    let data=candle(@[ChartDatum(),down,ChartDatum(),up,ChartDatum()])
    let view=chart(data)
    let plan=planChart(data)
    check plan.samples==2 and plan.marks.mapIt(it.category)== @[1,3]
    check plan.ticks.len==5
    let rows=normalizeProps(view.find("items")).standardUi.get.data.get.rows
    check rows.len==5 and rows[2].cells[1]=="缺值" and rows[1].cells[1]!="缺值"
    for invalid in [
        ChartDatum(kind:DatumKind.scalar,value:1),
        ChartDatum(kind:DatumKind.ohlc,open:7,high:6,low:4,close:5),
        ChartDatum(kind:DatumKind.ohlc,open:7,high:8,low:8,close:6),
        ChartDatum(kind:DatumKind.ohlc,open:7,high:Inf,low:5,close:6),
        ChartDatum(kind:DatumKind.ohlc,open:7,high:8,low:5,close:6,value:1),
        ChartDatum(kind:DatumKind.missing,value:1),ChartDatum(kind:DatumKind.missing,high:8)]:
      expect ValueError:discard chart(candle(@[ChartDatum(),invalid]))

  test "a failed kill that leaves the timer registered requires exactly one isolated destruction":
    var registered=true
    var leased=true
    var usable=true
    var revokedBeforeDestroy=false
    var calls:seq[string]
    try:
      stopCarouselAlarm(false,proc() =
        calls.add("kill")
        raise newException(UiError,"KillTimer primary"),
        proc() =
          calls.add("destroy")
          revokedBeforeDestroy=not usable and registered
          registered=false
          leased=false,
        proc() =
          calls.add("revoke")
          usable=false)
      check false
    except UiError as error:check error.msg=="KillTimer primary"
    check calls== @["kill","revoke","destroy"]
    check not registered and not leased and not usable and revokedBeforeDestroy


  test "double failure keeps registration and ownership with the first error and one cleanup attempt":
    let primary=newException(UiError,"KillTimer primary")
    var registered=true
    var leased=true
    var revoked=false
    var kills,destroys:int
    try:
      stopCarouselAlarm(true,proc() =
        inc kills
        raise primary,
        proc() =
          inc destroys
          raise newException(UiError,"DestroyWindow secondary"),
        proc() = revoked=true)
      check false
    except UiError as error:
      check error==primary
      check error.msg=="KillTimer primary; carousel cleanup: DestroyWindow secondary"
    check kills==1 and destroys==1 and revoked and registered and leased

  test "normal pause retires the lease, but a consumed pulse only stops the registration":
    for retire in [false,true]:
      var registered=true
      var leased=true
      var revoked=false
      stopCarouselAlarm(retire,proc()=registered=false,proc()=leased=false,proc()=revoked=true)
      check not registered and not revoked and leased!=retire
