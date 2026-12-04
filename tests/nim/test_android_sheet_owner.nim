## Formal directory → shared Sheet fixture, through the ordinary Android owner.
import std/[os, strutils, unittest]
import leaf/[core, overlay_protocol]
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged, accepted, atStage, bindFrame, geometryReplay, failedGeometry:string
var selection:array[2,cdouble]
var rejectApply:bool

proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let outp=cast[ptr UncheckedArray[cdouble]](measured)
    (outp[0],outp[1])=if tag==1:(64.0,24.0) else:(selection[0],selection[1])
  of 2,6,12:
    var bytes=newString(int(n))
    if n>0:copyMem(addr bytes[0],data,int(n))
    case tag
    of 2:atStage=accepted;staged=bytes
    of 6:bindFrame=bytes
    else:geometryReplay=bytes
  of 3:
    if rejectApply:rejectApply=false;failedGeometry=staged;return 1
    accepted=staged
  of 4:staged=""
  else:discard
  0

proc word(s:string,at:int,count=8):uint64 =
  for i in 0..<count:result=result or uint64(ord(s[at+i])) shl (8*i)
proc marker(key:string):string = "/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  let at=s.find(marker(key))
  doAssert at>=0,key
  s.word(s.rfind("root/t:",last=at)-36)
proc planes(s:string):tuple[page,modal:string] =
  if not s.startsWith("LADM"):return (s,"")
  let p=int(s.word(4,4))+16
  (s[16..<p],s[p..^1])

registerAndroidApplication(proc():Application=galleryApplication(mobile=true,
  phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions()))

suite "Android formal Sheet owner":
  for abi in [15'u32,16'u32]:
    test "draft is controlled and only Apply changes the committed value (ABI " & $abi & ")":
      accepted="";staged="";rejectApply=false;selection=[0.0,0.0]
      var owner,mount,sequence:uint64
      var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,440,640,1,addr mount)==0
      require leaf_android_phase(owner,mount,AndroidResume)==0
      let session=accepted.word(4)
      let frames=getEnv("LEAF_SHEET_FRAMES")
      let dir=frames / $abi
      if frames.len>0:createDir(dir)
      var batch:seq[string]
      proc save(name:string) =
        if frames.len>0:writeFile(dir / (name & ".lav"),accepted)
        batch.add(name)
      proc rev():uint64=accepted.planes.page.word(20)
      proc generation():uint64=bindFrame.word(12)
      proc turn(name:string) =
        require leaf_android_phase(owner,mount,AndroidTurn)==0
        save(name)
      proc click(h:uint64):int32 =
        inc sequence
        leaf_android_event(owner,mount,session,generation(),h,sequence,rev(),1,0)
      proc visit(key,name:string) =
        checkpoint key
        require click(accepted.handle(key))==0
        turn(name)
      proc edit(handle:uint64,value:string,phase:CompositionPhase,last=4'i32):int32 =
        inc sequence
        selection=[last.float64,last.float64]
        leaf_android_input(owner,mount,session,generation(),handle,sequence,rev(),1,
          uint32(ord(change)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),uint32(ord(phase)),last,last)
      proc dismiss(handle:uint64,revision:uint64,source:OverlayDismiss,gen:uint64):int32 =
        inc sequence
        leaf_android_overlay_dismiss(owner,mount,session,gen,handle,sequence,
          revision,revision,uint32(ord(source)))

      save("directory")
      visit("nav-布局","layout")
      var page=0
      while marker("entry-sheet") notin accepted:
        require page<6
        inc page
        visit("catalog-next","catalog-" & $page)
      visit("entry-sheet","sheet-page")
      if frames.len>0:writeFile(dir / "directory-batches.txt",batch.join("\n") & "\n")
      let trigger=accepted.handle("open-sheet")
      let hold=accepted.handle("p4-hold")
      check "已应用：草稿工作区" in accepted
      check "sheet-name" notin accepted
      inc sequence
      require leaf_android_checked(owner,mount,session,generation(),hold,sequence,rev(),1,1)==0
      turn("hold")
      let closed=accepted
      require click(trigger)==0
      turn("open")
      check atStage==closed
      let open=accepted.planes
      check accepted.word(12,4)==3 # closable + physical right edge
      check open.page.word(4)==open.modal.word(4)
      check open.page.word(12)==open.modal.word(12)
      check open.page.word(20)==open.modal.word(20)
      check "sheet-name" notin open.page
      let root=open.modal.handle("p4-sheet")
      let editor=open.modal.handle("sheet-name")
      let apply=open.modal.handle("sheet-apply")
      let cancel=open.modal.handle("sheet-cancel")
      check click(trigger)!=0
      let firstRev=rev()
      require edit(editor,"中文😀",compositionStart)==0
      turn("composing")
      require edit(editor,"中文😀草稿",compositionEnd)==0
      turn("edited")
      check dismiss(root,firstRev,systemClose,generation())!=0
      check dismiss(root,rev(),systemClose,generation()+1)!=0
      require dismiss(root,rev(),scrim,generation())==0
      turn("refused")
      check accepted.startsWith("LADM")
      require click(cancel)==0
      turn("cancel-refused")
      check accepted.startsWith("LADM")

      let geometryRev=rev()
      require leaf_android_resize_result(owner,mount,256,130)==0
      save("narrow")
      check rev()==geometryRev
      check accepted.planes.modal.word(28,4)==0
      rejectApply=true
      let narrow=accepted
      check leaf_android_resize_result(owner,mount,240,145)==AndroidResizeRestored
      check accepted==narrow
      check geometryReplay==narrow
      if frames.len>0:
        writeFile(dir / "failed-geometry.lav",failedGeometry)
        writeFile(dir / "geometry-replay.lav",geometryReplay)
      require leaf_android_phase(owner,mount,AndroidPause)==0
      check dismiss(root,rev(),systemClose,generation())!=0
      require leaf_android_phase(owner,mount,AndroidResume)==0
      require leaf_android_resize_result(owner,mount,440,640)==0
      check rev()==geometryRev
      save("wide")

      require click(apply)==0
      turn("applied")
      check not accepted.startsWith("LADM")
      check "已应用：中文😀草稿" in accepted
      check dismiss(root,geometryRev,closeControl,generation())!=0
      inc sequence
      require leaf_android_checked(owner,mount,session,generation(),hold,sequence,rev(),1,0)==0
      turn("release")
      require click(trigger)==0
      turn("reopened")
      check dismiss(root,geometryRev,systemClose,generation())!=0
      check "中文😀草稿" in accepted.planes.modal
      require edit(editor,"不应应用",compositionNone)==0
      turn("discard-edit")
      require dismiss(root,rev(),systemClose,generation())==0
      turn("dismissed")
      check not accepted.startsWith("LADM")
      check "不应应用" notin accepted
      require click(trigger)==0
      turn("reopen-after-dismiss")
      check "中文😀草稿" in accepted.planes.modal
      require click(cancel)==0
      turn("cancelled")
      check not accepted.startsWith("LADM")
