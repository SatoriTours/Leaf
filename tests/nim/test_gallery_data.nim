import std/[unittest, strutils, tables, math, algorithm]
import leaf
import leaf/host_session

import leaf/[backend, native_layout, styles]

type
  RefCandle = object
    id, opening, closing, high, low, volume: int
  RefMarket = object
    symbolIndex, windowSize, frame: int
    candles: seq[RefCandle]
  StockLayout = object
    boxes: Table[NodeHandle, DipRect]
    clips: Table[NodeHandle, DipRect]
    keys: Table[NodeHandle, string]
    parents: Table[NodeHandle, NodeHandle]
    orders: Table[NodeHandle, int]
    backgrounds: Table[NodeHandle, string]
    children: Table[NodeHandle, seq[NodeHandle]]

proc makeRefCandle(id, opening, symbol: int): RefCandle =
  let closing = max(opening + (id * 37 + symbol * 17) mod 101 - 48, 5000)
  RefCandle(id: id, opening: opening, closing: closing,
    high: max(opening, closing) + 15 + id mod 7 * 6,
    low: min(opening, closing) - 12 - id mod 5 * 8,
    volume: 200 + id * 71 mod 900)

proc resetMarket(market: var RefMarket, symbol: int) =
  market.symbolIndex = symbol
  market.candles.setLen(0)
  var price = 10000 + symbol * 3500
  for id in 1 .. 240:
    let candle = makeRefCandle(id, price, symbol)
    market.candles.add(candle)
    price = candle.closing
  market.frame = 0

proc newRefMarket(windowSize = 240): RefMarket =
  result.windowSize = windowSize
  resetMarket(result, 0)

proc advanceMarket(market: var RefMarket, count: int) =
  for i in 0 ..< count:
    let last = market.candles[^1]
    market.candles.add(makeRefCandle(last.id + 1, last.closing, market.symbolIndex))
  if market.candles.len > 240:
    market.candles = market.candles[^240 .. ^1]
  market.frame += count

proc applyRefOp(market: var RefMarket, op: string) =
  case op
  of "stock_tick": advanceMarket(market, 1)
  of "stock_batch": advanceMarket(market, 50)
  of "stock_window_60": market.windowSize = 60
  of "stock_window_120": market.windowSize = 120
  of "stock_window_240": market.windowSize = 240
  of "stock_symbol_0": resetMarket(market, 0)
  of "stock_symbol_1": resetMarket(market, 1)
  of "stock_symbol_2": resetMarket(market, 2)
  of "stock_reset": resetMarket(market, market.symbolIndex)
  else: discard

proc zeroMeasure(entity: MountedEntity, available: DipSize): DipSize =
  DipSize(width: 0, height: 0)

proc buildStockLayout(root: MountedNode): StockLayout =
  var entities: Table[NodeHandle, MountedEntity]
  var serial = 0'u64
  var pending = @[(root, NoHandle, 0)]
  while pending.len > 0:
    let (node, parent, index) = pending.pop()
    inc serial
    let handle = NodeHandle(serial)
    result.keys[handle] = node.node.key
    result.parents[handle] = parent
    result.orders[handle] = index
    result.backgrounds[handle] = node.node.styles.getOrDefault("background", "")
    entities[handle] = MountedEntity(handle: handle, parent: parent,
      index: index, nodeId: $serial, kind: node.node.kind,
      props: normalizeProps(node.node))
    for i in countdown(node.children.high, 0):
      pending.add((node.children[i], handle, i))
  let boxes = layoutTree(entities, DipSize(width: 1240, height: 900), zeroMeasure)
  for box in boxes:
    result.boxes[box.handle] = box.rect
    result.clips[box.handle] = box.clip
  for handle, parent in result.parents:
    if parent != NoHandle: result.children.mgetOrPut(parent, @[]).add(handle)
  let orders = result.orders
  for parent, kids in result.children.mpairs:
    kids.sort(proc(a, b: NodeHandle): int =
      cmp(orders[a], orders[b]))

proc handleFor(layout: StockLayout, key: string): NodeHandle =
  for handle, value in layout.keys:
    if value == key: return handle
  fail("missing layout key: " & key)

proc boxFor(layout: StockLayout, key: string): DipRect =
  layout.boxes.getOrDefault(layout.handleFor(key))

proc kids(layout: StockLayout, handle: NodeHandle): seq[NodeHandle] =
  layout.children.getOrDefault(handle)

var oracleUnitBodies = 0
var oracleDojis = 0
var oracleBucketLows = 0

proc assertVisible(layout: StockLayout, handle: NodeHandle, label: string) =
  let rect = layout.boxes[handle]
  let clip = layout.clips[handle]
  check rect.width > 1e-6 and rect.height > 1e-6
  check clip.width > 1e-6 and clip.height > 1e-6
  if not (rect.x >= clip.x - 1e-5 and rect.y >= clip.y - 1e-5 and
      rect.x + rect.width <= clip.x + clip.width + 1e-5 and
      rect.y + rect.height <= clip.y + clip.height + 1e-5):
    echo label, " rect=", rect, " clip=", clip
  check rect.x >= clip.x - 1e-5 and rect.y >= clip.y - 1e-5
  check rect.x + rect.width <= clip.x + clip.width + 1e-5
  check rect.y + rect.height <= clip.y + clip.height + 1e-5

proc bucketBounds(vis: seq[RefCandle], firstId, lastId: int): (int, int) =
  var high = low(int)
  var low = high(int)
  for candle in vis:
    if candle.id < firstId or candle.id > lastId: continue
    high = max(high, candle.high)
    low = min(low, candle.low)
  (high, low)

proc checkStockOracle(rt: Runtime, market: RefMarket, label: string) =
  let layout = buildStockLayout(rt.snapshot.root)
  let row = layout.boxFor("candles")
  check abs(row.height - 200.0) < 1e-6
  let vis = market.candles[^market.windowSize .. ^1]
  let n = vis.len
  var highest = low(int)
  var lowest = high(int)
  for candle in vis:
    highest = max(highest, candle.high)
    lowest = min(lowest, candle.low)
  highest += 50
  lowest -= 50
  let scale = 200.0 / float64(highest - lowest)
  let width = row.width
  let candleWidth = (width - float64(n - 1)) / float64(n)
  let pitch = (width + 1.0) / float64(n)
  let vrow = layout.boxFor("volumes")
  let vwidth = vrow.width
  let volumeWidth = (vwidth - float64(n - 1)) / float64(n)
  let volumePitch = (vwidth + 1.0) / float64(n)
  var candleKeys = 0
  var volumeKeys = 0
  for handle, key in layout.keys:
    if key.startsWith("candle_"): inc candleKeys
    if key.startsWith("volume_"): inc volumeKeys
  check candleKeys == n
  check volumeKeys == n
  for index, candle in vis:
    let candleColor = if candle.closing >= candle.opening: "#F87171" else: "#5EEAD4"
    let upperPrice = candle.high - max(candle.opening, candle.closing)
    let bodyPrice = abs(candle.opening - candle.closing)
    let lowerPrice = min(candle.opening, candle.closing) - candle.low
    let topExpected = float64(highest - candle.high) * scale
    let upperExpected = float64(upperPrice) * scale
    let bodyExpected = max(float64(bodyPrice) * scale, 1.0)
    let lowerExpected = float64(lowerPrice) * scale
    let bottomExpected = topExpected + upperExpected + bodyExpected + lowerExpected
    let bucket = (candle.id - 1) div 16
    let (bucketHighForCandle, bucketLowForCandle) = bucketBounds(vis,
      max(vis[0].id, bucket * 16 + 1), min(vis[^1].id, bucket * 16 + 16))
    if candle.low == bucketLowForCandle: inc oracleBucketLows
    if bodyPrice == 0: inc oracleDojis
    elif float64(bodyPrice) * scale < 1.0: inc oracleUnitBodies
    let outer = layout.handleFor("candle_" & $candle.id)
    let outerBox = layout.boxes[outer]
    check abs(outerBox.x - (row.x + float64(index) * pitch)) < 1e-5
    check abs(outerBox.width - candleWidth) < 1e-5
    let bucketRowHeight = float64(bucketHighForCandle - bucketLowForCandle) * scale +
      50.0 * scale
    check outerBox.height > 0
    check abs(outerBox.height - bucketRowHeight) < 1e-5
    assertVisible(layout, outer, label & " candle outer " & $candle.id)
    let outerKids = layout.kids(outer)
    check outerKids.len == 5
    let upperHandle = outerKids[1]
    let bodyHandle = outerKids[2]
    let lowerHandle = outerKids[3]
    let topRelative = layout.boxes[upperHandle].y - row.y
    let bottomRelative = layout.boxes[lowerHandle].y +
      layout.boxes[lowerHandle].height - row.y
    let upperBox = layout.boxes[upperHandle]
    let bodyBox = layout.boxes[bodyHandle]
    let lowerBox = layout.boxes[lowerHandle]
    check abs(topRelative - topExpected) < 1e-5
    check abs(bottomRelative - bottomExpected) < 1e-5
    check abs(upperBox.height - upperExpected) < 1e-5
    check abs(bodyBox.height - bodyExpected) < 1e-5
    check abs(lowerBox.height - lowerExpected) < 1e-5
    check abs(bodyBox.width - candleWidth) < 1e-5
    check abs(upperBox.width - 1.0) < 1e-5
    check abs(lowerBox.width - 1.0) < 1e-5
    check layout.backgrounds[bodyHandle] == candleColor
    check layout.backgrounds[upperHandle] == candleColor
    check layout.backgrounds[lowerHandle] == candleColor
    assertVisible(layout, upperHandle, label & " upper " & $candle.id)
    assertVisible(layout, bodyHandle, label & " body " & $candle.id)
    assertVisible(layout, lowerHandle, label & " lower " & $candle.id)
    let volumeKey = "volume_" & $candle.id
    let volumeBox = layout.boxFor(volumeKey)
    check abs(volumeBox.x - (vrow.x + float64(index) * volumePitch)) < 1e-5
    check abs(volumeBox.width - volumeWidth) < 1e-5
    check abs(volumeBox.height - float64(candle.volume) * 60 / 1100) < 1e-5
    check abs(volumeBox.y - vrow.y) < 1e-5
    assertVisible(layout, layout.handleFor(volumeKey), label & " volume " & $candle.id)
    check layout.backgrounds[layout.handleFor(volumeKey)] == candleColor
  let firstId = vis[0].id
  let lastId = vis[^1].id
  for bucket in (firstId - 1) div 16 .. (lastId - 1) div 16:
    let bucketFirst = max(firstId, bucket * 16 + 1)
    let bucketLast = min(lastId, bucket * 16 + 16)
    let (bucketHigh, bucketLow) = bucketBounds(vis, bucketFirst, bucketLast)
    let bucketBox = layout.boxFor("bucket_" & $bucket)
    check abs(bucketBox.height - 200.0) < 1e-5
    let bucketKids = layout.kids(layout.handleFor("bucket_" & $bucket))
    check bucketKids.len == 3
    let expected = [
      float64(highest - bucketHigh) * scale,
      float64(bucketHigh - bucketLow) * scale + 50.0 * scale,
      float64(bucketLow - lowest) * scale - 50.0 * scale
    ]
    assertVisible(layout, layout.handleFor("bucket_" & $bucket),
      label & " bucket " & $bucket)
    for i in 0 .. 2:
      check expected[i] >= -1e-6
      check abs(layout.boxes[bucketKids[i]].height - expected[i]) < 1e-5

import ../../example/[main, stocks, reports, chat]

proc click(rt: Runtime, key: string) = discard rt.dispatch(key, Event(kind: click))
proc change(rt: Runtime, key, value: string) = discard rt.dispatch(key, Event(kind: change, value: value))
proc checked(rt: Runtime, key: string, value: bool) = discard rt.dispatch(key, Event(kind: change, checked: value))
proc keyed(root: MountedNode, prefix: string): seq[MountedNode] =
  if root.node.key.startsWith(prefix): result.add(root)
  for child in root.children: result.add(keyed(child, prefix))
proc keyed(rt: Runtime, prefix: string): seq[MountedNode] = keyed(rt.snapshot.root, prefix)
proc value(rt: Runtime, key: string): string = rt.find(key).node.text

suite "Seven-page Nim market and report data behavior":
  test "240 candle geometry has a common 200 pixel baseline":
    let rt = newRuntime(stocksApp())
    let market = newRefMarket(240)
    check rt.keyed("candle_").len == 240
    checkStockOracle(rt, market, "standalone window240 baseline")
  test "stock history remains bounded after batch and reset":
    let rt = newRuntime(galleryApp("stocks"))
    rt.click("stock_batch"); rt.click("stock_window_240")
    check rt.value("stock_frame") == "50"
    check rt.keyed("candle_").len == 240
    check rt.find("candle_290") != nil
    rt.click("stock_tick"); rt.click("stock_reset")
    check rt.value("stock_frame") == "0"
  test "symbols have independent reset price data":
    let rt = newRuntime(galleryApp("stocks"))
    rt.click("stock_symbol_1")
    check rt.value("stock_symbol") == "NOVA / USD"
    rt.click("stock_symbol_2")
    check rt.value("stock_symbol") == "LUMA / USD"
    rt.click("stock_symbol_0")
    check rt.value("stock_symbol") == "Leaf / USD"
  test "full report builds a viewport of 1000 rows and reaches tail":
    let rt = newRuntime(galleryApp("reports"))
    rt.click("report_size_1000"); rt.checked("report_full", true)
    check rt.find("report_rows").node.listSource.len == 1000
    discard rt.materialize("report_rows", 990, 1000)
    check rt.keyed("record_").len == 12
    check rt.stats.mountedNodes < 1000
    check rt.value("report_matches") == "1000"
    check rt.find("report_next").node.disabled
  test "paged and virtual orders keep the same keys, cells and styles":
    let rt = newRuntime(galleryApp("reports"))
    defer: rt.closeRuntime()
    let paged = rt.keyed("record_")[0]
    rt.checked("report_full", true)
    discard rt.materialize("report_rows", 0, 1)
    let virtual = rt.keyed("record_")[0]
    check virtual.node.key == paged.node.key
    check virtual.node.styles == paged.node.styles
    require virtual.children.len == 6 and paged.children.len == 6
    for i, cell in virtual.children:
      let other = paged.children[i].node
      check cell.node.kind == other.kind
      check cell.node.text == other.text
      check cell.node.styles == other.styles
      check cell.node.attributes == other.attributes
  test "pagination and empty filtering reset range":
    let rt = newRuntime(galleryApp("reports"))
    rt.click("report_next")
    check rt.value("report_range") == "51–100 / 500"
    rt.change("report_search", "不存在")
    check rt.value("report_matches") == "0"
    check rt.value("report_range") == "0–0 / 0"
    check rt.find("report_empty") != nil
  test "paid and refunded totals are integer cents":
    let rt = newRuntime(galleryApp("reports"))
    rt.change("report_search", "ORD-00003")
    check rt.value("report_matches") == "1"
    check rt.value("report_revenue") == "¥103.73"
    check rt.value("report_refunds") == "¥0.00"
    rt.change("report_search", "ORD-00002")
    check rt.value("report_revenue") == "¥0.00"
    check rt.value("report_refunds") == "¥95.82"
  test "report status and sort affect displayed rows":
    let rt = newRuntime(galleryApp("reports"))
    rt.click("report_size_100"); rt.click("report_paid")
    check rt.value("report_matches") == "33"
    let descending = rt.keyed("record_")
    check descending[0].children[4].node.text == "已支付"
    check parseFloat(descending[0].children[3].node.text.replace("¥", "")) > parseFloat(descending[^1].children[3].node.text.replace("¥", ""))
    rt.click("report_sort")
    let ascending = rt.keyed("record_")
    check parseFloat(ascending[0].children[3].node.text.replace("¥", "")) < parseFloat(ascending[^1].children[3].node.text.replace("¥", ""))
  test "refresh clamps a filtered last page when results shrink":
    let rt = newRuntime(galleryApp("reports"))
    rt.click("report_size_1000"); rt.change("report_search", "华"); rt.click("report_pending")
    for i in 0..<5: rt.click("report_next")
    check rt.value("report_range") == "251–251 / 251"
    rt.click("report_refresh")
    check rt.value("report_range") == "201–249 / 249"
    check rt.keyed("record_").len == 49
    check rt.find("report_next").node.disabled
  test "standalone entries start at large data settings":
    let stock = newRuntime(stocksApp())
    check stock.keyed("candle_").len == 240
    let report = newRuntime(reportsApp())
    check report.find("report_rows").node.listSource.len == 1000
    discard report.materialize("report_rows", 0, 10)
    check report.keyed("record_").len == 12

  test "chat ignores whitespace and sends trimmed Chinese on Enter":
    let rt = newRuntime(galleryApp("chat"))
    rt.change("chat_draft", "   ")
    discard rt.dispatch("chat_draft", Event(kind: submit))
    check rt.value("chat_total") == "80"
    rt.change("chat_draft", "  你好，Nim  ")
    discard rt.dispatch("chat_draft", Event(kind: submit))
    check rt.value("chat_total") == "81"
    check rt.value("message_body_1_81") == "你好，Nim"
    check rt.value("chat_draft") == ""
  test "chat retains independent drafts across conversations and pages":
    let rt = newRuntime(galleryApp("chat"))
    rt.change("chat_draft", "第一份草稿"); rt.click("conversation_2")
    rt.change("chat_draft", "第二份草稿"); rt.click("nav_dashboard"); rt.click("nav_chat")
    check rt.value("chat_draft") == "第二份草稿"
    rt.click("conversation_1")
    check rt.value("chat_draft") == "第一份草稿"
  test "chat batch and broadcast preserve pagination and unread counts":
    let rt = newRuntime(galleryApp("chat"))
    rt.click("chat_batch")
    check rt.value("chat_total") == "180"
    check rt.value("chat_rendered") == "50"
    rt.click("chat_broadcast")
    check rt.value("unread_1") == "0"
    check rt.value("unread_2") == "1"
    rt.click("conversation_2")
    check rt.value("unread_2") == "0"
    check rt.value("chat_total") == "21"
  test "chat full source stays bounded and survives unrelated draft edits":
    let rt = newRuntime(galleryApp("chat"))
    rt.click("chat_stress"); rt.checked("chat_full", true); rt.click("chat_incoming")
    let source = rt.find("message_list").node.listSource
    check source.len == 1000
    check rt.value("chat_total") == "1000"
    discard rt.materialize("message_list", 0, 10)
    check rt.keyed("message_body_").len == 12
    check rt.find("message_body_1_1001") != nil
    rt.change("chat_draft", "stable")
    check rt.find("message_list").node.listSource == source
    discard rt.materialize("message_list", 0, 10)
    check rt.find("message_body_1_1001") != nil
  test "chat historical loading preserves earlier position and latest action":
    let rt = newRuntime(galleryApp("chat"))
    rt.click("chat_older"); rt.click("chat_load")
    check rt.value("chat_total") == "280"
    check rt.find("message_body_1_-199") != nil
    check not rt.find("chat_latest").node.disabled
    rt.click("chat_latest")
    check rt.find("message_body_1_80") != nil
    check rt.find("chat_latest").node.disabled
  test "negative message IDs use historical timestamps and Unicode bodies":
    let rt = newRuntime(galleryApp("chat"))
    rt.click("chat_load"); rt.checked("chat_newest", false)
    let rows = rt.find("message_list").children
    check rows[0].node.key == "message_1_-169"
    for i, clock in ["06:11", "06:12", "06:13"]:
      check ("07-15 " & clock) in rows[i].children[0].children[0].node.text
      check rows[i].children[0].children[1].node.text.len > 0
  test "standalone chat starts with a viewport of 1000 messages":
    let rt = newRuntime(chatApp())
    check rt.find("message_list").node.listSource.len == 1000
    discard rt.materialize("message_list", 0, 10)
    check rt.keyed("message_body_").len == 12

suite "Optimized gallery apps retain transactional and visual behavior":
  test "stock tick rejection does not leak and next tick updates spacers":
    var reject = false
    let rt = newRuntime(stocksApp())
    let session = attachHostSession(rt, HostConsumer(sessionId: 99105,
      prepare: proc(batch: HostBatch) = discard,
      apply: proc() =
        if reject: fail("probe rejects stock tick"),
      accept: proc(revision: uint64) {.raises: [].} = discard,
      discardPrepared: proc() {.raises: [].} = discard))
    discard rt.dispatch("stock_window_240", Event(kind: click))
    reject = true
    expect UiError: rt.click("stock_tick")
    check rt.value("stock_frame") == "0"
    check rt.find("candle_240") != nil
    reject = false
    rt.click("stock_tick")
    check rt.value("stock_frame") == "1"
    check rt.find("candle_241") != nil
    check rt.keyed("candle_").len == 240
    session.close()

  test "report refresh updates daily chart snapshot values":
    let rt = newRuntime(reportsApp())
    let before = parseFloat(rt.find("daily_0").children[0].node.styles["height"])
    check before > 1
    rt.click("report_refresh")
    let after = parseFloat(rt.find("daily_0").children[0].node.styles["height"])
    check after > 1
    check after != before
    discard rt.materialize("report_rows", 0, 10)
    check rt.keyed("record_").len == 12

  test "chat broadcast rejection and acceptance preserve all unread state":
    var reject = false
    let rt = newRuntime(chatApp())
    let session = attachHostSession(rt, HostConsumer(sessionId: 99106,
      prepare: proc(batch: HostBatch) = discard,
      apply: proc() =
        if reject: fail("probe rejects chat broadcast"),
      accept: proc(revision: uint64) {.raises: [].} = discard,
      discardPrepared: proc() {.raises: [].} = discard))
    reject = true
    expect UiError: rt.click("chat_broadcast")
    check rt.value("unread_2") == "0"
    check rt.value("chat_total") == "1000"
    reject = false
    rt.click("chat_broadcast")
    check rt.value("unread_2") == "1"
    check rt.value("chat_total") == "1000"
    session.close()

suite "Round 2 pure stock data and cache isolation":
  test "stock geometry matches baseline math oracle across windows symbols extremes and reset":
    let rt = newRuntime(stocksApp())
    var market = newRefMarket(240)
    proc applyOp(op: string) =
      discard rt.dispatch(op, Event(kind: click))
      applyRefOp(market, op)
    checkStockOracle(rt, market, "initial")
    applyOp("stock_window_120")
    checkStockOracle(rt, market, "window120")
    applyOp("stock_tick")
    checkStockOracle(rt, market, "window120 tick single boundary")
    applyOp("stock_window_60")
    applyOp("stock_tick")
    applyOp("stock_tick")
    checkStockOracle(rt, market, "window60 ticks")
    applyOp("stock_window_240")
    checkStockOracle(rt, market, "window240 after ticks")
    for i in 0 ..< 20:
      applyOp("stock_tick")
    checkStockOracle(rt, market, "20 ticks crossing extremes and buckets")
    applyOp("stock_batch")
    checkStockOracle(rt, market, "batch50")
    applyOp("stock_symbol_1")
    checkStockOracle(rt, market, "symbol1")
    applyOp("stock_symbol_2")
    applyOp("stock_window_60")
    checkStockOracle(rt, market, "symbol2 window60")
    applyOp("stock_reset")
    checkStockOracle(rt, market, "reset")
    check oracleUnitBodies > 0
    check oracleDojis > 0
    check oracleBucketLows > 0
    rt.closeRuntime()

  test "rejected stock operations followed by different actions match baseline oracle":
    var reject = false
    let rt = newRuntime(stocksApp())
    var market = newRefMarket(240)
    let session = attachHostSession(rt, HostConsumer(sessionId: 99107,
      prepare: proc(batch: HostBatch) = discard,
      apply: proc() =
        if reject: fail("probe rejects stock operation"),
      accept: proc(revision: uint64) {.raises: [].} = discard,
      discardPrepared: proc() {.raises: [].} = discard))
    proc applyOp(op: string) =
      discard rt.dispatch(op, Event(kind: click))
      applyRefOp(market, op)
    checkStockOracle(rt, market, "before rejects")
    reject = true
    expect UiError: rt.click("stock_tick")
    reject = false
    applyOp("stock_window_60")
    checkStockOracle(rt, market, "after rejected tick window60")
    reject = true
    expect UiError: rt.click("stock_symbol_2")
    reject = false
    applyOp("stock_tick")
    checkStockOracle(rt, market, "after rejected symbol tick")
    reject = true
    expect UiError: rt.click("stock_reset")
    reject = false
    applyOp("stock_batch")
    checkStockOracle(rt, market, "after rejected reset batch")
    session.close()
    rt.closeRuntime()

  test "report filter refresh and pagination fallback stay consistent":
    let rt = newRuntime(reportsApp())
    rt.click("report_paid")
    check rt.value("report_matches") == "333"
    rt.click("report_refresh")
    check rt.value("report_matches") == "333"
    rt.click("report_pending")
    check rt.value("report_matches") == "333"
    rt.click("report_refunded")
    check rt.value("report_matches") == "334"
    rt.click("report_all")
    check rt.value("report_matches") == "1000"
    rt.checked("report_full", false)
    check rt.value("report_range") == "1–50 / 1000"
    rt.click("report_next")
    check rt.value("report_range") == "51–100 / 1000"
    rt.click("report_paid")
    check rt.value("report_range") == "1–50 / 333"
    rt.click("report_next")
    check rt.value("report_range") == "51–100 / 333"
    rt.click("report_refresh")
    check rt.value("report_matches") == "334"
    check rt.value("report_range") == "51–100 / 334"
    rt.checked("report_full", true)
    check rt.value("report_range") == "1–334 / 334"
    discard rt.materialize("report_rows", 0, 10)
    let rows = rt.keyed("record_")
    check rows.len == 12
    for row in rows:
      check row.children[4].node.text == "已支付"
    check parseFloat(rows[0].children[3].node.text.replace("¥", "")) >=
      parseFloat(rows[10].children[3].node.text.replace("¥", ""))
    rt.click("report_all")
    check rt.value("report_matches") == "1000"
    check rt.value("report_range") == "1–1000 / 1000"
    rt.click("report_size_1000")
    check rt.value("report_matches") == "1000"

  test "report rejected refresh keeps accepted snapshot data isolated":
    var reject = false
    let rt = newRuntime(reportsApp())
    let session = attachHostSession(rt, HostConsumer(sessionId: 99109,
      prepare: proc(batch: HostBatch) = discard,
      apply: proc() =
        if reject: fail("probe rejects report refresh"),
      accept: proc(revision: uint64) {.raises: [].} = discard,
      discardPrepared: proc() {.raises: [].} = discard))
    let revenue = rt.value("report_revenue")
    let matches = rt.value("report_matches")
    let daily = rt.find("daily_0").children[0].node.styles["height"]
    reject = true
    expect UiError: rt.click("report_refresh")
    expect UiError: rt.click("report_paid")
    check rt.value("report_revenue") == revenue
    check rt.value("report_matches") == matches
    check rt.find("daily_0").children[0].node.styles["height"] == daily
    reject = false
    rt.click("report_paid")
    check rt.value("report_matches") == "333"
    session.close()

  test "chat rejected incoming and broadcast cannot leak custom send body":
    var reject = false
    let rt = newRuntime(chatApp())
    let session = attachHostSession(rt, HostConsumer(sessionId: 99108,
      prepare: proc(batch: HostBatch) = discard,
      apply: proc() =
        if reject: fail("probe rejects chat operation"),
      accept: proc(revision: uint64) {.raises: [].} = discard,
      discardPrepared: proc() {.raises: [].} = discard))
    reject = true
    expect UiError: rt.click("chat_incoming")
    check rt.value("chat_total") == "1000"
    check rt.value("chat_draft") == ""
    reject = false
    rt.change("chat_draft", "  自定义草稿正文  ")
    check rt.value("chat_draft") == "  自定义草稿正文  "
    rt.click("chat_send")
    discard rt.materialize("message_list", 0, 10)
    check rt.value("chat_total") == "1000"
    check rt.value("message_body_1_1001") == "自定义草稿正文"
    check rt.value("chat_draft") == ""
    check rt.value("unread_1") == "0"
    check rt.value("unread_2") == "0"
    reject = true
    expect UiError: rt.click("chat_broadcast")
    check rt.value("unread_2") == "0"
    reject = false
    rt.change("chat_draft", "第二次自定义")
    rt.click("chat_send")
    discard rt.materialize("message_list", 0, 10)
    check rt.value("message_body_1_1002") == "第二次自定义"
    check rt.value("chat_draft") == ""
    check rt.value("unread_2") == "0"
    rt.click("chat_broadcast")
    discard rt.materialize("message_list", 0, 10)
    check rt.value("unread_2") == "1"
    check rt.value("unread_1") == "0"
    session.close()
    rt.closeRuntime()
