import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui/[structured_input,format_input]
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
var rejectedFixture:string
var framesInTurn,effects:seq[string]
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let size=cast[ptr UncheckedArray[cdouble]](m)
    (size[0],size[1])=if tag==1:(74.0,32.0) else:(0.0,0.0)
  of 2,6,8:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    case tag
    of 2:staged=b
    of 6:bound=b
    else:effects.add(b)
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

when not declared(leaf_android_gallery_range):
  proc leaf_android_gallery_range(id,mount,session,epoch,handle,seq,rev:uint64,value:int32):int32=AndroidRejected
when not declared(androidFactoryHasRangeColor):
  proc androidFactoryHasRangeColor():bool=false
registerAndroidApplication(proc():Application =
  if rejectedFixture!="":
    let item=case rejectedFixture
      of "range":slider("缩放比例",0,100,10,30,proc(_:Event)=discard,key="p3-slider")
      of "rating":rating("使用体验评分",3,proc(_:Event)=discard,key="wrong-rating")
      else:colorPicker("强调色","#FF000080",Rgba8(r:255,a:128),key="unrelated-color")
    return componentApplication(host(item),"Unsupported native range or color scope")
  when compiles(galleryApplication(mobile=true,phoneRangeColor=true)):
    galleryApplication(mobile=true,phoneRangeColor=androidFactoryHasRangeColor())
  else:galleryApplication(mobile=true))

proc scenario(abi:uint32,demo:string) =
  var id,mount:uint64
  accepted="";staged="";bound="";framesInTurn.setLen(0);effects.setLen(0)
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.word(4)
  let epoch=bound.word(12)
  var seq:uint64
  let frames=if abi<15:"" else:getEnv("LEAF_RANGE_COLOR_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:
      writeFile(dir / (name & ".count"),$framesInTurn.len)
      for i,frame in framesInTurn:writeFile(dir / (name & "-" & $i & ".lav"),frame)
      if effects.len>0:
        writeFile(dir / (name & ".effects"),$effects.len)
        for i,frame in effects:writeFile(dir / (name & "-edit-" & $i & ".lav"),frame)
    framesInTurn.setLen(0)
    effects.setLen(0)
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
  visit((if demo=="color-picker":"nav-表单" else:"nav-基础"),"category")
  var page=0
  while mark("entry-" & demo) notin accepted:
    require page<10
    inc page
    visit("catalog-next","catalog-" & $page)
  if abi<15:
    check click(accepted.handle("entry-" & demo))!=0
    return
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let accept=accepted.handle("p3-accept")
  proc target(h:uint64,value:int32,revision=0'u64):int32 =
    inc seq
    leaf_android_gallery_range(id,mount,session,epoch,h,seq,
      (if revision==0:rev() else:revision),value)
  if demo=="slider":
    let handle=accepted.handle("p3-slider")
    let setModel=accepted.handle("p3-set-slider")
    let locked=accepted.handle("p3-read-only")
    let disabled=accepted.handle("p3-disabled")
    check target(handle,67)!=0 and target(handle,105)!=0
    require target(handle,70)==0
    turn("step")
    check "缩放比例：70%" in accepted
    require target(handle,0)==0
    turn("min")
    check "缩放比例：0%" in accepted
    require target(handle,100)==0
    turn("max")
    check "缩放比例：100%" in accepted
    require checked(accept,false)==0
    turn("refuse-mode")
    require target(handle,25)==0
    turn("refused")
    require checked(locked,true)==0
    turn("read-only")
    check target(handle,50)!=0
    require checked(locked,false)==0
    turn("read-write")
    require checked(disabled,true)==0
    turn("disabled")
    check target(handle,25)!=0
    require checked(disabled,false)==0
    turn("enabled")
    require checked(accept,true)==0
    turn("accept-mode")
    require click(setModel)==0
    turn("model80")
    check "缩放比例：80%" in accepted
  elif demo=="rating":
    let one=accepted.handle("star-1")
    let four=accepted.handle("star-4")
    let five=accepted.handle("star-5")
    let locked=accepted.handle("p3-read-only")
    let disabled=accepted.handle("p3-disabled")
    require checked(four,true)==0
    turn("four")
    check "4 / 5 星" in accepted
    require checked(five,true)==0
    turn("five")
    check "5 / 5 星" in accepted
    require checked(accept,false)==0
    turn("refuse-mode")
    require checked(one,true)==0
    turn("refused")
    require checked(locked,true)==0
    turn("read-only")
    check checked(one,true)!=0
    require checked(locked,false)==0
    turn("read-write")
    require checked(disabled,true)==0
    turn("disabled")
    check checked(one,true)!=0
  else:
    let edit=accepted.handle("hex-edit")
    let alpha=accepted.handle("channel-3")
    let disabled=accepted.handle("p3-disabled")
    let apply=accepted.handle("apply-color")
    let cancel=accepted.handle("cancel-color")
    proc draft(s,name:string) =
      inc seq
      require leaf_android_input(id,mount,session,epoch,edit,seq,rev(),1,1,
        cast[ptr uint8](unsafeAddr s[0]),csize_t(s.len),0,int32(s.len),int32(s.len))==0
      turn(name)
    draft("#FF000080","translucent")
    check "颜色预览 #FF000080" in accepted
    require target(alpha,0)==0
    turn("transparent")
    check "#FF000000" in accepted
    require click(apply)==0
    turn("applied")
    check "已应用：#FF000000" in accepted
    draft("#GG5588","invalid")
    check "请输入 #RRGGBB" in accepted
    check click(apply)!=0
    require click(cancel)==0
    turn("cancel")
    draft("#00FF00","green")
    require checked(accept,false)==0
    turn("refuse-mode")
    require click(apply)==0
    turn("refused")
    require click(cancel)==0
    turn("reset")
    check "#FF000000" in accepted
    check target(alpha,256)!=0
    require checked(disabled,true)==0
    turn("disabled")
    check target(alpha,255)!=0 and click(apply)!=0 and click(cancel)!=0
    inc seq
    let stray="#123456"
    check leaf_android_input(id,mount,session,epoch,edit,seq,rev(),1,1,
      cast[ptr uint8](unsafeAddr stray[0]),csize_t(stray.len),0,0,0)!=0
    require checked(disabled,false)==0
    turn("enabled")

suite "Android formal Slider Rating ColorPicker":
  for fixture in ["range","rating","bitmap"]:
    test "Reject scope/shape: " & fixture:
      rejectedFixture=fixture
      defer:rejectedFixture=""
      staged="";accepted="";bound="";framesInTurn.setLen(0)
      var id,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      defer:check leaf_android_close(id)==0
      check leaf_android_attach(id,360,700,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
  for abi in [15'u32,16'u32]:
    for demo in ["slider","rating","color-picker"]:
      test demo & " ABI " & $abi:scenario(abi,demo)
