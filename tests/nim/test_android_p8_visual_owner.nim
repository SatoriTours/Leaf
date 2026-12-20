import std/[os,strutils,unittest]
import leaf/[core,managed_runtime,component_description,graphics,gallery_chart_protocol,gallery_carousel_protocol]
import leaf/components
import leaf/backends/android/ffi
import leaf/ui/gallery_visuals as visual
import ../../examples/component_gallery/[main,visual_examples]

var staged,accepted,bound:string
var framesInTurn:seq[string]
var plainCanvas,wrongCanvas:bool
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,m:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let size=cast[ptr UncheckedArray[cdouble]](m)
    (size[0],size[1])=if tag==1:(74.0,32.0) else:(0.0,0.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:bound=b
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

when not declared(leaf_android_carousel):
  proc leaf_android_carousel(id,mount,session,epoch,root,source,seq,rev,binding:uint64,action:uint32):int32=AndroidRejected
when not declared(androidFactoryHasP8Visuals):
  proc androidFactoryHasP8Visuals():bool=false

registerAndroidApplication(proc():Application =
  if plainCanvas:
    let builder=newCanvasBuilder()
    builder.addRect(vec2(0,0),vec2(10,10))
    return componentApplication(host(core.ui(NodeKind.canvasHost,text="普通 Canvas",canvas=some(builder.finishFrame()))),
        "Generic canvas must fail closed")
  if wrongCanvas:
    let gallery=visual.chart(sampleChart(ChartKind.line))
    var children=gallery.children
    let chart=children[^2]
    let wrong=newCanvasBuilder()
    wrong.addRect(vec2(0,0),vec2(10,10))
    children[^2]=core.ui(NodeKind.canvasHost,key=chart.key,text=chart.text,
      styles=chart.styles,attributes=chart.attributes,canvas=some(wrong.finishFrame()))
    return componentApplication(host(core.ui(NodeKind.column,children=children)),"Mismatched Chart frame")
  when compiles(galleryApplication(mobile=true,phoneP8Visuals=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7(),
      phoneP8Documents=androidFactoryHasP8Documents(),phoneP8Visuals=androidFactoryHasP8Visuals())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts(),phoneP6Data=androidFactoryHasP6Data(),phoneP7=androidFactoryHasP7(),
      phoneP8Documents=androidFactoryHasP8Documents()))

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
  let frames=getEnv("LEAF_P8_VISUAL_FRAMES")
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
  if demo=="chart":
    var targets:array[ChartKind,uint64]
    for kind in ChartKind:targets[kind]=accepted.handle("chart-kind-" & $kind)
    let details=accepted.handle("chart-data-toggle")
    let theme=accepted.handle("window-theme")
    require click(details)==0
    turn("details")
    check "原始数值" in accepted and "缺值" in accepted
    for kind in ChartKind:
      if kind!=ChartKind.line:
        require checked(targets[kind],true)==0
        turn($kind)
        check sampleChart(kind).title in accepted
    require click(theme)==0
    turn("dark")
    fit(236,"narrow")
    fit(360,"wide")
    require click(details)==0
    turn("hide")
  else:
    let root=accepted.handle("p8-carousel")
    let play=accepted.handle("carousel-play")
    let next=accepted.handle("carousel-next")
    let reject=accepted.handle("carousel-reject")
    let loop=accepted.handle("carousel-loop")
    let disable=accepted.handle("carousel-disable")
    proc action(origin:uint64,code:uint32,old=0'u64):int32 =
      inc seq
      let observed=if old==0:rev() else:old
      leaf_android_carousel(id,mount,session,epoch,root,origin,seq,observed,observed,code)
    const tap=8'u32
    check action(0,uint32(ord(CarouselAction.tick)))!=0
    check click(next)!=0
    check action(reject,tap)!=0
    let before=rev()
    require action(play,tap)==0
    turn("playing")
    check action(0,uint32(ord(CarouselAction.tick)),before)!=0
    require action(0,uint32(ord(CarouselAction.tick)))==0
    check action(0,uint32(ord(CarouselAction.tick)))!=0
    turn("image")
    check "山间本地照片" in accepted
    require checked(reject,true)==0
    turn("hold")
    require action(next,tap)==0
    turn("refused")
    check "本地可编辑说明" notin accepted
    require checked(reject,false)==0
    turn("release")
    # A fresh manual action can supersede an automatic fact before the model turn.
    require action(0,uint32(ord(CarouselAction.tick)))==0
    require action(next,tap)==0
    turn("draft")
    let draft=accepted.handle("carousel-draft")
    let content="原生轮播草稿😀"
    inc seq
    require leaf_android_input(id,mount,session,epoch,draft,seq,rev(),1,uint32(ord(change)),
      cast[ptr uint8](unsafeAddr content[0]),csize_t(content.len),0,8,8)==0
    turn("typed")
    require action(next,uint32(ord(CarouselAction.last)))==0
    turn("end")
    check "最后一页" in accepted
    check action(0,uint32(ord(CarouselAction.tick)))!=0
    check action(draft,uint32(ord(CarouselAction.first)))!=0
    require checked(loop,true)==0
    turn("loop")
    require action(0,uint32(ord(CarouselAction.tick)))==0
    turn("wrapped")
    check "原生说明" in accepted
    require action(next,tap)==0
    turn("image-again")
    require action(next,tap)==0
    turn("draft-again")
    check content in accepted
    require action(play,tap)==0
    turn("stopped")
    check action(0,uint32(ord(CarouselAction.tick)))!=0
    require checked(disable,true)==0
    turn("disabled")
    check action(next,tap)!=0
    require checked(disable,false)==0
    turn("enabled")
    require action(play,tap)==0
    turn("before-pause")
    require action(0,uint32(ord(CarouselAction.tick)))==0
    require leaf_android_phase(id,mount,AndroidPause)==0
    check action(0,uint32(ord(CarouselAction.tick)))!=0
    require leaf_android_phase(id,mount,AndroidResume)==0
    turn("resumed")
    check "最后一页" notin accepted
  require click(back)==0
  turn("left")
  if demo=="carousel":
    visit("entry-carousel","reopen")
    check "原生轮播草稿😀" in accepted
    check "开始播放" in accepted

suite "formal Android P8b Chart and Carousel":
  for abi in [15'u32,16'u32]:
    test "Chart five real projections and data rows (ABI " & $abi & ")":scenario(abi,"chart")
    test "Carousel lifecycle, accepted intents and retained input (ABI " & $abi & ")":scenario(abi,"carousel")
  for generic in [true,false]:
    test (if generic:"Generic Canvas remains unsupported" else:"Typed Chart cannot carry an unrelated frame"):
      plainCanvas=generic
      wrongCanvas=not generic
      defer:plainCanvas=false;wrongCanvas=false
      staged="";accepted="";framesInTurn.setLen(0)
      var id,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr id)==0
      defer:check leaf_android_close(id)==0
      check leaf_android_attach(id,360,700,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
