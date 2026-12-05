import std/[options,strutils,unittest]
import leaf/[core,styles,backend,host_protocol,native_theme]
import leaf/backends/win32/capabilities
import leaf/ui/gallery_navigation
import ../../examples/component_gallery/[main,model,catalog]

const demos=["accordion","collapsible","tabs","sidebar","toolbar","status-bar",
  "scrollable","resizable","settings","stepper"]

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc fire(rt:Runtime,id:string,kind:EventKind=click,value="",checked=false) =
  discard rt.dispatch(id,Event(kind:kind,value:value,checked:checked))

proc verify(n:MountedNode,theme:NativeTheme) =
  let node=n.node
  let p=normalizeHostProps(node,nativeStrict)
  discard checkTypedCapabilities(n.id,node.kind,p.normalized,win32Capabilities(theme),strict,
    overlay=p.overlay,select=p.select,popover=p.popover)
  for child in n.children:verify(child,theme)

suite "Gallery P5 controlled contracts":
  test "P5 pages construct real typed nodes under both Gallery themes":
    for id in demos:
      let r=demo(id)
      try:
        verify(r.find("gallery-root"),galleryLight)
        r.fire("window-theme")
        verify(r.find("gallery-root"),galleryDark)
      finally:r.closeRuntime()

  test "disclosure refuses when controlled and hidden content is unmounted but drafted":
    let r=demo("collapsible")
    defer:r.closeRuntime()
    expect UiError:discard r.find("line-numbers")
    r.fire("disclosure-trigger",change,checked=true)
    r.fire("line-numbers",change,checked=true)
    r.fire("p5-reject",change,checked=true)
    r.fire("disclosure-trigger",change,checked=false)
    check r.find("line-numbers").node.key=="line-numbers"
    r.fire("p5-reject",change,checked=false)
    r.fire("disclosure-trigger",change,checked=false)
    expect UiError:discard r.find("line-numbers")
    r.fire("disclosure-trigger",change,checked=true)
    check normalizeProps(r.find("line-numbers").node).control.checked==some(true)

  test "Tabs selected panel and EDIT identity are independent of theme and guarded from invalid hits":
    let r=demo("tabs")
    defer:r.closeRuntime()
    let first=r.find("tab-draft").id
    r.fire("tab-draft",change,"草稿不丢失")
    r.fire("tab-strip",change,"scope")
    check r.find("tab-draft").id==first
    r.fire("window-theme")
    check r.find("tab-draft").id==first
    r.fire("tab-strip",change,"changes")
    expect UiError:discard r.find("tab-draft")
    r.fire("tab-strip",change,"overview")
    check r.find("tab-draft").node.text=="草稿不丢失"
    let entry=TabPage(item:NavigationChoice(id:"a",label:"甲"),panel:core.ui(NodeKind.text,text="内容"))
    expect UiError:discard tabs("组",[entry,entry],"a",nil)
    expect UiError:discard tabs("组",[entry],"removed",nil)

  test "Toolbar keeps toggle state; status slots are separate; only vertical scroll requested":
    let r=demo("toolbar")
    defer:r.closeRuntime()
    r.fire("grid",change,checked=true)
    check normalizeProps(r.find("grid").node).control.checked==some(true)
    r.fire("restore")
    check normalizeProps(r.find("grid").node).control.checked==some(false)
    let status=demo("status-bar")
    defer:status.closeRuntime()
    status.fire("status-change")
    check status.find("left").node.text=="已离线"
    check status.find("center").node.text=="main"
    check status.find("right").node.text=="UTF-8"
    expect UiError:discard scrollable("滚动",@[core.ui(NodeKind.text,text="内容")],120,axis=ScrollAxis.horizontal)
    let split=demo("resizable")
    defer:split.closeRuntime()
    split.fire("split-grip",change,"600")
    check normalizeProps(split.find("p5-split").node).standardUi.get.split.get.ratio==600
    split.fire("p5-reject",change,checked=true)
    split.fire("split-grip",change,"300")
    check normalizeProps(split.find("p5-split").node).standardUi.get.split.get.ratio==600

  test "Settings changes survive group changes and cancel restores accepted draft":
    let r=demo("settings")
    defer:r.closeRuntime()
    r.fire("density-edit",change,"紧凑")
    r.fire("notification",change,checked=true)
    r.fire("appearance",change,checked=true)
    check r.find("density-edit").node.text=="紧凑"
    r.fire("settings-apply")
    r.fire("density-edit",change,"错误项")
    r.fire("settings-apply")
    check r.find("density-edit").node.text=="错误项"
    r.fire("settings-cancel")
    check r.find("density-edit").node.text=="紧凑"
    r.fire("settings-reset")
    check r.find("density-edit").node.text=="标准"

  test "Stepper direct click and next use same accepted validation and keep prior draft":
    let r=demo("stepper")
    defer:r.closeRuntime()
    check r.find("step-next").node.disabled and r.find("step-done").node.disabled
    r.fire("template-ready",change,checked=true)
    r.fire("step-fields")
    check r.find("step-next").node.disabled
    r.fire("step-draft",change,"北岸")
    r.fire("step-prev")
    r.fire("step-next")
    check r.find("step-draft").node.text=="北岸"
    r.fire("step-next")
    check r.find("step-next").node.disabled
