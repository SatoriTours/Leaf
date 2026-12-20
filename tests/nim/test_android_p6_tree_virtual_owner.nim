import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description,gallery_data_protocol]
import leaf/components
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
var published:seq[string]
var wrongViewport=false
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    (dims[0],dims[1])=if tag==1:(74.0,24.0) else:(0.0,0.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:bound=b
  of 3:
    accepted=staged
    published.add(accepted)
  of 4:staged=""
  else:discard
  0

proc word(s:string,i:int,n=8):uint64 =
  for k in 0..<n:result=result or uint64(ord(s[i+k])) shl (k*8)
proc mark(key:string):string="/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  var at=s.find(mark(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)

registerAndroidApplication(proc():Application =
  if wrongViewport:
    return componentApplication(host(virtualList("bad",@["one"],
      proc(i:int):Node=ui(NodeKind.text,text="可变高度"),
      estimatedHeight=28,label="标记冒用",styles=style({"height":"120","width":"full"}),
      attributes=style({"ui_role":"galleryVirtualViewport","ui_virtual_jump":"1:last"}))),"Wrong viewport")
  galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
    phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
    phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data()))

proc scenario(abi:uint32,demo:string) =
  accepted="";staged="";bound="";published.setLen(0)
  var id,mount:uint64
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,640,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let generation=bound.word(12)
  var sequence:uint64
  let frames=getEnv("LEAF_P6_TREE_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batches:seq[string]
  proc save(name:string) =
    if frames.len>0:
      writeFile(dir / (name & ".count"),$published.len)
      for i,b in published:writeFile(dir / (name & "-" & $i & ".lav"),b)
    published.setLen(0)
    batches.add(name)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64,row=false,older=0'u64):int32 =
    inc sequence
    let revision=if older==0:accepted.word(20) else:older
    leaf_android_event(id,mount,session,generation,h,sequence,revision,(if row:revision else:1),0)
  proc checked(h:uint64,value:bool):int32 =
    inc sequence
    leaf_android_checked(id,mount,session,generation,h,sequence,accepted.word(20),1,uint32(value))
  proc gesture(h:uint64,action:DataGesture,index:uint32,rev=0'u64):int32 =
    inc sequence
    let r=if rev==0:accepted.word(20) else:rev
    leaf_android_data(id,mount,session,generation,h,sequence,r,r,uint32(ord(action)),index)
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.handle(key))==0
    turn(name)
  save("directory")
  visit("nav-高级","category")
  var page=0
  while mark("entry-" & demo) notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batches.join("\n") & "\n")
  let reject=accepted.handle("p6-reject")
  let back=accepted.handle("directory-back")
  if demo=="tree":
    let tree=accepted.handle("items")
    let failure=accepted.handle("p6-tree-failure")
    let complete=accepted.handle("p6-tree-complete")
    check gesture(tree,DataGesture.select,5)!=0
    check gesture(tree,DataGesture.expand,2)!=0
    require gesture(tree,DataGesture.collapse,1)==0
    turn("collapsed")
    check "colors.json" notin accepted
    check gesture(tree,DataGesture.select,2)!=0
    require gesture(tree,DataGesture.expand,1)==0
    turn("expanded")
    check "colors.json" in accepted
    require checked(reject,true)==0
    turn("hold")
    require gesture(tree,DataGesture.expand,4)==0
    turn("refused")
    check "main.nim" notin accepted
    require checked(reject,false)==0
    turn("release")
    let old=accepted.word(20)
    require gesture(tree,DataGesture.expand,4)==0
    turn("loading")
    check gesture(tree,DataGesture.expand,4,old)!=0
    check gesture(tree,DataGesture.expand,4)!=0
    require click(failure)==0
    turn("failed")
    require gesture(tree,DataGesture.expand,4)==0
    turn("retry")
    require click(complete)==0
    turn("loaded")
    check "main.nim" in accepted
    require gesture(tree,DataGesture.select,6)==0
    turn("selected")
    check "模型选中：example-main" in accepted
    require click(back)==0
    turn("left")
    check gesture(tree,DataGesture.select,0)!=0
  else:
    let lastButton=accepted.handle("p6-virtual-last")
    let firstButton=accepted.handle("p6-virtual-first")
    let viewport=accepted.handle("p6-virtual")
    proc source(s:string):uint64 =
      let key=mark("p6-virtual")
      var pos=s.find(key)
      while pos>=0 and s[pos+key.len]=='/':pos=s.find(key,pos+key.len)
      doAssert pos>=0
      var at=pos+key.len
      for _ in 1..3:at+=4+int(s.word(at,4))
      doAssert s.word(at+12,4)==1
      s.word(at+16)
    let initialSource=accepted.source()
    turn("head-rows")
    require "样例记录 1" in accepted
    let first=accepted.handle("record-1")
    check accepted.count("/item/k:") in 1..12
    require click(lastButton)==0
    turn("jump-end")
    check click(first,row=true)!=0
    turn("tail-rows")
    require "样例记录 10000" in accepted
    let last=accepted.handle("record-10000")
    check accepted.count("/item/k:") in 1..12
    check click(first,row=true)!=0
    let beforeHold=accepted.word(20)
    require checked(reject,true)==0
    turn("hold")
    check click(last,row=true,older=beforeHold)!=0
    require click(last,row=true)==0
    turn("refused")
    check "当前选择：record-10000" notin accepted
    require checked(reject,false)==0
    turn("release")
    require click(last,row=true)==0
    turn("selected")
    check "当前选择：record-10000" in accepted
    require click(firstButton)==0
    turn("jump-start")
    let currentSource=accepted.source()
    let head=if mark("record-1") in accepted:accepted.handle("record-1") else:0'u64
    turn("home-rows")
    let rebuilt=if mark("record-1") in accepted:accepted.handle("record-1") else:head
    require rebuilt!=0
    check rebuilt!=first
    check accepted.count("/item/k:") in 1..12
    check click(last,row=true)!=0
    require currentSource!=initialSource
    inc sequence
    check leaf_android_scroll(id,mount,session,generation,viewport,sequence,accepted.word(20),initialSource,102)!=0
    inc sequence
    require leaf_android_scroll(id,mount,session,generation,viewport,sequence,accepted.word(20),currentSource,102)==0
    turn("scroll")
    turn("scroll-rows")
    require click(back)==0
    turn("left")
    check click(rebuilt,row=true)!=0
    inc sequence
    check leaf_android_scroll(id,mount,session,generation,viewport,sequence,accepted.word(20),initialSource,100)!=0

suite "formal Android P6 Tree and VirtualList":
  for abi in [15'u32,16'u32]:
    test "tree visible native gestures and loading lifecycle (ABI " & $abi & ")":scenario(abi,"tree")
    test "official virtual viewport lazily jumps to source tail (ABI " & $abi & ")":scenario(abi,"virtual-list")

  test "a variable-height source cannot impersonate the Gallery fixed virtual viewport":
    wrongViewport=true
    defer:wrongViewport=false
    published.setLen(0)
    var id,mount:uint64
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,640,1,addr mount)!=0
    check published.len==0
