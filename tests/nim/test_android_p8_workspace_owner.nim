import std/[os,strutils,unittest]
import leaf/core
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound,menu:string
var framesInTurn:seq[string]
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let size=cast[ptr UncheckedArray[cdouble]](m)
    (size[0],size[1])=if tag==1:(74.0,32.0) else:(0.0,0.0)
  of 2,6,13:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    case tag
    of 2:staged=b
    of 6:bound=b
    else:menu=b
  of 3:
    accepted=staged
    framesInTurn.add(accepted)
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,n=8):uint64 =
  for i in 0..<n:result=result or uint64(ord(s[at+i])) shl (i*8)
proc mark(key:string):string="/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  var at=s.find(mark(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)

when not declared(leaf_android_workspace):
  proc leaf_android_workspace(id,mount,session,epoch,root,source,seq,rev:uint64,action:uint32,x,y:float64):int32=AndroidRejected
when not declared(androidFactoryHasP8Workspace):
  proc androidFactoryHasP8Workspace():bool=false

registerAndroidApplication(proc():Application =
  when compiles(galleryApplication(mobile=true,phoneP8Workspace=true)):
    galleryApplication(mobile=true,phoneP8Workspace=androidFactoryHasP8Workspace())
  else:galleryApplication(mobile=true))

proc scenario(abi:uint32,demo:string) =
  var id,mount:uint64
  accepted="";staged="";bound="";framesInTurn.setLen(0)
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let epoch=bound.word(12)
  var seq:uint64
  let frames=getEnv("LEAF_P8_WORKSPACE_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:
      writeFile(dir / (name & ".count"),$framesInTurn.len)
      for i,frame in framesInTurn:writeFile(dir / (name & "-" & $i & ".lav"),frame)
    framesInTurn.setLen(0)
    batch.add(name)
  proc rev():uint64=accepted.word(20)
  proc turn(name:string) =
    checkpoint name
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,epoch,h,seq,rev(),1,0)
  proc checked(h:uint64,v:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,epoch,h,seq,rev(),1,uint32(v))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.handle(key))==0
    turn(name)
  proc fit(width:float64,name:string) =
    let revision=rev()
    require leaf_android_resize_result(id,mount,width,700)==0
    check rev()==revision
    save(name)

  save("directory")
  visit("nav-高级","category")
  var page=0
  while mark("entry-" & demo) notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let back=accepted.handle("directory-back")
  let root=accepted.handle("workspace-board")
  let notes=accepted.handle("tab-notes")
  let guide=accepted.handle("tab-guide")
  let stretch=if demo=="grid-layout":accepted.handle("stretch-guide") else:0'u64
  let editor=accepted.handle("workspace-edit")
  let commands=accepted.handle("commands-guide")
  let divider=if demo=="dock":accepted.handle("divider-0") else:0'u64
  let reject=accepted.handle("workspace-reject")
  let lock=accepted.handle("workspace-lock")
  proc workspace(h:uint64,x,y:float64,action=0'u32,revision=0'u64):int32 =
    inc seq
    leaf_android_workspace(id,mount,session,epoch,root,h,seq,
      (if revision==0:rev() else:revision),action,x,y)
  proc input(value:string,revision=0'u64):int32 =
    inc seq
    leaf_android_input(id,mount,session,epoch,editor,seq,
      (if revision==0:rev() else:revision),1,1,cast[ptr uint8](unsafeAddr value[0]),
      csize_t(value.len),0,0,0)
  require input("保留的工作区草稿")==0
  turn("typed")
  if demo=="dock":
    fit(560,"roomy")
    require workspace(divider,0,0,2)==0
    turn("keyboard-split")
    fit(360,"compact")
    let before=rev()
    require click(guide)==0
    turn("hidden")
    check input("隐藏写入")!=0
    require click(notes)==0
    turn("shown")
    check input("旧连接重放",before)!=0
    require checked(reject,true)==0
    turn("reject")
    require workspace(notes,285,155)==0
    turn("refused")
    check "已拒绝布局提案" in accepted
    require checked(reject,false)==0
    turn("allow")
    require workspace(notes,285,155)==0
    turn("docked")
    check "已接受一次完整布局提案" in accepted
  else:
    check workspace(notes,140,155)!=0 # occupied source cell
    require workspace(notes,45,250)==0
    turn("moved")
    require workspace(guide,310,180)==0
    turn("guide-moved")
    require workspace(stretch,310,250)==0
    turn("stretched")
    inc seq
    require leaf_android_menu(id,mount,session,epoch,commands,seq,rev(),1)==0
    let generation=seq
    if frames.len>0:writeFile(dir / "commands.lav",menu)
    let shrink="4"
    inc seq
    require leaf_android_action(id,mount,session,epoch,commands,seq,rev(),1,generation,
      cast[ptr uint8](unsafeAddr shrink[0]),1)==0
    turn("menu-shrink")
    inc seq
    check leaf_android_action(id,mount,session,epoch,commands,seq,rev(),1,generation,
      cast[ptr uint8](unsafeAddr shrink[0]),1)!=0
  let beforeLock=rev()
  require checked(lock,true)==0
  turn("locked")
  check workspace(guide,40,100,revision=beforeLock)!=0
  check workspace(notes,300,125)!=0
  fit(216,"narrow")
  fit(360,"wide")
  require click(back)==0
  turn("left")
  check workspace(notes,300,125)!=0
  visit("entry-" & demo,"reopened")
  check "保留的工作区草稿" in accepted

suite "formal Android P8c workspace":
  for abi in [15'u32,16'u32]:
    for demo in ["dock","grid-layout"]:
      test demo & " accepted owner route, ABI " & $abi:scenario(abi,demo)
