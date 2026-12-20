import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui as ui
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var accepted,staged,bound:string
var conflicting=false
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

when not declared(leaf_android_message_scroll):
  proc leaf_android_message_scroll(id,mount,session,epoch,handle,seq,r,b:uint64,offset:cdouble):int32= -1
  proc leaf_android_message_unread(id,mount,session,epoch,handle,seq,r,b:uint64,count:uint32):int32=AndroidRejected
  proc leaf_android_message_history(id,mount,session,epoch,handle,seq,r,b,generation:uint64):int32=AndroidRejected

registerAndroidApplication(proc():Application =
  if conflicting:
    let fake=core.ui(NodeKind.column,key="viewport",text="不得混用的视口",
      styles=style({"width":"full","height":"224"}),children= @[ui.scrollAreaContent(@[ui.fieldDescription("普通滚动")])],
      attributes=style({"ui_role":"scrollArea","ui_message_tail":"0","ui_gallery_scrollable":"true"}))
    return componentApplication(host(core.ui(NodeKind.column,children= @[fake])),"Conflicting marker")
  galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7()))

proc scenario(abi:uint32) =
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
  let frames=getEnv("LEAF_P7_MESSAGE_FRAMES")
  let dir=frames / $abi
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batch.add(name)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc revision():uint64=accepted.word(20)
  proc click(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,gen,h,seq,revision(),1,0)
  proc checked(h:uint64,value:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,gen,h,seq,revision(),1,uint32(value))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.target(key))==0
    turn(name)
  proc offset():float64 =
    doAssert accepted[0..3] in ["LAVH","LAVI"]
    cast[float64](accepted.word(accepted.len-12))
  proc unread():uint64=accepted.word(accepted.len-4,4)
  save("directory")
  visit("nav-基础","category")
  var page=0
  while mark("entry-message-scroller") notin accepted:
    require page<8
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-message-scroller","sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let vp=accepted.target("viewport")
  let append=accepted.target("p7-append")
  let more=accepted.target("p7-batch")
  let history=accepted.target("history")
  let refusal=accepted.target("p7-history-refuse")
  let failure=accepted.target("p7-history-error")
  let complete=accepted.target("p7-history-ok")
  let tail=accepted.target("tail")
  let theme=accepted.target("window-theme")
  let back=accepted.target("directory-back")
  proc move(value:float64,revisionOverride=0'u64):int32 =
    inc seq
    let r=if revisionOverride!=0:revisionOverride else:revision()
    leaf_android_message_scroll(id,mount,session,gen,vp,seq,r,r,value)
  proc report(count:uint32):int32 =
    inc seq
    leaf_android_message_unread(id,mount,session,gen,vp,seq,revision(),revision(),count)
  proc load(generation:uint64):int32 =
    inc seq
    leaf_android_message_history(id,mount,session,gen,history,seq,revision(),revision(),generation)
  let initial=offset()
  let before=revision()
  check unread()==0
  require click(append)==0
  turn("follow")
  check offset()>initial
  check move(0,before)<0
  check move(0)==0
  require click(more)==0
  turn("away")
  check offset()==0 and unread()==3
  check report(4)!=0
  require report(3)==0
  check report(3)!=0
  turn("ack")
  check "3 条新消息" in accepted
  check report(3)!=0
  check click(history)!=0
  require checked(refusal,true)==0
  turn("hold")
  require load(0)==0
  check load(0)!=0
  turn("refused")
  check load(0)!=0
  require checked(refusal,false)==0
  turn("release")
  require load(1)==0
  turn("loading")
  check "加载中" in accepted
  require click(failure)==0
  turn("failed")
  check "加载失败" in accepted
  require load(2)==0
  turn("retry")
  require click(complete)==0
  turn("prepended")
  check "old-3-1" in accepted
  check offset()>100 and unread()==3
  check load(3)!=0
  require click(tail)==0
  turn("tail")
  check unread()==0 and offset()>100
  require report(0)==0
  turn("cleared")
  check move(0)==0
  require click(theme)==0
  turn("same-serial")
  check offset()==0 and unread()==0
  require leaf_android_phase(id,mount,AndroidPause)==0
  check move(30)<0 and report(0)!=0 and load(3)!=0
  require leaf_android_phase(id,mount,AndroidResume)==0
  require click(append)==0
  turn("leave-with-unread")
  require report(1)==0
  turn("leave-ack")
  check "1 条新消息" in accepted
  require click(back)==0
  turn("left")
  check move(0)<0
  visit("entry-message-scroller","reopened")
  check "返回最新消息" in accepted and "1 条新消息" notin accepted
  check unread()==0 and offset()>100
  check move(0)<0

suite "formal Android MessageScroller owner":
  for abi in [15'u32,16'u32]:
    test "native position facts, dedup, retry and one-shot tail (ABI " & $abi & ")":scenario(abi)
  test "MessageScroller and generic P5 scroll markers cannot be mixed":
    conflicting=true
    defer:conflicting=false
    var id,mount:uint64
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    staged="";accepted=""
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,700,1,addr mount)!=0
    check staged.len==0 and accepted.len==0
