import std/[strutils, algorithm, unicode, tables]
import ../ui

type
  Status = enum
    paid, pending, refunded
  Filter = enum
    rfAll, rfPaid, rfPending, rfRefunded
  Record = object
    id, amount: int
    status: Status
  Selection = tuple[revision, count: int, query: string, filter: Filter,
                    descending: bool]
  Reports* = ref object
    rowCount, revision, offset: int
    records, selected: seq[Record]
    query: string
    filter: Filter
    descending, renderAll, selectedValid: bool
    signature: Selection
    revenue, refunds: int
    daily: array[28, int]
    regional: array[4, int]
    model*: State[Reports]


proc snapshotReports*(state: Reports): Reports =
  result = Reports(rowCount: state.rowCount, revision: state.revision,
    offset: state.offset, query: state.query, filter: state.filter,
    descending: state.descending, renderAll: state.renderAll,
    selectedValid: state.selectedValid, signature: state.signature,
    revenue: state.revenue, refunds: state.refunds,
    daily: state.daily, regional: state.regional,
    records: state.records, selected: state.selected)

proc select(state: Reports)

proc edit*(state: Reports, change: proc(v: var Reports)) =
  discard state.model.update(proc(current: Reports): Reports =
    result = current
    change(result)
    result.select())
const
  Regions = ["华东", "华北", "华南", "西南"]
const
  Customers = ["林晓", "陈宁", "周然", "王禾", "许安"]
const
  StatusLabels = ["已支付", "待支付", "已退款"]
const
  Variants = ["success", "warning", "danger"]
const
  PageSize = 50
proc recordCode(id: int): string = "ORD-" & align($id, 5, '0')
proc recordCustomer(id: int): string = Customers[id mod 5]
proc recordRegion(id: int): string = Regions[id mod 4]
proc recordDay(id: int): int = id mod 28 + 1

proc generateInto(state: var Reports) =
  state.records.setLen(state.rowCount)
  for id in 1 .. state.rowCount:
    state.records[id - 1] = Record(id: id, amount: 8000 +
        (id * 791 + state.revision * 937) mod 240000,
      status: Status((id + state.revision) mod 3))

proc newReports*(rowCount = 500; renderAll = false): Reports =
  if rowCount notin [100, 500, 1000]:
    fail("unsupported report size")
  result = Reports(rowCount: rowCount, renderAll: renderAll, descending: true)
  result.generateInto()
  result.select()

proc select(state: Reports) =
  let signature: Selection = (state.revision, state.rowCount, state.query,
                              state.filter, state.descending)
  if state.selectedValid and state.signature == signature:
    return
  state.selected.setLen(0)
  let needle = unicode.toLower(strutils.strip(state.query))
  for record in state.records:
    if state.filter != rfAll and ord(record.status) != ord(state.filter) - 1:
      continue
    if needle.len == 0 or
        needle in unicode.toLower(recordCode(record.id) & " " &
        recordCustomer(record.id) & " " & recordRegion(record.id) & " " &
        StatusLabels[ord(record.status)]):
      state.selected.add(record)
  if state.descending:
    state.selected.sort(proc(a, b: Record): int = cmp(b.amount, a.amount))
  else:
    state.selected.sort(proc(a, b: Record): int = cmp(a.amount, b.amount))
  state.revenue = 0
  state.refunds = 0
  state.daily = default(array[28, int])
  state.regional = default(array[4, int])
  for record in state.selected:
    if record.status == paid:
      state.revenue += record.amount
      state.daily[record.id mod 28] += record.amount
      state.regional[record.id mod 4] += record.amount
    elif record.status == refunded:
      state.refunds += record.amount
  state.signature = signature
  state.selectedValid = true

proc refreshInto(state: var Reports) =
  inc state.revision
  state.generateInto()
  state.select()
  let lastOffset = if state.selected.len == 0:
    0
  else:
    (state.selected.len - 1) div PageSize * PageSize
  state.offset = min(state.offset, lastOffset)

proc refresh(state: Reports) =
  state.edit(proc(v: var Reports) = refreshInto(v))

proc sizeButton(state: Reports; count: int): Node =
  view:
    button($count & " 行"):
      key: "report_size_" & $count
      variant: (if state.rowCount == count: "primary" else: "outline")
      onClick(e): state.edit(proc(v: var Reports) =
        (v.rowCount = count; v.offset = 0; generateInto(v)))

proc filterButton(state: Reports; filter: Filter): Node =
  view:
    button(["全部", "已支付", "待支付", "已退款"][ord(filter)]):
      key: "report_" & ["all", "paid", "pending", "refunded"][ord(filter)]
      variant: (if state.filter == filter: "primary" else: "ghost")
      onClick(e): state.edit(proc(v: var Reports) =
        (v.filter = filter; v.offset = 0))

proc recordView(record: Record): Node =
  view:
    line:
      key: "record_" & $record.id
      gap: 10
      styles: {"min_height": "36"}
      for i, value in [recordCode(record.id), recordCustomer(record.id),
        recordRegion(record.id), "¥" & decimal(record.amount),
        StatusLabels[ord(record.status)], "2026-07-" & align($recordDay(record.id), 2, '0')]:
        let cellStyle = style({"width": $[110, 80, 60, 126, 88, 110][i], "font_size": "12"})
        if i == 4:
          tag value:
            variant: Variants[ord(record.status)]
            styles: cellStyle
        else:
          text value:
            styles: cellStyle

component ReportRowsView:
  prop records: seq[Record]
  view:
    list records, key = "report_rows", rowHeight = 40,
        styles = style({"height": "330", "width": "full"}):
      row:
        key: "record_" & $item.id
        styles: {"min_height": "36", "gap": "10", "width": "full"}
        text(recordCode(item.id)):
          styles: {"width": "110", "font_size": "12"}
        text(recordCustomer(item.id)):
          styles: {"width": "80", "font_size": "12"}
        text(recordRegion(item.id)):
          styles: {"width": "60", "font_size": "12"}
        text("¥" & decimal(item.amount)):
          styles: {"width": "126", "font_size": "12"}
        tag(StatusLabels[ord(item.status)]):
          variant: Variants[ord(item.status)]
          styles: {"width": "88", "font_size": "12"}
        text("2026-07-" & align($recordDay(item.id), 2, '0')):
          styles: {"width": "110", "font_size": "12"}

let ReportsHeader = memo(defineComponent[int, int]("ReportsHeader",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    host(stack(@[title("经营统计报表", size = 28),
      label("筛选、排序、分页和全量渲染，对比大数据集的更新与滚动表现。")], "", 8))
  ), proc(a, b: int): bool = true)

let ReportsControls = memo(defineComponent[Reports, int]("ReportsControls",
  proc(ctx: MountContext, p: Reports): int = 0,
  proc(ctx: ComponentContext, p: Reports, m: int): UiDescription =
    var controls: seq[Node]
    for count in [100, 500, 1000]:
      controls.add(p.sizeButton(count))
    let sourceHint = view:
      label("合成订单数据")
    controls.add(sourceHint)
    let refreshButton = view:
      button("更新报表"):
        key: "report_refresh"
        onClick(e): p.refresh()
    controls.add(refreshButton)
    host(line(controls))
  ), proc(a, b: Reports): bool =
    a.rowCount == b.rowCount and a.model == b.model)

type
  MetricProps = object
    heading, value, metricKey: string

let ReportsMetric = memo(defineComponent[MetricProps, int]("ReportsMetric",
  proc(ctx: MountContext, p: MetricProps): int = 0,
  proc(ctx: ComponentContext, p: MetricProps, m: int): UiDescription =
    card(@[host(label(p.heading)), host(title(p.value, p.metricKey, 23))],
      "metric_" & p.metricKey, grow())
  ), proc(a, b: MetricProps): bool =
    a.heading == b.heading and a.value == b.value and a.metricKey == b.metricKey)

let ReportsMetrics = memo(defineComponent[Reports, int]("ReportsMetrics",
  proc(ctx: MountContext, p: Reports): int = 0,
  proc(ctx: ComponentContext, p: Reports, m: int): UiDescription =
    let metrics = @[
      component(ReportsMetric, MetricProps(heading: "源数据行数",
        value: $p.rowCount, metricKey: "report_count"), key = "count"),
      component(ReportsMetric, MetricProps(heading: "符合筛选",
        value: $p.selected.len, metricKey: "report_matches"), key = "matches"),
      component(ReportsMetric, MetricProps(heading: "已支付金额",
        value: "¥" & decimal(p.revenue), metricKey: "report_revenue"), key = "revenue"),
      component(ReportsMetric, MetricProps(heading: "退款金额",
        value: "¥" & decimal(p.refunds), metricKey: "report_refunds"), key = "refunds")
    ]
    line(metrics)
  ), proc(a, b: Reports): bool =
    a.rowCount == b.rowCount and a.revenue == b.revenue and
      a.refunds == b.refunds and a.selected.len == b.selected.len)

type
  ReportsPagerProps = object
    model: State[Reports]
    start, finish, total, offset: int
    renderAll: bool

proc editModel(model: State[Reports], change: proc(v: var Reports)) =
  discard model.update(proc(current: Reports): Reports =
    result = current
    change(result))

let ReportsPager = memo(defineComponent[ReportsPagerProps, int]("ReportsPager",
  proc(ctx: MountContext, p: ReportsPagerProps): int = 0,
  proc(ctx: ComponentContext, p: ReportsPagerProps, m: int): UiDescription =
    let previous = button("上一页",
      proc(e: Event) = editModel(p.model, proc(v: var Reports) =
        v.offset = max(0, v.offset - PageSize)),
      key = "report_previous", disabled = p.renderAll or p.offset == 0)
    let next = button("下一页",
      proc(e: Event) = editModel(p.model, proc(v: var Reports) =
        v.offset += PageSize),
      key = "report_next", disabled = p.renderAll or p.finish >= p.total)
    host(line(@[text($p.start & "–" & $p.finish & " / " & $p.total, "report_range"),
      previous, next]))
  ), proc(a, b: ReportsPagerProps): bool =
    a.start == b.start and a.finish == b.finish and a.total == b.total and
      a.offset == b.offset and a.renderAll == b.renderAll and a.model == b.model)

proc dailyBarView(i, amount, peak: int): Node =
  let height = max(float64(amount) * 88 / float64(peak), 1)
  let color = if i mod 7 == 0: Accent else: "#3B6578"
  if i mod 7 == 0:
    view:
      stack:
        key: "daily_" & $i
        styles: merged(grow(), style({"justify": "end"}))
        segment:
          height: height
          color: color
        label($(i + 1))
  else:
    var barStyles = merged(grow(), style({"height": $height,
      "min_height": $height, "width": "full", "justify": "start"}))
    barStyles["background"] = color
    column(@[], "daily_" & $i, barStyles)

let ReportsCharts = memo(defineComponent[Reports, int]("ReportsCharts",
  proc(ctx: MountContext, p: Reports): int = 0,
  proc(ctx: ComponentContext, p: Reports, m: int): UiDescription =
    let peak = max(p.daily.max, 1)
    var bars, regions: seq[Node]
    for i, amount in p.daily:
      bars.add(dailyBarView(i, amount, peak))
    let regionTitle = view:
      title("地区收入占比"):
        size: 17
    regions.add(regionTitle)
    for i, region in Regions:
      let regionRow = view:
        line:
          label(region)
          label("¥" & decimal(p.regional[i]))
      regions.add(regionRow)
      let regionProgress = view:
        progress((if p.revenue == 0: 0.0 else: float64(p.regional[i]) * 100 / float64(p.revenue)))
      regions.add(regionProgress)
    let charts = view:
      line:
        card:
          key: "revenue_chart"
          styles: grow()
          title("每日收入 / 28 天"):
            size: 17
          line:
            gap: 5
            styles: {"height": "116"}
            children: bars
          label("横轴：日期　纵轴：已支付订单收入")
        card:
          key: "regional_report"
          styles: {"width": "262"}
          children: regions
    host(charts)
  ), proc(a, b: Reports): bool =
    a.revenue == b.revenue and a.daily == b.daily and a.regional == b.regional)

let ReportsSearch = memo(defineComponent[Reports, int]("ReportsSearch",
  proc(ctx: MountContext, p: Reports): int = 0,
  proc(ctx: ComponentContext, p: Reports, m: int): UiDescription =
    let search = input(p.query,
      proc(e: Event) = p.edit(proc(v: var Reports) =
        (v.query = e.value; v.offset = 0)),
      key = "report_search", placeholder = "订单号 / 客户 / 地区 / 状态",
      styles = grow())
    let sort = button((if p.descending: "金额 ↓" else: "金额 ↑"),
      proc(e: Event) = p.edit(proc(v: var Reports) =
        v.descending = not v.descending), key = "report_sort")
    host(line(@[search, sort]))
  ), proc(a, b: Reports): bool =
    a.query == b.query and a.descending == b.descending and a.model == b.model)

let ReportsFilters = memo(defineComponent[Reports, int]("ReportsFilters",
  proc(ctx: MountContext, p: Reports): int = 0,
  proc(ctx: ComponentContext, p: Reports, m: int): UiDescription =
    var filters: seq[Node]
    for filter in Filter:
      filters.add(p.filterButton(filter))
    filters.add(switch("完整数据 / 虚拟列表", p.renderAll,
      proc(e: Event) = p.edit(proc(v: var Reports) =
        (v.renderAll = e.checked; v.offset = 0)), key = "report_full"))
    host(line(filters))
  ), proc(a, b: Reports): bool =
    a.filter == b.filter and a.renderAll == b.renderAll and a.model == b.model)

let ReportsHeaders = memo(defineComponent[int, int]("ReportsHeaders",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    var headers: seq[Node]
    for i, label in ["订单", "客户", "地区", "金额", "状态", "日期"]:
      let header = view:
        text(label):
          styles: {"width": $[110, 80, 60, 126, 88, 110][i], "font_size": "12", "color": Muted}
      headers.add(header)
    host(line(headers))
  ), proc(a, b: int): bool = true)

proc render*(state: Reports): UiDescription =
  let first = if state.renderAll:
    0
  else:
    min(state.offset, state.selected.len)
  let finish = if state.renderAll:
    state.selected.len
  else:
    min(first + PageSize, state.selected.len)
  var rows: UiDescription
  if state.renderAll and state.selected.len > 0:
    rows = reportRowsView(state.selected)
  else:
    var visible: seq[Node]
    for i in first ..< finish:
      visible.add(recordView(state.selected[i]))
    if visible.len == 0:
      let emptyReport = view:
        label("没有符合条件的订单。"):
          key: "report_empty"
      visible.add(emptyReport)
    let visibleRows = view:
      stack:
        key: "report_rows"
        gap: 4
        styles: {"height": "330", "overflow": "scroll"}
        children: visible
    rows = host(visibleRows)
  let start = if finish == first:
    0
  else:
    first + 1
  let pager = component(ReportsPager, ReportsPagerProps(model: state.model,
    start: start, finish: finish, total: state.selected.len,
    offset: state.offset, renderAll: state.renderAll), key = "pager")
  let footer = host(line(@[
    label("当前数据范围"),
    text($(finish - first), "report_rendered"),
    label("行 / " & (if state.renderAll: "完整数据，按视口构建" else: "50 行分页") &
      " · 更新 " & $state.revision & " 次")
  ]))
  let tableChildren: seq[UiDescription] = @[
    component(ReportsSearch, state, key = "search"),
    component(ReportsFilters, state, key = "filters"),
    component(ReportsHeaders, 0, key = "headers"),
    host(separator()),
    rows,
    pager
  ]
  let content: seq[UiDescription] = @[
    component(ReportsHeader, 0, key = "header"),
    component(ReportsControls, state, key = "controls"),
    component(ReportsMetrics, state, key = "metrics"),
    component(ReportsCharts, state, key = "charts"),
    card(tableChildren, "report_table"),
    footer
  ]
  hostShell(column(@[], "", merged(style({"width": "full", "gap": "12"}),
    style({"padding": "32", "height": "full", "min_height": "0",
      "overflow": "scroll", "color": Ink}))), @[
    hostShell(column(@[], "page_content", merged(style({"width": "full", "gap": "24"}),
      style({"min_height": "1260"}))), content)])
