import std/[options,unittest]
import leaf/[core,styles,host_protocol,backend,native_theme]
import leaf/backends/win32/capabilities
import leaf/ui/gallery_actions

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let found=find(child,key)
    if found!=nil:return found

suite "P4 independent review contracts":
  test "manual and timeout compete for one outstanding dismissal, not a lifetime lock":
    when declared(ToastCloseGate):
      for first in [ToastDismissal.manual,ToastDismissal.timeout]:
        var gate=ToastCloseGate()
        gate.resetToast(10)
        check gate.claimToast(10,first)
        check not gate.claimToast(10,ToastDismissal.manual)
        check not gate.claimToast(10,ToastDismissal.timeout)
        gate.queueToast(12)
        gate.settleToast(11)
        check not gate.claimToast(10,ToastDismissal.manual)
        gate.settleToast(12)
        check not gate.claimToast(10,ToastDismissal.timeout)
        check gate.claimToast(10,ToastDismissal.manual)
        gate.queueToast(13)
        gate.resetToast(11)
        gate.settleToast(13)
        check not gate.claimToast(10,ToastDismissal.timeout)
        check gate.claimToast(11,ToastDismissal.timeout)
    else:check false

  test "all 64 commands are inside a bounded vertical viewport, not the search EDIT":
    var items:seq[ActionItem]
    for i in 0..<MaxGalleryActions:
      items.add(ActionItem(id: $i,label:"超长的中文菜单说明 " & $i,group:"检查"))
    let box=command("命令","",items,nil,proc(id:string)=discard)
    let view=box.find("command-viewport")
    check view!=nil
    if view!=nil:
      let p=normalizeHostProps(view,hostCompatible).normalized
      check p.standardUi.get.role==UiRole.scrollArea
      check p.layout.height.get.value<=224
      check view.find("command-query")==nil
      check view.find("command-63")!=nil
      check checkTypedCapabilities("command",view.kind,p,win32Capabilities(galleryLight),strict).len==0

  test "late native menu result retains all availability requirements":
    when declared(MenuReceipt):
      let first=MenuReceipt(trigger:1,owner:2,binding:3,cookie:4,revision:5,usable:true)
      let items= @[ActionItem(id:"run",label:"执行"),ActionItem(id:"lock",label:"锁定",disabled:true)]
      check canCommitMenu(first,first,items,items,"run")
      for disabled in [true,false]:
        var stale=first
        stale.usable=false
        if disabled:stale.owner=0
        check not canCommitMenu(first,stale,items,items,"run")
      var recycled=first
      inc recycled.cookie
      check not canCommitMenu(first,recycled,items,items,"run")
      check not canCommitMenu(first,first,items, @[items[1],items[0]],"run")
      check not canCommitMenu(first,first,items,items,"lock")
      check not canCommitMenu(first,first,items,items,"removed")
    else:check false
