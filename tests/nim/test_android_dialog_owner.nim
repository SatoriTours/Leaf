## Drive the real Android owner and shared Gallery Dialog through catalog facts.
import std/[os, strutils, unittest]
import leaf/[core, overlay_protocol, managed_runtime, component_description]
import leaf/components
import leaf/ui as ui
import leaf/backends/android/ffi
import ../../examples/component_gallery/main

var staged, accepted, replayed, lastBind, rejected: string
var failApply: bool
var acceptedAtStage: string

proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  if tag == 1:
    let dims=cast[ptr UncheckedArray[cdouble]](measured)
    dims[0]=64; dims[1]=24
  elif tag in [2'u32,5,6]:
    var bytes=newString(int(n))
    if n>0: copyMem(addr bytes[0],data,int(n))
    if tag == 2:
      acceptedAtStage=accepted
      staged=bytes
    elif tag==5:
      replayed=bytes
      accepted=bytes
    else: lastBind=bytes
  elif tag == 3:
    if failApply:
      failApply=false
      rejected=staged
      return 1
    accepted=staged
  elif tag == 4:
    staged=""
  0

proc word(s:string, at:int):uint64 =
  for i in 0..7: result=result or (uint64(ord(s[at+i])) shl (i*8))
proc u32(s:string, at:int):int =
  for i in 0..3: result=result or (ord(s[at+i]) shl (i*8))
proc parts(s:string):tuple[page,dialog:string] =
  if not s.startsWith("LADM"): return (s,"")
  let pageLen=s.u32(4)
  (s[16..<16+pageLen],s[16+pageLen..^1])
proc marker(key:string):string = "/k:" & $key.len & ":" & key
proc handle(s,key:string):uint64 =
  let at=s.find(marker(key))
  doAssert at>=0,key
  s.word(s.rfind("root/t:",last=at)-36)

var invalidFixture:string
registerAndroidApplication(proc():Application =
  if invalidFixture.len==0:
    return galleryApplication(mobile=true,phoneP2=androidFactoryHasP2(),
      phoneActions=androidFactoryHasActions())
  let kids=case invalidFixture
    of "alert": @[ui.alertDialog("Alert",ui.alertDialogCancel("Cancel"),true,key="alert")]
    of "nested": @[ui.dialog("Outer",true,content= @[ui.dialog("Inner",false,key="inner")],key="outer")]
    of "overlap": @[ui.dialog("One",true,key="one"),ui.dialog("Two",true,key="two")]
    else:
      proc row(index:int):Node = core.ui(NodeKind.text,text = $index)
      let list=virtualList("list", @["first"], row, rowHeight = 30.0)
      @[ui.dialog("List",true,content= @[list],key="list-dialog")]
  componentApplication(host(core.ui(NodeKind.column,children=kids)),"Dialog boundary"))

suite "normal Android owner · centered Dialog":
  test "unsupported modal subtrees fail before staging":
    for shape in ["alert","nested","overlap","list"]:
      invalidFixture=shape
      checkpoint shape
      staged="";accepted=""
      var owner,mount:uint64
      var cb=AndroidCallbacks(abiVersion:16,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      require leaf_android_create(addr cb,addr owner)==0
      check leaf_android_attach(owner,360,640,1,addr mount)!=0
      check staged.len==0 and accepted.len==0
      require leaf_android_close(owner)==0
    invalidFixture=""

  for version in [15'u32,16'u32]:
    test "formal route partitions Dialog before publishing (ABI " & $version & ")":
      var owner,mount,seq:uint64
      var cb=AndroidCallbacks(abiVersion:version,structSize:uint32(sizeof(AndroidCallbacks)),
        command:command)
      require leaf_android_create(addr cb,addr owner)==0
      defer: check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,640,1,addr mount)==0
      require leaf_android_phase(owner,mount,AndroidResume)==0
      let session=accepted.word(4)
      let frames=getEnv("LEAF_DIALOG_FRAMES")
      let outDir=frames / $version
      if frames.len>0: createDir(outDir)
      var step=0
      proc save() =
        if frames.len>0: writeFile(outDir / (align($step,3,'0') & ".lav"),accepted)
        inc step
      proc click(target:uint64):int32 =
        let page=parts(accepted).page
        inc seq
        leaf_android_event(owner,mount,session,lastBind.word(12),target,seq,page.word(20),1,0)
      proc submit(key:string, modal=false):int32 =
        let (page,dialog)=parts(accepted)
        click((if modal:dialog else:page).handle(key))
      proc hold(target:uint64,value:bool) =
        inc seq
        require leaf_android_checked(owner,mount,session,lastBind.word(12),target,seq,
          parts(accepted).page.word(20),1,uint32(value))==0
        require leaf_android_phase(owner,mount,AndroidTurn)==0
        save()
      proc dismiss(target:uint64,source:OverlayDismiss,revision:uint64):int32 =
        inc seq
        leaf_android_overlay_dismiss(owner,mount,session,lastBind.word(12),target,seq,
          revision,revision,uint32(ord(source)))
      proc visit(key:string, modal=false) =
        require submit(key,modal)==0
        require leaf_android_phase(owner,mount,AndroidTurn)==0
        save()
      save()
      visit("nav-布局")
      var pages=0
      while marker("entry-dialog") notin accepted:
        require pages<6
        visit("catalog-next")
        inc pages
      visit("entry-dialog")
      let trigger=accepted.handle("open-dialog")
      let holdSwitch=accepted.handle("p4-hold")
      check marker("dialog-confirm") notin accepted
      hold(holdSwitch,true)
      let closed=accepted
      require click(trigger)==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      save()
      let (page,dialog)=parts(accepted)
      check acceptedAtStage==closed
      check marker("dialog-confirm") notin page
      require marker("dialog-confirm") in dialog
      check page.word(4)==dialog.word(4)
      check page.word(12)==dialog.word(12)
      let rev=page.word(20)
      check rev==dialog.word(20)
      let root=dialog.handle("p4-dialog")
      let confirm=dialog.handle("dialog-confirm")
      let cancel=dialog.handle("dialog-cancel")
      check click(trigger)!=0
      check click(holdSwitch)!=0
      check dismiss(root,scrim,rev-1)!=0
      check dismiss(confirm,closeControl,rev)!=0
      check dismiss(root,cancelControl,rev)!=0
      require dismiss(root,escapeKey,rev)==0
      check dismiss(root,scrim,rev)!=0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check parts(accepted).dialog.len>0
      check "样例草稿已标记为归档" notin accepted
      save()
      let open=accepted
      failApply=true
      require click(confirm)==0
      discard leaf_android_phase(owner,mount,AndroidTurn)
      check not failApply
      check acceptedAtStage==open
      require replayed.len>0
      check replayed==accepted
      check parts(replayed).page.word(20)==parts(open).page.word(20)
      check parts(replayed).dialog.handle("dialog-confirm")==confirm
      check "未执行归档" in parts(replayed).page
      if frames.len>0:
        writeFile(outDir / "replay.lav",replayed)
        writeFile(outDir / "rebind.lav",lastBind)
        writeFile(outDir / "failed.lav",rejected)
      require click(confirm)==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check parts(accepted).dialog.len==0
      check "样例草稿已标记为归档" in accepted
      save()
      hold(holdSwitch,false)
      require click(trigger)==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check parts(accepted).dialog.len>0
      save()
      require dismiss(root,closeControl,parts(accepted).page.word(20))==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check parts(accepted).dialog.len==0
      check click(cancel)!=0
      save()
      require click(trigger)==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      save()
      require click(cancel)==0
      require leaf_android_phase(owner,mount,AndroidTurn)==0
      check parts(accepted).dialog.len==0
      save()
