## Android owner + the actual Notes model/store. Export real frames for the
## separate JVM View/Editable/WindowInsets replay. Neither suite needs a device.
import std/[os, strutils, unittest]
import leaf/[core, backend]
import leaf/backends/android/ffi
import ../../examples/native_notes/[application,store]

var stage, restored:string
var stageCount:int
var rejectApply,rejectReplay:bool
var db:NotesStore
proc factory():Application=notesApp(db,mobile=true,persistDrafts=true)
registerAndroidApplication(factory)

proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,outp:ptr cdouble):int32 {.cdecl,raises:[].} =
  case tag
  of 1,11:
    let dst=cast[ptr UncheckedArray[cdouble]](outp)
    dst[0]=if tag==1:76.0 else:2.0
    dst[1]=if tag==1:24.0 else:2.0
  of 2,12:
    if tag==12 and rejectReplay:rejectReplay=false;return 1
    var value=newString(int(n))
    if n>0:copyMem(addr value[0],data,int(n))
    if tag==2:inc stageCount;stage=value
    else:restored=value
  of 3:
    if rejectApply:rejectApply=false;return 1
  else:discard
  0
proc word(s:string,at:int):uint64 =
  for i in 0..7:result=result or uint64(ord(s[at+i])) shl (8*i)
proc handle(frame,key:string):uint64 =
  let at=frame.find("/k:" & $key.len & ":" & key)
  doAssert at>=0,key
  frame.word(frame.rfind("root/t:",last=at)-36)
proc pageBack(frame:string):AndroidBackFact =
  # Full attach frame starts with the navigation root. Read its actual opaque
  # history/binding; never hard-code router or entry IDs in a back request.
  doAssert frame.word(60).uint32==uint32(ord(NodeKind.navigation))
  var at=72
  for i in 0..<4:at+=4+int(frame.word(at).uint32) # nodeId, label, value, hint
  at+=12+8 # checked/progress, no list or row
  doAssert frame.word(at).uint32==1 and frame.word(at+4).uint32==1
  at+=8
  AndroidBackFact(session:frame.word(4),mount:frame.word(12),revision:frame.word(20),
    handle:frame.word(40),router:frame.word(at),history:frame.word(at+8),current:frame.word(at+16),
    previous:frame.word(at+24),depth:frame.word(at+32).uint32,binding:frame.word(at+36),sequence:1,request:1)

var version:int
proc save(name,data:string) =
  let dir=getEnv("LEAF_IME_FRAMES")
  if dir.len>0:writeFile(dir / (name & (if version==9:"-9" else:"") & ".lav"),data)

suite "Notes IME viewport, retained Android owner":
  test "shrink, reject, retry and expand without detaching the editor; rotation retains draft":
    for abi in [9,10]:
      version=abi
      db=openNotesStore(":memory:")
      defer:db.close()
      var cb=AndroidCallbacks(abiVersion:uint32(abi),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      var owner,m:uint64
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,360,600,1,addr m)==0
      require leaf_android_phase(owner,m,AndroidResume)==0
      let first=stage
      require leaf_android_event(owner,m,first.word(4),first.word(12),first.handle("new"),1,first.word(20),1,0)==0
      require leaf_android_phase(owner,m,AndroidTurn)==0
      # Reattach before starting the keyboard exercise for a full edit-page snapshot.
      require leaf_android_phase(owner,m,AndroidDetach)==0
      let stale=m;m=0
      require leaf_android_attach(owner,360,600,1,addr m)==0
      require leaf_android_phase(owner,m,AndroidResume)==0
      let edit=stage;save("ime-init",edit)
      let body=edit.handle("body")
      let draft="草稿😀\n第二行"
      require leaf_android_input(owner,m,edit.word(4),edit.word(12),body,1,edit.word(20),1,
        uint32(ord(EventKind.change)),cast[ptr uint8](unsafeAddr draft[0]),csize_t(draft.len),0,4,4)==0
      require leaf_android_phase(owner,m,AndroidTurn)==0
      save("ime-edit",stage)
      require db.loadDrafts().len==1
      check db.loadDrafts()[0].body==draft
      let id=db.loadDrafts()[0].noteId
      let formal=db.loadNote(id).body
      check formal!=draft
      let revision=stage.word(20)
      check leaf_android_resize(owner,stale,360,320)==AndroidRejected
      require leaf_android_resize(owner,m,360,320)==0
      let shown=stage
      require shown.word(28).uint32==0 # geometry only; no control ops
      require shown.word(20)==revision and shown.word(12)==edit.word(12)
      save("ime-shown",shown)
      let count=stageCount
      check leaf_android_resize(owner,m,360,320)==0 and stageCount==count
      check leaf_android_resize(owner,m,0,320)!=0 and stageCount==count
      rejectApply=true
      check leaf_android_resize(owner,m,360,600)==AndroidFailure
      rejectApply=true
      check leaf_android_resize_result(owner,m,360,600)==AndroidResizeRestored
      require restored==shown
      require leaf_android_resize_result(owner,m,360,600)==0
      save("ime-hidden",stage)
      let last=draft & "末笔"
      require leaf_android_input(owner,m,edit.word(4),edit.word(12),body,2,revision,1,
        uint32(ord(EventKind.change)),cast[ptr uint8](unsafeAddr last[0]),csize_t(last.len),0,6,6)==0
      require db.loadDrafts()[0].body==draft # queued between frames
      # LeafRuntime.pauseWindow gives admitted foreground facts their final
      # ordinary turn before a configuration detach (not on a background pause).
      require leaf_android_phase(owner,m,AndroidTurn)==0
      require leaf_android_phase(owner,m,AndroidPause)==0
      check leaf_android_resize(owner,m,360,320)==AndroidRejected
      require leaf_android_phase(owner,m,AndroidDetach)==0
      m=0
      require leaf_android_attach(owner,600,360,1,addr m)==0
      check last in stage
      save("ime-rotated",stage)
      require leaf_android_phase(owner,m,AndroidResume)==0
      var fact=pageBack(stage)
      require fact.depth==3
      require leaf_android_back(owner,m,addr fact)==0
      inc fact.sequence;fact.phase=2
      require leaf_android_back(owner,m,addr fact)==0
      require leaf_android_phase(owner,m,AndroidTurn)==0
      check "/p:6:detail" in stage
      check db.loadDrafts()[0].body==last
      check db.loadNote(id).body==formal
      rejectApply=true;rejectReplay=true
      check leaf_android_resize_result(owner,m,600,320)==AndroidFailure
      let afterFault=stageCount
      check leaf_android_resize_result(owner,m,600,325)==AndroidRejected
      check stageCount==afterFault
