import std/[options,unittest]
import leaf/[core,backend,styles,host_protocol,native_theme]
import leaf/backends/win32/capabilities
import leaf/ui as ui
import leaf/ui/gallery_actions
import ../../examples/component_gallery/[main,model,catalog]

const demos=["dialog","popover","tooltip","menu","dropdown-button","notification","sheet","command"]
proc openDemo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for entry in componentCatalog:
    if entry.id==id:m.category=entry.category
  newRuntime(galleryApplication(m))
proc fire(rt:Runtime,id:string,kind:EventKind,value="",checked=false,open=false,phase=compositionNone) =
  discard rt.dispatch(id,Event(kind:kind,value:value,checked:checked,open:open,composition:phase))
proc checkTree(n:MountedNode,theme:NativeTheme) =
  let node=n.node
  let typed=normalizeHostProps(node,nativeStrict)
  discard checkTypedCapabilities(n.id,node.kind,typed.normalized,win32Capabilities(theme),strict,
    overlay=typed.overlay,select=typed.select,popover=typed.popover)
  for child in n.children:checkTree(child,theme)

suite "Gallery P4 controlled examples":
  test "all eight mount in both Gallery themes and only the system theme lacks Sheet":
    for id in demos:
      let rt=openDemo(id)
      try:
        checkTree(rt.find("gallery-root"),galleryLight)
        rt.fire("window-theme",click)
        checkTree(rt.find("gallery-root"),galleryDark)
      finally:rt.closeRuntime()
    let sheet=ui.sheet("设置",true,@[ui.fieldDescription("内容")])
    let typed=normalizeHostProps(sheet,nativeStrict)
    # Sheet is the owned alert-dialog overlay, declared by every modern family.
    for theme in [shadcnLight, matsuLight, leafDark]:
      check checkTypedCapabilities("sheet",sheet.kind,typed.normalized,
        win32Capabilities(theme),strict,overlay=typed.overlay).len==0
    expect UiError:
      discard checkTypedCapabilities("sheet",sheet.kind,typed.normalized,
        win32Capabilities(systemTheme),strict,overlay=typed.overlay)

  test "Dialog and Popover keep accepted state when dismissal is refused":
    let dlg=openDemo("dialog")
    defer:dlg.closeRuntime()
    dlg.fire("open-dialog",click)
    check dlg.find("p4-dialog").node.overlayProps.get.open
    dlg.fire("p4-hold",change,checked=true)
    dlg.fire("p4-dialog",dismiss)
    check dlg.find("p4-dialog").node.overlayProps.get.open
    dlg.fire("dialog-confirm",click)
    check not dlg.find("p4-dialog").node.overlayProps.get.open
    let pop=openDemo("popover")
    defer:pop.closeRuntime()
    pop.fire("p4-popover",openChange,open=true)
    pop.fire("grid-check",change,checked=true)
    check normalizeProps(pop.find("grid-check").node).control.checked.get
    pop.fire("p4-popover",openChange)
    check not pop.find("p4-popover").node.popoverProps.get.open

  test "Menu IDs are distinct from primary actions and disabled IDs never invoke":
    var requests:seq[string]
    let clickAction:ActionRequest=proc(id:string)=requests.add(id)
    let menu=gallery_actions.menu("动作",[
      ActionItem(id:"b",label:"第二"),ActionItem(id:"a",label:"第一",disabled:true)],clickAction)
    for value in ["removed","a","b"]:
      menu.handler(click)(Event(kind:click,value:value))
    check requests== @["b"]
    let dd=openDemo("dropdown-button")
    defer:dd.closeRuntime()
    dd.fire("primary-action",click)
    dd.fire("menu-action",click,"copy")
    check dd.find("menu-action").node.key=="menu-action"

  test "Command never commits IME intermediates; real handler changes records":
    let rt=openDemo("command")
    defer:rt.closeRuntime()
    rt.fire("command-query",change,"插入",phase=compositionUpdate)
    check rt.find("command-query").node.text==""
    rt.fire("command-query",change,"插入",phase=compositionEnd)
    rt.fire("command-query",submit,"插入")
    rt.fire("command-query",change,"清空")
    check not rt.find("command-clear").node.disabled
    rt.fire("command-clear",click)
    check rt.find("command-clear").node.disabled
    rt.fire("command-query",change,"完全不匹配")
    expect UiError:discard rt.find("command-clear")

  test "Notification generations are distinct and rejected dismissal keeps the stack":
    let rt=openDemo("notification")
    defer:rt.closeRuntime()
    rt.fire("p4-notify",click)
    let close1=rt.find("toast-close")
    check normalizeProps(close1.node).standardUi.get.toast.get.generation==1
    rt.fire("p4-hold",change,checked=true)
    rt.fire("toast-close",click,"timeout")
    check rt.find("toast-close").id==close1.id
    rt.fire("p4-hold",change,checked=false)
    rt.fire("toast-close",click)
    check rt.find("p4-notifications").children.len==0
    rt.fire("p4-notify",click)
    check normalizeProps(rt.find("toast-close").node).standardUi.get.toast.get.generation==2

  test "Sheet is an actual docked overlay and cancel does not apply EDIT drafts":
    let rt=openDemo("sheet")
    defer:rt.closeRuntime()
    rt.fire("open-sheet",click)
    let props=rt.find("p4-sheet").node.overlayProps.get
    check props.dockRight and props.open
    rt.fire("sheet-name",change,"测试")
    rt.fire("sheet-cancel",click)
    rt.fire("open-sheet",click)
    check rt.find("sheet-name").node.text=="草稿工作区"
    rt.fire("sheet-name",change,"新名称")
    rt.fire("sheet-apply",click)
    check not rt.find("p4-sheet").node.overlayProps.get.open
    rt.fire("open-sheet",click)
    check rt.find("sheet-name").node.text=="新名称"
