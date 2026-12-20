## Formal Gallery entry, real shared models, ordinary Android turns.
import std/[os,strutils,unittest]
import leaf/[core, managed_runtime, component_description]
import leaf/components
import leaf/ui as ui
import leaf/ui/gallery_navigation as nav
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bindFrame:string
var selection:float64

proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let outp=cast[ptr UncheckedArray[cdouble]](measured)
    (outp[0],outp[1])=if tag==1:(80.0,24.0) else:(selection,selection)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:bindFrame=b
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,n=8):uint64 =
  for i in 0..<n:result=result or uint64(ord(s[at+i])) shl (i*8)
proc mark(key:string):string = "/k:" & $key.len & ":" & key
proc handle(frame,key:string):uint64 =
  let at=frame.find(mark(key))
  doAssert at>=0,key
  frame.word(frame.rfind("root/t:",last=at)-36)

when not declared(leaf_android_tab):
  proc leaf_android_tab(id,mount,session,eventMount,handle,sequence,revision,binding:uint64,
      index:uint32):int32=AndroidRejected
when not declared(androidFactoryHasP5Navigation):
  proc androidFactoryHasP5Navigation():bool=false

var malformed:string
registerAndroidApplication(proc():Application =
  if malformed.len>0:
    let kids=if malformed=="stepper-title":
      let step=nav.stepper("真实标题",[
        nav.StepChoice(id:"one",label:"第一步"),nav.StepChoice(id:"two",label:"第二步")],
        "one",ui.fieldDescription("正文"),nil)
      var order=step.children
      order[0]=ui.cardTitle("不匹配标题")
      order
    else:
      let tabs=nav.tabs("标签页",[nav.TabPage(item:nav.NavigationChoice(id:"one",label:"概览"),
        panel:ui.fieldDescription("正文"))],"one",nil)
      @[tabs.children[1],tabs.children[0]]
    return componentApplication(host(core.ui(NodeKind.column,children=kids)),"Malformed narrow shape")
  when compiles(galleryApplication(mobile=true,phoneP5Navigation=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure()))

proc scenario(abi:uint32,demo,category:string) =
  accepted="";staged="";selection=0
  var id,mount,seq:uint64
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,640,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let frames=getEnv("LEAF_P5_NAV_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batches:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batches.add(name)
  proc rev():uint64=accepted.word(20)
  proc gen():uint64=bindFrame.word(12)
  proc turn(name:string) =
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64,binding=1'u64,observed=0'u64):int32 =
    inc seq
    leaf_android_event(id,mount,session,gen(),h,seq,(if observed==0:rev() else:observed),binding,0)
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.handle(key))==0
    turn(name)
  proc checkValue(h:uint64,on:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,gen(),h,seq,rev(),1,uint32(on))
  proc edit(h:uint64,value:string,caret:int32):int32 =
    inc seq
    selection=caret.float64
    leaf_android_input(id,mount,session,gen(),h,seq,rev(),1,uint32(ord(change)),
      (if value.len>0:cast[ptr uint8](unsafeAddr value[0]) else:nil),csize_t(value.len),0,caret,caret)
  proc tab(h:uint64,index:uint32,r:uint64):int32 =
    inc seq
    leaf_android_tab(id,mount,session,gen(),h,seq,r,r,index)
  proc step(h:uint64):int32=click(h,rev())
  save("directory")
  visit("nav-" & category,"category")
  var pages=0
  while mark("entry-" & demo) notin accepted:
    require pages<8
    inc pages
    visit("catalog-next","catalog-" & $pages)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batches.join("\n") & "\n")
  let back=accepted.handle("directory-back")
  case demo
  of "stepper":
    let next=accepted.handle("step-next")
    let prev=accepted.handle("step-prev")
    let done=accepted.handle("step-done")
    let ready=accepted.handle("template-ready")
    check step(next)!=0
    check step(prev)!=0
    check step(done)!=0
    require checkValue(ready,true)==0
    turn("ready")
    let here=rev()
    require step(next)==0
    turn("fields")
    let draft=accepted.handle("step-draft")
    check click(next,here,here)!=0
    check step(next)!=0
    require edit(draft,"原生😀",4)==0
    turn("edited")
    require step(next)==0
    turn("done")
    check "完成创建（仅保留内存草稿）：原生😀" in accepted
    check edit(draft,"迟到",2)!=0
    require step(prev)==0
    turn("returned")
    check accepted.handle("step-draft")!=draft
    check "原生😀" in accepted
  of "sidebar":
    let sub=accepted.handle("components")
    let settings=accepted.handle("settings")
    let toggle=accepted.handle("toggle-sidebar")
    require checkValue(sub,true)==0
    turn("components")
    check "当前栏目：组件" in accepted
    require checkValue(settings,true)==0
    turn("settings")
    check "当前栏目：设置" in accepted
    require click(toggle)==0
    turn("hidden")
    check checkValue(sub,true)!=0
    require click(toggle)==0
    turn("shown")
    check accepted.handle("settings")!=settings
  of "settings":
    let input=accepted.handle("density-edit")
    let apply=accepted.handle("settings-apply")
    let cancel=accepted.handle("settings-cancel")
    let reset=accepted.handle("settings-reset")
    let notification=accepted.handle("notification")
    let appearance=accepted.handle("appearance")
    require edit(input,"坏值",2)==0
    turn("bad")
    require click(apply)==0
    turn("error")
    check "密度只能是「标准」或「紧凑」。" in accepted
    require click(cancel)==0
    turn("cancelled")
    require edit(input,"紧凑",2)==0
    turn("compact")
    require click(apply)==0
    turn("saved")
    check "已应用内存状态：紧凑" in accepted
    require checkValue(notification,true)==0
    turn("notifications")
    let notify=accepted.handle("notify-setting")
    require checkValue(notify,false)==0
    turn("notify-off")
    require click(apply)==0
    turn("notify-saved")
    check "已应用内存状态：紧凑 · 已关闭提醒" in accepted
    require click(reset)==0
    turn("defaults")
    require click(cancel)==0
    turn("defaults-cancelled")
    require checkValue(appearance,true)==0
    turn("appearance")
    check "紧凑" in accepted
  of "tabs":
    let strip=accepted.handle("tab-strip")
    let reject=accepted.handle("p5-reject")
    let draft=accepted.handle("tab-draft")
    require edit(draft,"页签草稿😀",6)==0
    turn("edited")
    check tab(strip,2,rev())!=0
    require checkValue(reject,true)==0
    turn("hold")
    let prior=rev()
    require tab(strip,1,prior)==0
    check tab(strip,1,prior)!=0
    turn("refused")
    check "本轮增添窗口布局和键盘导航。" notin accepted
    require checkValue(reject,false)==0
    turn("release")
    check tab(strip,1,prior)!=0
    require tab(strip,1,rev())==0
    turn("changes")
    check "本轮增添窗口布局和键盘导航。" in accepted
    check edit(draft,"过期",2)!=0
    require tab(strip,0,rev())==0
    turn("returned")
    check accepted.handle("tab-draft")!=draft
    check "页签草稿😀" in accepted
  else:discard
  require click(back)==0
  turn("left")
  check not ("step-draft" in accepted or "tab-draft" in accepted or "density-edit" in accepted)

suite "formal Android P5 navigation owner":
  test "mismatched rail titles and misplaced panels reject before native stage":
    for shape in ["stepper-title","tabs-order"]:
      malformed=shape
      staged="";accepted=""
      var id,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      check leaf_android_attach(id,360,640,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
      require leaf_android_close(id)==0
    malformed=""
  for abi in [15'u32,16'u32]:
    test "Stepper refuses invalid jumps, visits and restores draft (ABI " & $abi & ")":
      scenario(abi,"stepper","基础")
    test "Sidebar uses shared grouped radio state and retires closed controls (ABI " & $abi & ")":
      scenario(abi,"sidebar","布局")
    test "Settings validates, applies, cancels and resets a draft (ABI " & $abi & ")":
      scenario(abi,"settings","高级")
    test "Tabs is controlled and remounts accepted draft (ABI " & $abi & ")":
      scenario(abi,"tabs","高级")
