import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui/structured_input
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var accepted,staged,bound:string
var forged=false
proc command(ctx:pointer,tag:uint32,bytes:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](m)
    (dims[0],dims[1])=(74.0,32.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],bytes,int(n))
    if tag==2:staged=b else:bound=b
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,n=8):uint64 =
  for i in 0..<n:result=result or uint64(ord(s[at+i])) shl (8*i)
proc mark(key:string):string="/k:" & $key.len & ":" & key
proc target(s,key:string):uint64 =
  var at=s.find(mark(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)

when not declared(androidFactoryHasP7):
  proc androidFactoryHasP7():bool=false

registerAndroidApplication(proc():Application =
  if forged:return componentApplication(host(structuredEdit("不可编辑",StructuredKeys.none,
    proc(e:Event)=discard,nil,key="answer",readOnly=true)),"Unscoped EDIT")
  when compiles(galleryApplication(mobile=true,phoneP7=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data()))

proc scenario(abi:uint32,demo:string) =
  var id,mount:uint64
  accepted="";staged="";bound=""
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let gen=bound.word(12)
  var seq:uint64
  let frames=getEnv("LEAF_P7_DISPLAY_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batch.add(name)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,gen,h,seq,accepted.word(20),1,0)
  proc toggle(h:uint64,value:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,gen,h,seq,accepted.word(20),1,uint32(value))
  proc edit(h:uint64,value:string,kind=change):int32 =
    inc seq
    leaf_android_input(id,mount,session,gen,h,seq,accepted.word(20),1,uint32(ord(kind)),
      cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,int32(value.len div 3),int32(value.len div 3))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.target(key))==0
    turn(name)
  save("directory")
  visit("nav-基础","category")
  var page=0
  while mark("entry-" & demo) notin accepted:
    require page<8
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let back=accepted.target("directory-back")
  case demo
  of "bubble":
    check "新的主题稿可以预览了吗？" in accepted and "长标题会换行" in accepted
  of "marker":
    check "创建 · 已完成" in accepted and "校对 · 当前" in accepted and "归档 · 待处理" in accepted
  of "message":
    check "收到 · 林知远 · 10:24 · 已接收" in accepted and "发出 · 我 · 10:26 · 已发送" in accepted
  of "questionnaire":
    let advance=accepted.target("advance-question")
    let prev=accepted.target("previous-question")
    let reset=accepted.target("reset-question")
    let view=accepted.target("p7-view-only")
    let lock=accepted.target("p7-lock-form")
    let reject=accepted.target("p7-refuse")
    let arm=accepted.target("p7-rearm")
    let input=accepted.target("answer")
    require click(advance)==0
    turn("required")
    check "请填写此必填问题。" in accepted
    require edit(input,"李清")==0
    turn("chinese")
    require toggle(view,true)==0
    turn("readonly")
    check edit(input,"改名")!=0 and click(reset)!=0
    require click(advance)==0
    turn("browse")
    require click(prev)==0
    turn("return")
    require toggle(view,false)==0
    turn("writable")
    require toggle(lock,true)==0
    turn("locked")
    check click(advance)!=0
    require toggle(lock,false)==0
    turn("unlocked")
    require click(advance)==0
    turn("choice")
    require toggle(accepted.target("option-easy"),true)==0
    turn("chosen")
    require click(advance)==0
    turn("checks")
    check toggle(accepted.target("option-external"),true)!=0
    require toggle(accepted.target("option-layout"),true)==0
    turn("checked")
    require click(advance)==0
    turn("minutes")
    let minutes=accepted.target("answer")
    require edit(minutes,"12x")==0
    turn("bad-draft")
    require click(advance)==0
    turn("invalid")
    check "整数" in accepted
    require edit(minutes,"15")==0
    turn("valid")
    require toggle(reject,true)==0
    turn("hold")
    require click(advance)==0
    turn("refused")
    check "提交被拒绝" in accepted
    check click(advance)!=0
    require click(arm)==0
    turn("armed")
    require toggle(reject,false)==0
    turn("release")
    require click(advance)==0
    turn("submitted")
    check "模型收到 4 个有稳定 ID 的答案" in accepted
    require click(reset)==0
    turn("reset")
    check "已明确重置草稿" in accepted and "李清" notin accepted
  else:discard
  require click(back)==0
  turn("left")

suite "formal native P7 display and questionnaire":
  for abi in [15'u32,16'u32]:
    test "Bubble alignment fixture (ABI " & $abi & ")":scenario(abi,"bubble")
    test "Marker named states (ABI " & $abi & ")":scenario(abi,"marker")
    test "Message caption and directional body (ABI " & $abi & ")":scenario(abi,"message")
    test "Questionnaire accepted answers and explicit reset (ABI " & $abi & ")":scenario(abi,"questionnaire")
  test "read-only EDIT outside the shared question field fails before stage":
    forged=true
    defer:forged=false
    var id,mount:uint64
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    staged="";accepted=""
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,700,1,addr mount)!=0
    check accepted.len==0 and staged.len==0
