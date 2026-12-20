## Real Android owner + formal Gallery. The first assertion is red on Sheet.
import std/[os, strutils, unittest]
import leaf/[core, managed_runtime, component_description]
import leaf/components
import leaf/ui as ui
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged, accepted, beforeStage, replay, bindFrame, failed:string
var failApply:bool

proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1:
    let size=cast[ptr UncheckedArray[cdouble]](measured)
    size[0]=64;size[1]=24
  of 2,5,6:
    var b=newString(int(n))
    if n>0:copyMem(addr b[0],data,int(n))
    case tag
    of 2:beforeStage=accepted;staged=b
    of 5:replay=b;accepted=b
    else:bindFrame=b
  of 3:
    if failApply:failApply=false;failed=staged;return 1
    accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,count=8):uint64 =
  for i in 0..<count:result=result or uint64(ord(s[at+i])) shl (8*i)
proc parts(s:string):tuple[page,body:string] =
  if not s.startsWith("LAPO"):return (s,"")
  let cut=44+int(s.word(4,4))
  (s[44..<cut],s[cut..^1])
proc key(id:string):string = "/k:" & $id.len & ":" & id
proc handle(s,id:string):uint64 =
  let k=s.find(key(id))
  doAssert k>=0,id
  s.word(s.rfind("root/t:",last=k)-36)

# Let the red test compile on the actual frozen host, without a pretend frame.
when not declared(leaf_android_popover):
  proc leaf_android_popover(id,mount,session,eventMount,root,sequence,revision,binding:uint64,
      cause:uint32):int32 = AndroidRejected

var invalidFixture=false
registerAndroidApplication(proc():Application =
  if not invalidFixture:
    return galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),
      phoneActions=androidFactoryHasActions())
  let pop=ui.popover(ui.popoverTrigger("Trigger"),ui.popoverContent(@[ui.popoverClose()]),
    open=true,name="Panel",key="inside")
  componentApplication(host(core.ui(NodeKind.column,children= @[
    ui.dialog("Dialog",true,content= @[pop],key="dialog")])), "Unsupported Android panel"))

suite "formal Android Popover owner":
  test "a Popover inside a modal rejects before staging":
    invalidFixture=true
    defer:invalidFixture=false
    var id,mount:uint64
    var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
    require leaf_android_create(addr cb,addr id)==0
    defer:check leaf_android_close(id)==0
    accepted="";staged=""
    check leaf_android_attach(id,360,640,1,addr mount)!=0
    check staged.len==0 and accepted.len==0

  for abi in [15'u32,16'u32]:
    test "typed requests, ordinary grid and accepted rollback (ABI " & $abi & ")":
      accepted="";replay="";failApply=false
      var owner,mount,seq:uint64
      var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr mount)==0
      require leaf_android_phase(owner,mount,AndroidResume)==0
      let session=accepted.word(4)
      let frames=getEnv("LEAF_POPOVER_FRAMES")
      let dir=frames / $abi
      if frames.len>0:createDir(dir)
      var batch:seq[string]
      proc save(name:string) =
        if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
        batch.add(name)
      proc rev():uint64=accepted.parts.page.word(20)
      proc gen():uint64=bindFrame.word(12)
      proc turn(name:string) =
        require leaf_android_phase(owner,mount,AndroidTurn)==0
        save(name)
      proc click(handle:uint64):int32 =
        inc seq
        leaf_android_event(owner,mount,session,gen(),handle,seq,rev(),1,0)
      proc req(root:uint64,cause:uint32,revision:uint64):int32 =
        inc seq
        leaf_android_popover(owner,mount,session,gen(),root,seq,revision,revision,cause)
      proc checkFact(handle:uint64,value:bool):int32 =
        inc seq
        leaf_android_checked(owner,mount,session,gen(),handle,seq,rev(),1,uint32(value))
      proc visit(id,name:string) =
        checkpoint id
        require click(accepted.parts.page.handle(id))==0
        turn(name)
      save("directory")
      visit("nav-布局","layout")
      var page=0
      while key("entry-popover") notin accepted:
        require page<6
        inc page
        visit("catalog-next","catalog-" & $page)
      visit("entry-popover","sample")
      if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
      require accepted.startsWith("LAPO")
      let root=accepted.parts.page.handle("p4-popover")
      let trigger=accepted.parts.page.handle("view-options")
      let hold=accepted.parts.page.handle("p4-hold")
      let back=accepted.parts.page.handle("directory-back")
      check accepted.parts.body.len==0
      check click(trigger)!=0
      check req(root,2,rev())!=0
      require checkFact(hold,true)==0
      turn("hold")
      let closed=accepted
      require req(root,0,rev())==0
      check req(root,0,rev())!=0
      turn("opened")
      check beforeStage==closed
      let (main,body)=accepted.parts
      check key("grid-check") notin main
      check main.word(20)==body.word(20)
      let grid=body.handle("grid-check")
      let done=body.handle("popover-done")
      check click(done)!=0
      let oldRev=rev()
      require req(root,2,rev())==0
      turn("refused")
      check accepted.parts.body.len>0
      require checkFact(grid,true)==0
      turn("grid")
      check "已开启辅助网格" in accepted.parts.page
      let geometryRev=rev()
      require leaf_android_resize_result(owner,mount,230,500)==0
      save("narrow")
      check rev()==geometryRev and accepted.parts.body.word(28,4)==0
      check cast[float64](accepted.word(28))==16.0
      require leaf_android_resize_result(owner,mount,360,640)==0
      save("wide")
      check req(root,1,oldRev)!=0
      require checkFact(hold,false)==0
      turn("release")
      let prior=accepted
      failApply=true
      require req(root,3,rev())==0
      discard leaf_android_phase(owner,mount,AndroidTurn)
      check not failApply and replay==accepted
      check beforeStage==prior
      check accepted.parts.body.handle("grid-check")==grid
      check "已开启辅助网格" in accepted.parts.page
      if frames.len>0:
        writeFile(dir / "failed.lav",failed)
        writeFile(dir / "replay.lav",replay)
        writeFile(dir / "rebind.lav",bindFrame)
      require req(root,3,rev())==0
      turn("closed")
      check accepted.parts.body.len==0
      require req(root,0,rev())==0
      turn("reopened")
      let lastRev=rev()
      require click(back)==0
      turn("left")
      check not accepted.startsWith("LAPO")
      check req(root,2,lastRev)!=0
