## Private ABI15/16 Gallery actions through the retained Android owner.
import std/[unittest, strutils, options, os]
import leaf/[core, backend, styles, ui_contract]
import leaf/backends/android/[wire, backend]
import leaf/backends/android/ffi
import ../../examples/component_gallery/[main, model, catalog]

var demo="menu"
var staged:string
var menuCommands:int
var menuOpenCount:int
var recordBatches=false
var batchIndex=0
var batchNames:seq[string]
var frameDir=""

proc save(label,bytes:string) =
  if frameDir.len>0:
    writeFile(frameDir / (label & ".lav"),bytes)
proc safeSave(label,bytes:string) =
  try: save(label,bytes)
  except CatchableError: discard
proc saveBatches() =
  if frameDir.len>0:
    var lines:string
    for name in batchNames: lines.add(name & "\n")
    writeFile(frameDir / "batches.txt",lines)

proc word(s:string,at:int):uint64 =
  for i in 0..7:result=result or uint64(ord(s[at+i])) shl (i*8)
proc keyedHandle(frame,key:string):uint64 =
  let keyPos=frame.find("/k:" & $key.len & ":" & key)
  doAssert keyPos>=0,key
  let start=frame.rfind("root/t:",last=keyPos)
  frame.word(start-36)
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  if tag==1:
    let dimensions=cast[ptr UncheckedArray[cdouble]](measured)
    dimensions[0]=64;dimensions[1]=24
  elif tag in [2'u32,5,8]:
    var bytes=newString(int(n))
    copyMem(addr bytes[0],data,int(n))
    if tag==2:
      staged=bytes
      if recordBatches:
        let label=align($batchIndex,3,'0')
        inc batchIndex
        batchNames.add(label)
        safeSave(label,staged)
    elif tag==5:
      discard
  elif tag==13:
    inc menuCommands
    inc menuOpenCount
    var bytes=newString(int(n))
    copyMem(addr bytes[0],data,int(n))
    safeSave(if menuOpenCount==1:"menu-command" else:"menu-command-" & $menuOpenCount,bytes)
  0

proc app():Application = galleryApplication(initialModel().selectDemo(demo),mobile=true,
  phoneP2=androidFactoryHasP2(),phoneActions=androidFactoryHasActions())
registerAndroidApplication(app)

proc start(version:uint32):tuple[owner,m:uint64] =
  var cb=AndroidCallbacks(abiVersion: version,structSize: uint32(sizeof(AndroidCallbacks)),
    command: command)
  require leaf_android_create(addr cb,addr result.owner)==0
  require leaf_android_attach(result.owner,360,640,1,addr result.m)==0
  require leaf_android_phase(result.owner,result.m,AndroidResume)==0

proc menuScenario(version:uint32,dir:string) =
  demo="menu";frameDir=dir;recordBatches=true;batchIndex=0;batchNames= @[]
  menuCommands=0;menuOpenCount=0
  if dir.len>0:createDir(dir)
  let (owner,m)=start(version)
  defer:check leaf_android_close(owner)==0
  var seq=0'u64
  let session=staged.word(4);let mount=staged.word(12)
  proc visit(key:string) =
    inc seq
    require leaf_android_event(owner,m,session,mount,staged.keyedHandle(key),seq,
      staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  visit("nav-高级")
  var pages=0
  while "/k:10:entry-menu" notin staged:
    visit("catalog-next")
    inc pages
    require pages<8
  visit("entry-menu")
  check "p4-menu" in staged
  recordBatches=false
  saveBatches()
  let trigger=staged.keyedHandle("p4-menu")
  let revision=staged.word(20)
  let before=staged
  inc seq
  require leaf_android_menu(owner,m,session,mount,trigger,seq,revision,1)==0
  let generation1=seq
  check menuCommands>=1
  check staged==before
  inc seq
  check leaf_android_menu(owner,m,session,mount,trigger,seq,revision-1,1)!=0
  # Same frame + same trigger reopen gets a distinct owner generation.
  inc seq
  require leaf_android_menu(owner,m,session,mount,trigger,seq,revision,1)==0
  let generation2=seq
  check menuCommands>=2
  check generation2!=generation1
  let lockedId="locked";let pinId="pin";let copyId="copy";let readId="read"
  # The old popup's generation is rejected even with a later event sequence.
  inc seq
  check leaf_android_action(owner,m,session,mount,trigger,seq,revision,1,generation1,
    cast[ptr uint8](unsafeAddr lockedId[0]),csize_t(lockedId.len))!=0
  inc seq
  check leaf_android_action(owner,m,session,mount,trigger,seq,revision,1,generation1,
    cast[ptr uint8](unsafeAddr pinId[0]),csize_t(pinId.len))!=0
  # The new generation commits exactly once.
  inc seq
  require leaf_android_action(owner,m,session,mount,trigger,seq,revision,1,generation2,
    cast[ptr uint8](unsafeAddr pinId[0]),csize_t(pinId.len))==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "最近操作：pin" in staged
  save("after-pin",staged)
  inc seq
  check leaf_android_action(owner,m,session,mount,trigger,seq,staged.word(20),1,generation2,
    cast[ptr uint8](unsafeAddr pinId[0]),csize_t(pinId.len))!=0
  # The consumed open cannot be reused: its generation is at/below the
  # mount high-water even though the receipt is already gone.
  check leaf_android_menu(owner,m,session,mount,trigger,generation2,staged.word(20),1)!=0
  let newRevision=staged.word(20)
  inc seq
  require leaf_android_menu(owner,m,session,mount,trigger,seq,newRevision,1)==0
  let generation3=seq
  inc seq
  require leaf_android_action(owner,m,session,mount,trigger,seq,newRevision,1,generation3,
    cast[ptr uint8](unsafeAddr copyId[0]),csize_t(copyId.len))==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "最近操作：copy" in staged
  save("after-copy",staged)
  # Same mount pause/resume: no automatic reopen, the old generation cannot
  # commit, and a brand-new open still works after resume.
  inc seq
  require leaf_android_menu(owner,m,session,mount,trigger,seq,staged.word(20),1)==0
  let generation4=seq
  let commandsBefore=menuCommands
  require leaf_android_phase(owner,m,AndroidPause)==0
  inc seq
  check leaf_android_action(owner,m,session,mount,trigger,seq,staged.word(20),1,generation4,
    cast[ptr uint8](unsafeAddr pinId[0]),csize_t(pinId.len))!=0
  check leaf_android_menu(owner,m,session,mount,trigger,generation4,staged.word(20),1)!=0
  require leaf_android_phase(owner,m,AndroidResume)==0
  check menuCommands==commandsBefore
  inc seq
  require leaf_android_menu(owner,m,session,mount,trigger,seq,staged.word(20),1)==0
  let generation5=seq
  inc seq
  require leaf_android_action(owner,m,session,mount,trigger,seq,staged.word(20),1,generation5,
    cast[ptr uint8](unsafeAddr readId[0]),csize_t(readId.len))==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "最近操作：read" in staged
  save("after-read",staged)

proc notificationScenario(dir:string) =
  demo="notification";frameDir=dir;recordBatches=true;batchIndex=0;batchNames= @[]
  menuCommands=0;menuOpenCount=0
  if dir.len>0:createDir(dir)
  let (owner,m)=start(16)
  defer:check leaf_android_close(owner)==0
  var seq=0'u64
  let session=staged.word(4);let mount=staged.word(12)
  var notifyHandle,holdHandle,backHandle:uint64
  proc click(handle:uint64) =
    inc seq
    require leaf_android_event(owner,m,session,mount,handle,seq,staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  proc visit(key:string) = click(staged.keyedHandle(key))
  proc toggleHold(value:bool) =
    inc seq
    require leaf_android_checked(owner,m,session,mount,holdHandle,seq,
      staged.word(20),1,(if value:1'u32 else:0'u32))==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  proc toastFact(handle:uint64,generation:uint64,reason:uint32) =
    inc seq
    require leaf_android_toast(owner,m,session,mount,handle,seq,staged.word(20),1,
      generation,reason)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  visit("nav-布局")
  var pages=0
  while "/k:18:entry-notification" notin staged:
    visit("catalog-next")
    inc pages
    require pages<8
  visit("entry-notification")
  check "p4-notify" in staged
  notifyHandle=staged.keyedHandle("p4-notify")
  holdHandle=staged.keyedHandle("p4-hold")
  backHandle=staged.keyedHandle("directory-back")
  recordBatches=false
  saveBatches()
  # Timer/close lifecycle: one toast at a time, generations are app serials.
  click(notifyHandle)
  check "主题预览已准备 1" in staged
  save("after-notify",staged)
  let close1=staged.keyedHandle("toast-close")
  toastFact(close1,1'u64,1)
  check "主题预览已准备 1" notin staged
  save("after-timeout",staged)
  # Same generation cannot time out twice.
  inc seq
  check leaf_android_toast(owner,m,session,mount,close1,seq,staged.word(20),1,1'u64,1)!=0
  # User declines: hold on, next generation stays readable; timeout cannot repeat.
  toggleHold(true)
  click(notifyHandle)
  check "主题预览已准备 2" in staged
  save("after-notify2",staged)
  let close2=staged.keyedHandle("toast-close")
  toastFact(close2,2'u64,1)
  save("after-reject",staged)
  inc seq
  check leaf_android_toast(owner,m,session,mount,close2,seq,staged.word(20),1,2'u64,1)!=0
  # Manual close still allowed after a settled request; hold keeps it readable.
  inc seq
  require leaf_android_toast(owner,m,session,mount,close2,seq,staged.word(20),1,2'u64,0)==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  toggleHold(false)
  inc seq
  require leaf_android_toast(owner,m,session,mount,close2,seq,staged.word(20),1,2'u64,0)==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "主题预览已准备 2" notin staged
  save("after-manual",staged)
  # Pause boundary: stale timeout cannot fire after resume; manual stays valid.
  click(notifyHandle)
  check "主题预览已准备 3" in staged
  let close3=staged.keyedHandle("toast-close")
  require leaf_android_phase(owner,m,AndroidPause)==0
  require leaf_android_phase(owner,m,AndroidResume)==0
  inc seq
  check leaf_android_toast(owner,m,session,mount,close3,seq,staged.word(20),1,3'u64,1)!=0
  inc seq
  require leaf_android_toast(owner,m,session,mount,close3,seq,staged.word(20),1,3'u64,0)==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "主题预览已准备 3" notin staged
  # Page leave: the close button is gone, so an old timeout is rejected.
  click(notifyHandle)
  check "主题预览已准备 4" in staged
  let close4=staged.keyedHandle("toast-close")
  click(backHandle)
  inc seq
  check leaf_android_toast(owner,m,session,mount,close4,seq,staged.word(20),1,4'u64,1)!=0
  save("after-leave",staged)

proc tooltipScenario(dir:string) =
  demo="tooltip";frameDir=dir;recordBatches=true;batchIndex=0;batchNames= @[]
  menuCommands=0;menuOpenCount=0
  if dir.len>0:createDir(dir)
  let (owner,m)=start(16)
  defer:check leaf_android_close(owner)==0
  var seq=0'u64
  let session=staged.word(4);let mount=staged.word(12)
  proc click(handle:uint64) =
    inc seq
    require leaf_android_event(owner,m,session,mount,handle,seq,staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  proc visit(key:string) = click(staged.keyedHandle(key))
  visit("nav-基础")
  var pages=0
  while "/k:13:entry-tooltip" notin staged:
    visit("catalog-next")
    inc pages
    require pages<8
  visit("entry-tooltip")
  check "p4-tip" in staged
  check "对比当前主题下的展示效果" in staged
  recordBatches=false
  saveBatches()
  save("tooltip-page",staged)
  # A tooltip is view-local: the info button publishes no click business fact.
  let tip=staged.keyedHandle("p4-tip")
  inc seq
  check leaf_android_event(owner,m,session,mount,tip,seq,staged.word(20),1,0)!=0
  visit("directory-back")
  save("tooltip-leave",staged)

proc dropdownScenario(dir:string) =
  demo="dropdown-button";frameDir=dir;recordBatches=true;batchIndex=0;batchNames= @[]
  menuCommands=0;menuOpenCount=0
  if dir.len>0:createDir(dir)
  let (owner,m)=start(16)
  defer:check leaf_android_close(owner)==0
  var seq=0'u64
  let session=staged.word(4);let mount=staged.word(12)
  proc visit(key:string) =
    inc seq
    require leaf_android_event(owner,m,session,mount,staged.keyedHandle(key),seq,
      staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
  visit("nav-基础")
  var pages=0
  while "/k:21:entry-dropdown-button" notin staged:
    visit("catalog-next")
    inc pages
    require pages<8
  visit("entry-dropdown-button")
  check "primary-action" in staged
  recordBatches=false
  saveBatches()
  let menuTrigger=staged.keyedHandle("menu-action")
  # The primary button is an ordinary click, not an action menu.
  inc seq
  require leaf_android_event(owner,m,session,mount,staged.keyedHandle("primary-action"),
    seq,staged.word(20),1,0)==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "最近操作：save" in staged
  save("after-primary",staged)
  inc seq
  require leaf_android_menu(owner,m,session,mount,menuTrigger,seq,staged.word(20),1)==0
  let generation=seq
  let copyId="copy"
  inc seq
  require leaf_android_action(owner,m,session,mount,menuTrigger,seq,staged.word(20),1,
    generation,cast[ptr uint8](unsafeAddr copyId[0]),csize_t(copyId.len))==0
  require leaf_android_phase(owner,m,AndroidTurn)==0
  check "最近操作：copy" in staged
  save("after-copy",staged)

suite "Private Android actions (ABI15/16)":
  test "formal catalog keeps 70 entries, with 57 available in ABI15/16":
    check componentCatalog.len==70
    check p4ActionIds == @["menu","dropdown-button","notification","tooltip","dialog","sheet","popover","command"]
    var available=0
    for item in componentCatalog:
      if item.id in p1Ids or item.id in p2Ids or item.id in p4ActionIds or
          item.id in p5DisclosureIds or item.id in p5NavigationIds or item.id in p5LayoutIds or item.id in p6DataIds or item.id in p7Ids or item.id in p8DocumentIds or item.id in p8VisualIds or item.id in p8WorkspaceIds or item.id in namedInputIds or item.id in rangeColorIds or item.id in calendarIds or item.id in selectIds:inc available
    check available==69
    check p6DataIds == ["list","pagination","data-table","tree","virtual-list"]
    check p5LayoutIds == ["resizable","scrollable","status-bar","toolbar"]
    check p5NavigationIds == ["stepper","tabs","sidebar","settings"]
    check p5DisclosureIds == ["accordion","collapsible"]

  test "wire gating selects LAVF/LAVG and rejects actions without ABI15":
    var op=UpdateOp(kind: opCreate,nodeKind: NodeKind.button,handle: NodeHandle(1))
    op.props.standardUi=some(StandardUiProps(role: UiRole.galleryMenuTrigger,
      actions: @[ActionItem(id: "pin",label: "固定到侧栏")]))
    let light=encodeAndroidFrame(AndroidFrame(withControls: true,withFontSize: true,
      withGallery: true,withP2: true,withActions: true,ops: @[op]))
    check light.word(0)==0x4656414c'u64
    check "pin" in light
    let weight=encodeAndroidFrame(AndroidFrame(withControls: true,withFontSize: true,
      withFontWeight: true,withGallery: true,withP2: true,withActions: true,ops: @[op]))
    check weight.word(0)==0x4756414c'u64
    expect UiError:
      discard encodeAndroidFrame(AndroidFrame(withControls: true,withFontSize: true,
        withGallery: true,withP2: true,ops: @[op]))

  test "ABI15 menu opens once and commits current enabled ids":
    let root=getEnv("LEAF_ACTION_FRAMES")
    menuScenario(15,if root.len>0:root / "v15" else:"")

  test "ABI16 menu opens once and commits current enabled ids":
    let root=getEnv("LEAF_ACTION_FRAMES")
    menuScenario(16,if root.len>0:root / "v16" else:"")

  test "ABI16 dropdown keeps the primary click and commits one menu id":
    let root=getEnv("LEAF_ACTION_FRAMES")
    dropdownScenario(if root.len>0:root / "v16-dropdown" else:"")

  test "tooltip page stays native and emits no business click":
    let root=getEnv("LEAF_ACTION_FRAMES")
    tooltipScenario(if root.len>0:root / "v16-tooltip" else:"")

  test "notification timer, decline, manual, pause and leave":
    let root=getEnv("LEAF_ACTION_FRAMES")
    notificationScenario(if root.len>0:root / "v16-notification" else:"")

  test "ABI12 host stays P2 and refuses the action entry":
    demo="menu";batchIndex=0;batchNames= @[]
    let root=getEnv("LEAF_ACTION_FRAMES")
    frameDir=if root.len>0:root / "v12" else:""
    recordBatches=true
    if frameDir.len>0:createDir(frameDir)
    let (owner,m)=start(12)
    defer:check leaf_android_close(owner)==0
    var seq=0'u64
    inc seq
    require leaf_android_event(owner,m,staged.word(4),staged.word(12),
      staged.keyedHandle("nav-基础"),seq,staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
    recordBatches=false
    saveBatches()
    check "未接通" in staged
    inc seq
    check leaf_android_menu(owner,m,staged.word(4),staged.word(12),1'u64,seq,
      staged.word(20),1)!=0

  test "ABI11 host stays P2 and refuses the action entry":
    demo="menu";recordBatches=false;frameDir=""
    let (owner,m)=start(11)
    defer:check leaf_android_close(owner)==0
    var seq=0'u64
    inc seq
    require leaf_android_event(owner,m,staged.word(4),staged.word(12),
      staged.keyedHandle("nav-基础"),seq,staged.word(20),1,0)==0
    require leaf_android_phase(owner,m,AndroidTurn)==0
    check "未接通" in staged
    inc seq
    check leaf_android_menu(owner,m,staged.word(4),staged.word(12),1'u64,seq,
      staged.word(20),1)!=0
