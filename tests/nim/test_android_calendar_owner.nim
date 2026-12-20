import std/[options,os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui/[temporal_input,structured_input]
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bound:string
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

proc parts(s:string):tuple[page,body:string] =
  if not s.startsWith("LAPO"):return (s,"")
  let cut=44+int(s.word(4,4))
  (s[44..<cut],s[cut..^1])

when not declared(leaf_android_calendar_key):
  proc leaf_android_calendar_key(id,mount,session,eventMount,handle,sequence,revision:uint64,code:uint32):int32=AndroidRejected
when not declared(androidFactoryHasCalendar):
  proc androidFactoryHasCalendar():bool=false

var fixture:string
registerAndroidApplication(proc():Application =
  if fixture!="":
    let item=if fixture=="stray":structuredEdit("2026-11-22",StructuredKeys.calendar,proc(_:Event)=discard,nil,key="date-edit")
      else:calendar("日历",CivilDate(year:2026,month:11,day:22),none(CivilDate),key="misplaced")
    return componentApplication(host(item),"Unapproved calendar shape")
  when compiles(galleryApplication(mobile=true,phoneCalendar=true)):
    galleryApplication(mobile=true,phoneCalendar=androidFactoryHasCalendar())
  else:galleryApplication(mobile=true))

proc scenario(abi:uint32,demo:string) =
  var id,mount:uint64
  accepted="";staged="";bound="";framesInTurn.setLen(0);effects.setLen(0)
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr id)==0
  defer:check leaf_android_close(id)==0
  require leaf_android_attach(id,360,700,1,addr mount)==0
  require leaf_android_phase(id,mount,AndroidResume)==0
  let session=accepted.parts.page.word(4)
  let epoch=bound.word(12)
  var seq:uint64
  let frames=if abi<15:"" else:getEnv("LEAF_CALENDAR_FRAMES")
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
  proc rev():uint64=accepted.parts.page.word(20)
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
    require click(accepted.parts.page.handle(key))==0
    turn(name)
  proc fit(width:float64,name:string) =
    let revision=rev()
    require leaf_android_resize_result(id,mount,width,700)==0
    check rev()==revision
    save(name)

  save("directory")
  visit((if demo=="calendar":"nav-高级" else:"nav-表单"),"category")
  var pageIndex=0
  while mark("entry-" & demo) notin accepted:
    require pageIndex<10
    inc pageIndex
    visit("catalog-next","catalog-" & $pageIndex)
  if abi<15:
    check click(accepted.handle("entry-" & demo))!=0
    return
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let page=accepted.parts.page
  let status=page.handle("p3-accept")
  let back=page.handle("directory-back")
  proc arrow(h:uint64,key:StructuredKey,revision=0'u64):int32 =
    inc seq
    leaf_android_calendar_key(id,mount,session,epoch,h,seq,
      (if revision==0:rev() else:revision),uint32(ord(key)))
  proc dayPress(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,epoch,h,seq,rev(),rev(),0)
  if demo=="calendar":
    let day22=page.handle("day-22")
    let day23=page.handle("day-23")
    let day24=page.handle("day-24")
    let prev=page.handle("prev-month")
    let next=page.handle("next-month")
    let clear=page.handle("clear-date")
    check dayPress(day23)!=0 and arrow(day23,StructuredKey.right)!=0
    let old=rev()
    require arrow(day22,StructuredKey.right)==0
    turn("skip")
    check arrow(day22,StructuredKey.right,old)!=0
    require checked(status,false)==0
    turn("refuse-mode")
    require dayPress(day24)==0
    turn("refused")
    require checked(status,true)==0
    turn("accept-mode")
    require dayPress(day24)==0
    turn("selected")
    check accepted.contains("选中日期：2026-11-24")==true
    require dayPress(next)==0
    turn("next-month")
    check accepted.contains("2026-12")==true
    require dayPress(prev)==0
    turn("prev-month")
    check accepted.contains("2026-11")==true
    require dayPress(clear)==0
    turn("clear")
    check accepted.contains("未选日期")==true
  else:
    let edit=page.handle("date-edit")
    let popup=page.handle("date-picker-popup")
    proc popupFact(cause:uint32):int32 =
      inc seq
      leaf_android_popover(id,mount,session,epoch,popup,seq,rev(),rev(),cause)
    proc draft(value,name:string) =
      inc seq
      require leaf_android_input(id,mount,session,epoch,edit,seq,rev(),1,1,
        cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,int32(value.len),int32(value.len))==0
      turn(name)
    proc submit():int32 =
      inc seq
      leaf_android_structured_submit(id,mount,session,epoch,edit,seq,rev(),1,0)
    check accepted.parts.body.len==0
    draft("2026-02-31","invalid")
    require submit()==0
    turn("invalid-enter")
    draft("2026-11-23","blocked")
    require submit()==0
    turn("blocked-enter")
    draft("2026-11-25","valid")
    require submit()==0
    turn("direct")
    check accepted.contains("选中日期：2026-11-25")==true
    require checked(status,false)==0
    turn("refuse-mode")
    require popupFact(0)==0
    turn("open-refuse")
    check accepted.parts.body.len>0
    let closed=accepted.parts.body.handle("day-24")
    require dayPress(closed)==0
    turn("refused")
    check accepted.parts.body.len>0
    require popupFact(2)==0
    turn("outside")
    check accepted.parts.body.len==0 and dayPress(closed)!=0
    require checked(status,true)==0
    turn("accept-mode")
    require popupFact(0)==0
    turn("open")
    let day25=accepted.parts.body.handle("day-25")
    require arrow(day25,StructuredKey.left)==0
    turn("embedded-key")
    let day24=accepted.parts.body.handle("day-24")
    require dayPress(day24)==0
    turn("selected")
    check accepted.parts.body.len==0 and accepted.contains("选中日期：2026-11-24")==true
    require popupFact(0)==0
    turn("reopen")
    require popupFact(6)==0
    turn("back")
    check accepted.parts.body.len==0
  require click(back)==0
  turn("left")

suite "Android formal Calendar and DatePicker":
  for name in ["stray","panel"]:
    test "reject unowned calendar shape: " & name:
      fixture=name
      defer:fixture=""
      staged="";accepted="";bound="";framesInTurn.setLen(0)
      var id,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      defer:check leaf_android_close(id)==0
      check leaf_android_attach(id,360,700,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
  for abi in [15'u32,16'u32]:
    for demo in ["calendar","date-picker"]:
      test demo & " ABI " & $abi:scenario(abi,demo)
