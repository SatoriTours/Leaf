## Formal routes and a separate shared Toolbar pressure fixture.
import std/[os,strutils,unittest]
import leaf/[core, managed_runtime, component_description]
import leaf/components
import leaf/ui/gallery_navigation as nav
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged,accepted,bindFrame:string
var pressure,disabledSplit:bool
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    (dims[0],dims[1])=if tag==1:(74.0,24.0) else:(0.0,0.0)
  of 2,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    if tag==2:staged=b else:bindFrame=b
  of 3:accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,n=8):uint64 =
  for i in 0..<n:result=result or uint64(ord(s[at+i])) shl (i*8)
proc mark(key:string):string = "/k:" & $key.len & ":" & key
proc target(s,key:string):uint64 =
  var at=s.find(mark(key))
  doAssert at>=0,key
  while at>0 and ord(s[at-1])>=32:dec at
  s.word(at-36)
proc geometry(s:string,h:uint64):array[4,float64] =
  doAssert s.word(28,4)==0
  for i in 0..<int(s.word(32,4)):
    let at=36+72*i
    if s.word(at)==h:
      for k in 0..3:result[k]=cast[float64](s.word(at+8+k*8))
      return
  fail("missing owner geometry")

when not declared(leaf_android_split):
  proc leaf_android_split(id,mount,session,eventMount,handle,sequence,revision,binding:uint64,ratio:uint32):int32 =
    AndroidRejected
when not declared(androidFactoryHasP5Layouts):
  proc androidFactoryHasP5Layouts():bool=false

registerAndroidApplication(proc():Application =
  if disabledSplit:
    let body=nav.resizable("禁用分隔线",ui(NodeKind.text,text="左"),ui(NodeKind.text,text="右"),
      nav.SplitSpec(ratio:500,minimum:250,maximum:750,leftMin:100,rightMin:120),
      proc(ratio:int)=discard,disabled=true)
    return componentApplication(host(body),"Disabled split fixture")
  if pressure:
    var entries:seq[nav.ToolAction]
    for i in 1..16:
      entries.add(nav.ToolAction(id:"tool-" & $i,label:"工具" & $i,disabled:i==14))
    return componentApplication(host(core.ui(NodeKind.column,children= @[
      nav.toolbar("压力工具栏",entries,proc(id:string,pressed:bool)=discard,key="pressure-tools")])),"Toolbar fixture")
  when compiles(galleryApplication(mobile=true,phoneP5Layouts=true)):
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation(),
      phoneP5Layouts=androidFactoryHasP5Layouts())
  else:
    galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions(),
      phoneDisclosure=androidFactoryHasDisclosure(),phoneP5Navigation=androidFactoryHasP5Navigation()))

proc start(abi:uint32,w=360.0):tuple[id,mount:uint64] =
  accepted="";staged=""
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  require leaf_android_create(addr cb,addr result.id)==0
  require leaf_android_attach(result.id,w,640,1,addr result.mount)==0
  require leaf_android_phase(result.id,result.mount,AndroidResume)==0

proc scenario(abi:uint32,demo:string) =
  let (id,mount)=start(abi)
  defer:check leaf_android_close(id)==0
  let session=accepted.word(4)
  var seq:uint64
  let frames=getEnv("LEAF_P5_LAYOUT_FRAMES")
  let dir=frames / ($abi & "-" & demo)
  if frames.len>0:createDir(dir)
  var batch:seq[string]
  proc save(name:string) =
    if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
    batch.add(name)
  proc rev():uint64=accepted.word(20)
  proc gen():uint64=bindFrame.word(12)
  proc turn(name:string) =
    require leaf_android_phase(id,mount,AndroidTurn)==0
    save(name)
  proc click(h:uint64):int32 =
    inc seq
    leaf_android_event(id,mount,session,gen(),h,seq,rev(),1,0)
  proc checkValue(h:uint64,value:bool):int32 =
    inc seq
    leaf_android_checked(id,mount,session,gen(),h,seq,rev(),1,uint32(value))
  proc visit(key,name:string) =
    checkpoint key
    require click(accepted.target(key))==0
    turn(name)
  proc resize(width,height:float64,name:string) =
    let prior=rev()
    require leaf_android_resize_result(id,mount,width,height)==0
    check rev()==prior
    save(name)
  proc split(h,r:uint64,ratio:uint32):int32 =
    inc seq
    leaf_android_split(id,mount,session,gen(),h,seq,r,r,ratio)
  save("directory")
  visit("nav-布局","layout")
  var page=0
  while mark("entry-" & demo) notin accepted:
    require page<8
    inc page
    visit("catalog-next","catalog-" & $page)
  visit("entry-" & demo,"sample")
  if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
  let back=accepted.target("directory-back")
  case demo
  of "scrollable":
    let viewport=accepted.target("p5-scroll")
    check "8 · 完成浏览器预览" in accepted
    resize(300,250,"compact")
    check accepted.geometry(viewport)[3]<=152
    resize(360,640,"restored")
  of "toolbar":
    let pan=accepted.target("pan")
    let grid=accepted.target("grid")
    let restore=accepted.target("restore")
    let select=accepted.target("select")
    resize(230,480,"narrow")
    check accepted.geometry(pan)[1]==accepted.geometry(select)[1]
    check accepted.geometry(restore)[1]>accepted.geometry(select)[1]
    require checkValue(pan,true)==0
    turn("pan")
    check "平移模式" in accepted
    require checkValue(grid,true)==0
    turn("grid")
    check "网格开启" in accepted
    require click(restore)==0
    turn("reset")
    check "选择模式" in accepted and "网格关闭" in accepted
    resize(360,640,"wide")
    check accepted.geometry(select)[1]==accepted.geometry(restore)[1]
  of "status-bar":
    let status=accepted.target("status-change")
    let theme=accepted.target("window-theme")
    require click(status)==0
    turn("offline")
    check "已离线" in accepted
    require click(theme)==0
    turn("theme")
    require click(status)==0
    turn("online")
    check "已连接" in accepted
  of "resizable":
    let grip=accepted.target("split-grip")
    let left=accepted.target("split-left")
    let right=accepted.target("split-right")
    let hold=accepted.target("p5-reject")
    let old=rev()
    check split(grip,old,249)!=0
    check split(grip,old,751)!=0
    require split(grip,old,620)==0
    check split(grip,old,650)!=0
    turn("resized")
    check "导航 62%" in accepted
    check split(grip,old,400)!=0
    require checkValue(hold,true)==0
    turn("hold")
    require split(grip,rev(),250)==0
    turn("refused")
    check "导航 25%" notin accepted
    require checkValue(hold,false)==0
    turn("release")
    resize(200,460,"compact")
    let a=accepted.geometry(left)[2]
    let b=accepted.geometry(right)[2]
    # Pane minima cannot both fit. The shared plan shrinks them proportionally.
    check a>0 and a<100 and b>0 and b<120
    check abs(a/b-100.0/120.0)<0.00001
    resize(360,640,"restored")
    check accepted.geometry(left)[2]>a
    check accepted.geometry(right)[2]>=120
    require split(grip,rev(),750)==0
    turn("max")
    check "导航 75%" in accepted
  else:discard
  require click(back)==0
  turn("left")

suite "formal Android P5 layout owner":
  for abi in [15'u32,16'u32]:
    test "real viewport and compact geometry (ABI " & $abi & ")":scenario(abi,"scrollable")
    test "actual toolbar callbacks and original-order wrap (ABI " & $abi & ")":scenario(abi,"toolbar")
    test "status and theme actions (ABI " & $abi & ")":scenario(abi,"status-bar")
    test "accepted split, bounds, refusal and pane minima (ABI " & $abi & ")":scenario(abi,"resizable")

  test "legacy owner keeps all four official layout entries closed":
    let (id,mount)=start(12)
    defer:check leaf_android_close(id)==0
    let session=accepted.word(4)
    let generation=bindFrame.word(12)
    var seq:uint64
    proc click(key:string):int32 =
      inc seq
      leaf_android_event(id,mount,session,generation,accepted.target(key),seq,accepted.word(20),1,0)
    require click("nav-布局")==0
    require leaf_android_phase(id,mount,AndroidTurn)==0
    var closed=0
    for page in 0..3:
      for demo in ["resizable","scrollable","status-bar","toolbar"]:
        let key="entry-" & demo
        if mark(key) in accepted:
          check click(key)!=0
          inc closed
      if mark("catalog-next") notin accepted:break
      require click("catalog-next")==0
      require leaf_android_phase(id,mount,AndroidTurn)==0
    check closed==4

  test "disabled Resizable grip cannot mint an owner fact":
    disabledSplit=true
    defer:disabledSplit=false
    let (id,mount)=start(16)
    defer:check leaf_android_close(id)==0
    let r=accepted.word(20)
    check leaf_android_split(id,mount,accepted.word(4),bindFrame.word(12),
      accepted.target("split-grip"),1,r,r,600)!=0

  test "separate sixteen-tool fixture wraps beyond its viewport; disabled fact is refused":
    pressure=true
    defer:pressure=false
    let (id,mount)=start(16,230)
    defer:check leaf_android_close(id)==0
    let frames=getEnv("LEAF_P5_LAYOUT_FRAMES")
    if frames.len>0:writeFile(frames / "pressure-narrow.lav",accepted)
    let last=accepted.target("tool-16")
    let disabled=accepted.target("tool-14")
    let first=accepted.target("tool-1")
    let bar=accepted.target("pressure-tools")
    let session=accepted.word(4)
    let mountId=bindFrame.word(12)
    check leaf_android_event(id,mount,session,mountId,disabled,1,accepted.word(20),1,0)!=0
    require leaf_android_resize_result(id,mount,231,640)==0
    check accepted.geometry(last)[1]+accepted.geometry(last)[3] >
      accepted.geometry(bar)[1]+accepted.geometry(bar)[3]
    check accepted.geometry(first)[1]<accepted.geometry(last)[1]
    require leaf_android_resize_result(id,mount,1280,640)==0
    if frames.len>0:writeFile(frames / "pressure-wide.lav",accepted)
    check accepted.geometry(first)[1]==accepted.geometry(last)[1]
