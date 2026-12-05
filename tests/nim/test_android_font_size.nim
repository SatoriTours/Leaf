## Optional frame export for the SDK34 Views replay; no JVM/device assumptions here.
import std/[unittest, options, os, tables, strutils, sha1]
import ../fixture_app
import leaf/[backend, backend_session, native_layout, styles, components, component_description, component_state]
import leaf/backends/android/[backend, wire, ffi, list_geometry]

proc save(name,bytes:string) =
  let dir=getEnv("LEAF_FONT_FRAMES")
  if dir.len>0:writeFile(dir / (name & ".lav"),bytes)

type Capture = ref object
  stage,replay:AndroidFrame
  reject:bool
  measures,stages:int

proc adapter(c:Capture,version:int):AndroidAdapter =
  var p=AndroidPlatform(withControls:version>=3,withLists:version>=4,withNavigation:version>=5,
    withMultiline:version>=6,withFontSize:version>=7,withFontWeight:version>=8)
  p.measure=proc(e:MountedEntity,available:DipSize):DipSize =
    inc c.measures
    let size=e.props.decoration.fontSize.get(13.0)
    if e.kind in {NodeKind.text,button,input}:
      let id=if e.kind==input and e.props.control.multiline.get(false): "multi" else: $e.kind
      let prefix=if version==8: "weight-" & $e.props.decoration.weight.get(weightNormal) & "-" else:""
      save(prefix & "measure-" & id & "-" & $size,encodeNegotiatedAndroidMeasure(e,version>=3,version>=4,version>=5,version>=6,version>=7,version>=8))
    let samples=getEnv("LEAF_FONT_ROW_HEIGHTS")
    let h=if samples.len!=0 and e.nodeId=="row":
      parseFloat(samples.split(',')[int(size==40)]) else:size
    DipSize(width:50,height:h)
  p.stage=proc(f:AndroidFrame)=inc c.stages;c.stage=f
  p.apply=proc() =
    if c.reject:fail("after native apply")
  p.discardStage=proc()=discard
  p.rebind=proc(id,m:uint64)=discard
  p.restore=proc(f:AndroidFrame)=c.replay=f
  p.restoreGeometry=p.restore
  p.editEffects=proc(w:AndroidEditorWrite)=discard
  p.dispose=proc()=discard
  newAndroidAdapter(p,DipSize(width:240,height:300))
proc host():HostContext =
  HostContext(sessionId:77,mountGeneration:1,contentWidth:240,contentHeight:300,scale:1)

var stageMagic, measureMagic, measureTail, stageBytes, measureBytes:string
var editing:bool
var changes:int
proc command(ctx:pointer,tag:uint32,data:ptr uint8,n:csize_t,w,h:cdouble,outp:ptr cdouble):int32 {.cdecl,raises:[].} =
  if tag in [1'u32,2'u32]:
    var magic=newString(4)
    if n<4:return 1
    copyMem(addr magic[0],data,4)
    var frame=newString(int(n))
    copyMem(addr frame[0],data,int(n))
    if tag==2:stageMagic=magic;stageBytes=frame
    else:
      measureMagic=magic;measureBytes=frame
      if n>=16:
        measureTail=newString(8)
        copyMem(addr measureTail[0],addr cast[ptr UncheckedArray[uint8]](data)[int(n)-16],8)
      let a=cast[ptr UncheckedArray[cdouble]](outp)
      a[0]=80;a[1]=20
  0

proc app():Application =
  if not editing:return fixtureApplication(proc():Node =
    column(@[text("Size",styles=style({"font_size":"23.5","weight":"semibold"}))]))
  let page=defineComponent[int,State[string]]("Ack",
    proc(ctx:MountContext,p:int):State[string]=ctx.state("seed"),
    proc(ctx:ComponentContext,p:int,v:State[string]):UiDescription =
      host(column(@[input(ctx.value(v),multiline=true,key="edit",styles=style({"font_size":"23.5","weight":"semibold"}),
        onChange=proc(e:Event)=inc changes;discard v.set(e.value))])))
  componentApplication(component(page,0),"Ack")
registerAndroidApplication(app)
proc word(s:string,at:int):uint64 =
  for i in 0..7:result=result or (uint64(ord(s[at+i])) shl (8*i))

suite "Android bounded DIP font_size":
  test "every accepted ABI keeps actual callback size and negotiates separate stage/measure formats":
    # ABI13/14 belong to the pre-integration draft; accepted owners are 1..12 and 15/16.
    for v in [1,2,3,4,5,6,7,8,9,10,11,12,15,16]:
      var cb=AndroidCallbacks(abiVersion:uint32(v),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      var owner,m:uint64
      require leaf_android_create(addr cb,addr owner)==0
      require leaf_android_attach(owner,160,120,1,addr m)==0
      # Basic text doesn't need the optional LAV2 input sidecars.
      let magic=if v<=12:"LAV" & "113456789ABC"[v-1]
        else:"LAV" & (if v==15:"F" else:"G")
      checkpoint "abi=" & $v & " stage=" & stageMagic & " measure=" & measureMagic
      check stageMagic==magic and measureMagic==magic
      if v==7:check measureTail=="\0\0\0\0\0\x80\x37\x40"
      if v==8:check measureBytes[^12..^9]=="\x58\x02\0\0" # 600 LE
      require leaf_android_close(owner)==0
    for pair in [(7,sizeof(AndroidCallbacks)-1),(7,sizeof(AndroidCallbacks)+1),(8,sizeof(AndroidCallbacks)-1),(255,sizeof(AndroidCallbacks))]:
      var cb=AndroidCallbacks(abiVersion:uint32(pair[0]),structSize:uint32(pair[1]),command:command)
      var owner:uint64
      check leaf_android_create(addr cb,addr owner)==1 and owner==0

  test "retained LAV7/8 editor accepts the observed change on the normal FFI turn":
    editing=true
    defer:editing=false
    for v in [7,8]:
      changes=0
      let prefix=if v==8:"weight-" else:""
      var cb=AndroidCallbacks(abiVersion:uint32(v),structSize:uint32(sizeof(AndroidCallbacks)),command:command)
      var owner,m:uint64
      require leaf_android_create(addr cb,addr owner)==0
      defer:check leaf_android_close(owner)==0
      require leaf_android_attach(owner,160,120,1,addr m)==0
      let before=stageBytes;save(prefix & "ack-create",before)
      require leaf_android_phase(owner,m,AndroidResume)==0
      let value="seed🧪"
      require leaf_android_input(owner,m,before.word(4),before.word(12),measureBytes.word(40),1,
        before.word(20),1,uint32(ord(change)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,6,6)==0
      check changes==0
      require leaf_android_phase(owner,m,AndroidTurn)==0
      check changes==1 and stageBytes.word(20)==before.word(20)+1
      save(prefix & "ack-update",stageBytes)
      require leaf_android_phase(owner,m,AndroidDetach)==0
      var next:uint64
      require leaf_android_attach(owner,160,120,1,addr next)==0
      require leaf_android_phase(owner,next,AndroidResume)==0
      let fresh=stageBytes
      check leaf_android_input(owner,m,before.word(4),before.word(12),measureBytes.word(40),1,
        fresh.word(20),1,uint32(ord(change)),cast[ptr uint8](unsafeAddr value[0]),csize_t(value.len),0,6,6)==AndroidRejected
      require leaf_android_phase(owner,next,AndroidTurn)==0
      check changes==1

  test "v6 measurement bytes unchanged; only v7 carrier kinds can encode a bounded size":
    for v in 1..6:
      let n=if v==1:text("Legacy") else:input("Legacy",multiline=v==6)
      let entity=MountedEntity(handle:NodeHandle(1),kind:n.kind,props:normalizeProps(n))
      save("legacy-" & $v,encodeAndroidMeasure(entity,v>=3,v>=4,v>=5,v>=6))
    var e=MountedEntity(kind:NodeKind.input,handle:NodeHandle(2))
    e.props.control.multiline=some(true)
    e.props.control.value=some("中😀0123456789中😀0123456789\n二\r\n三")
    let old=encodeAndroidMeasure(e,withMultiline=true)
    check $secureHash(old)=="265368E33DB57DF02C8FC0966F682FD7396C1097"
    save("v6",old)
    e.props.decoration.fontSize=some(23.5)
    expect UiError:discard encodeAndroidMeasure(e,withMultiline=true)
    let bytes=encodeAndroidMeasure(e,withFontSize=true)
    check bytes[0..3]=="LAV7"
    check bytes[4..^17]==old[4..^9] and bytes[^8..^1]==old[^8..^1]
    check bytes[^16..^9]=="\0\0\0\0\0\x80\x37\x40" # f64 23.5 LE
    for size in [0.0,0.5,257.0,Inf,NaN]:
      e.props.decoration.fontSize=some(size)
      expect UiError:discard encodeAndroidMeasure(e,withFontSize=true)
    e.kind=NodeKind.tag;e.props.control.multiline=none(bool);e.props.decoration.fontSize=some(10.0)
    expect UiError:discard encodeAndroidMeasure(e,withFontSize=true)

  test "size is negotiated per field; unsupported sizes and weight cannot reach native preparation":
    for v in [6,7]:
      let c=Capture();let a=c.adapter(v)
      let cap=a.protocol.capabilities
      let n=input("v",multiline=true,styles=style({"font_size":"23.5","weight":"semibold"}))
      let d=effectiveProps(cap,normalizeProps(n),some(NodeKind.input)).decoration
      check d.fontSize.isSome==(v==7) and d.weight.isNone
      check checkCapabilities(mount(n),cap).len==(if v==7:1 else:2)
      for n in [n,core.ui(NodeKind.button,text="icon",styles=style({"font_size":"12"}),attributes=style({"button_leading":"true"})),text("bad",styles=style({"font_size":"256.5"})),checkbox("C",true,styles=style({"font_size":"12"})),
          core.ui(NodeKind.text,text="r",styles=style({"font_size":"12"}),attributes=style({"reading_role":"paragraph"}))]:
        let rt=newRuntime(fixtureApplication(proc():Node=n))
        expect UiError:discard attachBackend(rt,a.protocol,host(),strict)
      let standard=core.ui(NodeKind.input,styles=style({"font_size":"12"}),attributes=style({"ui_role":"textarea","multiline":"true"}))
      for mode in [compatible,strict]:
        expect UiError:discard checkCapabilities(mount(standard),cap,mode)
      check c.measures==0 and c.stages==0
      for size in ["1","256"]:
        let issues=checkCapabilities(mount(text("x",styles=style({"font_size":size}))),cap)
        check issues.len==(if v==7:0 else:1)

  test "a font update cannot change the class of its actual target before stage":
    let c=Capture();let b=c.adapter(8).protocol
    defer:b.dispose()
    let h=NodeHandle(1)
    let init=UpdateBatch(revision:1,ops: @[UpdateOp(kind:opCreate,handle:h,nodeKind:checkbox,
      nodeId:"check",props:normalizeProps(checkbox("Keep",false)))])
    b.rebind(1,1);b.prepare(init);b.apply(init);b.accepted(default(Table[NodeHandle,MountedEntity]),1)
    let before=(c.measures,c.stages)
    let forged=UpdateBatch(revision:2,ops: @[UpdateOp(kind:opUpdate,handle:h,nodeKind:NodeKind.text,
      nodeId:"check",props:normalizeProps(text("not a label",styles=style({"font_size":"23.5"}))))])
    expect UiError:b.prepare(forged)
    var weighted=forged
    weighted.ops[0].props=normalizeProps(text("not a label",styles=style({"weight":"bold"})))
    expect UiError:b.prepare(weighted)
    check (c.measures,c.stages)==before

  test "retained style-only update, removal and failed apply replay the accepted size and value":
    let c=Capture();let a=c.adapter(7)
    var size=""
    var hint=""
    let rt=newRuntime(fixtureApplication(proc():Node =
      var d:Styles
      if size.len!=0:d["font_size"]=size
      column(@[text("Label",key="label",styles=d),button("Press",key="btn",variant="default",styles=d),
        input("line",key="single",styles=d,placeholder=hint),input("body😀\nline",key="multi",multiline=true,styles=d,placeholder=hint)])))
    let sess=attachBackend(rt,a.protocol,host(),strict)
    defer:dispose(sess)
    save("theme",encodeAndroidFrame(c.stage))
    let h=sess.handleFor(rt.find("multi").id)
    size="23.5";require rt.refresh()
    check c.stage.ops.len==4
    for op in c.stage.ops:check op.kind==opUpdate and op.props.decoration.fontSize==some(23.5)
    save("styled",encodeAndroidFrame(c.stage))
    hint="new hint";require rt.refresh()
    save("repeat",encodeAndroidFrame(c.stage))
    let rev=rt.acceptedRevision
    c.reject=true;size="48"
    expect UiError:discard rt.refresh()
    check rev==rt.acceptedRevision and not sess.faulted and c.replay.revision==rev
    for op in c.replay.ops:
      if op.nodeKind in {NodeKind.text,button,input}:check op.props.decoration.fontSize==some(23.5)
    save("failed",encodeAndroidFrame(c.stage));save("replay",encodeAndroidFrame(c.replay))
    c.reject=false;require rt.refresh()
    save("large",encodeAndroidFrame(c.stage))
    size="";require rt.refresh()
    check sess.handleFor(rt.find("multi").id)==h and a.protocol.bindingValid(h,1)
    for op in c.stage.ops:check op.props.decoration.fontSize.isNone
    save("removed",encodeAndroidFrame(c.stage))

  test "same variable row key/source/width/scale/epoch replaces its measured height":
    let c=Capture();let back=c.adapter(7).protocol
    defer:back.dispose()
    back.rebind(1,1)
    let l=NodeHandle(1);let r=NodeHandle(2)
    let meta=HostListProps(sourceGeneration:9,itemCount:1,heightMode:HostHeightMode.variable,estimate:17)
    let list=UpdateOp(kind:opCreate,nodeKind:virtualList,nodeId:"list",handle:l,list:some(meta))
    var row=UpdateOp(kind:opCreate,nodeKind:NodeKind.text,nodeId:"row",handle:r,parent:l,
      row:some(NativeRowBinding(listHandle:l,sourceGeneration:9,itemKey:"same",itemIndex:0)),
      props:normalizeProps(text("Row")))
    for step,size in [12.0,40.0]:
      row.props.decoration.fontSize=some(size)
      if step>0:row.kind=opUpdate
      let batch=UpdateBatch(revision:uint64(step+1),ops:(if step==0: @[list,row] else: @[row]))
      back.prepare(batch);back.apply(batch);back.accepted(default(Table[NodeHandle,MountedEntity]),batch.revision)
      let samples=getEnv("LEAF_FONT_ROW_HEIGHTS")
      let height=if samples.len==0:size else:parseFloat(samples.split(',')[step])
      check c.stage.listProjections[0].geometry.prefix(1)==height
      save((if samples.len==0:"list-" else:"list-native-") & $step,encodeAndroidFrame(c.stage))

  test "LAV8 strict attachment accepts public weight and size on a plain input":
    let c=Capture();let a=c.adapter(8)
    let rt=newRuntime(fixtureApplication(proc():Node =
      input("draft",multiline=true,styles=style({"weight":"semibold","font_size":"23.5"}))))
    let sess=attachBackend(rt,a.protocol,host(),strict)
    defer:dispose(sess)
    check c.stage.ops[0].props.decoration.weight==some(weightSemibold)
    let mixed=normalizeProps(text("Keep bold",styles=style({"font_size":"257","weight":"bold"})))
    let filtered=effectiveProps(a.protocol.capabilities,mixed,some(NodeKind.text))
    check filtered.decoration.weight==some(weightBold) and filtered.decoration.fontSize.isNone

  test "wire distinguishes absent and normal; fields outside a stock target are rejected":
    let n=input("Legacy",multiline=true,styles=style({"font_size":"23.5"}))
    var e=MountedEntity(handle:NodeHandle(1),kind:n.kind,props:normalizeProps(n))
    let seven=encodeAndroidMeasure(e,withFontSize=true)
    for (name,w) in [("",0),("normal",400),("medium",500),("semibold",600),("bold",700)]:
      if name.len>0:e.props.decoration.weight=normalizeProps(text("",styles=style({"weight":name}))).decoration.weight
      let bytes=encodeNegotiatedAndroidMeasure(e,withFontWeight=true)
      check bytes[0..3]=="LAV8" and bytes[4..^13]==seven[4..^9] and bytes[^8..^1]==seven[^8..^1]
      check (bytes.word(bytes.len-12) and 0xffffffff'u64)==uint64(w)
      if w!=0:
        expect UiError:discard encodeAndroidMeasure(e,withFontSize=true)
    for tag in [opMove,opRemove]:
      let op=UpdateOp(kind:tag,nodeKind:NodeKind.text,handle:NodeHandle(1))
      let old=encodeAndroidFrame(AndroidFrame(withFontSize:true,ops: @[op]))
      let current=encodeAndroidFrame(AndroidFrame(withFontWeight:true,ops: @[op]))
      check old[4..^1]==current[4..^1]
    e.kind=NodeKind.checkbox;e.props.control.multiline=none(bool);e.props.decoration.fontSize=none(float64)
    expect UiError:discard encodeNegotiatedAndroidMeasure(e,withFontWeight=true)
    let c=Capture();let a=c.adapter(8)
    for n in [checkbox("C",true,styles=style({"weight":"bold"})),
        core.ui(NodeKind.button,text="icon",styles=style({"weight":"bold"}),attributes=style({"button_leading":"true"})),
        core.ui(NodeKind.text,text="read",styles=style({"weight":"bold"}),attributes=style({"reading_role":"paragraph"}))]:
      let rt=newRuntime(fixtureApplication(proc():Node=n))
      expect UiError:discard attachBackend(rt,a.protocol,host(),strict)
    check c.measures==0 and c.stages==0

  test "accepted style changes retain handles and replay both fields before retry":
    let c=Capture();let a=c.adapter(8)
    var attrs:Styles
    let rt=newRuntime(fixtureApplication(proc():Node =
      column(@[text("Label",key="label",styles=attrs),button("Press",key="btn",variant="default",styles=attrs),
        input("line",key="single",styles=attrs),input("body😀\nline",key="multi",multiline=true,styles=attrs)])))
    let sess=attachBackend(rt,a.protocol,host(),strict)
    defer:dispose(sess)
    let h=sess.handleFor(rt.find("multi").id)
    save("weight-theme",encodeAndroidFrame(c.stage))
    for (label,w,size) in [("normal","normal",""),("medium","medium",""),
        ("together","semibold","23.5"),("size-only","","23.5"),("weight-only","bold",""),("removed","","")]:
      attrs=default(Styles)
      if w.len!=0:attrs["weight"]=w
      if size.len!=0:attrs["font_size"]=size
      if label=="size-only":
        let rev=rt.acceptedRevision
        c.reject=true
        expect UiError:discard rt.refresh()
        check rt.acceptedRevision==rev and not sess.faulted
        save("weight-replay",encodeAndroidFrame(c.replay))
        c.reject=false
      require rt.refresh()
      check sess.handleFor(rt.find("multi").id)==h and c.stage.ops.len==4
      for op in c.stage.ops:check op.kind==opUpdate
      save("weight-" & label,encodeAndroidFrame(c.stage))
