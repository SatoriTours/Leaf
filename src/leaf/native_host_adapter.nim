## HostBatch -> native delta adapter. Final sibling indices are assigned once;
## accepted entities remain in one persistent CommitMap. The accepted delta and
## its maps are prepared before apply, so accept only moves values into the
## pre-sized maps. A full metadata Table is an explicit compatibility cost for
## backends without acceptedDelta and is built during prepare, never accept.
import std/[tables,sets,algorithm,options]
import ./[core,styles,backend,host_session,commit_map,overlay_protocol]
var nextNativeConsumer:uint64=1000
when defined(leafProtocolProbes):
  var nativeAcceptAllocations*:int

proc probeAllocCount():int=
  when defined(nimAllocStats):
    let stats=getAllocStats()
    for name,value in fieldPairs(stats):
      when name=="allocCount":result=value
  else:0

proc materializeEntities(entities:CommitMap[NodeHandle,MountedEntity]):Table[NodeHandle,MountedEntity]=
  ## Explicit query, fault recovery or opt-in whole-candidate topology check.
  for handle,entity in entities.pairs:result[handle]=entity

proc nativeHostConsumer*(backend:Backend,sessionId=0'u64,
    onAccepted:proc(delta:HostAcceptedDelta) {.closure,raises:[].}=nil,
    onRecover:proc() {.closure.}=nil,
    onFault:proc(reason:string) {.closure,raises:[].}=nil,
    mode=compatible,restoreInitial=true):HostConsumer=
  if backend==nil or backend.prepare==nil or backend.apply==nil:fail("incomplete native consumer")
  var id=sessionId
  if id==0:inc nextNativeConsumer;id=nextNativeConsumer
  var entities=initCommitMap[NodeHandle,MountedEntity](id)
  var ids=initCommitMap[string,NodeHandle](id)
  var removed:seq[NodeHandle]
  var pendingRemovals:seq[NodeHandle]
  var pendingUpserts:seq[MountedEntity]
  var pendingOrders:seq[HostChildOrder]
  var pendingIssues:seq[CapabilityIssue]
  var entityPatch:PreparedMapPatch[NodeHandle,MountedEntity]
  var idPatch:PreparedMapPatch[string,NodeHandle]
  var fullAccepted:Table[NodeHandle,MountedEntity]
  var batch:UpdateBatch
  var visibleAccepted, visibleCandidate: HashSet[NodeHandle]
  var acceptedFills, candidateFills: int
  var applied=false
  # Some hosts dispose an unpublished first mount directly. Once a revision
  # has been accepted, every failed apply must restore the previous tree.
  var canRestore=restoreInitial
  var faulted=false
  result=HostConsumer(sessionId:id)
  let self=result
  result.entityQuery=proc(handle:NodeHandle,value:var MountedEntity):bool {.closure,raises:[].}=
    if entities.hasKey(handle):
      value=entities.getOrDefault(handle);true
    else:false
  result.nodeIdQuery=proc(nodeId:string):NodeHandle {.closure,raises:[].}=
    ids.getOrDefault(nodeId,NoHandle)
  result.acceptedCount=proc():int {.closure,raises:[].}=entities.len
  result.materializeAccepted=proc():Table[NodeHandle,MountedEntity] {.closure.}=
    materializeEntities(entities)
  result.prepare=proc(wire:HostBatch)=
    if faulted:fail("native consumer is faulted")
    # The initial mount may have thousands of entries. Keep scratch storage
    # local so later deltas never clear a mount-sized table during accept.
    var edits: Table[NodeHandle, MountedEntity]
    removed.setLen(0);pendingRemovals.setLen(0);pendingUpserts.setLen(0)
    pendingOrders.setLen(0);pendingIssues.setLen(0);applied=false
    batch=UpdateBatch(revision:wire.nextRevision,isDelta:true)
    var checkVisible = visibleAccepted.len > 0
    candidateFills = acceptedFills
    var surfaceTopologyChanged = false
    var created,removedSet:HashSet[NodeHandle]
    for op in wire.ops:
      case op.kind
      of HostOpKind.create,HostOpKind.update:
        let canvasReason = canvasMetadataReason(op.nodeKind, op.props.canvas)
        if canvasReason.len != 0: fail(canvasReason)
        if (op.nodeKind == NodeKind.navigation) != op.props.navigation.isSome:
          fail("navigation metadata must belong to a navigation host")
        if op.props.navigation.isSome:
          let reason = op.props.navigation.get.invalidReason(MaxNodes)
          if reason.len != 0: fail(reason)
        if op.nodeKind != NodeKind.canvasHost and
            (op.props.eventMask and EventCanvasInputMask) != 0:
          fail("Canvas input handler requires a Canvas host")
        if op.nodeKind != NodeKind.navigation and
            (op.props.eventMask and EventBackMask) != 0:
          fail("back handler requires a navigation host")
        if op.props.list.isSome:
          let reason=invalidReason(op.props.list.get,MaxListItems)
          if reason.len!=0:fail("host list metadata rejected: " & reason)
        if op.props.overlay.isSome:
          if op.nodeKind notin {NodeKind.column, NodeKind.row}:
            fail("modal overlay must host a container: " & op.nodeId)
          if op.parent == NoHandle:
            fail("modal overlay requires an owning window: " & op.nodeId)
        elif (op.props.eventMask and EventDismissMask) != 0:
          fail("dismiss handler requires a modal overlay: " & op.nodeId)
        if op.props.select.isSome:
          if op.nodeKind notin {NodeKind.column, NodeKind.row}:
            fail("select must host a container: " & op.nodeId)
          if op.parent == NoHandle:
            fail("select requires an owning container: " & op.nodeId)
        if op.props.popover.isSome:
          if op.nodeKind notin {NodeKind.column, NodeKind.row}:
            fail("popover must host a container: " & op.nodeId)
          if op.parent == NoHandle:
            fail("popover requires an owning container: " & op.nodeId)
          if op.props.select.isSome:
            fail("popover cannot also be a select: " & op.nodeId)
        elif (op.props.eventMask and EventOpenChangeMask) != 0 and
            op.props.select.isNone:
          fail("openChange handler requires a select or popover description: " & op.nodeId)
        if backend.capabilities.plainCheckboxFonts and op.kind==HostOpKind.update:
          let old=entities.getOrDefault(op.handle)
          if old.kind!=op.nodeKind and NodeKind.checkbox in {old.kind,op.nodeKind}:
            fail("changing checkbox host kind requires a new key")
        let checkSidecar = op.nodeKind==NodeKind.checkbox and (op.row.isSome or op.props.list.isSome or
          op.props.navigation.isSome or op.props.canvas.isSome or op.props.overlay.isSome or
          op.props.select.isSome or op.props.popover.isSome)
        pendingIssues.add(checkTypedCapabilities(op.nodeId,op.nodeKind,op.props.normalized,
          backend.capabilities,mode,op.props.overlay,op.props.select,op.props.popover,op.props.text,op.row.isSome,checkSidecar))
        if (backend.capabilities.plainVisibleOnly and op.props.normalized.layout.visibleOverflow) or
            (backend.capabilities.plainContainerScroll and op.props.normalized.layout.scrollOverflow):
          checkVisible = true
        var entity=entities.getOrDefault(op.handle)
        entity.handle=op.handle;entity.parent=op.parent;entity.nodeId=op.nodeId;entity.kind=op.nodeKind
        let scoped = backend.capabilities.plainContainerBackground and op.nodeKind in {NodeKind.row,NodeKind.column}
        entity.surfaceBoundary = (scoped and op.props.text.len != 0) or
          (backend.capabilities.plainContainerBackground and (scoped or op.nodeKind==NodeKind.text) and
            op.props.normalized.control.variant.get(variantDefault) != variantDefault)
        entity.props=effectiveProps(backend.capabilities,op.props.normalized,some(op.nodeKind),
          entity.surfaceBoundary or op.row.isSome or op.props.overlay.isSome or
          op.props.select.isSome or op.props.popover.isSome, checkSidecar)
        if scoped: entity.requestedPageFill = entity.props.decoration.background
        entity.navigation=op.props.navigation
        entity.canvas=op.props.canvas
        entity.list=op.props.list
        entity.row=op.row
        entity.overlay=op.props.overlay
        entity.select=op.props.select
        entity.popover=op.props.popover
        edits[op.handle]=entity
        if op.kind==HostOpKind.create:created.incl(op.handle)
      of HostOpKind.setChildren:pendingOrders.add(HostChildOrder(parent:op.handle,children:op.children))
      of HostOpKind.remove:
        removed.add(op.handle)
        removedSet.incl(op.handle)
      else:discard
    for order in pendingOrders:
      for index,handle in order.children:
        var entity=if edits.hasKey(handle):edits.getOrDefault(handle) else:entities.getOrDefault(handle)
        if entity.handle==NoHandle:fail("unknown child in native order")
        if entity.parent!=order.parent or entity.index!=index or handle in created:
          entity.parent=order.parent;entity.index=index;edits[handle]=entity
    if backend.capabilities.plainContainerBackground:
      for handle in removed:
        if entities.getOrDefault(handle).requestedPageFill.isSome: dec candidateFills
      for handle, entity in edits:
        let old = entities.getOrDefault(handle)
        candidateFills += ord(entity.requestedPageFill.isSome) - ord(old.requestedPageFill.isSome)
        if old.handle != NoHandle and (old.parent != entity.parent or
            old.plainPageContainer(backend.capabilities.plainContainerScroll) !=
            entity.plainPageContainer(backend.capabilities.plainContainerScroll)):
          surfaceTopologyChanged = true
      if candidateFills > 0:
        # Re-evaluate untouched declarations only if their ancestry may change.
        var fills: seq[MountedEntity]
        if surfaceTopologyChanged:
          for h, e in entities.pairs:
            if e.requestedPageFill.isSome and h notin edits and h notin removedSet: fills.add(e)
        for e in edits.values:
          if e.requestedPageFill.isSome: fills.add(e)
        for e in fills:
          var fill = e.requestedPageFill
          var parent = e.parent
          for depth in 0..MaxDepth:
            if parent == NoHandle: break
            let ancestor = if parent in edits: edits[parent] else: entities.getOrDefault(parent)
            if ancestor.handle == NoHandle or depth == MaxDepth: fail("invalid container background ancestry")
            if not ancestor.plainPageContainer(backend.capabilities.plainContainerScroll):
              if mode == strict: fail("backend capability rejected background inside special surface: " & e.nodeId)
              pendingIssues.add(CapabilityIssue(nodeId:e.nodeId, property:"background", reason:"inside special surface"))
              fill = none(Rgba)
              break
            parent = ancestor.parent
          if e.props.decoration.background != fill:
            var candidate = e
            candidate.props.decoration.background = fill
            edits[e.handle] = candidate
    for handle,entity in edits:
      let old=entities.getOrDefault(handle)
      if handle in created:
        batch.ops.add(entity.toUpdateOp(opCreate))
      else:
        if old.surfaceBoundary!=entity.surfaceBoundary or old.props!=entity.props or old.list!=entity.list or old.row!=entity.row or old.navigation!=entity.navigation or old.canvas!=entity.canvas or old.overlay!=entity.overlay or old.select!=entity.select or old.popover!=entity.popover:
          batch.ops.add(entity.toUpdateOp(opUpdate))
        if old.parent!=entity.parent or old.index!=entity.index:
          batch.ops.add(entity.toUpdateOp(opMove))
    proc depth(op:UpdateOp):int=
      var parent=op.parent
      while parent!=NoHandle:
        inc result
        if result>MaxDepth:fail("native parent cycle")
        let entity=if edits.hasKey(parent):edits.getOrDefault(parent) else:entities.getOrDefault(parent)
        parent=entity.parent
    batch.ops.sort(proc(a,b:UpdateOp):int=
      if a.kind==opCreate and b.kind==opCreate:cmp(depth(a),depth(b))
      elif a.kind==opCreate: -1
      elif b.kind==opCreate:1
      else:0)
    removed.sort(proc(a,b:NodeHandle):int=
      cmp(depth(UpdateOp(parent:entities.getOrDefault(b).parent)),depth(UpdateOp(parent:entities.getOrDefault(a).parent))))
    for handle in removed:batch.ops.add(UpdateOp(kind:opRemove,handle:handle))
    batch.finalOrders=pendingOrders
    if backend.capabilities.plainVisibleOnly or backend.capabilities.plainContainerScroll:
      visibleCandidate.clear()
      if checkVisible:
        var nodes = materializeEntities(entities)
        for handle in removed: nodes.del(handle)
        for handle, entity in edits: nodes[handle] = entity
        visibleCandidate = overflowMembers(nodes, backend.capabilities.plainContainerScroll)
        for handle, entity in edits:
          let old = entities.getOrDefault(handle)
          if old.handle != NoHandle and old.parent != entity.parent and
              (handle in visibleAccepted or handle in visibleCandidate):
            fail("moving a page overflow subtree across HWND parents requires a new key")
    # Candidate-only row gate on `entities + edits - removals`. A raw wire is not
    # trusted: the shared shape rules and per-list slots are applied to the whole
    # candidate child set, not only to the edited rows.
    var childOrder:Table[NodeHandle,int]
    var touched, pendingRows:HashSet[NodeHandle]
    for index,order in pendingOrders:
      if order.parent in childOrder: fail("duplicate native child order")
      childOrder[order.parent]=index
      touched.incl(order.parent)
    for handle,entity in edits:
      if handle in removedSet: fail("native edit of removed host")
      if entity.kind in {NodeKind.virtualList, NodeKind.navigation}: touched.incl(handle)
      touched.incl(entity.parent)
      if entity.row.isSome: pendingRows.incl(handle)
      let old=entities.getOrDefault(handle)
      if old.handle!=NoHandle: touched.incl(old.parent)
    for handle in removed:
      let old=entities.getOrDefault(handle)
      touched.incl(old.parent)
      if old.kind==NodeKind.virtualList: touched.incl(handle)

    proc candidateEntity(handle:NodeHandle):MountedEntity=
      if handle==NoHandle or handle in removedSet:return
      if edits.hasKey(handle):edits.getOrDefault(handle) else:entities.getOrDefault(handle)

    var rawChildren:Table[NodeHandle,tuple[members:seq[NodeHandle],changed:bool]]
    var rawIndexed=false
    proc candidateChildren(parent:NodeHandle):seq[NodeHandle]=
      let order=childOrder.getOrDefault(parent,-1)
      if self.acceptedChildrenInternal(parent,result):
        # The reconciler already checked explicit orders against the overlay.
        if order>=0: return pendingOrders[order].children
        var kept=0
        for child in result:
          if child in removedSet or (child in edits and edits[child].parent!=parent): continue
          result[kept]=child
          inc kept
        result.setLen(kept)
        return

      # A raw order cannot establish membership. Keep unchanged edges and
      # mark both ends of a move, just like a removal followed by an insert.
      if not rawIndexed:
        rawIndexed=true
        for handle,entity in entities.pairs:
          if entity.parent notin touched: continue
          if handle in removedSet or (handle in edits and edits[handle].parent!=entity.parent):
            rawChildren.mgetOrPut(entity.parent).changed=true
          else:
            rawChildren.mgetOrPut(entity.parent).members.add(handle)
        for handle,entity in edits:
          if entities.getOrDefault(handle).parent!=entity.parent:
            let dest=addr rawChildren.mgetOrPut(entity.parent)
            dest.changed=true
            dest.members.add(handle)
      let group=rawChildren.getOrDefault(parent)
      result=group.members
      if parent in removedSet:
        if result.len!=0: fail("removed virtual list has surviving children")
        return
      if order<0:
        if group.changed: fail("native membership changed without a final order")
        return
      # Indices were assigned from the wire above. Matching each member to
      # its slot also catches a repeated handle hiding an omitted sibling.
      let children=pendingOrders[order].children
      if children.len!=result.len: fail("incomplete native child order")
      for child in result:
        let index=candidateEntity(child).index
        if index<0 or index>=children.len or children[index]!=child:
          fail("native child missing from final order")

    # Check membership and reserve slots in the same pass. A bound edit
    # absent from the final order (including a missing list) stays pending.
    var slots:RowSlotTable
    for parent in touched:
      let entity=candidateEntity(parent)
      if entity.handle==NoHandle:
        if parent in removedSet and entities.getOrDefault(parent).kind==NodeKind.virtualList:
          discard candidateChildren(parent)
        continue
      if entity.kind==NodeKind.navigation:
        let children=candidateChildren(parent)
        if children.len!=1: fail("navigation host requires exactly one active page")
        let child=candidateEntity(children[0])
        if children[0]==parent or child.handle==NoHandle or child.parent!=parent:
          fail("navigation host active page has an invalid parent")
      elif entity.kind==virtualList:
        let children=candidateChildren(parent)
        var bound=0
        for child in children:
          let current=candidateEntity(child)
          if current.handle==NoHandle or current.parent!=parent:
            fail("native list has an invalid child")
          if current.row.isNone:
            let old=entities.getOrDefault(child)
            if old.parent==parent and old.row.isSome: fail("native typed list kept an unbound row")
            continue
          inc bound
          if entity.list.isNone: fail("native row binding list has no metadata")
          let binding=current.row.get
          let reason=rowBindingReason(binding,entity.list.get,parent,child)
          if reason.len!=0: fail("native row binding rejected: " & reason)
          let slotReason=reserveRowSlot(slots,binding)
          if slotReason.len!=0: fail("native row binding rejected: " & slotReason)
          pendingRows.excl(child)
        if bound!=0 and bound!=children.len: fail("native changed list child has no row binding")
    if pendingRows.len!=0: fail("native row root is not in the list's final children")
    # Prepare the accepted entity/id deltas here. `accept` moves these values
    # into pre-sized maps; it never grows a table or builds a sequence.
    var idRemovals:seq[string]
    var idUpserts:seq[(string,NodeHandle)]
    var patchRemovals:seq[NodeHandle]
    var patchEntries:seq[(NodeHandle,MountedEntity)]
    pendingRemovals=move(removed)
    for handle in pendingRemovals:
      patchRemovals.add(handle)
      if entities.hasKey(handle):idRemovals.add(entities.getOrDefault(handle).nodeId)
    for handle,entity in edits:
      let present=entities.hasKey(handle)
      if present:
        let oldId=entities.getOrDefault(handle).nodeId
        if oldId!=entity.nodeId:
          idRemovals.add(oldId)
          idUpserts.add((entity.nodeId,handle))
      else:
        idUpserts.add((entity.nodeId,handle))
      var published=entity
      published.carryWorkspaceHides(entities.getOrDefault(handle),wire.nextRevision)
      pendingUpserts.add(published)
      patchEntries.add((handle,published))
    entityPatch=entities.preparePatch(patchRemovals,patchEntries,MaxNodes)
    idPatch=ids.preparePatch(idRemovals,idUpserts,MaxNodes)
    if backend.acceptedDelta==nil and backend.accepted!=nil:
      # Compatibility metadata for backends without a typed delta: build the
      # full table during prepare so accept performs no allocation.
      fullAccepted.clear()
      for handle,entity in entities.pairs:fullAccepted[handle]=entity
      for handle in pendingRemovals:fullAccepted.del(handle)
      for entity in pendingUpserts:fullAccepted[entity.handle]=entity
    backend.prepare(batch)
    if self.prepareAcceptedMetadata!=nil:self.prepareAcceptedMetadata(pendingIssues)
  result.apply=proc()=
    try:
      backend.apply(batch);applied=true
    except CatchableError as primary:
      if not canRestore:raise primary
      try:
        backend.restore(materializeEntities(entities))
        if onRecover!=nil:onRecover()
      except CatchableError as secondary:
        faulted=true
        if onFault!=nil:onFault(secondary.msg)
        primary.msg.add("; restore failed: " & secondary.msg)
      raise primary
  result.accept=proc(revision:uint64) {.raises:[].}=
    when defined(leafProtocolProbes) and defined(nimAllocStats):
      let allocBefore=probeAllocCount()
    var delta=HostAcceptedDelta(revision:revision,removals:move(pendingRemovals),
      orders:move(pendingOrders),issues:move(pendingIssues),upserts:move(pendingUpserts))
    acceptedFills = candidateFills
    visibleAccepted = move(visibleCandidate)
    entities.publishValidated(entityPatch)
    ids.publishValidated(idPatch)
    canRestore=true
    if backend.acceptedDelta!=nil:backend.acceptedDelta(delta)
    elif backend.accepted!=nil:backend.accepted(fullAccepted,revision)
    if onAccepted!=nil:onAccepted(delta)
    if self.acceptAcceptedMetadata!=nil:self.acceptAcceptedMetadata()
    entityPatch=nil;idPatch=nil
    when defined(leafProtocolProbes) and defined(nimAllocStats):
      nativeAcceptAllocations=probeAllocCount()-allocBefore
    applied=false
  result.discardPrepared=proc() {.raises:[].}=
    # Unwinding an unpublished snapshot mount must preserve both failures.
    let primary = if not canRestore: getCurrentException() else: nil
    if self.discardAcceptedMetadata!=nil:self.discardAcceptedMetadata()
    discardPrepared(entityPatch)
    discardPrepared(idPatch)
    entityPatch=nil;idPatch=nil
    try:
      if applied and canRestore:
        backend.restore(materializeEntities(entities))
        if onRecover!=nil:onRecover()
      if backend.discardPrepared!=nil:backend.discardPrepared()
    except Exception as error:
      if primary != nil:
        primary.msg.add("; discardPrepared failed: " & error.msg)
      faulted=true
      if onFault!=nil:onFault(error.msg)
    applied=false;pendingRemovals.setLen(0);pendingUpserts.setLen(0)
    pendingOrders.setLen(0);pendingIssues.setLen(0)
  result.faultPrepared=proc() {.raises:[].}=
    if self.discardAcceptedMetadata!=nil:self.discardAcceptedMetadata()
    faulted=true
    if onFault!=nil:onFault("native installation rollback scope refused entry")
