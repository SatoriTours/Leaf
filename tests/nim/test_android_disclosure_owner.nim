## Real formal routes and native owner; no inline substitute for a folded body.
import std/[os, strutils, unittest]
import leaf/[core, managed_runtime, component_description, components, component_state]
import leaf/ui/gallery
import leaf/ui as ui
import leaf/ui/gallery_navigation as nav
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged, accepted, observedBind:string
var corrections:int
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    (dims[0],dims[1])=if tag==1:(76.0,24.0) else:(0.0,0.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:observedBind=b
  of 3:accepted=staged
  of 4:staged=""
  of 8:inc corrections
  else:discard
  0

proc word(s:string,at:int,count=8):uint64 =
  for i in 0..<count:result=result or uint64(ord(s[at+i])) shl (8*i)
proc key(id:string):string = "/k:" & $id.len & ":" & id
proc nodeStart(s,path:string):int =
  let pos=s.find(path)
  doAssert pos>=0,path
  result=pos
  while result>0 and ord(s[result-1])>=32:dec result
  doAssert result>=40
proc h(s,path:string):uint64 = s.word(nodeStart(s,path)-36)
proc checkedIn(s,path:string):bool =
  var at=nodeStart(s,path)-4
  for i in 0..<4:at+=4+int(s.word(at,4))
  s.word(at,4)==1

when not declared(androidFactoryHasDisclosure):
  proc androidFactoryHasDisclosure():bool = false

type Draft=tuple[expanded:bool,value:string]
let draftPanel=defineComponent[int,State[Draft]]("DisclosureDraftFixture",
  proc(ctx:MountContext,unused:int):State[Draft]=ctx.state((true,"初稿")),
  proc(ctx:ComponentContext,unused:int,model:State[Draft]):UiDescription =
    let state=ctx.value(model)
    let edit=gallery.input(state.value,proc(e:Event)=
      discard model.update(proc(old:Draft):Draft=(old.expanded,e.value)),key="disclosure-draft")
    let panel=nav.collapsible("草稿选项",state.expanded,edit,proc(e:Event)=
      discard model.update(proc(old:Draft):Draft=(e.open,old.value)),key="owner-draft")
    host(core.ui(NodeKind.column,children= @[panel])))

var fixture:string
proc app():Application =
  if fixture=="toolbar":
    let forged=core.ui(NodeKind.column,text="不是工具栏",
      children= @[ui.scrollAreaContent(@[ui.fieldDescription("普通内容")])],
      styles=style({"width":"full","height":"126"}),
      attributes=style({"ui_role":"scrollArea","ui_toolbar_count":"1"}))
    return componentApplication(host(core.ui(NodeKind.column,children= @[forged])),"Unsupported P5")
  if fixture=="draft":
    return componentApplication(component(draftPanel,0),"Draft disclosure")
  if fixture=="disabled":
    let body= @[nav.collapsible("锁定折叠区",false,ui.fieldDescription("不可触达"),nil,
      key="locked",disabled=true)]
    return componentApplication(host(core.ui(NodeKind.column,children=body)),"Disabled disclosure")
  when compiles(galleryApplication(mobile=true,phoneDisclosure=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions())
registerAndroidApplication(app)

proc start(abi:uint32):tuple[id,mount:uint64] =
  staged="";accepted="";corrections=0
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr result.id)==0
  require leaf_android_attach(result.id,360,640,1,addr result.mount)==0
  require leaf_android_phase(result.id,result.mount,AndroidResume)==0

proc scenario(abi:uint32,demo:string) =
  let (owner,mount)=start(abi)
  defer:check leaf_android_close(owner)==0
  let session=accepted.word(4)
  var seq:uint64
  let frames=getEnv("LEAF_DISCLOSURE_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batches:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batches.add(name)
  proc rev():uint64=accepted.word(20)
  proc checked(target,revision:uint64,value:bool):int32 =
    inc seq
    leaf_android_checked(owner,mount,session,observedBind.word(12),target,seq,revision,1,uint32(value))
  proc click(target:uint64):int32 =
    inc seq
    leaf_android_event(owner,mount,session,observedBind.word(12),target,seq,rev(),1,0)
  proc turn(name:string) =
    require leaf_android_phase(owner,mount,AndroidTurn)==0
    save(name)
  proc visit(id,name:string) =
    checkpoint id
    require click(accepted.h(key(id)))==0
    turn(name)

  save("directory")
  visit("nav-基础","basics")
  var page=0
  while key("entry-" & demo) notin accepted:
    require page<7
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batches.join("\n") & "\n")
  let reject=accepted.h(key("p5-reject"))
  let back=accepted.h(key("directory-back"))
  if demo=="accordion":
    let sizes=accepted.h(key("sizes") & key("disclosure-trigger"))
    let colors=accepted.h(key("colors") & key("disclosure-trigger"))
    let layout=accepted.h(key("layout") & key("disclosure-trigger"))
    check "默认控件高 34 DIP。" in accepted
    check "强调色用于主要动作与选择。" notin accepted
    check click(colors)!=0
    let first=rev()
    require checked(colors,first,true)==0
    check checked(layout,first,true)!=0
    turn("colors")
    check "强调色用于主要动作与选择。" in accepted
    check checked(sizes,first,true)!=0
    require checked(reject,rev(),true)==0
    turn("hold")
    require checked(layout,rev(),true)==0
    turn("refused")
    check "使用稳定的间距令牌。" notin accepted
    require checked(reject,rev(),false)==0
    turn("release")
    require checked(colors,rev(),false)==0
    turn("folded")
    require checked(sizes,rev(),true)==0
    turn("reopened")
    check "默认控件高 34 DIP。" in accepted
  else:
    let trigger=accepted.h(key("disclosure-trigger"))
    check key("line-numbers") notin accepted
    require checked(trigger,rev(),true)==0
    turn("opened")
    let child=accepted.h(key("line-numbers"))
    require checked(child,rev(),true)==0
    turn("checked")
    require checked(reject,rev(),true)==0
    turn("hold")
    require checked(trigger,rev(),false)==0
    turn("refused")
    require checked(reject,rev(),false)==0
    turn("release")
    let openRevision=rev()
    require checked(trigger,openRevision,false)==0
    # Can still be recorded before drain; it must not reach the now unmounted model.
    require checked(child,openRevision,false)==0
    turn("folded")
    check checked(child,openRevision,false)!=0
    check checked(child,rev(),false)!=0
    require checked(trigger,rev(),true)==0
    turn("reopened")
    let fresh=accepted.h(key("line-numbers"))
    check fresh!=child
    check accepted.checkedIn(key("line-numbers"))
    require checked(fresh,rev(),false)==0
    turn("unchecked")
  require click(back)==0
  turn("left")
  check "拒绝切换请求" notin accepted

suite "formal Android disclosure owner":
  for abi in [15'u32,16'u32]:
    test "Accordion shared exclusive sections, refusal and close (ABI " & $abi & ")":
      scenario(abi,"accordion")
    test "Collapsible retires the child and restores accepted value (ABI " & $abi & ")":
      scenario(abi,"collapsible")

  test "a viewport with a forged Toolbar marker still fails before staging":
    fixture="toolbar"
    defer:fixture=""
    var id,mount:uint64
    accepted="";staged=""
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,640,1,addr mount)!=0
    check staged.len==0 and accepted.len==0

  test "the two catalog entries remain unavailable to ABI11/12":
    for abi in [11'u32,12'u32]:
      let (id,mount)=start(abi)
      defer:check leaf_android_close(id)==0
      let session=accepted.word(4)
      var seq:uint64
      proc click(path:string):int32 =
        inc seq
        leaf_android_event(id,mount,session,observedBind.word(12),accepted.h(key(path)),seq,accepted.word(20),1,0)
      require click("nav-基础")==0
      require leaf_android_phase(id,mount,AndroidTurn)==0
      check click("entry-accordion")!=0
      var turns=0
      while key("entry-collapsible") notin accepted:
        require turns<7
        inc turns
        require click("catalog-next")==0
        require leaf_android_phase(id,mount,AndroidTurn)==0
      check click("entry-collapsible")!=0

  test "disabled disclosure never submits a checked fact":
    fixture="disabled"
    defer:fixture=""
    let (id,mount)=start(16)
    defer:check leaf_android_close(id)==0
    let v=accepted.word(20)
    let trigger=accepted.h(key("disclosure-trigger"))
    check leaf_android_checked(id,mount,accepted.word(4),observedBind.word(12),trigger,1,v,1,1)!=0
    let frames=getEnv("LEAF_DISCLOSURE_FRAMES")
    if frames.len>0:writeFile(frames / "disabled.lav",accepted)

  test "remounted input reads the accepted draft, never a queued retired edit":
    fixture="draft"
    defer:fixture=""
    let (id,mount)=start(16)
    defer:check leaf_android_close(id)==0
    let session=accepted.word(4)
    let root=accepted.h(key("disclosure-trigger"))
    let child=accepted.h(key("disclosure-draft"))
    var seq:uint64
    proc edit(value:string):int32 =
      inc seq
      leaf_android_input(id,mount,session,observedBind.word(12),child,seq,accepted.word(20),1,
        uint32(ord(change)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,4,4)
    proc expand(value:bool):int32 =
      inc seq
      leaf_android_checked(id,mount,session,observedBind.word(12),root,seq,accepted.word(20),1,uint32(value))
    require edit("备忘😀")==0
    require leaf_android_phase(id,mount,AndroidTurn)==0
    require expand(false)==0
    require edit("迟到草稿")==0
    require leaf_android_phase(id,mount,AndroidTurn)==0
    check edit("迟到草稿")!=0
    require expand(true)==0
    require leaf_android_phase(id,mount,AndroidTurn)==0
    check accepted.h(key("disclosure-draft"))!=child
    check "备忘😀" in accepted and "迟到草稿" notin accepted
