## Real managed Runtime/Android FFI. Optional frame export for JVM replay.
import std/[unittest,os,options]
import std/sha1
import ../fixture_app
import leaf/[backend_session,native_layout,native_edit]
import leaf/[core,components,component_description,component_state,widgets,backend,styles]
import leaf/backends/android/[ffi,backend,wire]

var multi:bool
var changes,submits,stages,applies:int
var stage,probe,lastValue:string
proc application():Application =
  let page=defineComponent[int,State[string]]("ModePage",
    proc(ctx:MountContext,p:int):State[string] = ctx.state("种😀"),
    proc(ctx:ComponentContext,p:int,s:State[string]):UiDescription =
      host(column(@[input(ctx.value(s),key="field",multiline=multi,placeholder="hint",
        onSubmit=(proc(e:Event) = inc submits),
        onChange=proc(e:Event) =
          inc changes
          lastValue=e.value
          discard s.set(e.value))])))
  componentApplication(component(page,0),"Mode")
registerAndroidApplication(application)
proc command(context:pointer,tag:uint32,data:ptr uint8,length:csize_t,w,h:cdouble,
    measured:ptr cdouble):int32 {.cdecl,raises:[].} =
  proc payload():string =
    result=newString(int(length))
    if length>0:copyMem(addr result[0],data,int(length))
  case tag
  of 1:
    probe=payload()
    let sizes=cast[ptr UncheckedArray[cdouble]](measured)
    sizes[0]=84;sizes[1]=42
  of 2:inc stages;stage=payload()
  of 3:inc applies
  else:discard
  0
proc save(name,bytes:string) =
  let path=getEnv("LEAF_MULTILINE_FRAMES")
  if path.len!=0:writeFile(path / (name & ".lav"),bytes)
proc openOwner(v:int):uint64 =
  var cb=AndroidCallbacks(abiVersion:uint32(v),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
  discard leaf_android_create(addr cb,addr result)
proc word(bytes:string,at:int):uint64 =
  for n in 0..7:result=result or uint64(ord(bytes[at+n])) shl (8*n)

suite "Android multiline version negotiation":
  test "old frame bytes and single-line behavior remain available":
    for version in 1..5:
      var f=AndroidFrame(withControls:version>=3,withLists:version>=4,withNavigation:version>=5,
        revision:9,ops: @[UpdateOp(kind:opCreate,nodeKind:(if version==1:NodeKind.text else:NodeKind.input),
          nodeId:"leaf",handle:NodeHandle(0x100000002'u64))])
      let bytes=encodeAndroidFrame(f)
      check bytes[0..<4]=="LAV" & $version
      const old = ["A949CE103754B97C63631481015083A1734AB599","DB850E8C29EABA6A8B1ADE785F6E7A9AC6F0854F",
        "B9A5982B5BEABC34FFC4060319F73764B708D5C9","7735EDBCAC5FF138A8B411B4D48CC9B3A86BAC8E",
        "1AA80DA664664030017C9817FFD82CE6613CCC9D"]
      check $secureHash(bytes)==old[version-1]
      save("old-" & $version,bytes)
    multi=false
    let owner=openOwner(5)
    require owner!=0
    defer:check leaf_android_close(owner)==0
    var m:uint64
    require leaf_android_attach(owner,160,100,1,addr m)==0
    save("single",stage)
    check stage[0..<4]=="LAV5"

  test "old hosts cannot silently mount a multiline field":
    multi=true
    for version in 1..5:
      stages=0;applies=0
      let owner=openOwner(version)
      require owner!=0
      var m:uint64
      check leaf_android_attach(owner,160,100,1,addr m)!=0
      check stages==0 and applies==0
      check leaf_android_close(owner)==0

  test "ABI6 stages the multiline control and accepts newline without submit":
    multi=true
    let owner=openOwner(6)
    require owner!=0
    defer:check leaf_android_close(owner)==0
    var m:uint64
    require leaf_android_attach(owner,160,100,1,addr m)==0
    check stage[0..<4]=="LAV6" and probe[0..<4]=="LAV6"
    save("multi",stage);save("measure",probe)
    let session=stage.word(4);let mount=stage.word(12);let rev=stage.word(20)
    let handle=probe.word(40)
    check leaf_android_phase(owner,m,1)==0
    let value="种😀\nB\r\nC"
    proc send(kind:EventKind,binding:uint64):int32 =
      leaf_android_input(owner,m,session,mount,handle,1,rev,binding,uint32(ord(kind)),
        cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,3,8)
    check send(submit,1)!=0
    check send(change,2)!=0
    check send(change,1)==0
    check changes==0 and submits==0
    check leaf_android_phase(owner,m,3)==0
    check changes==1 and submits==0 and lastValue==value
    check stage.word(20)==rev+1
    save("update",stage)

  test "mode requires a new key before measure or stage; style and text retain editor binding":
    var mode=true
    var value="seed"
    var key="field"
    var height="36"
    var token=0'u64
    let rt=newRuntime(fixtureApplication(proc():Node =
      column(@[input(value,key=key,multiline=mode,resetToken=token,styles=style({"height":height,"width":"96"}))])))
    var measures,stages,applies:int
    var f:AndroidFrame
    var p=AndroidPlatform(withMultiline:true)
    p.measure=proc(e:MountedEntity,available:DipSize):DipSize =
      inc measures;DipSize(width:80,height:24)
    p.stage=proc(frame:AndroidFrame) = inc stages;f=frame
    p.apply=proc() = inc applies
    var effects:seq[AndroidEditorWrite]
    p.editEffects=proc(w:AndroidEditorWrite) = effects.add(w)
    p.rebind=proc(s,m:uint64) = discard
    p.dispose=proc() = discard
    p.discardStage=proc() = discard
    p.restore=proc(frame:AndroidFrame) = discard
    let a=newAndroidAdapter(p,DipSize(width:160,height:120))
    let ses=attachBackend(rt,a.protocol,HostContext(sessionId:9,mountGeneration:1,
      contentWidth:160,contentHeight:120,scale:1),strict)
    defer:dispose(ses)
    let h=ses.handleFor(rt.find(key).id)
    save("strict-init",encodeAndroidFrame(f))
    let before=(measures,stages,applies,rt.acceptedRevision)
    mode=false
    expect UiError:discard rt.refresh()
    check before==(measures,stages,applies,rt.acceptedRevision)
    check ses.handleFor(rt.find(key).id)==h and a.protocol.bindingValid(h,1)
    require a.observeInput(h,1,Event(kind:change,value:"拼😀",composition:compositionStart),Selection16(caret:3))
    mode=true;height="42";value="外部😀\r\n次行"
    require rt.refresh()
    check f.ops.len==1 and f.ops[0].kind==opUpdate and f.ops[0].handle==h
    check a.protocol.bindingValid(h,1) and f.boxes[^1].rect.height==42
    check f.editorWrites.len==1 and f.editorWrites[0].effects.len==0
    save("deferred",encodeAndroidFrame(f))
    a.protocol.settle(EventSettlement(handle:h,sequence:1,bindingGeneration:1))
    check effects.len==0
    require a.observeInput(h,2,Event(kind:change,value:"拼😀",composition:compositionEnd),Selection16(caret:3))
    a.protocol.settle(EventSettlement(handle:h,sequence:2,bindingGeneration:1))
    require effects.len==1 and effects[0].effects.len==1
    check effects[0].effects[0].value.text==value
    save("settle",encodeAndroidFrame(AndroidFrame(editorWrites:effects)))
    value="新😀\n尾";token=1
    require rt.refresh()
    save("reset-stage",encodeAndroidFrame(f))
    check not a.protocol.bindingValid(h,1) and not a.protocol.bindingValid(h,2)
    a.flushEditorEffects();a.flushEditorEffects()
    require effects.len==2 and effects[1].binding==2 and effects[1].effects.len==3
    check a.protocol.bindingValid(h,2)
    save("reset-effects",encodeAndroidFrame(AndroidFrame(editorWrites: @[effects[1]])))
    mode=false;key="new-key"
    require rt.refresh()
    check ses.handleFor(rt.find(key).id)!=h and not a.protocol.bindingValid(h,1)

  test "ABI6 keeps exact callback size and emits a zero mode for single-line input":
    var cb=AndroidCallbacks(abiVersion:6,command:command)
    var owner,m:uint64
    for n in [sizeof(AndroidCallbacks)-1,sizeof(AndroidCallbacks)+1]:
      cb.structSize=uint32(n)
      check leaf_android_create(addr cb,addr owner)==1 and owner==0
    multi=false
    owner=openOwner(6)
    require owner!=0
    defer:check leaf_android_close(owner)==0
    require leaf_android_attach(owner,160,100,1,addr m)==0
    check probe[0..<4]=="LAV6" and probe[^12..^9]=="\0\0\0\0"
    save("new-single",stage)

  test "only V6 input create/update carries a checked mode word, including measurement":
    var e=MountedEntity(kind:NodeKind.input,handle:NodeHandle(2))
    e.props.control.multiline=some(true)
    e.props.control.value=some("中😀0123456789中😀0123456789\n二\r\n三")
    for version in 1..5:
      expect UiError:discard encodeAndroidMeasure(e,version>=3,version>=4,version>=5)
    let measure=encodeAndroidMeasure(e,withMultiline=true)
    save("long-measure",measure)
    check measure[^12..^9]=="\1\0\0\0"
    e.kind=NodeKind.button
    expect UiError:discard encodeAndroidMeasure(e,withMultiline=true)
