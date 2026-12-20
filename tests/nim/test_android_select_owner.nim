import std/[options,os,strutils,unittest]
import leaf/[core,managed_runtime,component_description]
import leaf/components
import leaf/ui as ui
import leaf/ui/structured_input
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

when not declared(leaf_android_select_choice):
  proc leaf_android_select_choice(id,mount,session,eventMount,root,sequence,revision:uint64,
    value:ptr uint8,length:csize_t):int32=AndroidRejected
when not declared(androidFactoryHasSelect):
  proc androidFactoryHasSelect():bool=false
var fixture:string
registerAndroidApplication(proc():Application =
  if fixture!="":
    let control=ui.select(ui.selectTrigger("选择",key="workspace-trigger"),
      ui.selectContent(@[ui.selectItem("x","X")]),key="p3-select",label="工作区")
    let item=if fixture=="embedded":
      ui.popover(ui.popoverTrigger("外层"),ui.popoverContent(@[control]),open=true,name="外层")
      else:structuredEdit("",StructuredKeys.search,proc(_:Event)=discard,nil,key="query")
    return componentApplication(host(item),"Unsupported embedded select or query")
  when compiles(galleryApplication(mobile=true,phoneSelect=true)):
    galleryApplication(mobile=true,phoneSelect=androidFactoryHasSelect())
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
  let frames=if abi<15:"" else:getEnv("LEAF_SELECT_FRAMES")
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
  visit("nav-表单","category")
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
  let acceptance=page.handle("p3-accept")
  let back=page.handle("directory-back")
  let root=page.handle(if demo=="select":"p3-select" else:"search-select")
  proc toggle(cause=0'u32):int32 =
    inc seq
    leaf_android_popover(id,mount,session,epoch,root,seq,rev(),rev(),cause)
  proc pick(key:string,revision=0'u64):int32 =
    inc seq
    leaf_android_select_choice(id,mount,session,epoch,root,seq,
      (if revision==0:rev() else:revision),cast[ptr uint8](unsafeAddr key[0]),csize_t(key.len))
  check accepted.parts.body.len==0
  check pick("design")!=0
  if demo=="select":
    require toggle()==0
    turn("opened")
    check accepted.parts.body.len>0
    check pick("archive")!=0 and pick("absent")!=0
    require pick("dev")==0
    turn("picked")
    check accepted.parts.body.len==0 and accepted.contains("当前工作区：dev")==true
    require checked(acceptance,false)==0
    turn("refuse-mode")
    require toggle()==0
    turn("reopen")
    require pick("review")==0
    turn("refused")
    check accepted.parts.body.len>0
    require toggle(1)==0
    turn("escape")
    check accepted.parts.body.len==0
  else:
    let query=page.handle("query")
    let clear=page.handle("clear-choice")
    proc input(value:string,binding=1'u64,phase=0'u32):int32 =
      inc seq
      leaf_android_input(id,mount,session,epoch,query,seq,rev(),binding,1,
        cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),phase,1,1)
    require toggle()==0
    turn("all")
    check accepted.parts.body.contains("北京")
    check pick("bj")!=0
    require pick("sh")==0
    turn("first")
    check accepted.parts.body.len==0 and accepted.contains("上海")==true
    check input("过期")!=0
    require checked(acceptance,false)==0
    turn("refuse-mode")
    require input("杭",2,1)==0
    turn("composing")
    check accepted.parts.body.len==0
    require input("杭",2,4)==0
    turn("filtered")
    check accepted.parts.body.contains("杭州") and not accepted.parts.body.contains("上海")
    check pick("sh")!=0
    require input("杭州",2,1)==0
    turn("composing-open")
    check pick("hz")!=0
    require input("杭",2,4)==0
    turn("restored-query")
    let old=rev()
    require pick("hz")==0
    turn("refused")
    require input("杭州",2)==0
    turn("continued")
    check pick("hz",old)!=0
    require pick("hz")==0
    turn("refused-away")
    require input("不存在",2)==0
    turn("empty")
    check accepted.parts.body.contains("没有匹配选项")
    check pick("__leaf_no_matches")!=0
    require toggle(2)==0
    turn("outside")
    require checked(acceptance,true)==0
    turn("accept-mode")
    require input("深",2)==0
    turn("shenzhen")
    require pick("sz")==0
    turn("picked")
    check accepted.parts.body.len==0 and accepted.contains("深圳")==true
    check input("过期",2)!=0
    require toggle()==0
    turn("reopen")
    require toggle(6)==0
    turn("back")
    require click(clear)==0
    turn("clear")
    check accepted.contains("尚未选择城市")==true
  require click(back)==0
  turn("left")
  check toggle()!=0

suite "Android formal Select and Combobox":
  for name in ["embedded","loose-query"]:
    test "reject unsupported Select shape: " & name:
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
    for demo in ["select","combobox"]:
      test demo & " ABI " & $abi:scenario(abi,demo)
