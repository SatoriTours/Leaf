## Fixture exports inspect the real runtime; public projects have no test API.
import std/[dom, options, tables]
import leaf
import leaf/components
import leaf/[component_state, backend, backend_session, backends/browser_dom]

type
  Model = tuple[pct: State[float64], reordered: State[bool], sized: State[bool],
    stretch: State[bool], rowStretch: State[bool], colored: State[bool], invalid: State[bool]]

var models: array[2, Model]
var policy: int

let Page = defineComponent[int, Model]("Progress & Separator",
  proc(ctx: MountContext, i: int): Model =
    models[i] = (ctx.state(0.0), ctx.state(false), ctx.state(false),
      ctx.state(false), ctx.state(false), ctx.state(false), ctx.state(false))
    models[i],
  proc(ctx: ComponentContext, i: int, s: Model): UiDescription =
    let pct = ctx.value(s.pct)
    let reordered = ctx.value(s.reordered)
    let sized = ctx.value(s.sized)
    let stretch = ctx.value(s.stretch)
    let rowStretch = ctx.value(s.rowStretch)
    let colored = ctx.value(s.colored)
    if ctx.value(s.invalid):
      # Illegal candidate: Change handler on plain progress must be rejected in prepare.
      return host(column(@[
        ui(NodeKind.progress, key = "prog", attributes = style({"value": "50"}),
          onChange = proc(e: core.Event) = discard)
      ]))
    let prog = progress(pct, key = "prog", styles = style({"width": "220"}))
    let rawProg = ui(NodeKind.progress, key = "raw-prog") # No explicit value: determinate 0, never indeterminate.
    var sepStyles = if sized: style({"width": "140", "height": "6"}) else: default(Styles)
    if colored: sepStyles["color"] = "#2563eb"
    let sep = separator(key = "sep", styles = sepStyles)
    let fullSep = separator(key = "full-sep", styles = style({"width": "full"}))
    let verticalSep = separator(key = "vsep", styles = style({"width": "2", "height": "28"}))
    let rowAlign = if rowStretch: "stretch" else: "start"
    let testRow = row(@[
      separator(key = "row-auto"),
      separator(key = "row-fixed", styles = style({"width": "40", "height": "6"})),
      separator(key = "row-full", styles = style({"width": "full"}))
    ], key = "sep-row", styles = style({"width": "320", "height": "80", "padding": "10", "gap": "4", "align": rowAlign}))
    let tightRow = row(@[
      separator(key = "row-tight-auto"),
      separator(key = "row-zero", styles = style({"width": "40", "height": "0"}))
    ], key = "tight-row", styles = style({"gap": "4", "align": "stretch"}))
    var items = @[
      text("pct=" & $pct, key = "label"),
      prog,
      sep,
      fullSep,
      rawProg,
      verticalSep,
      testRow,
      tightRow,
      row(@[
        button("to-frac", variant = "default", key = "to-frac",
          onClick = proc(e: core.Event) = discard s.pct.set(42.25)),
        button("to-full", variant = "default", key = "to-full",
          onClick = proc(e: core.Event) = discard s.pct.set(100.0)),
        button("to-zero", variant = "default", key = "to-zero",
          onClick = proc(e: core.Event) = discard s.pct.set(0.0)),
        button("reorder", variant = "default", key = "reorder",
          onClick = proc(e: core.Event) = discard s.reordered.update(proc(v: bool): bool = not v)),
        button("size", variant = "default", key = "size",
          onClick = proc(e: core.Event) = discard s.sized.update(proc(v: bool): bool = not v)),
        button("stretch", variant = "default", key = "stretch",
          onClick = proc(e: core.Event) = discard s.stretch.update(proc(v: bool): bool = not v)),
        button("bad", variant = "default", key = "bad",
          onClick = proc(e: core.Event) = discard s.invalid.set(true))
      ], key = "actions", styles = style({"gap": "6"})),
      row(@[
        button("row-stretch", variant = "default", key = "row-stretch",
          onClick = proc(e: core.Event) = discard s.rowStretch.update(proc(v: bool): bool = not v)),
        button("color", variant = "default", key = "color",
          onClick = proc(e: core.Event) = discard s.colored.update(proc(v: bool): bool = not v))
      ], key = "actions-row2", styles = style({"gap": "6"}))
    ]
    if reordered:
      swap(items[1], items[2])
    let colAlign = if stretch: "stretch" else: "start"
    host(column(items, key = "root-col", styles = style({"width": "320", "gap": "10", "padding": "12", "align": colAlign}))))

var mounts: array[2, DomMount]

proc openMount(i: int) {.exportc.} =
  let id = if i == 0: "leaf-root" else: "other"
  mounts[i] = mountDom(document.getElementById(cstring(id)),
    componentApplication(component(Page, i), "ProgressSep"))
  if i == 0:
    mounts[0].runtime.setValidator(proc(s: Snapshot) =
      if policy == 1: raise newException(UiError, "validator refused"))

openMount(0)
openMount(1)

proc psPolicy(n: int) {.exportc.} = policy = n
proc psRev(i: int): cstring {.exportc.} = cstring($mounts[i].runtime.acceptedRevision)
proc psEpoch(i: int): cstring {.exportc.} = cstring($mounts[i].session.mountGeneration)
proc psAcceptedPct(i: int): float64 {.exportc.} = models[i].pct.readAccepted()
proc psClose(i: int) {.exportc.} =
  mounts[i].close()
  mounts[i] = nil
proc psReopen(i: int) {.exportc.} =
  openMount(i)
proc psHandle(i: int, key: cstring): cstring {.exportc.} =
  cstring($mounts[i].session.handleFor(mounts[i].runtime.find($key).id))

proc checkProgressSepCaps(): cstring {.exportc.} =
  # Public helper clamping and non-finite rejection stay intact.
  doAssert progress(-10.0).attributes["value"] == $0.0
  doAssert progress(150.0).attributes["value"] == $100.0
  doAssert progress(37.5).attributes["value"] == $37.5
  for badVal in [NaN, Inf, NegInf]:
    var rejected = false
    try: discard progress(badVal)
    except UiError: rejected = true
    doAssert rejected, "progress helper must reject non-finite values"

  let hostEl = document.getElementById("parking")
  template mustReject(label: string, mode: CapabilityMode, makeNode: untyped) =
    block:
      var reason = ""
      var mounted: DomMount = nil
      try:
        let badNode = makeNode
        mounted = mountDom(hostEl, componentApplication(host(badNode), "Bad"), mode)
      except UiError as e:
        reason = e.msg
      if mounted != nil:
        mounted.close()
        raise newException(UiError, "unexpected mount succeeded for " & label & " in " & $mode)
      if reason.len == 0 or hostEl.childNodes.len != 0:
        raise newException(UiError, "expected rejection for " & label & " in " & $mode &
          " (reason='" & reason & "', children=" & $hostEl.childNodes.len & ")")

  for mode in [strict, compatible]:
    # 1. standardUi roles for progress & separator must stay rejected.
    mustReject("standardUi progress", mode, ui(NodeKind.progress, attributes = style({"ui_role": "progress", "value": "50"})))
    mustReject("standardUi separator", mode, ui(NodeKind.separator, attributes = style({"ui_role": "separator"})))
    # 2. Variants are illegal on progress and separator.
    mustReject("progress variant", mode, ui(NodeKind.progress, attributes = style({"value": "50", "variant": "primary"})))
    mustReject("separator variant", mode, ui(NodeKind.separator, attributes = style({"variant": "primary"})))
    # 3. Non-finite / out-of-range raw progress values must be rejected.
    mustReject("progress raw NaN", mode, ui(NodeKind.progress, attributes = style({"value": "NaN"})))
    mustReject("progress raw Inf", mode, ui(NodeKind.progress, attributes = style({"value": "Inf"})))
    mustReject("progress raw -1", mode, ui(NodeKind.progress, attributes = style({"value": "-1"})))
    mustReject("progress raw 101", mode, ui(NodeKind.progress, attributes = style({"value": "101"})))
    # 4. Handlers on progress and separator must be rejected.
    mustReject("progress onChange", mode, ui(NodeKind.progress, attributes = style({"value": "50"}), onChange = proc(e: core.Event) = discard))
    mustReject("progress onClick", mode, ui(NodeKind.progress, attributes = style({"value": "50"}), onClick = proc(e: core.Event) = discard))
    mustReject("progress onSubmit", mode, ui(NodeKind.progress, attributes = style({"value": "50"}), onSubmit = proc(e: core.Event) = discard))
    mustReject("separator onChange", mode, ui(NodeKind.separator, onChange = proc(e: core.Event) = discard))
    mustReject("separator onClick", mode, ui(NodeKind.separator, onClick = proc(e: core.Event) = discard))
    # 5. Spinner remains unsupported (must not be silently opened).
    mustReject("spinner unsupported", mode, spinner())
    # 6. Flex container styles on non-containers stay rejected.
    mustReject("progress gap", mode, progress(50.0, styles = style({"gap": "4"})))
    mustReject("separator align", mode, separator(styles = style({"align": "center"})))
  cstring("ok")
