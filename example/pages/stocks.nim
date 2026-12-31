import ../ui

type
  Candle = object
    id, opening, closing, high, low, volume: int
  Stocks* = ref object
    symbolIndex, windowSize, frame, layoutVersion: int
    candles: seq[Candle]
    model*: State[Stocks]

proc snapshotStocks*(state: Stocks): Stocks =
  result = Stocks(symbolIndex: state.symbolIndex, windowSize: state.windowSize,
    frame: state.frame, layoutVersion: state.layoutVersion)
  for candle in state.candles: result.candles.add(candle)

proc edit*(state: Stocks, change: proc(v: var Stocks)) =
  discard state.model.update(proc(current: Stocks): Stocks =
    result = current
    change(result))
const
  Symbols = ["Leaf", "NOVA", "LUMA"]
const
  Up = "#F87171"
const
  Down = "#5EEAD4"

const BucketSafetyPrice = 50.0

type
  CandleProps = object
    id, opening, closing, high, low, volume, range: int
    top, bottom: float64
  VolumeProps = object
    id, volume: int
    color: string
  BucketInfo = object
    bucket, firstId, lastId, high, low: int
  BucketGroupProps = object
    stocks: Stocks
    bucket, firstId, lastId, high, low, highest, lowest, range: int
    isLast: bool
  VolumeGroupProps = object
    stocks: Stocks
    bucket, firstId, lastId: int
    isLast: bool

const BucketSize = 16

proc candleBodyWeight(body: int; priceRange: int): float64 =
  max(float64(body), float64(priceRange) / 200.0)

proc candleBottomWeight(bottom: float64; body: int; priceRange: int): float64 =
  let bodyWeight = candleBodyWeight(body, priceRange)
  bottom + BucketSafetyPrice - (bodyWeight - float64(body))

let CandleView = memo(defineComponent[CandleProps, int]("StockCandle",
  proc(ctx: MountContext, p: CandleProps): int = p.id,
  proc(ctx: ComponentContext, p: CandleProps, m: int): UiDescription =
    let upper = p.high - max(p.opening, p.closing)
    let body = abs(p.opening - p.closing)
    let lower = min(p.opening, p.closing) - p.low
    let color = if p.closing >= p.opening: Up else: Down
    let bodyWeight = candleBodyWeight(body, p.range)
    let bottomWeight = candleBottomWeight(p.bottom, body, p.range)
    componentView:
      column:
        key: "candle_" & $p.id
        styles: {"width": "full", "gap": "0", "flex_grow": "1", "min_width": "0", "height": "full"}
        column:
          styles: {"flex_grow": $p.top}
        column:
          styles: {"flex_grow": $float64(upper), "width": "1", "background": color}
        column:
          styles: {"flex_grow": $bodyWeight, "width": "full", "background": color}
        column:
          styles: {"flex_grow": $float64(lower), "width": "1", "background": color}
        column:
          styles: {"flex_grow": $bottomWeight}
  ), proc(a, b: CandleProps): bool =
    let bodyA = abs(a.opening - a.closing)
    let bodyB = abs(b.opening - b.closing)
    a.id == b.id and a.opening == b.opening and a.closing == b.closing and
      a.high == b.high and a.low == b.low and a.volume == b.volume and
      a.top == b.top and a.bottom == b.bottom and
      candleBodyWeight(bodyA, a.range) == candleBodyWeight(bodyB, b.range) and
      candleBottomWeight(a.bottom, bodyA, a.range) ==
        candleBottomWeight(b.bottom, bodyB, b.range))

let VolumeView = memo(defineComponent[VolumeProps, int]("StockVolume",
  proc(ctx: MountContext, p: VolumeProps): int = p.id,
  proc(ctx: ComponentContext, p: VolumeProps, m: int): UiDescription =
    host(segment(float64(p.volume) * 60 / 1100, color = p.color,
      key = "volume_" & $p.id, align = "end"))
  ), proc(a, b: VolumeProps): bool =
    a.id == b.id and a.volume == b.volume and a.color == b.color)

proc visibleExtremes(state: Stocks): (int, int) =
  if state.candles.len == 0 or state.windowSize <= 0: return (0, 0)
  let first = max(state.candles.len - state.windowSize, 0)
  var maxHigh = low(int)
  var minLow = high(int)
  for i in first ..< state.candles.len:
    let candle = state.candles[i]
    maxHigh = max(maxHigh, candle.high)
    minLow = min(minLow, candle.low)
  (maxHigh + 50, minLow - 50)

proc visibleBuckets(state: Stocks): seq[BucketInfo] =
  if state.candles.len == 0 or state.windowSize <= 0: return
  let first = max(state.candles.len - state.windowSize, 0)
  for i in first ..< state.candles.len:
    let candle = state.candles[i]
    let bucket = (candle.id - 1) div BucketSize
    if result.len == 0 or result[^1].bucket != bucket:
      result.add BucketInfo(bucket: bucket, firstId: candle.id,
        lastId: candle.id, high: candle.high, low: candle.low)
    else:
      let last = result.len - 1
      result[last].lastId = candle.id
      if candle.high > result[last].high: result[last].high = candle.high
      if candle.low < result[last].low: result[last].low = candle.low

let BucketGroupView = memo(defineComponent[BucketGroupProps, int]("StockBucketGroup",
  proc(ctx: MountContext, p: BucketGroupProps): int = p.bucket,
  proc(ctx: ComponentContext, p: BucketGroupProps, m: int): UiDescription =
    let count = p.lastId - p.firstId + 1
    let base = p.stocks.candles[0].id
    var candleItems: seq[UiDescription]
    for id in p.firstId .. p.lastId:
      let candle = p.stocks.candles[id - base]
      candleItems.add(component(CandleView, CandleProps(id: candle.id,
        opening: candle.opening, closing: candle.closing, high: candle.high,
        low: candle.low, volume: candle.volume, range: p.range,
        top: float64(p.high - candle.high),
        bottom: float64(candle.low - p.low)),
        key = "candle_" & $candle.id))
    if not p.isLast:
      candleItems.add(host(column(@[], "", style({"width": "0"}))))
    let scale = 200.0 / float64(p.highest - p.lowest)
    let topHeight = float64(p.highest - p.high) * scale
    let bottomHeight = float64(p.low - p.lowest) * scale -
      BucketSafetyPrice * scale
    let baseWidth = count - (if p.isLast: 1 else: 0)
    let bucketChildren: seq[UiDescription] = @[
      host(column(@[], "", style({"height": $topHeight}))),
      line(candleItems, "bucket_row_" & $p.bucket, 1, style({"height": "full"})),
      host(column(@[], "", style({"height": $bottomHeight})))
    ]
    hostShell(column(@[], "bucket_" & $p.bucket, style({"width": $baseWidth,
      "flex_grow": $count, "min_width": "0", "height": "200"})), bucketChildren)
  ), proc(a, b: BucketGroupProps): bool =
    a.bucket == b.bucket and a.firstId == b.firstId and a.lastId == b.lastId and
      a.high == b.high and a.low == b.low and a.highest == b.highest and
      a.lowest == b.lowest and a.range == b.range and a.isLast == b.isLast and
      a.stocks.layoutVersion == b.stocks.layoutVersion and
      a.stocks.symbolIndex == b.stocks.symbolIndex)

let VolumeGroupView = memo(defineComponent[VolumeGroupProps, int]("StockVolumeGroup",
  proc(ctx: MountContext, p: VolumeGroupProps): int = p.bucket,
  proc(ctx: ComponentContext, p: VolumeGroupProps, m: int): UiDescription =
    var children: seq[UiDescription]
    let base = p.stocks.candles[0].id
    for id in p.firstId .. p.lastId:
      let candle = p.stocks.candles[id - base]
      let color = if candle.closing >= candle.opening: Up else: Down
      children.add(component(VolumeView,
        VolumeProps(id: candle.id, volume: candle.volume, color: color),
        key = "vol_" & $candle.id))
    if not p.isLast:
      children.add(host(column(@[], "", style({"width": "0"}))))
    let count = p.lastId - p.firstId + 1
    let baseWidth = count - (if p.isLast: 1 else: 0)
    line(children, "vgroup_host_" & $p.bucket, 1,
      style({"width": $baseWidth, "flex_grow": $count, "min_width": "0"}))
  ), proc(a, b: VolumeGroupProps): bool =
    a.bucket == b.bucket and a.firstId == b.firstId and a.lastId == b.lastId and
      a.isLast == b.isLast and
      a.stocks.layoutVersion == b.stocks.layoutVersion and
      a.stocks.symbolIndex == b.stocks.symbolIndex)

let AxisView = memo(defineComponent[(int, int), int]("StockAxis",
  proc(ctx: MountContext, p: (int, int)): int = 0,
  proc(ctx: ComponentContext, p: (int, int), m: int): UiDescription =
    let (highest, lowest) = p
    var axis: seq[Node]
    for i in 0 .. 4:
      let axisLabel = view:
        label(decimal(highest - (highest - lowest) * i div 4))
      axis.add(axisLabel)
    host(stack(axis, "", 12, style({"width": "58", "height": "200"})))
  ), proc(a, b: (int, int)): bool = a == b)

proc symbolButton(state: Stocks; index: int): Node
proc windowButton(state: Stocks; count: int): Node
proc advance(state: Stocks; count = 1)

let ChartActions = memo(defineComponent[Stocks, int]("StockChartActions",
  proc(ctx: MountContext, p: Stocks): int = 0,
  proc(ctx: ComponentContext, p: Stocks, m: int): UiDescription =
    var buttons: seq[Node]
    for i in 0 .. 2:
      buttons.add(p.symbolButton(i))
    let quoteHint = view:
      label("合成行情 · 红涨绿跌")
    buttons.add(quoteHint)
    let tickButton = view:
      button("推进 1 帧"):
        key: "stock_tick"
        onClick(e): p.advance()
    buttons.add(tickButton)
    let batchButton = view:
      button("推进 50 帧"):
        key: "stock_batch"
        onClick(e): p.advance(50)
    buttons.add(batchButton)
    host(line(buttons))
  ), proc(a, b: Stocks): bool =
    a.symbolIndex == b.symbolIndex and a.model == b.model)

let ChartHeader = memo(defineComponent[Stocks, int]("StockChartHeader",
  proc(ctx: MountContext, p: Stocks): int = 0,
  proc(ctx: ComponentContext, p: Stocks, m: int): UiDescription =
    var sizes: seq[Node]
    for count in [60, 120, 240]:
      sizes.add(p.windowButton(count))
    var headerNodes: seq[Node] = @[title(Symbols[p.symbolIndex] & " / USD", "stock_symbol")]
    headerNodes.add(sizes)
    host(line(headerNodes))
  ), proc(a, b: Stocks): bool =
    a.symbolIndex == b.symbolIndex and a.windowSize == b.windowSize and
      a.model == b.model)

let StockHint = memo(defineComponent[int, int]("StockHint",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    host(label("切换数量可观察细柱密集排列；推进时保留最近 240 根。"))
  ), proc(a, b: int): bool = true)

let ChartView = memo(defineComponent[Stocks, int]("StockChart",
  proc(ctx: MountContext, p: Stocks): int = p.frame,
  proc(ctx: ComponentContext, p: Stocks, m: int): UiDescription =
    let first = p.candles.len - p.windowSize
    let (highest, lowest) = visibleExtremes(p)
    let priceRange = highest - lowest
    let latest = p.candles[^1]
    let visible = p.candles[first .. ^1]
    var candleItems, volumeItems: seq[UiDescription]
    let buckets = visibleBuckets(p)
    for index, info in buckets:
      let isLast = index == buckets.len - 1
      candleItems.add(component(BucketGroupView, BucketGroupProps(
        stocks: p, bucket: info.bucket, firstId: info.firstId,
        lastId: info.lastId, high: info.high, low: info.low,
        highest: highest, lowest: lowest, range: priceRange, isLast: isLast),
        key = "cgroup_" & $info.bucket))
      volumeItems.add(component(VolumeGroupView, VolumeGroupProps(
        stocks: p, bucket: info.bucket, firstId: info.firstId,
        lastId: info.lastId, isLast: isLast),
        key = "vgroup_" & $info.bucket))
    var averages: seq[Node]
    for period in [5, 20]:
      var sum = 0
      for candle in p.candles[^period .. ^1]:
        sum += candle.closing
      let averageLabel = view:
        label("MA" & $period & "  " & decimal(sum div period))
      averages.add(averageLabel)
    let axisStack = component(AxisView, (highest, lowest), key = "axis")
    let candlesRow = line(candleItems, "candles", 0, style({"height": "200", "min_width": "0"}))
    let volumesRow = line(volumeItems, "volumes", 0, style({"height": "60"}))
    stack(@[
      line(@[axisStack, candlesRow]),
      line(@[host(label("VOL")), volumesRow]),
      host(line(@[label("帧 " & $visible[0].id), label($visible.len & " 根 K 线"),
        label("帧 " & $latest.id)])),
      host(separator()),
      host(line(averages))
    ])
  ), proc(a, b: Stocks): bool =
    a.frame == b.frame and a.windowSize == b.windowSize and
      a.layoutVersion == b.layoutVersion and a.symbolIndex == b.symbolIndex and
      a.model == b.model)

proc makeCandle(state: Stocks; id, opening: int): Candle =
  let closing = max(opening + (id * 37 + state.symbolIndex * 17) mod 101 - 48,
                    5000)
  Candle(id: id, opening: opening, closing: closing,
         high: max(opening, closing) + 15 + id mod 7 * 6,
         low: min(opening, closing) - 12 - id mod 5 * 8,
         volume: 200 + id * 71 mod 900)

proc resetInto(state: var Stocks) =
  state.candles.setLen(0)
  var price = 10000 + state.symbolIndex * 3500
  for id in 1 .. 240:
    let candle = state.makeCandle(id, price)
    state.candles.add(candle)
    price = candle.closing
  state.frame = 0
  inc state.layoutVersion

proc reset(state: Stocks) =
  state.edit(proc(v: var Stocks) = resetInto(v))

proc newStocks*(windowSize = 120): Stocks =
  if windowSize notin [60, 120, 240]:
    fail("unsupported candle window")
  result = Stocks(windowSize: windowSize)
  resetInto(result)

proc advanceInto(state: var Stocks; count: int) =
  for i in 0 ..< count:
    let last = state.candles[^1]
    state.candles.add(state.makeCandle(last.id + 1, last.closing))
  if state.candles.len > 240:
    state.candles = state.candles[^240 .. ^1]
  state.frame += count

proc advance(state: Stocks; count: int) =
  state.edit(proc(v: var Stocks) = advanceInto(v, count))

proc symbolButton(state: Stocks; index: int): Node =
  view:
    button(Symbols[index]):
      key: "stock_symbol_" & $index
      variant: (if state.symbolIndex == index: "primary" else: "outline")
      onClick(e):
        state.edit(proc(v: var Stocks) =
          (v.symbolIndex = index; resetInto(v)))

proc windowButton(state: Stocks; count: int): Node =
  view:
    button($count):
      key: "stock_window_" & $count
      variant: (if state.windowSize == count: "primary" else: "ghost")
      onClick(e): state.edit(proc(v: var Stocks) = v.windowSize = count)

proc render*(state: Stocks): UiDescription =
  let latest = state.candles[^1]
  let (highest, lowest) = visibleExtremes(state)
  var quotes: seq[Node]
  for i, pair in [("最新价", decimal(latest.closing)),
                  ("区间最高", decimal(highest - 50)),
                  ("区间最低", decimal(lowest + 50)),
                  ("本帧成交量", $latest.volume)]:
    let quoteCard = view:
      card:
        key: "quote_" & $i
        styles: grow()
        label(pair[0])
        title(pair[1]):
          size: 26
    quotes.add(quoteCard)
  var book = views:
    title("模拟盘口 / 十档"):
      size: 16
    line:
      label("价格")
      label("数量")
  for level in countdown(10, 1):
    let askRow = view:
      line:
        key: "ask_" & $level
        text(decimal(latest.closing + level * 5)):
          styles: {"color": Up}
        label($(latest.volume + level * 43))
    book.add(askRow)
  let divider = view:
    separator()
  book.add(divider)
  let currentPrice = view:
    title(decimal(latest.closing)):
      size: 22
  book.add(currentPrice)
  for level in 1 .. 10:
    let bidRow = view:
      line:
        key: "bid_" & $level
        text(decimal(latest.closing - level * 5)):
          styles: {"color": Down}
        label($(latest.volume + level * 29))
    book.add(bidRow)
  let chartChildren: seq[UiDescription] = @[
    component(ChartHeader, state, key = "chart_header"),
    host(label("开 " & decimal(latest.opening) & "  高 " & decimal(latest.high) &
      "  低 " & decimal(latest.low) & "  收 " & decimal(latest.closing), "stock_ohlc")),
    host(separator()),
    component(ChartView, state, key = "chart_" & $state.windowSize & "_" & $state.layoutVersion),
    component(StockHint, 0, key = "chart_hint")
  ]
  let chartCard = card(chartChildren, "stock_chart", grow())
  let orderBook = host(card(book, "order_book", style({"width": "210"})))
  let bodyRow = line(@[chartCard, orderBook])
  let footer = host(line(@[
    label("已推进帧数"),
    text($state.frame, "stock_frame"),
    button("重置行情", proc(e: Event) = state.reset(), key = "stock_reset")]))
  page("行情实验室", "模拟 OHLC 与成交量，测试密集图元、盘口列表和连续数据替换。",
    @[component(ChartActions, state, key = "actions"), host(line(quotes)), bodyRow, footer],
    height = 1030)
