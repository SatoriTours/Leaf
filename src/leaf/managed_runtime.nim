## Managed component instances and affected overlays. The accepted maps are flat;
## successful publication replaces entries and never retains a candidate chain.
import std/[tables,sets,options,algorithm]
import ./[core,overlay_protocol,component_description,component_state,host_reconcile,backend,task_service,task_contracts,commit_map,graphics,animation,animation_binding,canvas_transition]
export host_protocol.UpdateStats

type
  RowSlot=object
    id:uint64
    index:int
    used:uint64
  Instance=ref object
    id,parent,owner:uint64
    depth:int
    path:string
    description:UiDescription
    model:ComponentModel
    children:seq[uint64]
    handle,parentHost:NodeHandle
    bytes:int
    active:bool
    rowIndex:int
    rows:Table[string,RowSlot]
    rowClock:uint64
    outlet:PageOutletSpec
    currentPage:string
    currentRetention:PageRetention
    retained:ref Table[string,uint64]
    registryBytes:int
    ownedBytes:int
    registration:OwnerRegistration
    siblingIndex:int
    animations:seq[AnimationBinding]
    animationEpoch:uint64
    presentation:CanvasPresentationInternal
  PendingAnimationFinish=object
    owner,generation:uint64
    binding:AnimationBinding
  OwnedAnimation=object
    owner:uint64
    binding:AnimationBinding
  ActiveAnimation=object
    owner:uint64
    epoch:uint64
    binding:AnimationBinding
  ManagedStore=ref object
    owner:Runtime
    states:StateStore
    tasks:TaskService
    reconciler:HostReconciler
    rootDescription:UiDescription
    root,nextId,nextTypeId:uint64
    typeTokens:Table[string,uint64]
    instances:CommitMap[uint64,Instance]
    index:CommitMap[string,uint64]
    keys:CommitMap[string,KeySummary]
    outlets:CommitMap[uint64,uint64]
    invalid:HashSet[uint64]
    count,componentCount,bytes:int
    policy:HostStylePolicy
    totals:UpdateStats
    snapshot:Snapshot
    snapshotValid,forceRoot:bool
    animationClock:AnimationClock
    animationFinishes:seq[PendingAnimationFinish]
    animationsRetired:bool
    activeAnimations:seq[ActiveAnimation]
    presentationOwners:seq[uint64]
    presentationFrame:Option[float64]
    presentationFrameDue:bool
    hasVirtualList:bool
  PreparedCommit=ref object
    editEpoch:uint64
    candidate:HostCandidate
    instancePatch:PreparedMapPatch[uint64,Instance]
    indexPatch:PreparedMapPatch[string,uint64]
    keyPatch:PreparedMapPatch[string,KeySummary]
    outletPatch:PreparedMapPatch[uint64,uint64]
    stateRetire:seq[PreparedOwnerDisposal]
    animationRetire:seq[AnimationBinding]
    activeAnimations:seq[ActiveAnimation]
    presentationOwners:seq[uint64]
    activeAnimationsChanged,presentationOwnersChanged:bool
    stateAttempt:StateAttempt
    taskAttempt:TaskAttempt
    published:bool
  ManagedDriver=ref object of RuntimeDriver
    data:ManagedStore
    edits:Table[uint64,Instance]
    changes:HostChanges
    attempt:StateAttempt
    hostPlan:HostCandidate
    commit:PreparedCommit
    editEpoch:uint64
    exported:Option[Snapshot]
    computed,dirty:HashSet[uint64]
    created:seq[uint64]
    newAnimations:seq[OwnedAnimation]
    root:uint64
    count,componentCount,bytes:int
    measurements:UpdateStats
    globalRefresh:bool
    outletRemovals:seq[uint64]
    outletUpserts:seq[(uint64,uint64)]
    taskAttempt:TaskAttempt
    taskFrame:TaskIntentFrame
    metadataOnly:bool
    animationTouchedOwners:seq[uint64]
    presentationTouchedOwners:seq[uint64]
when defined(leafProtocolProbes):
  var managedPublishAllocations*:int
  var animationPendingEntryChecks*:uint64
  var animationPrepareOwnerChecks*:uint64
  var animationStepEntryChecks*:uint64
  var keyDeltaComparisons*:uint64

  proc corruptPreparedEpochForTest*(driver:RuntimeDriver)=
    ## Negative-test seam: mutate only the driver epoch after preparation.
    if driver of ManagedDriver:
      let d=ManagedDriver(driver)
      if d.commit==nil:fail("no prepared commit")
      inc d.editEpoch

type KeyDelta=object
  key:string
  count:int
  xorId:uint64

const KeyDeltaIndexThreshold=64

proc bumpKeyDelta(deltas:var seq[KeyDelta],index:var Table[string,int],
    key:string,delta:int,id:uint64)=
  ## Local scratch key summary delta. Small commits stay linear and allocation
  ## free; a large delta builds a transient prepare-only index so a full keyed
  ## mount is O(K), never O(K^2) over the accepted table.
  var position= -1
  if index.len>0:
    position=index.getOrDefault(key,-1)
  else:
    for i in 0..<deltas.len:
      when defined(leafProtocolProbes):inc keyDeltaComparisons
      if deltas[i].key==key:position=i;break
    if deltas.len>KeyDeltaIndexThreshold:
      for i,entry in deltas:index[entry.key]=i
  if position<0:
    deltas.add(KeyDelta(key:key))
    position=deltas.high
  if index.len>0:index[key]=position
  deltas[position].count+=delta
  deltas[position].xorId=deltas[position].xorId xor id

proc probeAllocCount():int=
  when defined(nimAllocStats):
    let stats=getAllocStats()
    for name,value in fieldPairs(stats):
      when name=="allocCount":result=value
  else:0

var nextManagedId:uint64
proc current(d:ManagedDriver,id:uint64):Instance=
  if d.edits.hasKey(id):d.edits.getOrDefault(id) else:d.data.instances.getOrDefault(id)
proc hostRoot(d:ManagedDriver,id:uint64):NodeHandle=
  let item=d.current(id)
  if item==nil:return NoHandle
  case item.description.kind
  of DescriptionKind.host:return item.handle
  of DescriptionKind.component,DescriptionKind.pageOutlet:
    if item.children.len>0:return d.hostRoot(item.children[0])
proc segment(desc:UiDescription,index:int):string=
  let key=desc.key
  if key.len==0:"i:" & $index else:"k:" & $key.len & ":" & key
const OutletRegistrationBytes=64
when defined(leafProtocolProbes):
  var outletRegistryEdits*:uint64
proc newOutletRegistry():ref Table[string,uint64]=
  new(result)
  result[]=initTable[string,uint64]()
proc cloneOutletRegistry(source:ref Table[string,uint64]):ref Table[string,uint64]=
  result=newOutletRegistry()
  if source!=nil:result[]=source[]
proc outletRegistrationBytes(key:string):int=OutletRegistrationBytes+key.len
proc descriptionBytes(desc:UiDescription,path:string):int=
  result=128+path.len+desc.key.len
  case desc.kind
  of DescriptionKind.host:
    let node=desc.hostNode
    result+=node.text.len+node.placeholder.len
    if node.canvasFrame.isSome:result+=node.canvasFrame.get.ownedBytes
    for styles in [node.styles,node.attributes]:
      for key,value in styles:result+=32+key.len+value.len
    if node.listSource!=nil:
      let source=node.listSource
      result+=source.len*16
      for i in 0..<source.len:result+=source.itemKey(i).len
  of DescriptionKind.component:discard
  of DescriptionKind.pageOutlet:
    let spec=desc.outletSpec
    result+=32+spec.page.len+spec.view.len+spec.configurationBytes
proc copyInstance(item:Instance):Instance=
  result=Instance()
  result[]=item[]
proc containsSorted(owners:seq[uint64],id:uint64):bool=
  var low=0
  var high=owners.len-1
  while low<=high:
    let middle=low+(high-low) div 2
    let value=owners[middle]
    if value==id:return true
    if value<id:low=middle+1
    else:high=middle-1
  false
proc sortUniqueOwners(values:var seq[uint64])=
  if values.len<=1:return
  values.sort()
  var write=1
  for read in 1..<values.len:
    if values[read]!=values[write-1]:
      values[write]=values[read]
      inc write
  values.setLen(write)
proc touchAnimationOwner(d:ManagedDriver,id:uint64) {.raises:[].}=
  if id!=0:d.animationTouchedOwners.add(id)
proc touchPresentationOwner(d:ManagedDriver,id:uint64) {.raises:[].}=
  if id!=0:d.presentationTouchedOwners.add(id)
proc animationOwnerRange(base:seq[ActiveAnimation],id:uint64):(int,int)=
  var low=0
  var high=base.len
  while low<high:
    let middle=low+(high-low) div 2
    if base[middle].owner<id:low=middle+1
    else:high=middle
  let first=low
  high=base.len
  while low<high:
    let middle=low+(high-low) div 2
    if base[middle].owner<=id:low=middle+1
    else:high=middle
  (first,low)
proc sameActiveAnimations(d:ManagedDriver,id:uint64,base:seq[ActiveAnimation],
    first,last:int):bool=
  let item=d.current(id)
  var index=first
  if item!=nil and item.active and item.description.kind==DescriptionKind.component:
    for binding in item.animations:
      if binding.playing!=nil and binding.playing():
        if index>=last:return false
        let existing=base[index]
        if existing.owner!=id or existing.binding!=binding or
            existing.epoch!=item.animationEpoch:return false
        inc index
  index==last
proc prepareActiveAnimations(d:ManagedDriver,changed:var bool):seq[ActiveAnimation]=
  ## Only candidate-touched owners are inspected; untouched playing entries keep
  ## their accepted order. A frame that samples existing animations but does
  ## not change playing membership allocates no replacement index.
  let base=d.data.activeAnimations
  if d.animationTouchedOwners.len==0:
    changed=false
    return
  sortUniqueOwners(d.animationTouchedOwners)
  var needsRebuild=false
  for id in d.animationTouchedOwners:
    when defined(leafProtocolProbes): inc animationPrepareOwnerChecks
    let (first,last)=animationOwnerRange(base,id)
    if not sameActiveAnimations(d,id,base,first,last):
      needsRebuild=true
      break
  if not needsRebuild:
    changed=false
    return
  changed=true
  var newEntries:seq[ActiveAnimation]
  for id in d.animationTouchedOwners:
    let item=d.current(id)
    if item!=nil and item.active and item.description.kind==DescriptionKind.component:
      for binding in item.animations:
        if binding.playing!=nil and binding.playing():
          newEntries.add(ActiveAnimation(owner:id,epoch:item.animationEpoch,binding:binding))
  var kept:seq[ActiveAnimation]
  if base.len>0:kept=newSeqOfCap[ActiveAnimation](base.len)
  for entry in base:
    if not containsSorted(d.animationTouchedOwners,entry.owner):kept.add(entry)
  result=newSeqOfCap[ActiveAnimation](kept.len+newEntries.len)
  var i=0
  var j=0
  while i<kept.len or j<newEntries.len:
    if j>=newEntries.len or (i<kept.len and kept[i].owner<newEntries[j].owner):
      result.add(kept[i]);inc i
    else:
      result.add(newEntries[j]);inc j
proc presentationOwnerRange(base:seq[uint64],id:uint64):(int,int)=
  var low=0
  var high=base.len
  while low<high:
    let middle=low+(high-low) div 2
    if base[middle]<id:low=middle+1
    else:high=middle
  let first=low
  high=base.len
  while low<high:
    let middle=low+(high-low) div 2
    if base[middle]<=id:low=middle+1
    else:high=middle
  (first,low)
proc samePresentationOwner(d:ManagedDriver,id:uint64,base:seq[uint64],
    first,last:int):bool=
  let item=d.current(id)
  let active=item!=nil and item.active and item.description.kind==DescriptionKind.host and
    item.presentation.active
  if active:last-first==1 else:last==first
proc prepareActivePresentationOwners(d:ManagedDriver,changed:var bool):seq[uint64]=
  let base=d.data.presentationOwners
  if d.presentationTouchedOwners.len==0:
    changed=false
    return
  sortUniqueOwners(d.presentationTouchedOwners)
  var needsRebuild=false
  for id in d.presentationTouchedOwners:
    let (first,last)=presentationOwnerRange(base,id)
    if not samePresentationOwner(d,id,base,first,last):
      needsRebuild=true
      break
  if not needsRebuild:
    changed=false
    return
  changed=true
  var added:seq[uint64]
  for id in d.presentationTouchedOwners:
    let item=d.current(id)
    if item!=nil and item.active and item.description.kind==DescriptionKind.host and
        item.presentation.active:added.add(id)
  var kept:seq[uint64]
  if base.len>0:kept=newSeqOfCap[uint64](base.len)
  for id in base:
    if not containsSorted(d.presentationTouchedOwners,id):kept.add(id)
  result=newSeqOfCap[uint64](kept.len+added.len)
  var i=0
  var j=0
  while i<kept.len or j<added.len:
    if j>=added.len or (i<kept.len and kept[i]<added[j]):
      result.add(kept[i]);inc i
    else:
      result.add(added[j]);inc j
proc materializeList(d:ManagedDriver,item:Instance,first,finish:int,protected:seq[int],
    refreshRows=false)
proc deactivate(d:ManagedDriver,id:uint64)
proc erase(d:ManagedDriver,id:uint64)=
  let old=d.current(id)
  if old==nil:return
  case old.description.kind
  of DescriptionKind.component:
    if old.animations.len>0:touchAnimationOwner(d,id)
  of DescriptionKind.host:
    if old.presentation.active:touchPresentationOwner(d,id)
  of DescriptionKind.pageOutlet:discard
  var children=old.children
  for slot in old.rows.values:
    if slot.id notin children:children.add(slot.id)
  if old.description.kind==DescriptionKind.pageOutlet and old.retained!=nil:
    for page,root in old.retained:
      if root!=0 and root notin children:children.add(root)
  for child in children:d.erase(child)
  d.edits[id]=nil
  dec d.count;d.bytes-=old.bytes
  case old.description.kind
  of DescriptionKind.component:
    dec d.componentCount
    if old.active:d.changes.boundaries.add(HostBoundary(id:id))
  of DescriptionKind.host:
    if old.handle!=NoHandle:d.changes.removals.add(old.handle)
  of DescriptionKind.pageOutlet:discard
proc allocate(d:ManagedDriver):uint64=
  if d.data.nextId==high(uint64):fail("component identity exhausted")
  result=d.data.nextId;inc d.data.nextId
  d.created.add(result)
proc typeSegment(data:ManagedStore,definition:ErasedComponent):string=
  let identity=definition.typeId
  var token=data.typeTokens.getOrDefault(identity)
  if token==0:
    if data.nextTypeId==high(uint64):fail("component type identity exhausted")
    inc data.nextTypeId
    token=data.nextTypeId;data.typeTokens[identity]=token
  "/t:" & $token
proc sameSimpleHost(a,b:Node):bool =
  ## Conservative raw equality for managed host props reuse under the
  ## compatible policy. It never walks descendants and never reuses nodes with
  ## callbacks, rows/lists, Canvas or other typed sidecars; those keep the
  ## normal normalize-and-compare path.
  if a.isNil or b.isNil: return false
  if a.children.len!=0 or b.children.len!=0: return false
  if a.kind!=b.kind or a.key!=b.key or a.text!=b.text or a.placeholder!=b.placeholder or
      a.disabled!=b.disabled or a.styles!=b.styles or a.attributes!=b.attributes: return false
  for event in EventKind:
    if a.handler(event)!=nil or b.handler(event)!=nil: return false
  if a.navigationProps.isSome or b.navigationProps.isSome or
      a.canvasFrame.isSome or b.canvasFrame.isSome or
      a.overlayProps.isSome or b.overlayProps.isSome or
      a.selectProps.isSome or b.selectProps.isSome or
      a.popoverProps.isSome or b.popoverProps.isSome or
      a.listSource!=nil or b.listSource!=nil: return false
  true

proc reconcile(d:ManagedDriver,desc:UiDescription,oldId,parent,owner:uint64,
    parentHost:NodeHandle,path:string,depth:int,siblingIndex=0):uint64=
  if desc==nil:fail("nil UI description")
  if path.len>MaxStringBytes:fail("managed node ID exceeds 1 MiB")
  if depth>MaxDepth:fail("managed description exceeds depth 64")
  var old=d.current(oldId)
  let same=old!=nil and old.description.kind==desc.kind and old.description.key==desc.key and
    (case desc.kind
     of DescriptionKind.component:old.description.erased.typeId==desc.erased.typeId
     of DescriptionKind.host:old.description.hostNode.kind==desc.hostNode.kind
     of DescriptionKind.pageOutlet:true)
  if not same:
    if old!=nil:d.erase(old.id)
    old=nil
  if old!=nil and desc.kind==DescriptionKind.host and old.active and
      desc.hostNode.kind!=NodeKind.virtualList and desc.children.len==0 and
      old.children.len==0 and d.data.policy==hostCompatible:
    let node=desc.hostNode
    let base=d.data.instances.getOrDefault(oldId)
    if base==old and base.description.kind==DescriptionKind.host and
        base.description.hostNode==old.description.hostNode and
        sameSimpleHost(old.description.hostNode,node) and
        old.parent==parent and old.owner==owner and old.parentHost==parentHost and
        old.path==path and old.depth==depth and old.siblingIndex==siblingIndex and
        node.canvasFrame.isNone and not old.presentation.active:
      var noHandlers=true
      for event in EventKind:
        if node.handler(event)!=nil:
          noHandlers=false
          break
      if noHandlers and d.data.reconciler.reusableStaticHost(
          old.handle,parentHost,path,node.kind,owner):
        return old.id
  let oldRoot=if old==nil:NoHandle else:d.hostRoot(old.id)
  let id=if old==nil:d.allocate() else:old.id
  let item=Instance(id:id,parent:parent,owner:owner,depth:depth,path:path,description:desc,parentHost:parentHost,active:true,rowIndex: -1,siblingIndex:siblingIndex)
  if old==nil:
    inc d.count
    if desc.kind==DescriptionKind.component:inc d.componentCount
  else:
    d.bytes-=old.bytes
    item.rowIndex=old.rowIndex
  if desc.kind==DescriptionKind.pageOutlet:
    if old!=nil:
      item.outlet=old.outlet
      item.retained=old.retained
      item.currentPage=old.currentPage
      item.currentRetention=old.currentRetention
      item.children=old.children
      item.registryBytes=old.registryBytes
    else:
      item.retained=newOutletRegistry()
      item.currentPage=""
      item.currentRetention=PageRetention.retainState
      item.registryBytes=0
  item.bytes=descriptionBytes(desc,path)+item.registryBytes;d.bytes+=item.bytes
  if d.count-d.componentCount>MaxNodes or d.componentCount>MaxNodes or d.bytes>MaxTreeBytes:fail("managed description exceeds node/instance/byte budget")
  d.edits[id]=item
  case desc.kind
  of DescriptionKind.component:
    if old!=nil:
      item.model=old.model
      item.ownedBytes=old.ownedBytes
      item.registration=old.registration
      item.animations=old.animations
      item.animationEpoch=old.animationEpoch
      if not old.active:
        if item.animationEpoch==high(uint64):fail("animation activation exhausted")
        inc item.animationEpoch
        if item.animations.len>0:touchAnimationOwner(d,id)
    else:
      var mount:MountContext
      d.data.states.setPhase(StatePhase.initializing)
      try:
        item.registration=newOwnerRegistration(d.data.tasks,id)
        mount=newMountContext(d.data.states,id,item.registration,d.data.owner.reducedMotionInternal)
        item.model=desc.erased.instantiate(mount)
      finally:
        # Close the accounting frame on both the success and the exception exit;
        # the readonly scalar is read once after the frame is closed.
        if mount!=nil:
          sealMountContext(mount)
          item.animations=mount.animationBindingsInternal()
          if item.animations.len>0:touchAnimationOwner(d,id)
          for binding in item.animations:
            d.newAnimations.add(OwnedAnimation(owner:id,binding:binding))
        d.data.states.setPhase(StatePhase.idle)
      item.ownedBytes=ownedDescriptionBytes(mount)
      item.animationEpoch=1
    # Owned configuration/description bytes are charged once, before children.
    if item.ownedBytes!=0:
      if item.ownedBytes > MaxTreeBytes - d.bytes:
        fail("managed description exceeds node/instance/byte budget")
      d.bytes+=item.ownedBytes
      item.bytes+=item.ownedBytes
    if old!=nil and old.active and id notin d.dirty and desc.erased.equalProps(old.description.erased):
      item.children=old.children
      return id
    d.computed.incl(id)
    inc d.measurements.componentRenders
    d.data.states.setPhase(StatePhase.rendering)
    var output:UiDescription
    try:
      let data=d.data
      output=desc.erased.render(renderContextInternal(data.states,d.attempt,id,data.owner.applicationTheme,
        proc(owner:uint64)=data.invalid.incl(owner)),item.model)
    finally:d.data.states.setPhase(StatePhase.idle)
    let previous=if old==nil or old.children.len==0:0'u64 else:old.children[0]
    item.children= @[d.reconcile(output,previous,id,id,parentHost,path & d.data.typeSegment(desc.erased) & "/r/" & segment(output,0),depth+1)]
    let root=d.hostRoot(id)
    if old==nil or root!=oldRoot or d.globalRefresh:
      d.changes.boundaries.add(HostBoundary(id:id,root:root,parent:owner))
  of DescriptionKind.host:
    item.handle=if old==nil or old.handle==NoHandle:d.data.reconciler.reserveHandle() else:old.handle
    let node=desc.hostNode
    item.description=desc.hostOnly()
    var props:HostProps
    var reusedProps=false
    var skipUpsert=false
    var acceptedChildren:seq[NodeHandle]
    if old!=nil and d.data.policy==hostCompatible:
      let base=d.data.instances.getOrDefault(oldId)
      if base!=nil and base.description.kind==DescriptionKind.host and
          base.description.hostNode==old.description.hostNode and
          sameSimpleHost(old.description.hostNode,node):
        var accepted=d.data.reconciler.record(old.handle)
        if accepted.isSome:
          let saved=accepted.get
          if saved.row.isNone:
            props=saved.props
            reusedProps=true
            if base==old and node.canvasFrame.isNone and not old.presentation.active and
                old.handle==saved.handle and old.active and
                old.parent==parent and old.owner==owner and old.depth==depth and
                old.siblingIndex==siblingIndex and old.path==path and
                saved.parent==parentHost and saved.nodeId==path and
                saved.kind==node.kind and saved.boundaryId==owner and
                props.eventMask==0:
              skipUpsert=true
              acceptedChildren=d.data.reconciler.children(old.handle)
    if not reusedProps:
      props=normalizeHostProps(node,d.data.policy)
    if node.canvasFrame.isSome:
      let previous=if old==nil:CanvasPresentationInternal() else:old.presentation
      item.presentation=retargetCanvasPresentationInternal(previous,node.canvasFrame.get,
        d.data.owner.reducedMotionInternal,old!=nil and not old.active,
        forbidRetarget=d.data.presentationFrame.isSome)
      if previous.active or item.presentation.active:touchPresentationOwner(d,id)
      let extra=item.presentation.extraBytesInternal
      if extra>MaxTreeBytes-d.bytes:fail("Canvas presentation exceeds managed byte budget")
      item.bytes+=extra;d.bytes+=extra
      props.canvas=some(item.presentation.frameInternal)
    inc d.measurements.normalizedHosts
    if not skipUpsert:
      d.changes.upserts.add(HostRecord(handle:item.handle,parent:parentHost,nodeId:path,
        kind:node.kind,props:props,boundaryId:owner))
    if node.kind==NodeKind.virtualList:
      d.data.hasVirtualList=true
      if node.listSource==nil:fail("virtual list has no source")
      if old!=nil and old.description.hostNode.listSource==node.listSource:
        item.rows=old.rows;item.children=old.children;item.rowClock=old.rowClock
      elif old!=nil:
        let refreshRows = desc.updatesRowsByKeyInternal and old.description.updatesRowsByKeyInternal
        var indices:seq[int]
        var lookup:Table[string,int]
        for i in 0..<node.listSource.len:lookup[node.listSource.itemKey(i)]=i
        for child in old.children:
          let previous=d.current(child)
          if previous!=nil and previous.rowIndex>=0:
            let key=old.description.hostNode.listSource.itemKey(previous.rowIndex)
            if lookup.hasKey(key):
              indices.add(lookup.getOrDefault(key))
              if refreshRows: item.rows[key]=old.rows[key]
        for key,slot in old.rows:
          if key notin item.rows:d.erase(slot.id)
        d.materializeList(item,0,0,indices,refreshRows)
      return id
    var previous:Table[string,uint64]
    if old!=nil:
      for i,childId in old.children:
        let child=d.current(childId)
        if child!=nil:previous[segment(child.description,i)]=childId
    var seen:HashSet[string]
    var order:seq[NodeHandle]
    for i,child in desc.children:
      let part=segment(child,i)
      if part in seen:fail("duplicate sibling key")
      seen.incl(part)
      let childId=d.reconcile(child,previous.getOrDefault(part),id,owner,item.handle,path & "/" & part,depth+1,i)
      item.children.add(childId)
      order.add(d.hostRoot(childId))
    for part,childId in previous:
      if part notin seen:d.erase(childId)
    if skipUpsert and item.children==old.children and
        order==acceptedChildren and item.bytes==old.bytes:
      # The accepted static host description is equivalent and its child
      # identity order is unchanged; keep the accepted instance untouched.
      d.edits.del(id)
      return id
    d.changes.children.add(HostChildren(parent:item.handle,children:order))
  of DescriptionKind.pageOutlet:
    let spec=desc.outletSpec
    item.outlet=spec
    let built=spec.build()
    if built==nil:fail("page outlet build returned nil")
    let pagePath=path & "/p:" & $spec.page.len & ":" & spec.page
    var registryOwned=old==nil
    let registryStart=item.registryBytes
    template ownRegistry() =
      if not registryOwned:
        item.retained=cloneOutletRegistry(item.retained);registryOwned=true
    var childId:uint64
    if item.currentPage==spec.page and item.children.len>0:
      childId=d.reconcile(built,item.children[0],id,owner,parentHost,pagePath,depth+1)
    else:
      if item.currentPage.len>0 and item.children.len>0:
        let leaving=item.children[0]
        if item.currentRetention==PageRetention.disposeOnLeave:
          d.erase(leaving)
          if item.retained.getOrDefault(item.currentPage)!=0:
            ownRegistry()
            let removed=item.currentPage
            item.retained.del(removed)
            item.registryBytes-=outletRegistrationBytes(removed)
            when defined(leafProtocolProbes):inc outletRegistryEdits
        else:
          d.deactivate(leaving)
      let existing=item.retained.getOrDefault(spec.page)
      childId=d.reconcile(built,existing,id,owner,parentHost,pagePath,depth+1)
    # The registry keeps every visited page (active or inactive). An absent key
    # adds one entry charge; an existing page whose root id is replaced keeps
    # the same registry entry and only updates its value.
    let previous=item.retained.getOrDefault(spec.page)
    if previous!=childId:
      ownRegistry()
      item.retained[spec.page]=childId
      if previous==0:
        item.registryBytes+=outletRegistrationBytes(spec.page)
      when defined(leafProtocolProbes):inc outletRegistryEdits
    item.currentPage=spec.page
    item.currentRetention=spec.retention
    item.children= @[childId]
    # The registry byte charge is cached on the instance and adjusted only when
    # a registration is added or removed, so warm revisits scan no keys.
    let registryDelta=item.registryBytes-registryStart
    if registryDelta!=0:
      item.bytes+=registryDelta
      d.bytes+=registryDelta
      if d.bytes>MaxTreeBytes:fail("managed description exceeds node/instance/byte budget")
  id
proc repairAncestors(d:ManagedDriver,id:uint64)=
  var child=id
  var item=d.current(id)
  var parent=if item==nil:0'u64 else:item.parent
  while parent!=0:
    let ancestor=d.current(parent)
    if ancestor==nil:return
    case ancestor.description.kind
    of DescriptionKind.host:
      var order:seq[NodeHandle]
      for child in ancestor.children:order.add(d.hostRoot(child))
      var replaced=false
      for existing in d.changes.children.mitems:
        if existing.parent==ancestor.handle:existing.children=order;replaced=true
      if not replaced:d.changes.children.add(HostChildren(parent:ancestor.handle,children:order))
      return
    of DescriptionKind.component:
      d.changes.boundaries.add(HostBoundary(id:parent,root:d.hostRoot(child),parent:ancestor.owner))
    of DescriptionKind.pageOutlet:discard
    child=parent;parent=ancestor.parent
proc retainedDescription(d:ManagedDriver,id:uint64):UiDescription=
  let item=d.current(id)
  case item.description.kind
  of DescriptionKind.component:return item.description
  of DescriptionKind.pageOutlet:
    if item.children.len==0:fail("page outlet has no active page")
    let active=d.retainedDescription(item.children[0])
    var spec=item.description.outletSpec
    spec.build=proc():UiDescription=active
    return pageOutlet(spec,item.description.key)
  of DescriptionKind.host:
    var children:seq[UiDescription]
    for child in item.children:children.add(d.retainedDescription(child))
    hostShell(item.description.hostNode,children)
proc deactivate(d:ManagedDriver,id:uint64)=
  let old=d.current(id)
  if old==nil or not old.active:return
  case old.description.kind
  of DescriptionKind.component:
    if old.animations.len>0:touchAnimationOwner(d,id)
  of DescriptionKind.host:
    if old.presentation.active:touchPresentationOwner(d,id)
  of DescriptionKind.pageOutlet:discard
  let item=old.copyInstance()
  item.active=false
  for child in item.children:d.deactivate(child)
  case item.description.kind
  of DescriptionKind.host:
    if item.handle!=NoHandle:d.changes.removals.add(item.handle)
    item.handle=NoHandle
  of DescriptionKind.component:
    d.changes.boundaries.add(HostBoundary(id:id))
  of DescriptionKind.pageOutlet:discard
  d.edits[id]=item
proc materializeList(d:ManagedDriver,item:Instance,first,finish:int,protected:seq[int],
    refreshRows:bool)=
  d.data.hasVirtualList=true
  let source=item.description.hostNode.listSource
  if source==nil or first<0 or finish<first or finish>source.len:fail("invalid list viewport")
  var active:HashSet[int]
  if not refreshRows:
    for i in max(0,first-source.overscan)..<min(source.len,finish+source.overscan):active.incl(i)
  # A keyed source refresh carries forward only the previous viewport's keys.
  for i in protected:
    if i<0 or i>=source.len:fail("invalid protected row")
    active.incl(i)
  var indices:seq[int]
  for i in active:indices.add(i)
  indices.sort()
  inc item.rowClock
  var children:seq[uint64]
  var handles:seq[NodeHandle]
  for index in indices:
    let key=source.itemKey(index)
    var slot=item.rows.getOrDefault(key)
    let old=d.current(slot.id)
    if refreshRows or old==nil or not old.active:
      let description=if refreshRows or old==nil:item.description.buildDescriptionRow(index)
        else:d.retainedDescription(old.id)
      slot.id=d.reconcile(description,slot.id,item.id,item.owner,item.handle,
        item.path & "/item/k:" & $key.len & ":" & key,item.depth+1,index)
    let row=d.current(slot.id).copyInstance()
    row.rowIndex=index
    d.edits[slot.id]=row
    slot.index=index;slot.used=item.rowClock
    item.rows[key]=slot
    children.add(slot.id);handles.add(d.hostRoot(slot.id))
  for oldId in item.children:
    if oldId notin children:d.deactivate(oldId)
  item.children=children
  var warm:seq[(string,RowSlot)]
  for key,slot in item.rows:
    if slot.index notin active:warm.add((key,slot))
  warm.sort(proc(a,b:(string,RowSlot)):int=cmp(a[1].used,b[1].used))
  let limit=max(128,active.len)
  for i in 0..<max(0,item.rows.len-limit):
    let (key,slot)=warm[i]
    d.erase(slot.id);item.rows.del(key)
  d.edits[item.id]=item
  d.changes.children.add(HostChildren(parent:item.handle,children:handles))
when defined(leafProtocolProbes):
  var outletIndexLookups*:uint64
  var outletIndexEdits*:uint64
proc prepareAccepted(d:ManagedDriver)

proc prepareOutlets(d:ManagedDriver)=
  ## Incremental router-identity overlay. Only tokens touched by this candidate
  ## are checked, and only their final owner (or a removal encoded as 0) enters
  ## the delta; an unrelated local update scans or copies no index entries.
  d.outletRemovals.setLen(0)
  d.outletUpserts.setLen(0)
  var touched:HashSet[uint64]
  var candidateOwners:Table[uint64,uint64]
  for id,item in d.edits:
    let accepted=d.data.instances.getOrDefault(id)
    if accepted!=nil and accepted.description.kind==DescriptionKind.pageOutlet:
      touched.incl(accepted.outlet.routerId)
    if item!=nil and item.description.kind==DescriptionKind.pageOutlet:
      let token=item.outlet.routerId
      touched.incl(token)
      if candidateOwners.hasKey(token) and candidateOwners[token]!=id:
        fail("duplicate page outlet route identity")
      candidateOwners[token]=id
  if touched.len==0:return
  for token in touched:
    var owner=0'u64
    if candidateOwners.hasKey(token):owner=candidateOwners[token]
    when defined(leafProtocolProbes):inc outletIndexLookups
    let acceptedOwner=d.data.outlets.getOrDefault(token)
    if acceptedOwner!=0:
      let survivor=d.current(acceptedOwner)
      if survivor!=nil and survivor.description.kind==DescriptionKind.pageOutlet and survivor.outlet.routerId==token:
        if owner!=0 and owner!=acceptedOwner:fail("duplicate page outlet route identity")
        if owner==0:owner=acceptedOwner
    if owner==0:d.outletRemovals.add(token)
    else:d.outletUpserts.add((token,owner))
    when defined(leafProtocolProbes):inc outletIndexEdits
proc prepareLifecycle(d:ManagedDriver)=
  type OrderedTransition=object
    registration:OwnerRegistration
    kind:LifecyclePhase
    depth:int
    ranks:seq[int]
    path:string
    active:bool
  var ordered:seq[OrderedTransition]
  var registrations:seq[OwnerRegistration]
  for id,item in d.edits:
    let old=d.data.instances.getOrDefault(id)
    if item!=nil and item.description.kind==DescriptionKind.component and old==nil:
      registrations.add(item.registration)
    var source:Instance
    var kind:LifecyclePhase
    var entering=false
    if old!=nil and old.description.kind==DescriptionKind.component:
      if item==nil:source=old;kind=LifecyclePhase.dispose
      elif old.active and not item.active:source=old;kind=LifecyclePhase.deactivate
      elif not old.active and item.active:source=item;kind=LifecyclePhase.activate;entering=true
    elif old==nil and item!=nil and item.description.kind==DescriptionKind.component:
      source=item;kind=LifecyclePhase.mount;entering=true
    # Newly created and erased in this overlay has no accepted owner and no
    # final instance: neither its registration nor a cleanup event escapes.
    if source==nil:continue
    var ranks:seq[int]
    var ancestor=source
    while ancestor!=nil:
      ranks.add(ancestor.siblingIndex)
      if ancestor.parent==0:break
      ancestor=if entering:d.current(ancestor.parent) else:d.data.instances.getOrDefault(ancestor.parent)
    ranks.reverse()
    ordered.add(OrderedTransition(registration:source.registration,kind:kind,
      depth:source.depth,ranks:move(ranks),path:source.path,active:item!=nil and item.active))
  ordered.sort(proc(a,b:OrderedTransition):int=
    let aEnter=a.kind in {LifecyclePhase.mount,LifecyclePhase.activate}
    let bEnter=b.kind in {LifecyclePhase.mount,LifecyclePhase.activate}
    result=cmp(aEnter,bEnter)
    if result==0:result=(if aEnter:cmp(a.depth,b.depth) else:cmp(b.depth,a.depth))
    if result==0:
      for i in 0..<min(a.ranks.len,b.ranks.len):
        result=cmp(a.ranks[i],b.ranks[i])
        if result!=0:break
    if result==0:result=cmp(a.ranks.len,b.ranks.len)
    # Retained pages share a child slot but have distinct stable page paths.
    if result==0:result=cmp(a.path,b.path))
  var transitions:seq[OwnerTransition]
  for i,transition in ordered:
    transitions.add(ownerTransitionInternal(transition.registration,transition.kind,transition.depth,uint64(i),transition.active))
  if d.taskAttempt!=nil:d.data.tasks.rejectTasks(d.taskAttempt)
  d.taskAttempt=d.data.tasks.prepareTasks(d.data.owner.acceptedRevision+1,transitions,registrations,d.taskFrame)
  if d.taskAttempt.preparedTaskBytesInternal > MaxTreeBytes-d.bytes:
    fail("managed description and pending lifecycle events exceed 16 MiB")

proc collectRowLists(d:ManagedDriver): HashSet[uint64] =
  ## Instance ids of every active virtual list on an edited instance's ancestor
  ## chain (candidate view; a removed edit falls back to the accepted instance).
  ## Only changed paths are walked: no whole-store scan, no snapshot export.
  if not d.data.hasVirtualList: return
  for id in d.edits.keys:
    var item = d.current(id)
    if item == nil: item = d.data.instances.getOrDefault(id)
    var depth = 0
    while item != nil:
      if item.active and item.description.kind == DescriptionKind.host and
          item.description.hostNode.kind == NodeKind.virtualList:
        result.incl(item.id)
      if item.parent == 0: break
      inc depth
      if depth > MaxDepth: fail("row binding ancestor depth exceeded")
      item = d.current(item.parent)

proc prepareRowBindings(d:ManagedDriver,
                        upserts: var seq[HostRecord],
                        upsertIndex: var Table[NodeHandle,int]) =
  ## Fill the typed row sidecar for every list row root this candidate changes.
  ## Bindings come from the candidate active children, the real host root and
  ## the candidate ListSource: never from node ids, an active sibling index or a
  ## Runtime snapshot. Local render output defaults to `row = none`, so unchanged
  ## roots keep their accepted binding and only real differences touch records.
  let lists = d.collectRowLists()
  if lists.len == 0: return
  var bindings: Table[NodeHandle,NativeRowBinding]
  var attached: Table[NodeHandle,HashSet[NodeHandle]]
  for listId in lists:
    let listItem = d.current(listId)
    if listItem == nil or not listItem.active: continue
    let listHandle = listItem.handle
    if listHandle == NoHandle: continue
    let source = listItem.description.hostNode.listSource
    if source == nil: fail("virtual list has no source")
    var roots: HashSet[NodeHandle]
    for childId in listItem.children:
      let rowItem = d.current(childId)
      if rowItem == nil or not rowItem.active: continue
      let root = d.hostRoot(childId)
      if root == NoHandle: continue
      let itemIndex = rowItem.rowIndex
      if itemIndex < 0 or itemIndex >= source.len:
        fail("row index outside the list source")
      if bindings.hasKey(root): fail("duplicate row root binding")
      bindings[root] = NativeRowBinding(listHandle: listHandle,
        sourceGeneration: source.generation, itemIndex: itemIndex,
        itemKey: source.itemKey(itemIndex))
      roots.incl(root)
    attached[listHandle] = roots
  for record in upserts.mitems:
    let handle = record.handle
    if bindings.hasKey(handle):
      record.row = some(bindings[handle])
    elif record.row.isSome and attached.hasKey(record.row.get.listHandle) and
        handle notin attached[record.row.get.listHandle]:
      # Left the list in this candidate: never publish a stale row binding.
      record.row = none(NativeRowBinding)
  for handle, binding in bindings:
    if upsertIndex.hasKey(handle): continue
    var record:HostRecord
    if d.data.reconciler.bindAcceptedRow(handle,binding,record):
      upsertIndex[handle] = upserts.len
      upserts.add(move(record))

template compactLastWrite[T,K](items: var seq[T], index: var Table[K,int],
    excluded: HashSet[K], keyField: untyped) =
  ## Move unique kept items to contiguous slots in place, keeping the last
  ## value for a repeated key and following the actual compacted slot.
  block:
    var write=0
    for i in 0..<items.len:
      let key=items[i].keyField
      if key notin excluded:
        let slot=index.getOrDefault(key,-1)
        if slot>=0:
          items[slot]=move(items[i])
        else:
          if write!=i: items[write]=move(items[i])
          index[key]=write
          inc write
    items.setLen(write)

proc prepareHost(d:ManagedDriver)=
  d.prepareOutlets()
  d.prepareLifecycle()
  var removed:HashSet[NodeHandle]
  for handle in d.changes.removals: removed.incl(handle)
  # Deduplicate the candidate's own contiguous batches in place. Only the
  # small handle-to-slot index is table-backed; the wide HostRecord values stay
  # in their candidate-owned sequence for planDelta to borrow.
  var upsertIndex:Table[NodeHandle,int]
  compactLastWrite(d.changes.upserts, upsertIndex, removed, handle)
  var orderIndex:Table[NodeHandle,int]
  compactLastWrite(d.changes.children, orderIndex, removed, parent)
  var boundaryIndex:Table[uint64,int]
  var noRemovedBoundaries:HashSet[uint64]
  compactLastWrite(d.changes.boundaries, boundaryIndex, noRemovedBoundaries, id)
  var acceptedRemovals:seq[NodeHandle]
  for handle in removed:
    if d.data.reconciler.hasRecord(handle):acceptedRemovals.add(handle)
  d.prepareRowBindings(d.changes.upserts,upsertIndex)
  # planDelta borrows the pending sequences; only the filtered accepted removals
  # need to be swapped in temporarily. Keep the raw pending removals (including
  # created-then-removed handles) for a later viewport preparation in the same
  # commit.
  var pendingRemovals=move(d.changes.removals)
  d.changes.removals=move(acceptedRemovals)
  try:
    d.hostPlan=d.data.reconciler.planDelta(d.changes,d.data.owner.acceptedRevision+1)
  finally:
    d.changes.removals=move(pendingRemovals)
  d.data.reconciler.validate(d.hostPlan)
  d.data.states.validateAttempt(d.attempt)
  d.prepareAccepted()
  d.exported=none(Snapshot)
proc prepareAccepted(d:ManagedDriver)=
  ## Prepare every accepted-map delta for this candidate. Allocations and any
  ## capacity growth happen here; `publish` only moves prepared values.
  let data=d.data
  var instanceRemovals:seq[uint64]
  var instanceUpserts:seq[(uint64,Instance)]
  var indexRemovals:seq[string]
  var indexUpserts:seq[(string,uint64)]
  # Key summaries are touched by a handful of host edits per local commit; a
  # linear scratch list stays allocation-light without a per-commit hash map.
  # A large delta crosses the threshold and uses a transient local index.
  var keyDeltas:seq[KeyDelta]
  var keyIndex:Table[string,int]
  var removedOwners:seq[uint64]
  # Large candidates (initial mount or viewport churn) get an identity index;
  # ordinary local commits keep the allocation-free linear check.
  var createdSet:HashSet[uint64]
  if d.created.len>32:
    for id in d.created:createdSet.incl(id)
  for id,item in d.edits:
    let old=data.instances.getOrDefault(id)
    let oldHost=old!=nil and old.description.kind==DescriptionKind.host and old.active
    let newHost=item!=nil and item.active and item.description.kind==DescriptionKind.host
    let samePath=oldHost and newHost and item.id==id and item.path==old.path
    let oldKey=if oldHost:old.description.key else:""
    let newKey=if newHost:item.description.key else:""
    let sameKey=oldHost and newHost and oldKey==newKey
    if oldHost and not samePath:
      indexRemovals.add(old.path)
    if oldHost and not sameKey and oldKey.len>0:
      bumpKeyDelta(keyDeltas,keyIndex,oldKey,-1,id)
    if item==nil:
      instanceRemovals.add(id)
      # Accepted component owners and components created then erased inside
      # this same candidate own State that must leave the accepted store.
      let createdNow = if createdSet.len>0: id in createdSet else: id in d.created
      if (old!=nil and old.description.kind==DescriptionKind.component) or
          (old==nil and createdNow):
        removedOwners.add(id)
    else:
      instanceUpserts.add((id,item))
      if newHost:
        let existing=data.index.getOrDefault(item.path)
        if existing!=0 and existing!=id and not d.edits.hasKey(existing):
          fail("duplicate accepted node path")
        if not samePath:
          indexUpserts.add((item.path,id))
        if newKey.len>0 and not sameKey:
          bumpKeyDelta(keyDeltas,keyIndex,newKey,1,id)
  var keyRemovals:seq[string]
  var keyUpserts:seq[(string,KeySummary)]
  for delta in keyDeltas:
    let base=data.keys.getOrDefault(delta.key)
    let finalCount=base.count+delta.count
    if finalCount<0:fail("node key summary underflow")
    if finalCount==0:keyRemovals.add(delta.key)
    else:keyUpserts.add((delta.key,KeySummary(count:finalCount,
      xorId:base.xorId xor delta.xorId)))
  var animationRetire:seq[AnimationBinding]
  for owner in removedOwners:
    let old=data.instances.getOrDefault(owner)
    if old!=nil:
      for binding in old.animations:animationRetire.add(binding)
  for entry in d.newAnimations:
    if d.current(entry.owner)==nil:animationRetire.add(entry.binding)
  var retire:seq[PreparedOwnerDisposal]
  if removedOwners.len>0:
    retire.add(data.states.prepareDisposeOwners(removedOwners))
  var outletRemovals=move(d.outletRemovals)
  var outletUpserts=move(d.outletUpserts)
  var activeAnimationsChanged, presentationOwnersChanged=false
  let activeAnimations=prepareActiveAnimations(d,activeAnimationsChanged)
  let presentationOwners=prepareActivePresentationOwners(d,presentationOwnersChanged)
  d.commit=PreparedCommit(editEpoch:d.editEpoch,candidate:d.hostPlan,
    instancePatch:data.instances.preparePatch(instanceRemovals,instanceUpserts,
      max(MaxNodes*2,data.instances.len)),
    indexPatch:data.index.preparePatch(indexRemovals,indexUpserts,
      max(MaxNodes*2,data.index.len)),
    keyPatch:data.keys.preparePatch(keyRemovals,keyUpserts,
      max(MaxNodes*2,data.keys.len)),
    outletPatch:data.outlets.preparePatch(outletRemovals,outletUpserts,
      max(MaxNodes,data.outlets.len)),
    stateRetire:retire,animationRetire:animationRetire,
    activeAnimations:activeAnimations,presentationOwners:presentationOwners,
    activeAnimationsChanged:activeAnimationsChanged,
    presentationOwnersChanged:presentationOwnersChanged,
    stateAttempt:d.attempt,taskAttempt:d.taskAttempt)

proc discardPreparedCommit(d:ManagedDriver) {.raises:[].}=
  let commit=d.commit
  if commit==nil:return
  d.data.reconciler.discardCandidate(commit.candidate)
  discardPrepared(commit.instancePatch)
  discardPrepared(commit.indexPatch)
  discardPrepared(commit.keyPatch)
  discardPrepared(commit.outletPatch)
  for plan in commit.stateRetire:discardDisposeOwner(plan)
  if d.taskAttempt!=nil:d.data.tasks.rejectTasks(d.taskAttempt)
  d.commit=nil

method stage*(base:ManagedDriver,forceRoot:bool):RuntimeDriver=
  let data=base.data
  let forceRoot=forceRoot or data.forceRoot
  data.forceRoot=false
  let queued=data.states.pendingOwners()
  if not forceRoot and queued.len==0 and data.invalid.len==0 and not data.tasks.hasTaskIntents and not data.presentationFrameDue:return nil
  let d=ManagedDriver(data:data,count:data.count,componentCount:data.componentCount,bytes:data.bytes,root:data.root,globalRefresh:forceRoot,editEpoch:base.editEpoch)
  try:
    d.taskFrame=data.tasks.sealTaskIntentsInternal()
    d.attempt=data.states.beginAttempt()
    d.dirty=data.invalid
    data.invalid.clear()
    for owner in d.attempt.dirtyOwners:d.dirty.incl(owner)
    if forceRoot or data.root==0:
      d.dirty.incl(data.root)
      d.root=d.reconcile(data.rootDescription,data.root,0,0,NoHandle,"root",0)
    var dirty:seq[uint64]
    for id in d.dirty:dirty.add(id)
    dirty.sort(proc(a,b:uint64):int=
      let first=data.instances.getOrDefault(a)
      let second=data.instances.getOrDefault(b)
      cmp(if first==nil:0 else:first.depth,if second==nil:0 else:second.depth))
    for id in dirty:
      let item=d.current(id)
      # A parent render or forceRoot reconcile can already mark this dirty child
      # computed before its own turn; touch it before the computed skip so its
      # attempted playing state is never lost from the active index.
      if item!=nil and item.active and item.description.kind==DescriptionKind.component and item.animations.len>0:
        touchAnimationOwner(d,id)
      if id in d.computed:continue
      if item==nil or not item.active:continue
      let before=d.hostRoot(id)
      discard d.reconcile(item.description,id,item.parent,item.owner,item.parentHost,item.path,item.depth,item.siblingIndex)
      if d.hostRoot(id)!=before:d.repairAncestors(id)
    if data.presentationFrame.isSome:
      # Same attempt as sampled tween State. No view runs for unchanged owners.
      # The accepted presentation index avoids a full instance scan per frame;
      # candidate edits can still introduce a presentation in this commit.
      template advancePresentation(id:uint64) =
        let current=d.current(id)
        if current!=nil and current.active and current.presentation.active:
          let item=current.copyInstance()
          let oldExtra=item.presentation.extraBytesInternal
          item.presentation=advanceCanvasPresentationInternal(item.presentation,data.presentationFrame.get)
          let extra=item.presentation.extraBytesInternal
          if extra>MaxTreeBytes-(d.bytes-oldExtra):fail("Canvas presentation exceeds managed byte budget")
          item.bytes+=extra-oldExtra;d.bytes+=extra-oldExtra
          d.edits[id]=item
          var props=normalizeHostProps(item.description.hostNode,data.policy)
          props.canvas=some(item.presentation.frameInternal)
          inc d.measurements.normalizedHosts
          touchPresentationOwner(d,id)
          d.changes.upserts.add(HostRecord(handle:item.handle,parent:item.parentHost,nodeId:item.path,
            kind:item.description.hostNode.kind,props:props,boundaryId:item.owner))
      for id in data.presentationOwners:advancePresentation(id)
      for id,item in d.edits:
        if item!=nil and item.active and item.presentation.active and not containsSorted(data.presentationOwners,id):
          advancePresentation(id)
    if data.root==0:
      let config=data.owner.applicationConfig
      d.changes.window=some(HostWindow(title:config.title,width:config.width,height:config.height))
    d.metadataOnly=d.edits.len==0 and d.changes.upserts.len==0 and d.changes.removals.len==0
    d.prepareHost()
    result=d
  except CatchableError:
    d.reject()
    raise
method stageViewport*(base:ManagedDriver,key:string,first,finish:int,protected:seq[int]):RuntimeDriver=
  var d=base
  if d.commit==nil:
    let staged=base.stage(false)
    if staged!=nil:d=ManagedDriver(staged)
    else:
      d=ManagedDriver(data:base.data,count:base.data.count,componentCount:base.data.componentCount,bytes:base.data.bytes,root:base.data.root,editEpoch:base.editEpoch)
      d.taskFrame=d.data.tasks.sealTaskIntentsInternal()
      d.attempt=d.data.states.beginAttempt()
  else:
    # A second viewport edit invalidates the previously sealed patch: discard
    # it and prepare again from the same accepted maps.
    d.discardPreparedCommit()
    inc d.editEpoch
  try:
    var target:Instance
    for item in d.edits.values:
      if item!=nil and item.description.kind==DescriptionKind.host and (item.path==key or item.description.key==key):target=item
    if target==nil:
      var id=d.data.index.getOrDefault(key)
      if id==0:
        let summary=d.data.keys.getOrDefault(key)
        if summary.count==0:fail("unknown list")
        if not summary.isUnique:fail("ambiguous list")
        id=summary.uniqueId
      target=d.current(id)
    if target==nil or target.description.hostNode.kind!=NodeKind.virtualList:fail("not a virtual list")
    target=target.copyInstance()
    d.metadataOnly=false
    d.materializeList(target,first,finish,protected)
    d.prepareHost()
    result=d
  except CatchableError:
    d.reject()
    raise
method publish*(d:ManagedDriver) {.raises:[].}=
  let commit=d.commit
  if commit==nil:return
  let data=d.data
  when defined(leafProtocolProbes) and defined(nimAllocStats):
    let before=probeAllocCount()
  # Move-only publication of every prepared accepted patch. Replaced values
  # are retired inside the patches and released by `finishCommit` once the
  # whole Runtime/State/host/revision acceptance has completed. The epoch was
  # validated before the external apply; a mismatch here is a fail-stop defect.
  doAssert commit.editEpoch==d.editEpoch, "managed commit epoch mismatch"
  data.instances.publishValidated(commit.instancePatch)
  data.index.publishValidated(commit.indexPatch)
  data.keys.publishValidated(commit.keyPatch)
  data.reconciler.publish(commit.candidate)
  data.states.publishAttempt(commit.stateAttempt)
  for plan in commit.stateRetire:publishDisposeOwner(plan)
  data.tasks.publishTasks(commit.taskAttempt)
  data.outlets.publishValidated(commit.outletPatch)
  if commit.activeAnimationsChanged:
    data.activeAnimations=move(commit.activeAnimations)
  if commit.presentationOwnersChanged:
    data.presentationOwners=move(commit.presentationOwners)
  commit.published=true
  when defined(leafProtocolProbes) and defined(nimAllocStats):
    managedPublishAllocations=probeAllocCount()-before
  data.root=d.root;data.count=d.count;data.componentCount=d.componentCount;data.bytes=d.bytes
  if not d.metadataOnly:
    data.snapshotValid=d.exported.isSome
    if d.exported.isSome:data.snapshot=d.exported.get
  let h=commit.candidate.stats
  data.totals.componentRenders+=d.measurements.componentRenders
  data.totals.normalizedHosts+=d.measurements.normalizedHosts
  data.totals.visitedHosts+=h.visitedHosts
  data.totals.indexEdits+=h.indexEdits
  data.totals.ops+=h.ops
  d.edits.clear();d.changes=default(HostChanges);d.attempt=nil;d.hostPlan=nil
  d.created.setLen(0);d.newAnimations.setLen(0);d.computed.clear();d.dirty.clear()
  d.taskAttempt=nil
  d.taskFrame=nil
  d.outletRemovals.setLen(0);d.outletUpserts.setLen(0)

method validateCommit*(d:ManagedDriver)=
  ## Apply-time validation: a sealed commit must still belong to this driver
  ## epoch and every prepared accepted-map patch must match the live map.
  let commit=d.commit
  if commit==nil:return
  if commit.editEpoch!=d.editEpoch:fail("stale prepared commit epoch")
  let data=d.data
  data.reconciler.validate(commit.candidate)
  if commit.instancePatch!=nil:data.instances.validatePrepared(commit.instancePatch)
  if commit.indexPatch!=nil:data.index.validatePrepared(commit.indexPatch)
  if commit.keyPatch!=nil:data.keys.validatePrepared(commit.keyPatch)
  if commit.outletPatch!=nil:data.outlets.validatePrepared(commit.outletPatch)
  for plan in commit.stateRetire:validateDisposeOwner(plan)
  if commit.stateAttempt!=nil:data.states.validateAttempt(commit.stateAttempt)
  if commit.taskAttempt!=nil:data.tasks.validateTaskPatch(commit.taskAttempt)

method finishCommit*(d:ManagedDriver) {.raises:[].}=
  ## Whole commit accepted (revision/State/host/tasks). Still inside the
  ## Runtime reentry guard, release retired values and finished attempts.
  let commit=d.commit
  if commit==nil or not commit.published:return
  for binding in commit.animationRetire:retireAnimationBindingInternal(binding)
  d.data.reconciler.finishPublish(commit.candidate)
  finishPublished(commit.instancePatch)
  finishPublished(commit.indexPatch)
  finishPublished(commit.keyPatch)
  finishPublished(commit.outletPatch)
  for plan in commit.stateRetire:finishDisposeOwner(plan)
  if commit.stateAttempt!=nil:d.data.states.finishAttempt(commit.stateAttempt)
  if commit.taskAttempt!=nil:d.data.tasks.finishTasks(commit.taskAttempt)
  commit.stateAttempt=nil
  commit.taskAttempt=nil
  d.commit=nil

method reject*(d:ManagedDriver) {.raises:[].}=
  d.discardPreparedCommit()
  d.data.tasks.rejectTaskIntentsInternal(d.taskFrame)
  d.taskFrame=nil
  d.data.tasks.rejectTasks(d.taskAttempt)
  d.taskAttempt=nil
  if d.attempt!=nil:d.data.states.rejectAttempt(d.attempt)
  d.data.states.clearQueued()
  d.data.invalid.clear()
  for entry in d.newAnimations:retireAnimationBindingInternal(entry.binding)
  d.newAnimations.setLen(0)
  for owner in d.created:d.data.states.disposeOwner(owner)
  d.edits.clear();d.attempt=nil;d.hostPlan=nil;d.created.setLen(0)
  d.outletRemovals.setLen(0);d.outletUpserts.setLen(0)
proc lookup(data:ManagedStore,key:string):Instance=
  var id=data.index.getOrDefault(key)
  if id==0:
    let summary=data.keys.getOrDefault(key)
    if summary.count==0:fail("node key not found: " & key)
    if not summary.isUnique:fail("ambiguous key: " & key & "; use full node ID")
    id=summary.uniqueId
  data.instances.getOrDefault(id)
proc exportNode(d:ManagedDriver,id:uint64,rowIndex= -1):MountedNode=
  let item=d.current(id)
  let index=if rowIndex>=0:rowIndex else:item.rowIndex
  case item.description.kind
  of DescriptionKind.component:return d.exportNode(item.children[0],index)
  of DescriptionKind.pageOutlet:
    if item.children.len==0:fail("page outlet has no active page")
    return d.exportNode(item.children[0],index)
  of DescriptionKind.host:
    var children:seq[MountedNode]
    for child in item.children:children.add(d.exportNode(child))
    let node=if item.description.hostNode.canvasFrame.isSome:
      item.description.hostNode.withCanvasPresentationInternal(item.presentation.frameInternal)
      else:item.description.hostNode
    mountedDescription(node,item.path,children,itemIndex=index)
method exportSnapshot*(d:ManagedDriver):Snapshot=
  if d.metadataOnly and d.data.snapshotValid:return d.data.snapshot
  if d.commit!=nil:
    let config=d.data.owner.applicationConfig
    if d.exported.isNone:
      inc d.data.totals.snapshotExports
      d.exported=some(Snapshot(title:config.title,width:config.width,height:config.height,root:d.exportNode(d.root)))
    return d.exported.get
  if not d.data.snapshotValid:
    inc d.data.totals.snapshotExports
    let config=d.data.owner.applicationConfig
    d.data.snapshot=Snapshot(title:config.title,width:config.width,height:config.height,root:d.exportNode(d.data.root))
    d.data.snapshotValid=true
  d.data.snapshot
method find*(d:ManagedDriver,key:string):MountedNode=
  var item:Instance
  try:item=d.current(d.data.lookup(key).id)
  except UiError:
    for edited in d.edits.values:
      if edited!=nil and edited.description.kind==DescriptionKind.host and (edited.path==key or edited.description.key==key):
        if item!=nil:fail("ambiguous key: " & key)
        item=edited
  if item==nil:fail("node key not found: " & key)
  d.exportNode(item.id)
method invokeAccepted*(d:ManagedDriver,key:string,event:Event):bool=
  let node=d.data.lookup(key).description.hostNode
  if node.disabled:return false
  let handler=node.handler(event.kind)
  if handler==nil:fail("node has no handler: " & key)
  handler(event)
  true
method stats*(d:ManagedDriver):PerformanceStats=
  ## mountedNodes keeps the public "host nodes in the accepted tree" meaning;
  ## component instances are structural and reported through renders/bytes.
  PerformanceStats(renders:d.data.totals.componentRenders,builtNodes:d.data.totals.normalizedHosts,
    mountedNodes:d.data.count-d.data.componentCount,
    treeBytes:d.data.bytes+d.data.tasks.pendingTaskBytesInternal)
method configureTaskPumpDriverInternal*(d:ManagedDriver,supported:bool)=
  d.data.tasks.configureTaskServiceInternal(supported)
method retireTaskPoolDriverInternal*(d:ManagedDriver)=
  d.data.tasks.retireTaskPoolServiceInternal()
method finalizeTaskPoolDriverInternal*(d:ManagedDriver)=
  d.data.tasks.finalizeTaskPoolServiceInternal()
method requireCloseAccessInternal*(d:ManagedDriver)=
  d.data.tasks.requireCloseTaskAccessInternal()
method prepareCloseDeferredInternal*(d:ManagedDriver)=
  var owners:seq[Instance]
  for item in d.data.instances.values:
    if item.description.kind==DescriptionKind.component:owners.add(item)
  proc ranks(item:Instance):seq[int]=
    var ancestor=item
    while ancestor!=nil:
      result.add(ancestor.siblingIndex)
      ancestor=d.data.instances.getOrDefault(ancestor.parent)
    result.reverse()
  owners.sort(proc(a,b:Instance):int=
    result=cmp(b.depth,a.depth)
    if result==0:
      let left=ranks(a);let right=ranks(b)
      for i in 0..<min(left.len,right.len):
        result=cmp(left[i],right[i])
        if result!=0:break
      if result==0:result=cmp(left.len,right.len)
    if result==0:result=cmp(a.path,b.path))
  var ordered:seq[OwnerRegistration]
  for item in owners:ordered.add(item.registration)
  d.data.tasks.prepareCloseTaskServiceInternal(ordered)
method invalidateCloseStateInternal*(d:ManagedDriver)=
  d.data.animationsRetired=true
  d.data.animationFinishes.setLen(0)
  d.data.activeAnimations.setLen(0)
  d.data.presentationOwners.setLen(0)
  for item in d.data.instances.values:
    for binding in item.animations:retireAnimationBindingInternal(binding)
  d.data.tasks.invalidateTaskStateInternal()
  d.data.states.clearQueued()
  d.data.invalid.clear()
method retireDeferred*(d:ManagedDriver) {.raises:[].}=
  d.data.tasks.retireTaskService()
method closeDeferred*(d:ManagedDriver)=
  d.data.tasks.closeTaskService()
method deferredRetiredInternal*(d:ManagedDriver):bool=
  d.data.tasks.taskRetiredInternal()
method taskPumpPendingDriverInternal*(d:ManagedDriver):bool=
  let tasks=d.data.tasks
  tasks.taskServicePendingInternal()
method pumpDeferred*(d:ManagedDriver):TaskPumpReport=
  d.data.tasks.pumpTaskService()
method animationPumpPendingDriverInternal*(d:ManagedDriver):bool=
  let data=d.data
  if data.animationsRetired:return false
  if data.animationFinishes.len>0:return true
  for entry in data.activeAnimations:
    when defined(leafProtocolProbes): inc animationPendingEntryChecks
    if entry.binding.playing!=nil and entry.binding.playing():return true
  for owner in data.presentationOwners:
    let item=data.instances.getOrDefault(owner)
    if item!=nil and item.active and item.presentation.active:return true

method pumpAnimationsDriverInternal*(d:ManagedDriver,monotonicMs:float64,visible:bool):AnimationPumpReport=
  let data=d.data
  if data.animationsRetired:return
  let frame=data.animationClock.tick(monotonicMs,visible)
  if not visible:return
  # Only previously accepted facts can call business code, in a later ordinary
  # turn. Every callback gets a fresh owner/generation check after prior turns.
  let pending=move(data.animationFinishes)
  for i,fact in pending:
    let owner=data.instances.getOrDefault(fact.owner)
    let binding=fact.binding
    if owner==nil or not owner.active or binding.validFinish==nil or
        not binding.validFinish(fact.generation) or binding.onFinish==nil:
      inc result.droppedFinishes
      continue
    try:
      data.owner.uiTask(proc()=binding.onFinish())
      inc result.deliveredFinishes
    except CatchableError:
      # This callback was attempted once. Do not replay its nontransactional
      # side effects when its managed State/Host turn is rejected.
      for j in i+1..<pending.len:data.animationFinishes.add(pending[j])
      raise
  if data.animationsRetired:return
  var presentations=0
  for owner in data.presentationOwners:
    let item=data.instances.getOrDefault(owner)
    if item!=nil and item.active:
      presentations+=item.presentation.activePropertyCountInternal
  if data.activeAnimations.len>0 or presentations>0:
    var candidateFinishes:seq[PendingAnimationFinish]
    var sampled=0
    data.presentationFrame=some(frame.activeMs)
    data.presentationFrameDue=presentations>0
    try:
      data.owner.uiTask(proc()=
        for entry in data.activeAnimations:
          when defined(leafProtocolProbes): inc animationStepEntryChecks
          if entry.binding.step==nil:continue
          entry.binding.step(frame.activeMs,entry.epoch)
          inc sampled
          let finish=entry.binding.finish()
          if finish.isSome and entry.binding.onFinish!=nil:
            candidateFinishes.add(PendingAnimationFinish(owner:entry.owner,
              generation:finish.get,binding:entry.binding)))
    finally:
      data.presentationFrame=none(float64)
      data.presentationFrameDue=false
    # No token escapes a failed State/Host attempt.
    for fact in candidateFinishes:data.animationFinishes.add(fact)
    result.sampledAnimations=sampled+presentations
  result.needsFrame=d.animationPumpPendingDriverInternal()

proc componentApplication*(root:UiDescription,title:string,width=640,height=480,
    executionScope:ExecutionScope=nil):Application=
  if root==nil:fail("component application needs a root")
  newDriverApplication(title,width,height,proc(owner:Runtime):RuntimeDriver=
    inc nextManagedId
    let identity=owner.runtimeIdentity
    let data=ManagedStore(owner:owner,states:newStateStore(identity),
      reconciler:newHostReconciler(nextManagedId),rootDescription:root,nextId:1,
      instances:initCommitMap[uint64,Instance](identity),
      index:initCommitMap[string,uint64](identity),
      keys:initCommitMap[string,KeySummary](identity),
      outlets:initCommitMap[uint64,uint64](identity))
    data.tasks=newTaskService(owner,data.states)
    ManagedDriver(data:data),executionScope)
proc managed*(runtime:Runtime):bool=runtime.runtimeDriver of ManagedDriver
proc managedReconciler*(runtime:Runtime):HostReconciler=
  if not runtime.managed:fail("runtime is not managed")
  ManagedDriver(runtime.runtimeDriver).data.reconciler
proc hostCandidate*(runtime:Runtime):HostCandidate=
  if runtime.managed:
    let d=ManagedDriver(runtime.runtimeDriver)
    if d.commit!=nil:return d.commit.candidate
    return d.hostPlan
  nil
proc updateStats*(runtime:Runtime):UpdateStats=
  if runtime.managed:ManagedDriver(runtime.runtimeDriver).data.totals else:default(UpdateStats)
proc invalidateRoot*(runtime:Runtime)=
  if not runtime.managed:fail("invalidateRoot requires managed runtime")
  ManagedDriver(runtime.runtimeDriver).data.forceRoot=true

proc useNativePolicy*(runtime:Runtime,capabilities:BackendCapabilities,mode=compatible):seq[CapabilityIssue]=
  let data=ManagedDriver(runtime.runtimeDriver).data
  for item in data.instances.values:
    if item.description.kind==DescriptionKind.host:
      let node=item.description.hostNode
      let props=normalizeHostProps(node,nativeStrict)
      if capabilities.plainContainerBackground or capabilities.untitledContainersOnly:
        result.add(checkTypedCapabilities(item.path,node.kind,props.normalized,capabilities,mode,
          props.overlay,props.select,props.popover,node.text))
      else:
        result.add(checkTypedCapabilities(item.path,node.kind,props.normalized,capabilities,mode,props.overlay,props.select))
  data.policy=nativeStrict

proc listStats*(runtime:Runtime,key:string):tuple[activeRows,warmRows,instances,activeInstances,eventBindings:int]=
  let d=ManagedDriver(runtime.runtimeDriver)
  let item=d.data.lookup(key)
  result.activeRows=item.children.len
  result.warmRows=item.rows.len-item.children.len
  result.instances=d.data.instances.len
  for instance in d.data.instances.values:
    if instance.active:
      inc result.activeInstances
      if instance.description.kind==DescriptionKind.host:
        let node=instance.description.hostNode
        for kind in EventKind:
          if node.handler(kind)!=nil:inc result.eventBindings

proc recordFfiBytes*(runtime:Runtime,bytes:uint64) {.raises:[].}=
  if runtime.managed:ManagedDriver(runtime.runtimeDriver).data.totals.ffiBytes+=bytes

proc taskServiceInternal*(runtime:Runtime):TaskService=
  if not runtime.managed:fail("Runtime is not managed")
  ManagedDriver(runtime.runtimeDriver).data.tasks
