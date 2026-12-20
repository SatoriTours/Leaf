## Formal Command via the retained Android owner; no synthetic result list.
import std/[options, os, strutils, unittest]
import leaf/[core, managed_runtime, component_description]
import leaf/components
import leaf/ui as ui
import leaf/ui/[structured_input, temporal_input]
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged, accepted, lastBind: string
var selection: float64
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    (dims[0],dims[1])=if tag==1:(82.0,23.0) else:(selection,selection)
  of 2,6:
    var bytes=newString(int(n))
    if n>0:copyMem(addr bytes[0],data,int(n))
    if tag==2:staged=bytes else:lastBind=bytes
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,count=8):uint64 =
  for i in 0..<count:result=result or uint64(ord(s[at+i])) shl (i*8)
proc marker(key:string):string = "/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  let pos=s.find(marker(key))
  doAssert pos>=0,key
  s.word(s.rfind("root/t:",last=pos)-36)

# Red compiles against the frozen base without pretending an accepted fact.
when not declared(leaf_android_command_submit):
  proc leaf_android_command_submit(id,mount,session,eventMount,handle,sequence,revision,binding:uint64):int32 =
    AndroidRejected

var unrelated:string
registerAndroidApplication(proc():Application =
  if unrelated.len==0:
    return galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),
      phoneActions=androidFactoryHasActions())
  let node=case unrelated
    of "search": structuredEdit("",StructuredKeys.search,nil,nil)
    of "number": structuredEdit("1",StructuredKeys.number,nil,nil)
    of "slider": slider("范围",0,10,1,4)
    of "calendar": calendar("日历",CivilDate(year:2026,month:12,day:3),none(CivilDate))
    of "select": ui.select(ui.selectTrigger(),ui.selectContent(@[ui.selectItem("x","选项")]),label="选择")
    else: ui.scrollArea(ui.scrollAreaContent(@[core.ui(NodeKind.text,text="独立滚动区")]),112)
  componentApplication(host(core.ui(NodeKind.column,children= @[node])),"Unsupported Android capability"))

proc navigation(frame:string):AndroidBackFact =
  let key=marker("navigation")
  var hit=frame.find(key)
  var pos= -1
  while hit>=0:
    let start=frame.rfind("root/t:",last=hit)
    if start>=40 and frame.word(start-4,4)==uint64(hit+key.len-start) and
        frame.word(start-16,4)==uint64(ord(NodeKind.navigation)):
      pos=start
      break
    hit=frame.find(key,hit+key.len)
  doAssert pos>=0
  var at=pos-4
  for idx in 0..<4:at+=4+int(frame.word(at,4))
  at+=28 # checked/progress, empty list/row, back + navigation flags
  AndroidBackFact(handle:frame.word(pos-36),router:frame.word(at),history:frame.word(at+8),
    current:frame.word(at+16),previous:frame.word(at+24),depth:uint32(frame.word(at+32,4)),
    binding:frame.word(at+36))

suite "formal Android Command owner":
  test "unsupported structured inputs and unrelated viewports reject before staging":
    for shape in ["search","number","slider","calendar","select","scroll"]:
      unrelated=shape
      checkpoint shape
      var id,mount:uint64
      accepted="";staged=""
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      check leaf_android_attach(id,360,640,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
      require leaf_android_close(id)==0
    unrelated=""

  for abi in [15'u32,16'u32]:
    test "shared matching, stable typed Enter and real result viewport (ABI " & $abi & ")":
      accepted="";selection=0
      var owner,mount,seq:uint64
      var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr mount)==0
      require leaf_android_phase(owner,mount,AndroidResume)==0
      let session=accepted.word(4)
      let frames=getEnv("LEAF_COMMAND_FRAMES")
      let dir=frames / $abi
      if frames.len>0:createDir(dir)
      var route:seq[string]
      proc save(name:string) =
        if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
        route.add(name)
      proc rev():uint64=accepted.word(20)
      proc gen():uint64=lastBind.word(12)
      proc turn(name:string) =
        require leaf_android_phase(owner,mount,AndroidTurn)==0
        save(name)
      proc click(handle,revision,binding:uint64):int32 =
        inc seq
        leaf_android_event(owner,mount,session,gen(),handle,seq,revision,binding,0)
      proc visit(key,name:string) =
        checkpoint key
        require click(accepted.handle(key),rev(),1)==0
        turn(name)
      proc edit(handle:uint64,text:string,phase:CompositionPhase,caret:int32,kind=change):int32 =
        inc seq
        selection=caret.float64
        leaf_android_input(owner,mount,session,gen(),handle,seq,rev(),1,uint32(ord(kind)),
          (if text.len>0:cast[ptr uint8](unsafeAddr text[0]) else:nil),csize_t(text.len),
          uint32(ord(phase)),caret,caret)
      proc enter(handle,revision:uint64):int32 =
        inc seq
        leaf_android_command_submit(owner,mount,session,gen(),handle,seq,revision,1)

      save("directory")
      visit("nav-高级","advanced")
      visit("catalog-next","directory-next")
      check "高级 · 2/" in accepted
      visit("catalog-prev","directory-prev")
      check "高级 · 1/" in accepted
      var page=0
      while marker("entry-command") notin accepted:
        require page<6
        inc page
        visit("catalog-next","catalog-" & $page)
      visit("entry-command","sample")
      if frames.len>0:writeFile(dir / "directory-batches.txt",route.join("\n") & "\n")
      let query=accepted.handle("command-query")
      let clear=accepted.handle("command-clear")
      let light=accepted.handle("command-light")
      let dark=accepted.handle("command-dark")
      let sampleNavigation=navigation(accepted)
      check sampleNavigation.depth==3
      check "主题" in accepted and "检查记录" in accepted
      check click(clear,rev(),rev())!=0
      check edit(query,"",compositionNone,0,submit)!=0
      let first=accepted
      let old=rev()
      require edit(query,"深",compositionStart,1)==0
      check enter(query,old)!=0
      check click(light,old,old)!=0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check accepted==first
      require edit(query,"深色",compositionEnd,2)==0
      turn("dark-results")
      check click(light,old,old)!=0
      check enter(query,old)!=0
      require enter(query,rev())==0
      check enter(query,rev())!=0
      turn("dark-applied")
      check "最近命令：dark" in accepted
      require edit(query,"没有此命令",compositionNone,5)==0
      turn("no-match")
      check "没有匹配命令" in accepted
      check enter(query,rev())!=0
      check click(dark,rev(),rev())!=0
      require edit(query,"清空",compositionNone,2)==0
      turn("only-disabled")
      check enter(query,rev())!=0
      require edit(query,"检查记录",compositionNone,4)==0
      turn("records")
      let recordRev=rev()
      require enter(query,recordRev)==0
      check enter(query,recordRev)!=0
      turn("added")
      check "检查记录 1 条" in accepted
      let clearNow=accepted.handle("command-clear")
      check click(clearNow,recordRev,recordRev)!=0
      require edit(query,"",compositionNone,0)==0
      turn("all-results")
      let fullRev=rev()
      require leaf_android_resize_result(owner,mount,320,300)==0
      save("compact")
      check rev()==fullRev and accepted.word(28,4)==0
      require leaf_android_resize_result(owner,mount,360,640)==0
      save("restored")
      require click(clearNow,rev(),rev())==0
      turn("cleared")
      check "检查记录 0 条" in accepted
      check click(clearNow,rev(),rev())!=0
      var back=sampleNavigation
      back.session=session;back.mount=gen();back.revision=rev();back.request=1
      inc seq;back.sequence=seq
      require leaf_android_back(owner,mount,addr back)==0
      inc seq;back.sequence=seq;back.phase=2
      require leaf_android_back(owner,mount,addr back)==0
      turn("left")
      check marker("entry-command") in accepted
      check enter(query,rev())!=0
      check click(clearNow,rev(),rev())!=0
