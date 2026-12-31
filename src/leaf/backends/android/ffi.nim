## Guarded C ABI for a retained mobile owner. Numeric IDs are registry keys,
## never Nim pointers. All entry points require the initialization UI thread.
## Startup/close failures keep their cleanup owner addressable by the same ID.
import std/[tables, math, options, monotimes]
import ../../[core, backend, backend_session, mobile_host, native_layout, native_edit, native_ffi, navigation_protocol, app_resources]
import ../../[gallery_action_protocol, overlay_protocol, gallery_data_protocol, gallery_carousel_protocol]
import ./[backend, wire, list_protection]

type
  AndroidCommand* = proc(context:pointer, tag:uint32, data:ptr uint8, length:csize_t,
    width,height:cdouble, measured:ptr cdouble): int32 {.cdecl, raises:[].}
  AndroidCallbacks* {.bycopy.} = object
    abiVersion*, structSize*: uint32
    context*: pointer
    command*: AndroidCommand
  AndroidBackFact* {.bycopy.} = object
    session*, mount*, handle*, binding*, sequence*, revision*, request*: uint64
    router*, history*, current*, previous*: uint64
    depth*, phase*: uint32
  AndroidAssetRead* = proc(context:pointer, path:ptr uint8, length:csize_t,
    output:ptr uint8, capacity:csize_t, actual:ptr csize_t):int32 {.cdecl, raises:[].}
  AndroidResources* {.bycopy.} = object
    abiVersion*, structSize*:uint32
    context*:pointer
    readAsset*:AndroidAssetRead
    dataDirectory*:ptr uint8
    dataLength*:csize_t
    cacheDirectory*:ptr uint8
    cacheLength*:csize_t
  ResourceApplicationFactory* = proc(resources:HostResources):Application {.closure.}
  Owner = ref object
    resources: HostResources
    host: MobileHost
    cleanup: Runtime
    platform: AndroidPlatform
    orphan: Backend
    adapter: AndroidAdapter
    resumed: bool
    turning: bool

const
  AndroidRejected* = 5'i32
  AndroidFailure* = 6'i32
  AndroidResizeRestored* = 7'i32
  AndroidResume* = 1'u32
  AndroidPause* = 2'u32
  AndroidTurn* = 3'u32
  AndroidDetach* = 4'u32

# Private, synchronous factory context, not a public Leaf capability API.
var factoryP2 {.threadvar.}:bool
var factoryActions {.threadvar.}:bool
var factoryDisclosure {.threadvar.}:bool
var factoryP5Navigation {.threadvar.}:bool
var factoryP5Layouts {.threadvar.}:bool
var factoryP6Data {.threadvar.}:bool
var factoryP7 {.threadvar.}:bool
var factoryP8Documents {.threadvar.}:bool
var factoryP8Visuals {.threadvar.}:bool
proc androidFactoryHasP2*():bool=factoryP2
proc androidFactoryHasActions*():bool=factoryActions
proc androidFactoryHasDisclosure*():bool=factoryDisclosure
proc androidFactoryHasP5Navigation*():bool=factoryP5Navigation
proc androidFactoryHasP5Layouts*():bool=factoryP5Layouts
proc androidFactoryHasP6Data*():bool=factoryP6Data
proc androidFactoryHasP7*():bool=factoryP7
proc androidFactoryHasP8Documents*():bool=factoryP8Documents
var factorySelect {.threadvar.}:bool
proc androidFactoryHasSelect*():bool=factorySelect
var factoryCalendar {.threadvar.}:bool
proc androidFactoryHasCalendar*():bool=factoryCalendar
var factoryRangeColor {.threadvar.}:bool
proc androidFactoryHasRangeColor*():bool=factoryRangeColor
var factoryNamedInputs {.threadvar.}:bool
proc androidFactoryHasNamedInputs*():bool=factoryNamedInputs
var factoryP8Workspace:bool
proc androidFactoryHasP8Workspace*():bool=factoryP8Workspace
proc androidFactoryHasP8Visuals*():bool=factoryP8Visuals

var factory: ApplicationFactory
var resourceFactory: ResourceApplicationFactory
var uiThread: int
var nextId: uint64
var owners: Table[uint64,Owner]
proc registerAndroidApplication*(value: ApplicationFactory) =
  if value == nil or factory != nil or resourceFactory != nil: fail("Android factory must be registered exactly once")
  factory = value
  uiThread = getThreadId()
proc registerAndroidApplication*(value: ResourceApplicationFactory) =
  if value == nil or factory != nil or resourceFactory != nil: fail("Android factory must be registered exactly once")
  resourceFactory = value
  uiThread = getThreadId()
proc onOwner(): bool {.raises:[].} =
  (factory != nil or resourceFactory != nil) and getThreadId() == uiThread

when defined(android):
  {.passL: "-landroid".} # Native AssetManager operations used by the JNI Host.


proc platform(callbacks: AndroidCallbacks): AndroidPlatform =
  result.withControls=callbacks.abiVersion>=3
  result.withLists=callbacks.abiVersion>=4
  result.withP2=callbacks.abiVersion>=11
  result.withGallery=callbacks.abiVersion>=9
  result.withActions=callbacks.abiVersion>=15
  result.withDisclosure=callbacks.abiVersion>=15
  result.withP5Navigation=callbacks.abiVersion>=15
  result.withP5Layouts=callbacks.abiVersion>=15
  result.withP6Data=callbacks.abiVersion>=15
  result.withP7=callbacks.abiVersion>=15
  result.withP8Documents=callbacks.abiVersion>=15
  result.withP8Visuals=callbacks.abiVersion>=15
  result.withP8Workspace=callbacks.abiVersion in [15'u32,16'u32,17'u32,18'u32]
  result.withNamedInputs=callbacks.abiVersion in [15'u32,16'u32,17'u32,18'u32]
  result.withRangeColor=callbacks.abiVersion in [15'u32,16'u32,17'u32,18'u32]
  result.withCalendar=callbacks.abiVersion in [15'u32,16'u32,17'u32,18'u32]
  result.withSelect=callbacks.abiVersion in [15'u32,16'u32,17'u32,18'u32]
  result.withFontWeight=callbacks.abiVersion in [8'u32,10'u32,12'u32,16'u32,18'u32]
  result.withVisualIncrement=callbacks.abiVersion in [17'u32,18'u32]
  result.withFontSize=callbacks.abiVersion>=7
  result.withMultiline=callbacks.abiVersion>=6
  result.withNavigation=callbacks.abiVersion>=5
  proc command(tag: uint32, payload = "", width=0.0,height=0.0,
               measured:ptr cdouble=nil) =
    let data = if payload.len == 0: nil else: cast[ptr uint8](unsafeAddr payload[0])
    if callbacks.command(callbacks.context,tag,data,csize_t(payload.len),width,height,measured) != 0:
      fail("Android native command failed: " & $tag)
  result.measure = proc(entity: MountedEntity, available: DipSize): DipSize =
    var size: array[2,cdouble]
    command(1, encodeAndroidFrame(AndroidFrame(withControls:callbacks.abiVersion>=3,withLists:callbacks.abiVersion>=4,
      withNavigation:callbacks.abiVersion>=5,withMultiline:callbacks.abiVersion>=6,withFontSize:callbacks.abiVersion>=7,
      withFontWeight:callbacks.abiVersion in [8'u32,10'u32,12'u32,16'u32,18'u32],withGallery:callbacks.abiVersion>=9,withP2:callbacks.abiVersion>=11,withActions:callbacks.abiVersion>=15,
      ops: @[UpdateOp(kind:opCreate,handle:entity.handle,parent:entity.parent,index:entity.index,nodeId:entity.nodeId,
        nodeKind:entity.kind,props:entity.props,list:entity.list,row:entity.row,navigation:entity.navigation,canvas:entity.canvas)])), available.width, available.height, addr size[0])
    for value in size:
      if classify(value) in {fcNan,fcInf,fcNegInf} or value < 0:
        fail("Android measurement is not finite and nonnegative")
    DipSize(width:size[0],height:size[1])
  if callbacks.abiVersion>=15:
    # The frame's session field carries the owner-confirmed per-open generation;
    # Kotlin captures it for exactly this popup and returns it with the action.
    result.menu = proc(handle:NodeHandle,generation:uint64) =
      command(13,encodeAndroidFrame(AndroidFrame(session:generation,
        ops: @[UpdateOp(kind:opUpdate,handle:handle)])))
  result.stage = proc(frame:AndroidFrame) = command(2,encodeAndroidFrame(frame))
  result.apply = proc() = command(3)
  result.discardStage = proc() = command(4)
  result.restore = proc(frame:AndroidFrame) = command(5,encodeAndroidFrame(frame))
  if callbacks.abiVersion>=4:
    result.restoreGeometry = proc(frame:AndroidFrame) = command(12,encodeAndroidFrame(frame))
  result.rebind = proc(session,mount:uint64) =
    command(6,encodeAndroidFrame(AndroidFrame(session:session,mount:mount)))
  result.dispose = proc() = command(7)
  if callbacks.abiVersion>=2:
    result.editEffects = proc(write:AndroidEditorWrite) =
      command(8,encodeAndroidFrame(AndroidFrame(editorWrites: @[write],withGallery:callbacks.abiVersion>=9,withControls:callbacks.abiVersion>=3)))
    result.editorsActive = proc(active:bool) = command(if active: 9'u32 else: 10'u32)
    result.editorSelection = proc(handle:NodeHandle):Selection16 =
      var values:array[2,cdouble]
      command(11,encodeAndroidFrame(AndroidFrame(ops: @[UpdateOp(kind:opUpdate,handle:handle)])),
        measured=addr values[0])
      for value in values:
        if classify(value) in {fcNan,fcInf,fcNegInf} or value<0 or value>float64(high(int32)) or floor(value)!=value:
          fail("Android selection is not a nonnegative UTF16 position")
      Selection16(anchor:int(values[0]),caret:int(values[1]))

proc createOwner(callbacks:ptr AndroidCallbacks, output:ptr uint64,
    resources:HostResources=nil):int32 {.raises:[].} =
  if not onOwner() or callbacks == nil or output == nil or output[] != 0 or
      callbacks.abiVersion notin [1'u32,2'u32,3'u32,4'u32,5'u32,6'u32,7'u32,8'u32,9'u32,10'u32,11'u32,12'u32,15'u32,16'u32,17'u32,18'u32] or callbacks.structSize != uint32(sizeof(AndroidCallbacks)) or
      callbacks.command == nil: return 1
  if resourceFactory != nil and resources == nil: return AndroidRejected
  if nextId == high(uint64): return AndroidFailure
  inc nextId
  let id = nextId
  try:
    let slot = Owner(platform:platform(callbacks[]), resources:resources)
    owners[id] = slot
    try:
      var build = factory
      if resourceFactory != nil:
        build = proc():Application = resourceFactory(resources)
      slot.host = newMobileHost(proc():Application =
        let previous=factoryP2
        let previousActions=factoryActions
        let previousDisclosure=factoryDisclosure
        let previousP5Navigation=factoryP5Navigation
        let previousP5Layouts=factoryP5Layouts
        let previousP6Data=factoryP6Data
        let previousP7=factoryP7
        let previousP8Documents=factoryP8Documents
        let previousP8Visuals=factoryP8Visuals
        let previousWorkspace=factoryP8Workspace
        let previousNamed=factoryNamedInputs
        let previousRange=factoryRangeColor
        let previousCalendar=factoryCalendar
        let previousSelect=factorySelect
        factoryP2=slot.platform.withP2
        factoryActions=slot.platform.withActions
        factoryDisclosure=slot.platform.withDisclosure
        factoryP5Navigation=slot.platform.withP5Navigation
        factoryP5Layouts=slot.platform.withP5Layouts
        factoryP6Data=slot.platform.withP6Data
        factoryP7=slot.platform.withP7
        factoryP8Documents=slot.platform.withP8Documents
        factoryP8Visuals=slot.platform.withP8Visuals
        factoryP8Workspace=slot.platform.withP8Workspace
        factoryNamedInputs=slot.platform.withNamedInputs
        factoryRangeColor=slot.platform.withRangeColor
        factoryCalendar=slot.platform.withCalendar
        factorySelect=slot.platform.withSelect
        defer:
          factoryP2=previous
          factoryActions=previousActions
          factoryDisclosure=previousDisclosure
          factoryP5Navigation=previousP5Navigation
          factoryP5Layouts=previousP5Layouts
          factoryP6Data=previousP6Data
          factoryP7=previousP7
          factoryP8Documents=previousP8Documents
          factoryP8Visuals=previousP8Visuals
          factoryP8Workspace=previousWorkspace
          factoryNamedInputs=previousNamed
          factoryRangeColor=previousRange
          factoryCalendar=previousCalendar
          factorySelect=previousSelect
        result=build()
        slot.platform.theme=result.nativeTheme)
      output[] = id
      return 0
    except RuntimeCleanupError as error:
      slot.cleanup = error.cleanupRuntime
      if slot.cleanup != nil: output[] = id
      else: owners.del(id)
      return AndroidFailure
    except Exception:
      owners.del(id)
      return AndroidFailure
  except Exception: return AndroidFailure

proc leaf_android_create*(callbacks:ptr AndroidCallbacks, output:ptr uint64):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  createOwner(callbacks,output)

proc resourcePath(data:ptr uint8,length:csize_t):string =
  if length == 0 or length > csize_t(MaxResourcePathBytes): fail("invalid resource root length")
  var owned:NativeBytes
  if leaf_native_utf8_copy(data,length,addr owned) != NativeOk: fail("invalid resource root UTF8")
  defer:leaf_native_bytes_release(addr owned)
  result=newString(int(length))
  copyMem(addr result[0],owned.data,int(length))
  if '\0' in result: fail("resource root contains NUL")

proc leaf_android_create_with_resources*(callbacks:ptr AndroidCallbacks,
    input:ptr AndroidResources, output:ptr uint64):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or input == nil or input.abiVersion != 1 or
      input.structSize != uint32(sizeof(AndroidResources)) or input.readAsset == nil or
      output == nil or output[] != 0: return 1
  var resources:HostResources
  try:
    let dataRoot=resourcePath(input.dataDirectory,input.dataLength)
    let cacheRoot=resourcePath(input.cacheDirectory,input.cacheLength)
    let read=input.readAsset
    let context=input.context # Copy callback/context only; no borrowed path slots.
    resources=newHostResources(proc(relative:string,maxBytes:int):string =
      let path=cast[ptr uint8](unsafeAddr relative[0])
      var length:csize_t
      if read(context,path,csize_t(relative.len),nil,0,addr length) != 0:
        fail("Android asset length query failed")
      if length > csize_t(maxBytes): fail("Android asset exceeds byte budget")
      result=newString(int(length))
      let output=if length==0:nil else:cast[ptr uint8](addr result[0])
      var actual:csize_t
      if read(context,path,csize_t(relative.len),output,length,addr actual) != 0 or actual != length:
        fail("Android asset read failed or length changed"), dataRoot,cacheRoot)
  except Exception: return 1
  result=createOwner(callbacks,output,resources)
  if output[] == 0:
    try: resources.close()
    except Exception: discard

proc leaf_android_attach*(id:uint64,width,height,scale:cdouble,output:ptr uint64):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or output == nil or output[] != 0: return 1
  let slot = owners.getOrDefault(id)
  try:
    if slot.host == nil or slot.orphan != nil or slot.host.state != mobileDetached: return AndroidRejected
    # Even invalid geometry has a native context whose ownership was transferred
    # by the caller. Keep a backend owner until its dispose has succeeded.
    slot.orphan = Backend(dispose:slot.platform.dispose)
    slot.adapter = newAndroidAdapter(slot.platform,DipSize(width:width,height:height),scale)
    let native = slot.adapter.protocol
    slot.orphan = native
    try:
      output[] = slot.host.attach(native,width,height,scale).generation
      slot.orphan = nil # BackendSession is now its authoritative cleanup owner.
      return 0
    finally:
      let mount = slot.host.currentMount
      if slot.host.backendSession(mount) != nil:
        output[] = mount.generation
        slot.orphan = nil
  except Exception:
    if slot.orphan != nil:
      try:
        slot.orphan.dispose()
        slot.orphan = nil
      except Exception: discard # Kept for explicit close; never forgotten.
    return AndroidFailure

proc leaf_android_resize_result*(id,mount:uint64,width,height:cdouble):int32 {.exportc,dynlib,cdecl,raises:[].} =
  # Called from a coalesced, ordinary main-Looper boundary, not during layout.
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  try:
    if slot.turning or slot.adapter==nil or slot.host==nil or slot.host.state!=mobileAttached or
        not slot.resumed:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:mount)
    let session=slot.host.backendSession(token)
    if session==nil or session.disposed or session.closing or session.faulted or session.frozen or
        session.runtime.eventsFrozen or not session.ownsBackend(slot.adapter.protocol):return AndroidRejected
    slot.turning=true
    defer:slot.turning=false
    try:
      if slot.adapter.resizeViewport(DipSize(width:width,height:height)):0 else:AndroidRejected
    except AndroidListGeometryError as error:
      if not error.recoveryFailed:return AndroidResizeRestored
      session.faultBackendEffects(slot.adapter.protocol,"Android viewport rollback failed")
      AndroidFailure
    except Defect:
      session.faultBackendEffects(slot.adapter.protocol,"Android viewport contract failed")
      AndroidFailure
    except CatchableError:AndroidFailure
  except Exception:AndroidFailure

proc leaf_android_resize*(id,mount:uint64,width,height:cdouble):int32 {.exportc,dynlib,cdecl,raises:[].} =
  let status=leaf_android_resize_result(id,mount,width,height)
  if status==AndroidResizeRestored:AndroidFailure else:status

proc leaf_android_phase*(id,mount:uint64,phase:uint32):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id): return AndroidRejected
  let slot = owners.getOrDefault(id)
  if slot.host == nil or slot.turning: return AndroidRejected
  slot.turning=true
  defer:slot.turning=false
  try:
    let token = MobileMount(hostIdentity:slot.host.identity,generation:mount)
    var accepted:bool
    proc editorEffects(body:proc() {.closure.}) =
      try: body()
      except CatchableError as error:
        let session=slot.host.backendSession(token)
        if session!=nil and slot.adapter!=nil:
          session.faultBackendEffects(slot.adapter.protocol,"Android editor effects failed: " & error.msg)
        raise
    case phase
    of AndroidResume:
      accepted = slot.host.resume(token)
      if accepted:
        slot.resumed=true
        editorEffects(proc() = slot.adapter.setEditorsActive(true))
    of AndroidPause:
      if slot.resumed:
        accepted = slot.host.pause(token)
        if accepted:
          slot.resumed=false
          # Pause is a lifecycle boundary with no detach: close the current popup
          # and drop its receipt, but keep the accepted-open high-water. Resume
          # never reopens it.
          if slot.adapter != nil:
            slot.adapter.clearMenu()
            slot.adapter.pauseToasts()
            slot.adapter.clearDismiss()
            slot.adapter.clearCarousel()
            slot.adapter.clearWorkspace()
            slot.adapter.clearRange()
            slot.adapter.clearCalendar()
          if slot.platform.withP2 and slot.host.runtime.animationPumpPending:
            discard slot.host.runtime.pumpAnimations(getMonoTime().ticks.float64/1e6,false)
          editorEffects(proc() = slot.adapter.setEditorsActive(false))
      elif slot.host.state==mobileAttached and slot.host.currentMount==token:
        # Same accepted mount already paused: lifecycle pause is idempotent and
        # must not repeat boundary effects or report a stale rejection.
        accepted=true
    of AndroidTurn:
      # Pending reset bindings block old queued events. Flush only after a real
      # foreground turn; paused/stale calls must produce no native effects.
      let session=slot.host.backendSession(token)
      if session!=nil and slot.resumed and slot.host.state==mobileAttached and
          not session.disposed and not session.closing and not session.faulted and
          not session.frozen and not session.runtime.eventsFrozen:
        # Replace an earlier unprotected request before safeTurn consumes it.
        # This only queues data, including a retry after queue backpressure.
        discard slot.adapter.queueProtectionViewports(session)
      accepted = slot.host.safeTurn(token)
      if accepted and slot.resumed and slot.host.state==mobileAttached and not session.faulted:
        if slot.platform.withP2 and slot.host.runtime.animationPumpPending:
          discard slot.host.runtime.pumpAnimations(getMonoTime().ticks.float64/1e6)
        try:
          discard slot.adapter.flushListGeometry()
        except AndroidListGeometryError as error:
          if error.recoveryFailed:
            session.faultBackendEffects(slot.adapter.protocol,"Android list geometry replay failed: " & error.msg)
          raise
        except Defect:
          session.faultBackendEffects(slot.adapter.protocol,"Android list geometry contract failed")
          raise
        # No loop: a fact recorded here is materialized on a later ordinary
        # turn. Native bind/layout callbacks never invoke the row builder.
        discard slot.adapter.queueListViewports(session)
        editorEffects(proc() = slot.adapter.flushEditorEffects())
    of AndroidDetach:
      accepted = slot.host.detach(token)
      if accepted:
        slot.adapter=nil
        slot.resumed=false
    else: return 1
    if accepted: 0 else: AndroidRejected
  except Exception: AndroidFailure

proc leaf_android_pending*(id,mount:uint64):int32 {.exportc,dynlib,cdecl,raises:[].} =
  ## Read-only scheduler hint for a resumed foreground mount: 1 while another
  ## ordinary turn is required by existing runtime/list/session work, else 0.
  ## It never pumps, commits, allocates work or mutates stale/paused owners.
  if not onOwner() or not owners.hasKey(id):return 0
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return 0
  try:
    if slot.host.state!=mobileAttached:return 0
    let runtime=slot.host.runtime
    if runtime.runtimeClosedInternal or runtime.eventsFrozen:return 0
    let token=MobileMount(hostIdentity:slot.host.identity,generation:mount)
    let session=slot.host.backendSession(token)
    if session==nil or session.disposed or session.closing or session.faulted or
        session.frozen or not session.ownsBackend(slot.adapter.protocol):return 0
    if runtime.taskPumpPending():return 1
    if slot.platform.withP2 and runtime.animationPumpPending():return 1
    if session.queuedEvents>0 or session.pendingRowRequests()>0:return 1
    if slot.adapter.pendingDeliveryWork():return 1
    0
  except Exception:return 0

proc leaf_android_back*(id,activityMount:uint64,fact:ptr AndroidBackFact):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or fact==nil: return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or slot.adapter.hasDialog or
      (slot.adapter.hasPopover and fact.phase!=1) or not slot.platform.withNavigation or not slot.resumed or
      fact.phase>uint32(ord(high(NavigationBackPhase))) or fact.depth>uint32(MaxNodes):
    return AndroidRejected
  try:
    let owned=NavigationBackFact(sessionId:fact.session,mountGeneration:fact.mount,
      handle:fact.handle,bindingGeneration:fact.binding,sequence:fact.sequence,
      observedRevision:fact.revision,requestId:fact.request,
      navigation:HostNavigationProps(routerId:fact.router,historyRevision:fact.history,
        currentEntryId:fact.current,previousEntryId:fact.previous,depth:int(fact.depth)),
      phase:NavigationBackPhase(fact.phase))
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if slot.host.queueNavigation(token,owned): 0 else: AndroidRejected
  except Exception: AndroidFailure

proc leaf_android_scroll*(id,activityMount,session,eventMount,handle,sequence,
    revision,sourceGeneration:uint64,offset:cdouble):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return AndroidRejected
  try:
    if slot.host.state!=mobileAttached:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    let current=slot.host.backendSession(token)
    if current==nil or current.disposed or current.closing or current.faulted or current.frozen or
        current.runtime.eventsFrozen or not current.ownsBackend(slot.adapter.protocol) or
        current.sessionId!=session or current.mountGeneration!=eventMount or
        revision>current.runtime.acceptedRevision:return AndroidRejected
    if slot.adapter.recordListOffset(NodeHandle(handle),sourceGeneration,eventMount,sequence,offset):0
    else:AndroidRejected
  except Exception:AndroidFailure

proc leaf_android_protect*(id,activityMount,session,eventMount,handle,sequence,
    revision,binding:uint64,reasons:uint32):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or reasons>3:return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return AndroidRejected
  try:
    if slot.host.state!=mobileAttached:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    let current=slot.host.backendSession(token)
    if current==nil or current.disposed or current.closing or current.faulted or current.frozen or
        current.runtime.eventsFrozen or not current.ownsBackend(slot.adapter.protocol) or
        current.sessionId!=session or current.mountGeneration!=eventMount or
        revision>current.runtime.acceptedRevision:return AndroidRejected
    var mask:set[AndroidProtectionReason]
    if (reasons and 1)!=0:mask.incl(rowFocused)
    if (reasons and 2)!=0:mask.incl(rowComposing)
    if not slot.adapter.recordRowProtection(NodeHandle(handle),eventMount,sequence,binding,mask):
      return AndroidRejected
    discard slot.adapter.queueProtectionViewports(current)
    0
  except Exception:AndroidFailure

proc leaf_android_input*(id,activityMount,session,eventMount,handle,sequence,revision,binding:uint64,
    kind:uint32,data:ptr uint8,length:csize_t,phase:uint32,anchor,caret:int32):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or kind notin [uint32(ord(change)),uint32(ord(submit))] or
      phase>uint32(ord(high(CompositionPhase))) or anchor<0 or caret<0: return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil: return AndroidRejected
  if slot.adapter.isCheckedControl(NodeHandle(handle)) or slot.adapter.isDocumentEditor(NodeHandle(handle)):
    return AndroidRejected
  var owned:NativeBytes
  let copied=leaf_native_utf8_copy(data,length,addr owned)
  if copied!=NativeOk: return copied
  try:
    var value=newString(int(owned.length))
    if owned.length>0: copyMem(addr value[0],owned.data,int(owned.length))
    let event=Event(kind:EventKind(kind),value:value,composition:CompositionPhase(phase))
    let selection=Selection16(anchor:int(anchor),caret:int(caret))
    let key=NodeHandle(handle)
    if not slot.adapter.canObserveInput(key,sequence,event,selection): return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:binding,event:event)):
      return AndroidRejected
    # enqueue only records data; no business/platform code runs between this
    # validation and observation. Rejected epochs never mutate editor facts.
    if not slot.adapter.observeInput(key,sequence,event,selection): return AndroidFailure
    0
  except Exception: AndroidFailure
  finally: leaf_native_bytes_release(addr owned)

proc leaf_android_event*(id,activityMount,session,eventMount,handle,sequence,revision,binding:uint64,
                        kind:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or kind != uint32(ord(click)): return AndroidRejected
  let slot = owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.adapter.admitsClick(NodeHandle(handle),revision):return AndroidRejected
  try:
    let token = MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:NodeHandle(handle),sequence:sequence,observedRevision:revision,bindingGeneration:binding,
        event:Event(kind:click))): 0 else: AndroidRejected
  except Exception: AndroidFailure

proc actionSession(slot:Owner,activityMount,session,eventMount,revision:uint64,
    modal=false):BackendSession =
  if not onOwner() or slot.host==nil or slot.adapter==nil or not slot.resumed or
      slot.adapter.hasDialog!=modal:return
  if slot.host.state!=mobileAttached:return
  let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
  let current=slot.host.backendSession(token)
  if current==nil or current.disposed or current.closing or current.faulted or current.frozen or
      current.runtime.eventsFrozen or not current.ownsBackend(slot.adapter.protocol) or
      current.sessionId!=session or current.mountGeneration!=eventMount or
      revision>current.runtime.acceptedRevision:return
  current

proc leaf_android_workspace*(id,activityMount,session,eventMount,root,source,sequence,revision:uint64,
    action:uint32,x,y:cdouble):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP8Workspace or slot.turning or slot.adapter==nil:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let target=NodeHandle(root)
    let event=slot.adapter.workspaceRequest(target,NodeHandle(source),revision,action,x,y)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:target,sequence:sequence,observedRevision:revision,bindingGeneration:1,event:event.get)):
      return AndroidRejected
    slot.adapter.recordWorkspace(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_carousel*(id,activityMount,session,eventMount,root,source,sequence,revision,
    binding:uint64,action:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP8Visuals or slot.turning or slot.adapter==nil:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let target=NodeHandle(root)
    let event=slot.adapter.carouselRequest(target,NodeHandle(source),revision,binding,action)
    if event.isNone:return AndroidRejected
    let old=slot.adapter.claimCarousel(sequence,action==uint32(ord(CarouselAction.tick)))
    if old.isNone:return AndroidRejected
    var queued=false
    defer:
      if not queued:slot.adapter.restoreCarouselClaim(old.get)
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    queued=slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:target,sequence:sequence,observedRevision:revision,bindingGeneration:AndroidCarouselBit or sequence,event:event.get))
    if queued:0 else:AndroidRejected
  except Exception:AndroidFailure

proc leaf_android_document_edit*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,data:ptr uint8,length:csize_t,phase,selectionOnly:uint32,anchor,caret:int32):int32
    {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or length>128*1024 or
      phase>uint32(ord(high(CompositionPhase))) or selectionOnly>1 or anchor<0 or caret<0:return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP8Documents or slot.turning or slot.adapter==nil:return AndroidRejected
  var owned:NativeBytes
  let copied=leaf_native_utf8_copy(data,length,addr owned)
  if copied!=NativeOk:return copied
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    var text=newString(int(owned.length))
    if owned.length>0:copyMem(addr text[0],owned.data,int(owned.length))
    let key=NodeHandle(handle)
    let selection=Selection16(anchor:int(anchor),caret:int(caret))
    let event=slot.adapter.documentEdit(key,sequence,text,CompositionPhase(phase),selectionOnly==1,selection)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:binding,event:event.get)):
      return AndroidRejected
    if not slot.adapter.observeInput(key,sequence,event.get,selection):return AndroidFailure
    0
  except ValueError:AndroidRejected
  except Exception:AndroidFailure
  finally:leaf_native_bytes_release(addr owned)

proc leaf_android_document_link*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,first,last:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP8Documents or slot.turning or slot.adapter==nil:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.documentLink(key,revision,binding,first,last)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordDocumentLink(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_message_scroll*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,offset:cdouble):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return -1
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP7 or slot.turning or slot.adapter==nil:return -1
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return -1
    slot.adapter.messageScroll(NodeHandle(handle),sequence,revision,binding,offset)
  except Exception: -1

proc leaf_android_message_unread*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,count:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP7 or slot.turning or slot.adapter==nil:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.messageUnread(key,revision,binding,count)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordMessageUnread(sequence,count)
    0
  except Exception:AndroidFailure

proc leaf_android_message_history*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding,generation:uint64):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP7 or slot.turning or slot.adapter==nil:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.messageHistory(key,revision,binding,generation)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordMessageHistory(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_data*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,action,index:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or action>uint32(ord(high(DataGesture))):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP6Data or slot.host==nil or slot.adapter==nil or
      not slot.resumed or slot.turning:return AndroidRejected
  try:
    let key=NodeHandle(handle)
    let event=slot.adapter.dataRequest(key,revision,binding,DataGesture(action),index)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,
        bindingGeneration:revision,event:event.get)):return AndroidRejected
    slot.adapter.recordData(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_split*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,ratio:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP5Layouts or slot.host==nil or slot.adapter==nil or
      not slot.resumed or slot.turning:return AndroidRejected
  try:
    let key=NodeHandle(handle)
    let event=slot.adapter.splitRequest(key,revision,binding,ratio)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,
        bindingGeneration:revision,event:event.get)):return AndroidRejected
    slot.adapter.recordSplit(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_tab*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,index:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withP5Navigation or slot.host==nil or slot.adapter==nil or
      not slot.resumed or slot.turning:return AndroidRejected
  try:
    let key=NodeHandle(handle)
    let event=slot.adapter.tabRequest(key,revision,binding,index)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,
        bindingGeneration:revision,event:event.get)):return AndroidRejected
    slot.adapter.recordTab(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_select_choice*(id,activityMount,session,eventMount,root,sequence,revision:uint64,
    data:ptr uint8,length:csize_t):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or length notin 1.csize_t..128.csize_t:return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withSelect or slot.turning:return AndroidRejected
  var owned:NativeBytes
  let copied=leaf_native_utf8_copy(data,length,addr owned)
  if copied!=NativeOk:return copied
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    var value=newString(int(owned.length))
    copyMem(addr value[0],owned.data,value.len)
    let target=NodeHandle(root)
    let event=slot.adapter.selectChoice(target,revision,value)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:target,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordPopover(sequence)
    0
  except Exception:AndroidFailure
  finally:leaf_native_bytes_release(addr owned)

proc leaf_android_calendar_key*(id,activityMount,session,eventMount,handle,sequence,revision:uint64,
    code:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withCalendar or slot.turning:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.calendarKey(key,revision,code)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordCalendar(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_gallery_range*(id,activityMount,session,eventMount,handle,sequence,revision:uint64,
    value:int32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withRangeColor or slot.turning:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.rangeRequest(key,revision,int(value))
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event.get)):
      return AndroidRejected
    slot.adapter.recordRange(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_structured_submit*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,code:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withNamedInputs or slot.turning:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.namedSubmit(key,revision,binding,code)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,
        bindingGeneration:revision or AndroidCommandSubmitBit,event:event.get)):return AndroidRejected
    slot.adapter.recordCommand(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_command_submit*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withActions or slot.turning:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let key=NodeHandle(handle)
    let event=slot.adapter.commandSubmit(key,revision,binding)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,
        bindingGeneration:revision or AndroidCommandSubmitBit,event:event.get)):return AndroidRejected
    slot.adapter.recordCommand(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_overlay_dismiss*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,source:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or source>uint32(ord(high(OverlayDismiss))):
    return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withActions or slot.turning:return AndroidRejected
  try:
    let current=actionSession(slot,activityMount,session,eventMount,revision,modal=true)
    if current==nil or not slot.adapter.admitsDismiss(NodeHandle(handle),sequence,revision,binding,
        OverlayDismiss(source)):return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:NodeHandle(handle),sequence:sequence,observedRevision:revision,
        bindingGeneration:binding,event:Event(kind:dismiss))):return AndroidRejected
    slot.adapter.recordDismiss(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_popover*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64,cause:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if not slot.platform.withActions or slot.turning:return AndroidRejected
  try:
    let current=actionSession(slot,activityMount,session,eventMount,revision)
    if current==nil:return AndroidRejected
    let event=slot.adapter.popoverRequest(NodeHandle(handle),revision,binding,cause)
    if event.isNone:return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:NodeHandle(handle),sequence:sequence,observedRevision:revision,
        bindingGeneration:binding,event:event.get)):return AndroidRejected
    slot.adapter.recordPopover(sequence)
    0
  except Exception:AndroidFailure

proc leaf_android_menu*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding:uint64):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id):return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    if slot.adapter.openMenu(NodeHandle(handle),sequence,revision,binding):0 else:AndroidRejected
  except Exception:AndroidFailure

proc leaf_android_action*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding,generation:uint64,data:ptr uint8,length:csize_t):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or length<1 or length>128:return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return AndroidRejected
  var owned:NativeBytes
  let copied=leaf_native_utf8_copy(data,length,addr owned)
  if copied!=NativeOk:return copied
  try:
    var value=newString(int(owned.length))
    if owned.length>0:copyMem(addr value[0],owned.data,int(owned.length))
    if '\0' in value:return AndroidRejected
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    if not slot.adapter.validateMenuChoice(NodeHandle(handle),sequence,revision,binding,
        generation,value):
      return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:NodeHandle(handle),sequence:sequence,observedRevision:revision,
        bindingGeneration:binding,event:Event(kind:click,value:value))):
      return AndroidRejected
    slot.adapter.consumeMenu()
    0
  except Exception:AndroidFailure
  finally:leaf_native_bytes_release(addr owned)

proc leaf_android_toast*(id,activityMount,session,eventMount,handle,sequence,revision,
    binding,generation:uint64,reason:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id) or reason>1:return AndroidRejected
  let slot=owners.getOrDefault(id)
  if slot.host==nil or slot.adapter==nil or not slot.resumed:return AndroidRejected
  try:
    if actionSession(slot,activityMount,session,eventMount,revision)==nil:return AndroidRejected
    let dismissal=if reason==1:ToastDismissal.timeout else:ToastDismissal.manual
    if not slot.adapter.validateToast(NodeHandle(handle),generation,dismissal,sequence,
        revision,binding):return AndroidRejected
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    let value=if dismissal==ToastDismissal.timeout:"timeout" else:""
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:NodeHandle(handle),sequence:sequence,observedRevision:revision,
        bindingGeneration:binding,event:Event(kind:click,value:value))):
      slot.adapter.releaseToast(NodeHandle(handle))
      return AndroidRejected
    slot.adapter.commitToast(NodeHandle(handle),sequence)
    0
  except Exception:AndroidFailure

proc checkedFact(id,activityMount,session,eventMount,handle,sequence,revision,binding:uint64,
    checked:uint32,tri:bool):int32 {.raises:[].} =
  if not onOwner() or not owners.hasKey(id) or checked>(if tri:2'u32 else:1'u32): return AndroidRejected
  let slot=owners.getOrDefault(id)
  let key=NodeHandle(handle)
  if slot.host==nil or slot.adapter==nil or not slot.adapter.isCheckedControl(key) or
      tri!=slot.adapter.isTriState(key): return AndroidRejected
  try:
    let event=Event(kind:change,checked:checked==1,
      checkState:(if tri:some(CheckState(checked)) else:none(CheckState)))
    let token=MobileMount(hostIdentity:slot.host.identity,generation:activityMount)
    if slot.adapter.isDisclosure(key):
      # Native button has not changed: enqueue the existing checked request,
      # but do not feed an optimistic observation into the editor state.
      if tri or not slot.resumed or slot.turning or
          not slot.adapter.admitsDisclosure(key,revision,binding,checked==1):return AndroidRejected
      if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
          handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event)):
        return AndroidRejected
      slot.adapter.recordDisclosure(sequence)
      return 0
    if slot.adapter.isRatingStar(key):
      if tri or checked!=1 or slot.turning or actionSession(slot,activityMount,session,eventMount,revision)==nil or
          not slot.adapter.admitsRating(key,revision,binding):return AndroidRejected
      # A native star requests its existing radio option, without an
      # optimistic checked state or synthetic editor observation.
      return if slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
          handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:revision,event:event)):0
        else:AndroidRejected
    if not slot.adapter.canObserveInput(key,sequence,event,Selection16()): return AndroidRejected
    if not slot.host.enqueue(token,EventEnvelope(session:session,mountGeneration:eventMount,
        handle:key,sequence:sequence,observedRevision:revision,bindingGeneration:binding,event:event)):
      return AndroidRejected
    if not slot.adapter.observeInput(key,sequence,event,Selection16()): return AndroidFailure
    0
  except Exception: AndroidFailure

proc leaf_android_checked*(id,activityMount,session,eventMount,handle,sequence,revision,binding:uint64,
    checked:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  checkedFact(id,activityMount,session,eventMount,handle,sequence,revision,binding,checked,false)

proc leaf_android_check_state*(id,activityMount,session,eventMount,handle,sequence,revision,binding:uint64,
    state:uint32):int32 {.exportc,dynlib,cdecl,raises:[].} =
  checkedFact(id,activityMount,session,eventMount,handle,sequence,revision,binding,state,true)

proc leaf_android_close*(id:uint64):int32 {.exportc,dynlib,cdecl,raises:[].} =
  if not onOwner() or not owners.hasKey(id): return AndroidRejected
  let slot = owners.getOrDefault(id)
  if slot.turning:return AndroidRejected
  try:
    if slot.orphan != nil:
      slot.orphan.dispose()
      slot.orphan = nil
    if slot.host != nil: slot.host.close()
    elif slot.cleanup != nil: slot.cleanup.closeRuntime()
    if slot.resources != nil: slot.resources.close()
    owners.del(id)
    0
  except Exception: AndroidFailure
