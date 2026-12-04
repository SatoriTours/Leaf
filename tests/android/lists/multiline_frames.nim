## Existing MultilineTest replay inputs: capture the frozen Android adapter's
## committed operations, effects and measurements. No fixture writes wire bytes.
import std/[os, strutils, tables, options]
import leaf/[core, widgets, components, component_description, managed_runtime,
  backend_session, mobile_host, native_layout]
import leaf/backend as protocol
import leaf/backends/android/[ffi, wire, list_geometry, list_protection]
import leaf/backends/android/backend as android

const
  Initial = "种😀"
  Entered = "种😀\nB\r\nC"
  LongText = "中😀0123456789中😀0123456789\n二\r\n三"
  Composed = "拼😀"
  External = "外部😀\r\n次行"
  Reset = "新😀\n尾"
type
  Form = enum singleLine, multiline, strict, rows
  Model = tuple[value:string, token:uint64]
  Owner = object
    id, mount, sequence:uint64
var
  form:Form
  stage, current, effect, measurement:string
  editorTurns, pauses, resumes:int
  folder:string

proc command(ctx:pointer,tag:uint32,data:ptr uint8,length:csize_t,w,h:cdouble,
    outp:ptr cdouble):int32 {.cdecl,raises:[].} =
  var bytes:string
  if tag in [1'u32,2'u32,8'u32]:
    bytes=newString(int(length))
    if length>0:copyMem(addr bytes[0],data,int(length))
  case tag
  of 1,11:
    # The harness provides only intrinsic DIP sizes / current selection facts.
    # Android View measurement itself is exercised by the existing JVM test.
    let dims=cast[ptr UncheckedArray[cdouble]](outp)
    (dims[0],dims[1])=if tag==1:(76.0,24.0) else:(0.0,0.0)
    if tag==1 and LongText in bytes:measurement=bytes
  of 2:stage=bytes
  of 3:current=stage
  of 4:stage=""
  of 8:effect=bytes
  of 9:inc resumes
  of 10:inc pauses
  else:discard
  0

let Editor=defineComponent[Form,State[Model]]("MultilineFixture",
  proc(ctx:MountContext,kind:Form):State[Model] =
    ctx.state((Initial,0'u64)),
  proc(ctx:ComponentContext,kind:Form,s:State[Model]):UiDescription =
    let m=ctx.value(s)
    let edit=proc(e:Event) =
      inc editorTurns
      if kind!=strict:discard s.set((e.value,m.token))
    let done=proc(e:Event) = inc editorTurns
    var controls= @[input(m.value,edit,key="edit",onSubmit=(if kind==singleLine:done else:nil),
      multiline=kind!=singleLine,resetToken=m.token)]
    if kind==strict:
      controls.add(button("External edit",proc(e:Event)=discard s.set((External,m.token)),key="external"))
      controls.add(button("Reset edit",proc(e:Event)=discard s.set((Reset,m.token+1)),key="reset"))
    host(column(controls,key="form")))

proc factory():Application =
  if form!=rows:return componentApplication(component(Editor,form),"Multiline EDIT fixture",300,96)
  var items:seq[string]
  for i in 0..<100:items.add($i)
  componentApplication(host(virtualList("list",items,proc(i:int):Node =
    let observe=proc(e:Event)=inc editorTurns
    column(@[input($i,observe,key="edit",multiline=true)],key="row"),
    rowHeight=24,overscan=0)), "Multiline protected list fixture",300,96)
registerAndroidApplication(factory)

proc good(rc:int32,step:string) =
  doAssert rc==0,step & " status=" & $rc
proc num(b:string,at:int,width=8):uint64 =
  for i in 0..<width:result=result or (uint64(ord(b[at+i])) shl (i*8))
proc idOf(b,key:string):uint64 =
  let path="/k:" & $key.len & ":" & key
  var at=b.find(path)
  doAssert at>=0,key
  while at>0 and ord(b[at-1])>=32:dec at
  b.num(at-36)
proc ops(b:string):uint64=b.num(28,4)
proc identity(b:string):tuple[session,mount:uint64]=(b.num(4),b.num(12))
proc save(name,bytes:string) =
  doAssert bytes.len>0,name & " absent"
  writeFile(folder/(name & ".lav"),bytes)
  echo name," ",bytes[0..3]," bytes=",bytes.len
proc start(kind:Form,abi:uint32):Owner =
  form=kind
  stage="";current="";effect="";measurement=""
  var cb=AndroidCallbacks(abiVersion:abi,structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  good leaf_android_create(addr cb,addr result.id),"create " & $kind
  good leaf_android_attach(result.id,300,96,1,addr result.mount),"attach " & $kind
  good leaf_android_phase(result.id,result.mount,AndroidResume),"resume"
proc close(o:Owner)=good leaf_android_close(o.id),"close"
proc turn(o:Owner,step:string) =
  good leaf_android_phase(o.id,o.mount,AndroidTurn),step
proc edit(o:var Owner,h:uint64,text:string,caret:int32,phase=compositionNone,kind=change) =
  inc o.sequence
  let id=current.identity
  good leaf_android_input(o.id,o.mount,id.session,id.mount,h,o.sequence,current.num(20),1,
    uint32(ord(kind)),cast[ptr uint8](unsafeAddr text[0]),csize_t(text.len),
    uint32(ord(phase)),caret,caret),"edit " & $phase
proc click(o:var Owner,h:uint64) =
  inc o.sequence
  let id=current.identity
  good leaf_android_event(o.id,o.mount,id.session,id.mount,h,o.sequence,current.num(20),1,
    uint32(ord(EventKind.click))),"external model action"
proc one(name:string,abi:uint32) =
  var o=start(singleLine,abi)
  defer:o.close()
  let first=current
  o.edit(first.idOf("edit"),Initial,3,kind=submit)
  o.turn("single Done")
  save(name,first)

proc ordinary() =
  var o=start(multiline,6)
  defer:o.close()
  let first=current
  let id=first.identity
  let h=first.idOf("edit")
  save("multi",first)
  o.edit(h,Initial & "\n",4)
  o.edit(h,Entered,8)
  o.turn("Enter and native commit")
  doAssert current.ops==1 and current.idOf("edit")==h and current.identity==id and Entered in current
  save("update",current)
  o.edit(h,LongText,0)
  o.turn("measure committed multiline text")
  save("long-measure",measurement)
  # The pause replay in Kotlin starts again from multi. Exercise the owner
  # boundary here as well; do not splice it into the update frame chain.
  let beforePause=pauses
  let beforeResume=resumes
  o.edit(h,"种甲😀",4,compositionUpdate)
  o.turn("composition offered")
  good leaf_android_phase(o.id,o.mount,AndroidPause),"pause editor owner"
  good leaf_android_phase(o.id,o.mount,AndroidResume),"resume editor owner"
  o.edit(h,"种甲😀\n尾",6,compositionEnd)
  o.turn("settle resumed composition")
  doAssert current.identity==id and pauses==beforePause+1 and resumes==beforeResume+1

proc conflict() =
  var o=start(strict,6)
  defer:o.close()
  let first=current
  let id=first.identity
  let h=first.idOf("edit")
  let other=first.idOf("external")
  let resetButton=first.idOf("reset")
  save("strict-init",first)
  o.edit(h,Composed,3,compositionUpdate)
  o.turn("composition begins")
  effect=""
  o.click(other)
  o.turn("external model wins without breaking composition")
  doAssert current.identity==id and current.idOf("edit")==h and External in current and effect==""
  save("deferred",current)
  o.edit(h,Composed,3,compositionEnd)
  o.turn("settle conflict")
  doAssert External in effect
  save("settle",effect)
  effect=""
  o.click(resetButton)
  o.turn("accepted reset token")
  doAssert current.identity==id and current.idOf("edit")==h and Reset in current and Reset in effect
  save("reset-stage",current)
  save("reset-effects",effect)

proc protectedRows() =
  # Follow the sanctioned protected-list adapter pattern: capture geometry
  # before a later ordinary turn materializes the new range. The FFI's combined
  # turn also drains an old protection receipt, which is not this replay.
  form=rows
  var staged,accepted:AndroidFrame
  let platform=AndroidPlatform(withControls:true,withLists:true,withNavigation:true,withMultiline:true,
    measure:proc(e:MountedEntity,s:DipSize):DipSize=DipSize(width:s.width,height:24),
    stage:proc(f:AndroidFrame)=staged=f,
    apply:proc()=accepted=staged,
    discardStage:proc()=discard,
    restore:proc(f:AndroidFrame)=accepted=f,
    restoreGeometry:proc(f:AndroidFrame)=accepted=f,
    rebind:proc(session,mount:uint64)=discard,
    dispose:proc()=discard,
    editEffects:proc(w:AndroidEditorWrite)=discard)
  let adapter=newAndroidAdapter(platform,DipSize(width:300,height:96))
  let owner=newMobileHost(factory)
  defer:owner.close()
  let mount=owner.attach(adapter.protocol,300,96,1)
  let session=owner.backendSession(mount)
  doAssert owner.resume(mount)
  let id=encodeAndroidFrame(accepted).identity
  proc capture(name:string) =
    let f=encodeAndroidFrame(accepted)
    doAssert f.identity==id and f.startsWith("LAV6")
    save(name,f)
  capture("list-init")
  doAssert adapter.queueListViewports(session)==1
  doAssert owner.safeTurn(mount)
  var list,editor:NodeHandle
  var source:uint64
  for h,e in session.acceptedEntities:
    if e.list.isSome:list=h;source=e.list.get.sourceGeneration
    if e.kind==NodeKind.input and e.props.control.value.get("")=="0":editor=h
  doAssert list!=NoHandle and editor!=NoHandle
  let rowRevision=accepted.revision
  let seenMount=session.mountGeneration
  capture("list-rows")

  doAssert adapter.recordRowProtection(editor,seenMount,1,1,{rowFocused,rowComposing})
  doAssert adapter.recordListOffset(list,source,seenMount,2,240)
  doAssert adapter.flushListGeometry()
  doAssert accepted.revision==rowRevision and accepted.ops.len==0 and accepted.editorWrites.len==0
  let parked=adapter.acceptedListLayout.projections[0]
  doAssert parked.geometry.offset==240 and parked.protected == @[0]
  capture("list-park")

  doAssert adapter.queueListViewports(session)==1
  doAssert owner.safeTurn(mount)
  doAssert accepted.revision>rowRevision and session.acceptedEntities.hasKey(editor)
  capture("list-recycle")

  doAssert adapter.recordRowProtection(editor,seenMount,3,1,{rowFocused})
  doAssert adapter.recordRowProtection(editor,seenMount,4,1,{})
  discard adapter.queueProtectionViewports(session)
  doAssert owner.safeTurn(mount)
  doAssert not session.acceptedEntities.hasKey(editor) and accepted.ops.len>0
  capture("list-release")

folder=getEnv("LEAF_MULTILINE_FRAMES")
doAssert folder.len>0
createDir(folder)
one("single",5)
one("new-single",6)
ordinary()
conflict()
protectedRows()
echo "Native edits delivered: ",editorTurns
