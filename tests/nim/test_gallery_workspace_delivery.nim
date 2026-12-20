import std/[options,unittest]
import leaf
import leaf/components
import leaf/[backend,backend_session,styles,native_edit,graphics,canvas_input]
import leaf/backends/[headless,win32/capabilities]
import leaf/ui as ui
import leaf/ui/gallery_workspace


proc tabs(key:string,a,b:Node,layout:WorkspaceLayout,request:WorkspaceRequest):Node =
  dock("工作区",[
    WorkspacePanel(id:"left",label:"左",content:a),
    WorkspacePanel(id:"right",label:"右",content:b)],layout,request,key=key,height=240)

proc group(active:string):WorkspaceLayout =
  WorkspaceLayout(dock: @[DockNode(tabs: @["left","right"],active:active)])

type WorkspaceBuild=proc(layout:WorkspaceLayout,update:WorkspaceRequest):Node {.closure.}
let Controlled=defineComponent[WorkspaceBuild,State[string]]("WorkspaceDelivery",
  proc(ctx:MountContext,build:WorkspaceBuild):State[string]=ctx.state("left"),
  proc(ctx:ComponentContext,build:WorkspaceBuild,model:State[string]):UiDescription =
    host(build(group(ctx.value(model)),proc(p:WorkspaceChange)=
      discard model.update(proc(old:string):string =
        if group(old)==p.base:p.layout.dock[0].active else:old))))

proc controlled(build:WorkspaceBuild):Application =
  componentApplication(component(Controlled,build),"Workspace delivery")

suite "P8c accepted workspace input delivery":
  test "after queued tab acceptance, old hidden actions do not deliver; refusal keeps them eligible":
    for reject in [false,true]:
      var oldClicks,outsideClicks:int
      let old:Callback=proc(_:Event)=inc oldClicks
      let outside:Callback=proc(_:Event)=inc outsideClicks
      let build:WorkspaceBuild=proc(layout:WorkspaceLayout,update:WorkspaceRequest):Node =
        core.ui(NodeKind.column,key="frame",children= @[
          tabs("work",ui.button("业务",old,key="old"),
            ui.fieldDescription("另一面板"),layout,proc(p:WorkspaceChange)=
              if not reject:update(p)),
          ui.button("工作区外",outside,key="outside")])
      let rt=newRuntime(controlled(build))
      let recording=newRecordingBackend(win32Capabilities(galleryLight))
      let session=attachBackend(rt,recording.backend,HostContext(sessionId:1,mountGeneration:1,
        contentWidth:700,contentHeight:600,scale:1))
      defer:session.dispose();rt.closeRuntime()
      var sequence:uint64
      proc queue(key:string):bool =
        inc sequence
        session.enqueue(EventEnvelope(session:1,mountGeneration:1,
          handle:session.handleFor(rt.find(key).id),source:sourceUser,bindingGeneration:1,
          sequence:sequence,observedRevision:rt.acceptedRevision,event:Event(kind:click)))
      require queue("tab-right") and queue("old") and queue("outside")
      session.drainEvents()
      check oldClicks==ord(reject) and outsideClicks==1
      if not reject:
        check not queue("old")
        discard rt.dispatch("tab-left",Event(kind:click))
        check queue("old")
        session.drainEvents()
        check oldClicks==1

  test "nested panel events from before a hide never become current after A→B→A":
    var delivered:int
    let hit:Callback=proc(_:Event)=inc delivered
    let build:WorkspaceBuild=proc(layout:WorkspaceLayout,update:WorkspaceRequest):Node =
      tabs("outer",tabs("inner",ui.button("里层",hit,key="nested"),
        ui.fieldDescription("里层二"),group("left"),nil),ui.fieldDescription("外层二"),layout,
        update)
    let rt=newRuntime(controlled(build))
    let recording=newRecordingBackend(win32Capabilities(galleryLight))
    let session=attachBackend(rt,recording.backend,HostContext(sessionId:1,mountGeneration:1,
      contentWidth:700,contentHeight:600,scale:1))
    defer:session.dispose();rt.closeRuntime()
    let child=session.handleFor(rt.find("nested").id)
    proc choose(id:string) =
      discard rt.dispatch("outer",Event(kind:change,workspaceAction:some(
        WorkspaceAction(op:WorkspaceOp.activate,panel:id))))
    proc queue(seq:uint64):bool =
      session.enqueue(EventEnvelope(session:1,mountGeneration:1,handle:child,bindingGeneration:1,
        sequence:seq,observedRevision:rt.acceptedRevision,source:sourceUser,event:Event(kind:click)))
    require queue(1)
    choose("right")
    check not queue(2)
    choose("left")
    session.drainEvents()
    check delivered==0
    check session.handleFor(rt.find("nested").id)==child
    require queue(3)
    session.drainEvents()
    check delivered==1


  test "withheld edit and Canvas inputs use native settlement, not caller callbacks":
    var delivered,projected:int
    let handler:Callback=proc(_:Event)=inc delivered
    let paint=newCanvasBuilder(viewBox=some(vec2(40,40))).finishFrame()
    let build:WorkspaceBuild=proc(layout:WorkspaceLayout,update:WorkspaceRequest):Node =
      tabs("board",core.ui(NodeKind.column,children= @[
        ui.input("accepted",key="edit",onChange=handler),
        core.ui(NodeKind.canvasHost,key="canvas",canvas=some(paint),onCanvasInput=handler)]),
        ui.fieldDescription("二"),layout,update)
    let rt=newRuntime(controlled(build))
    let recording=newRecordingBackend(win32Capabilities(galleryLight))
    recording.backend.bindingValid=proc(_:NodeHandle,gen:uint64):bool=gen==13
    var state=newEditorState(ControlValue(text:"accepted"))
    var settled:seq[EventSettlement]
    recording.backend.settle=proc(receipt:EventSettlement)=
      settled.add(receipt)
      if receipt.workspaceRejected and receipt.sequence==2:
        let effects=state.rejectHiddenEdit(ControlValue(text:"unaccepted"),receipt.sequence)
        for effect in effects:state.native=effect.value
    recording.backend.projectCanvasInput=proc(_:NodeHandle,source:CanvasPointerEvent):Option[CanvasDelivery] =
      inc projected
    let session=attachBackend(rt,recording.backend,HostContext(sessionId:1,mountGeneration:1,
      contentWidth:700,contentHeight:600,scale:1))
    defer:session.dispose();rt.closeRuntime()
    proc queue(seq:uint64,key:string,e:Event):bool =
      session.enqueue(EventEnvelope(session:1,mountGeneration:1,sequence:seq,source:sourceUser,
        observedRevision:rt.acceptedRevision,bindingGeneration:13,handle:session.handleFor(rt.find(key).id),event:e))
    state.observeEditor(ControlValue(text:"unaccepted"),compositionUpdate,Selection16(caret:9),2)
    require queue(1,"tab-right",Event(kind:click))
    require queue(2,"edit",Event(kind:change,value:"unaccepted",composition:compositionUpdate))
    let identity=identityMatrix()
    let binding=CanvasBindingId(session:1,mount:1,binding:1,generation:1)
    let target=PointerTarget(id:binding,frameId:1,canvasFromScreen:identity,
      parentFromCanvas:identity,localFromCanvas:identity).withSourceRouteInternal(
        [CanvasSourceRoute(id:binding,mask:1'u32 shl ord(PointerEventKind.pointerDown))])
    let fact=rawCanvasEventInternal(target,PointerEventKind.pointerDown,PointerSample(pointerId:1))
    require queue(3,"canvas",Event(kind:EventKind.canvasInput,canvas:nativeCanvasDeliveryInternal(fact)))
    session.drainEvents()
    check delivered==0 and projected==0
    check settled.len==3 and not settled[0].workspaceRejected
    check settled[1].sequence==2 and settled[1].bindingGeneration==13 and settled[1].workspaceRejected
    check settled[2].workspaceRejected and settled[2].bindingGeneration==13
    check state.lastSettled==2 and state.phase==compositionNone and state.native.text=="accepted"
    state.observeEditor(ControlValue(text:"newer"),compositionStart,Selection16(),6)
    check state.rejectHiddenEdit(ControlValue(text:"stale"),4).len==0
    check state.native.text=="newer" and state.phase==compositionStart
