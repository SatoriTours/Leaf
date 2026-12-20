## Browser-only fixture. Public fixtures built by the CLI have no test hooks.
import std/dom
import leaf
import leaf/components
import leaf/[backend_session,web]
import leaf/backends/browser_dom

type Editor = tuple[mode: State[int], value: State[string]]
let editor = defineComponent[int,Editor]("Bound transaction",
  proc(ctx: MountContext,p: int): Editor = (ctx.state(0),ctx.state("abc")),
  proc(ctx: ComponentContext,p: int,m: Editor): UiDescription =
    let l = case ctx.value(m.mode)
      of 0: style({"width":"100","height":"24"})
      of 1: style({"width":"100","height":"24","max_width":"72"})
      of 2: style({"width":"100","height":"24","min_width":"illegal"})
      else: style({"width":"100","height":"24","max_width":"32"})
    var items = @[input(ctx.value(m.value),key="field",styles=l,
      onChange=proc(e: core.Event) = discard m.value.set(e.value))]
    proc action(n: int): core.Node =
      button($n,key = $n,variant="default",onClick=proc(e: core.Event) = discard m.mode.set(n))
    for n in 0..3: items.add(action(n))
    host(column(items,styles=style({"width":"full","height":"full"}))))

let tx = mountDom(document.getElementById("tx"),
  componentApplication(component(editor,0),"Bound transaction",200,170))
proc layoutMode(n: int) {.exportc.} =
  discard tx.runtime.dispatch($n,core.Event(kind:click))
proc layoutState(): cstring {.exportc.} =
  cstring($tx.runtime.acceptedRevision & "/" & $tx.session.mountGeneration)
proc layoutFaulted(): bool {.exportc.} = tx.session.faulted
proc closeLayout() {.exportc.} = tx.close()

let wide = button("wide",variant="default",styles=style({"width":"140","height":"34"}))
let clipped = column(@[wide],styles=style({"width":"80","height":"34","px":"10","max_height":"34"}))
discard mountDom(document.getElementById("clip"),componentApplication(host(clipped),"Hit clip",100,50))

proc fontApp(): Application =
  let outer = column(@[text("iiiiiiiiiiii",key="measure-me"),
    column(@[text("Narrow iiiii"),button("UA",variant="default")],
      styles=style({"font_size":"21","weight":"bold"})),
    text("lower",styles=style({"width":"10","height":"5","min_width":"30","min_height":"24"})),
    text("upper",styles=style({"width":"80","height":"45","max_width":"40","max_height":"20"}))],
    styles=style({"width":"full","max_width":"270"}))
  componentApplication(host(outer),"Bound fonts",300,100)

let fontMount = mountDom(document.getElementById("fonts"),fontApp())
let fontProject = mountWebProject(proc(resources: HostResources): Application = fontApp())
proc fontsState(): cstring {.exportc.} =
  cstring($fontMount.runtime.acceptedRevision & "/" & $fontMount.session.mountGeneration)
proc invalidateFonts(i: int) {.exportc.} =
  if i == 0: fontMount.invalidateDomFonts()
  else: fontProject.invalidateDomFonts()
proc closeFonts(i: int) {.exportc.} =
  if i == 0: fontMount.close()
  else: fontProject.close()
