import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui/[structured_input,format_input]
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
var deniedFixture:string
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

when not declared(leaf_android_structured_submit):
  proc leaf_android_structured_submit(id,mount,session,epoch,handle,seq,rev,binding:uint64,code:uint32):int32=AndroidRejected
when not declared(androidFactoryHasNamedInputs):
  proc androidFactoryHasNamedInputs():bool=false

registerAndroidApplication(proc():Application =
  if deniedFixture!="":
    let change=proc(_:Event)=discard
    let item=case deniedFixture
      of "short":otpInput("六位验证码","27",length=4,key="p3-otp",onChange=proc(_:string):bool=true)
      of "misplaced":structuredEdit("3",StructuredKeys.number,change,change,key="value")
      else:structuredEdit("",StructuredKeys.search,change,nil,key="search")
    return componentApplication(host(item),"Unsupported Android field mode or scope")
  when compiles(galleryApplication(mobile=true,phoneNamedInputs=true)):
    galleryApplication(mobile=true,phoneNamedInputs=androidFactoryHasNamedInputs())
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
  let frames=if abi<15:"" else:getEnv("LEAF_STRUCTURED_FRAMES")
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
  visit("nav-表单","category")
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
  let editor=accepted.handle(case demo
    of "number-input":"value"
    of "time-field":"time-edit"
    else:"otp-edit")
  let accept=accepted.handle("p3-accept")
  proc input(value:string,kind=1'u32,phase=0'u32):int32 =
    inc seq
    leaf_android_input(id,mount,session,epoch,editor,seq,rev(),1,kind,
      (if value.len==0:nil else:cast[ptr uint8](unsafeAddr value[0])),csize_t(value.len),phase,
      int32(value.len),int32(value.len))
  proc request(code:uint32,revision=0'u64):int32 =
    inc seq
    leaf_android_structured_submit(id,mount,session,epoch,editor,seq,
      (if revision==0:rev() else:revision),1,code)
  proc draft(value,name:string) =
    require input(value)==0
    turn(name)

  check input("9",2)!=0 # ordinary submit cannot bypass the precise key path
  case demo
  of "number-input":
    let plus=accepted.handle("increment")
    let minus=accepted.handle("decrement")
    require request(1)==0
    check request(1)!=0 # one key fact per accepted frame
    turn("key-up")
    check "4" in accepted
    require click(plus)==0
    turn("plus")
    draft("99","invalid")
    check "有效步进值" in accepted
    require request(0)==0
    turn("invalid-enter")
    require request(4)==0
    turn("max")
    check click(plus)!=0
    require request(3)==0
    turn("min")
    check click(minus)!=0
    let old=rev()
    require checked(accept,false)==0
    turn("reject")
    check request(1,old)!=0
    require request(1)==0
    turn("refused")
    require checked(accept,true)==0
    turn("accept")
    require click(plus)==0
    turn("after-refusal")
  of "time-field":
    let readOnly=accepted.handle("p3-read-only")
    let disabled=accepted.handle("p3-disabled")
    let preset=accepted.handle("14:30")
    draft("25:72","invalid")
    check "有效的 HH:mm" in accepted
    require request(0)==0
    turn("invalid-enter")
    require request(1)==0
    turn("time-up")
    check "09:45" in accepted
    draft("23:55","late")
    require request(1)==0
    turn("clamped")
    check "23:59" in accepted
    require checked(readOnly,true)==0
    turn("read-only")
    check request(2)!=0 and input("11:11")!=0 and click(preset)!=0
    require checked(readOnly,false)==0
    turn("writeable")
    require checked(disabled,true)==0
    turn("disabled")
    check request(2)!=0 and input("11:11")!=0 and click(preset)!=0
    require checked(disabled,false)==0
    turn("enabled")
    require click(preset)==0
    turn("preset")
    check "14:30" in accepted
  else:
    check request(0)!=0
    draft("27q","invalid")
    check "ASCII 数字" in accepted
    draft("271828","complete")
    check "完整输入通知 1" in accepted
    draft("271828","duplicate")
    draft("","clear")
    require checked(accept,false)==0
    turn("reject")
    draft("123456","refused")
    require checked(accept,true)==0
    turn("accept")
    draft("000123","second")
    check "完整输入通知 2" in accepted

suite "Android formal NumberInput TimeField OtpInput":
  test "ABI 12 does not advertise the three new routes":
    for demo in ["number-input","time-field","otp-input"]:scenario(12,demo)
  for fixture in ["short","misplaced","search"]:
    test "Reject unsupported structured fixture: " & fixture:
      deniedFixture=fixture
      defer:deniedFixture=""
      staged="";accepted="";bound="";framesInTurn.setLen(0)
      var id,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      defer:check leaf_android_close(id)==0
      check leaf_android_attach(id,360,700,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
  for abi in [15'u32,16'u32]:
    for demo in ["number-input","time-field","otp-input"]:
      test demo & " ABI " & $abi:scenario(abi,demo)
