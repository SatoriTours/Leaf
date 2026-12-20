import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description,gallery_data_protocol]
import leaf/components
import leaf/ui/gallery_data as data
import leaf/ui/gallery_navigation as nav
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
var treeFixture=false
proc hostCommand(ctx:pointer,tag:uint32,bytes:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    (dims[0],dims[1])=if tag==1:(74.0,24.0) else:(0.0,0.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],bytes,int(n))
    if tag==2:staged=b else:bound=b
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,i:int,n=8):uint64 =
  for k in 0..<n:result=result or uint64(ord(s[i+k])) shl (k*8)
proc marker(key:string):string="/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  var at=s.find(marker(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)

when not declared(leaf_android_data):
  proc leaf_android_data(id,mount,session,epoch,handle,sequence,revision,binding:uint64,
      action,index:uint32):int32=AndroidRejected
when not declared(androidFactoryHasP6Data):
  proc androidFactoryHasP6Data():bool=false

registerAndroidApplication(proc():Application =
  if treeFixture:return componentApplication(host(nav.scrollable("外滚动",@[
    data.tree("嵌套的树",[TreeEntry(id:"only",label:"Only")],"",nil)],180)),"Unsupported nested tree")
  when compiles(galleryApplication(mobile=true,phoneP6Data=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts()))

proc create(abi:uint32,w:float64):tuple[id,mount:uint64] =
  staged="";accepted="";bound=""
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:hostCommand)
  require leaf_android_create(addr cb,addr result.id)==0
  require leaf_android_attach(result.id,w,640,1,addr result.mount)==0
  require leaf_android_phase(result.id,result.mount,AndroidResume)==0

proc scenario(abi:uint32,demo:string) =
  let (id,mount)=create(abi,360)
  defer:check leaf_android_close(id)==0
  let session=accepted.word(4)
  let generation=bound.word(12)
  var sequence:uint64
  let frames=getEnv("LEAF_P6_DATA_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batches:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batches.add(name)
  proc turn(name:string) =
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc sequence
    leaf_android_event(id,mount,session,generation,h,sequence,accepted.word(20),1,0)
  proc checkOn(h:uint64,value:bool):int32 =
    inc sequence
    leaf_android_checked(id,mount,session,generation,h,sequence,accepted.word(20),1,uint32(value))
  proc gesture(h:uint64,action:DataGesture,index:uint32,revision=0'u64):int32 =
    inc sequence
    let r=if revision==0:accepted.word(20) else:revision
    leaf_android_data(id,mount,session,generation,h,sequence,r,r,uint32(ord(action)),index)
  proc input(h:uint64,kind:EventKind,value:string):int32 =
    inc sequence
    leaf_android_input(id,mount,session,generation,h,sequence,accepted.word(20),1,
      uint32(ord(kind)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,int32(value.len),int32(value.len))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.handle(key))==0
    turn(name)
  proc fit(w:float64,name:string) =
    let rev=accepted.word(20)
    require leaf_android_resize_result(id,mount,w,640)==0
    check accepted.word(20)==rev
    save(name)
  save("directory")
  visit(if demo=="pagination":"nav-基础" else:"nav-高级","category")
  var page=0
  while marker("entry-" & demo) notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batches.join("\n") & "\n")
  let reject=accepted.handle("p6-reject")
  let back=accepted.handle("directory-back")
  case demo
  of "list":
    let list=accepted.handle("items")
    let resize=accepted.handle("p6-list-size")
    check "draft-42" in accepted
    check gesture(list,DataGesture.select,2)!=0
    check gesture(list,DataGesture.activate,42)!=0
    check gesture(list,DataGesture.sort,0)!=0
    let old=accepted.word(20)
    require gesture(list,DataGesture.select,0)==0
    check gesture(list,DataGesture.activate,1)!=0
    turn("selected")
    check "已选择：draft-1" in accepted
    check gesture(list,DataGesture.activate,1,old)!=0
    require checkOn(reject,true)==0
    turn("hold")
    require gesture(list,DataGesture.select,3)==0
    turn("refused")
    check "已选择：draft-4" notin accepted
    require checkOn(reject,false)==0
    turn("release")
    require gesture(list,DataGesture.activate,3)==0
    turn("activated")
    check "已激活：draft-4" in accepted
    require click(resize)==0
    turn("empty")
    check gesture(list,DataGesture.activate,0)!=0
    require click(resize)==0
    turn("single")
    check "draft-1" in accepted and "draft-2" notin accepted
    require click(back)==0
    turn("left")
    check gesture(list,DataGesture.select,0)!=0
  of "pagination":
    let last=accepted.handle("p6-pages-last")
    let jump=accepted.handle("p6-pages-jump")
    let shrink=accepted.handle("p6-page-shrink")
    check "第 1 / 8 页 · 共 23 项" in accepted
    fit(216,"narrow")
    require click(last)==0
    turn("last")
    check "第 8 / 8 页 · 共 23 项" in accepted
    check "可见记录 23" in accepted and "可见记录 21" notin accepted
    require checkOn(reject,true)==0
    turn("hold")
    require input(jump,change,"3")==0
    turn("draft")
    require input(jump,submit,"3")==0
    turn("refused")
    check "第 3 / 8 页 · 共 23 项" notin accepted
    require checkOn(reject,false)==0
    turn("release")
    require input(jump,submit,"3")==0
    turn("jumped")
    check "第 3 / 8 页 · 共 23 项" in accepted
    require click(shrink)==0
    turn("shrunk")
    check "第 1 / 1 页 · 共 2 项" in accepted
    check click(last)!=0
    require click(back)==0
    turn("left")
  of "data-table":
    let report=accepted.handle("rows")
    let filter=accepted.handle("p6-report-filter")
    let advance=accepted.handle("report-pages-next")
    let ret=accepted.handle("report-pages-first")
    check "跨页已选 1 项" in accepted
    require gesture(report,DataGesture.sort,1)==0
    turn("ascending")
    check accepted.find("tokens")<accepted.find("draft") and accepted.find("draft")<accepted.find("theme")
    check gesture(report,DataGesture.check,1)!=0
    require gesture(report,DataGesture.check,0)==0
    turn("checked")
    check "跨页已选 2 项" in accepted
    require click(advance)==0
    turn("page2")
    require gesture(report,DataGesture.check,0)==0
    turn("cross-page")
    check "跨页已选 3 项" in accepted
    require checkOn(reject,true)==0
    turn("hold")
    require gesture(report,DataGesture.sort,1)==0
    turn("refused")
    check "降序" notin accepted
    require checkOn(reject,false)==0
    turn("release")
    require gesture(report,DataGesture.sort,1)==0
    turn("descending")
    check accepted.find("cover")<accepted.find("icons") and "排序：KB：降序" in accepted
    require gesture(report,DataGesture.check,0)==0
    turn("cover")
    check "跨页已选 4 项" in accepted
    require click(advance)==0
    turn("late")
    require click(filter)==0
    turn("filtered")
    check "跨页已选 2 项" in accepted
    check "第 1 / 1 页 · 共 3 项" in accepted
    check click(ret)!=0
    require click(back)==0
    turn("left")
    check gesture(report,DataGesture.sort,1)!=0
  else:discard

suite "formal Android P6 data owner":
  for abi in [15'u32,16'u32]:
    test "native list accepts only live enabled selection and activation (ABI " & $abi & ")":scenario(abi,"list")
    test "accepted page and controlled Enter draft survive refusal and shrink (ABI " & $abi & ")":scenario(abi,"pagination")
    test "numeric sort, page selection and filter are independent (ABI " & $abi & ")":scenario(abi,"data-table")

  test "Tree cannot mount a nested scrolling surface":
    treeFixture=true
    defer:treeFixture=false
    var id,mount:uint64
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:hostCommand)
    accepted="";staged=""
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    check leaf_android_attach(id,360,640,1,addr mount)!=0
    check staged.len==0 and accepted.len==0
