## One owner-bound, synchronous commit consumer. prepare/apply may fail;
## accept/discard publish metadata only and may not invoke application code.
import std/[options,tables]
import ./[core, backend, host_reconcile,managed_runtime]
export host_reconcile

type
  HostConsumer* = ref object
    sessionId*: uint64
    prepare*: proc(batch:HostBatch) {.closure.}
    apply*: proc() {.closure.}
    accept*: proc(revision:uint64) {.closure,raises:[].}
    discardPrepared*: proc() {.closure,raises:[].}
    # Optional no-scope notification: retire external staging metadata only.
    # Without it Leaf can clear its own pending batch/lease, not external state.
    faultPrepared*:proc() {.closure,raises:[].}
    # Optional accepted-metadata view for backend sessions. Native consumers
    # expose their prepared accepted map without duplicating it; custom test
    # consumers may leave these nil. Explicit materialization may allocate.
    entityQuery*: proc(handle:NodeHandle,value:var MountedEntity):bool {.closure,raises:[].}
    nodeIdQuery*: proc(nodeId:string):NodeHandle {.closure,raises:[].}
    acceptedCount*: proc():int {.closure,raises:[].}
    materializeAccepted*: proc():Table[NodeHandle,MountedEntity] {.closure.}
    # Optional accepted-metadata observers. prepare may allocate/prepare owned
    # state; accept/discard only apply or roll back prepared metadata and may
    # not allocate or fail.
    prepareAcceptedMetadata*: proc(issues:seq[CapabilityIssue]) {.closure.}
    acceptAcceptedMetadata*: proc() {.closure,raises:[].}
    discardAcceptedMetadata*: proc() {.closure,raises:[].}
    lease: uint64
    preparingTree: HostReconciler
  HostSession* = ref object
    runtime*: Runtime
    reconciler: HostReconciler
    consumer: HostConsumer
    token,lease,lastSequence:uint64
    pendingSnapshot:HostCandidate
    pendingRevision:uint64
    snapshotPolicy:HostStylePolicy
    isManaged:bool
    closing,disposed:bool
var nextLease:uint64
proc revision*(session:HostSession):uint64=session.reconciler.revision
proc sessionId*(session:HostSession):uint64=session.consumer.sessionId
proc handleFor*(session:HostSession,id:string):NodeHandle=session.reconciler.handleFor(id)
proc record*(session:HostSession,handle:NodeHandle):Option[HostRecord]=session.reconciler.record(handle)
proc hasAcceptedEntity*(session:HostSession,handle:NodeHandle):bool {.raises:[].}=
  if session.consumer.entityQuery==nil:return false
  var value:MountedEntity
  session.consumer.entityQuery(handle,value)
proc acceptedEntity*(session:HostSession,handle:NodeHandle):MountedEntity {.raises:[].}=
  if session.consumer.entityQuery!=nil:discard session.consumer.entityQuery(handle,result)
proc acceptedHandle*(session:HostSession,nodeId:string):NodeHandle {.raises:[].}=
  if session.consumer.nodeIdQuery==nil:return NoHandle
  session.consumer.nodeIdQuery(nodeId)
proc acceptedEntityCount*(session:HostSession):int {.raises:[].}=
  if session.consumer.acceptedCount==nil:0 else:session.consumer.acceptedCount()
proc materializeAccepted*(session:HostSession):Table[NodeHandle,MountedEntity]=
  if session.consumer.materializeAccepted==nil:return default(Table[NodeHandle,MountedEntity])
  session.consumer.materializeAccepted()
proc alive(session:HostSession):bool =
  not session.disposed and not session.closing and session.consumer.lease==session.lease
proc requestClose*(session:HostSession)=session.closing=true
proc dropPending(session:HostSession,scoped=true) {.raises:[].} =
  if session.pendingRevision!=0:
    if scoped:session.consumer.discardPrepared()
    elif session.consumer.faultPrepared!=nil:session.consumer.faultPrepared()
    session.pendingSnapshot=nil
    session.pendingRevision=0
proc acceptPending(session:HostSession) {.raises:[].} =
  session.consumer.accept(session.pendingRevision)
  if session.pendingSnapshot!=nil:
    session.reconciler.publish(session.pendingSnapshot)
    session.reconciler.finishPublish(session.pendingSnapshot)
    session.pendingSnapshot=nil
  session.pendingRevision=0
proc acceptedChildrenInternal*(consumer: HostConsumer, parent: NodeHandle,
                               children: var seq[NodeHandle]): bool =
  ## Available only during session prepare. A standalone wire has no producer.
  if consumer.preparingTree == nil: return false
  children = consumer.preparingTree.children(parent)
  true

proc commit(session:HostSession,accepted,candidate:Runtime)=
  if not session.alive:fail("host session is closing")
  var wire:HostBatch
  if session.isManaged:
    let plan=candidate.hostCandidate
    if plan==nil:wire=session.reconciler.fullBatch(session.sessionId)
    else:
      session.reconciler.validate(plan)
      wire=plan.batch
      wire.sessionId=session.sessionId
  else:
    let revision=if candidate.proposedRevision!=0:candidate.proposedRevision else:candidate.acceptedRevision
    let plan=session.reconciler.planSnapshot(candidate.snapshot,revision,session.snapshotPolicy)
    session.reconciler.validate(plan)
    wire=plan.batch
    # The managed driver publishes its own plan. Only snapshot drivers need
    # the session to retain one across installation scope exit.
    session.pendingSnapshot=plan
  session.pendingRevision=wire.nextRevision
  try:
    session.consumer.preparingTree = session.reconciler
    try: session.consumer.prepare(wire)
    finally: session.consumer.preparingTree = nil
    if not session.alive:fail("host session closed after prepare")
    session.consumer.apply()
    if not session.alive:fail("host session closed after apply")
  except CatchableError:
    session.dropPending()
    raise
  if not candidate.installingHook:session.acceptPending()
proc close*(session:HostSession)=
  if session==nil or session.disposed:return
  if session.runtime.installingUpdate:fail("cannot close host during update; retry at a safe boundary")
  session.closing=true
  session.runtime.clearCommitter(session.token)
  session.dropPending()
  if session.consumer.lease==session.lease:session.consumer.lease=0
  session.disposed=true
proc retire*(session:HostSession) {.raises:[].} =
  ## Terminal renderer lifetime has ended; release only framework ownership.
  if session==nil or session.disposed:return
  session.closing=true
  session.runtime.retireCommitterOwner(session.token)
  session.dropPending()
  if session.consumer.lease==session.lease:session.consumer.lease=0
  session.disposed=true
proc attachHostSession*(runtime:Runtime,consumer:HostConsumer,
                        snapshotPolicy=hostCompatible):HostSession=
  if runtime==nil or consumer==nil or consumer.sessionId==0 or consumer.prepare==nil or
      consumer.apply==nil or consumer.accept==nil or consumer.discardPrepared==nil:
    fail("incomplete host consumer")
  if consumer.lease!=0:fail("host consumer already owned")
  if runtime.committerOwner!=0:fail("runtime committer already installed")
  inc nextLease
  let session=HostSession(runtime:runtime,consumer:consumer,lease:nextLease,
    reconciler:(if runtime.managed:runtime.managedReconciler else:newHostReconciler(consumer.sessionId)),
    isManaged:runtime.managed,snapshotPolicy:snapshotPolicy)
  consumer.lease=session.lease
  try:
    session.token=runtime.installCommitter(proc(accepted,candidate:Runtime)=session.commit(accepted,candidate),
      RuntimeInstallLifecycle(
        confirm:proc()=
          if not session.alive:fail("host session closed during installation")
          session.acceptPending(),
        abort:proc(scoped:bool)=session.dropPending(scoped)))
  except CatchableError:
    session.dropPending()
    raise
  finally:
    # No committer is published until installCommitter returns. Even when the
    # scope unwinds with a Defect, release our claim without calling it again.
    if session.token==0:
      defer:
        if consumer.lease==session.lease:consumer.lease=0
        session.disposed=true
      if consumer.lease==session.lease and session.pendingRevision!=0:
        let primary=getCurrentException()
        try: session.dropPending(scoped=false)
        except Defect as secondary:
          # A broken no-fail metadata hook cannot replace the install error.
          if primary==nil:raise
          primary.msg.add("; pending retirement failed: " & secondary.msg)
  session
proc dispatch*(session:HostSession,handle:NodeHandle,sequence,observedRevision,generation,binding:uint64,event:Event):bool=
  if not session.alive or generation!=1 or binding!=1 or sequence<=session.lastSequence or
      observedRevision>session.runtime.acceptedRevision:return false
  let record=session.record(handle)
  if record.isNone:return false
  session.lastSequence=sequence
  session.runtime.dispatch(record.get.nodeId,event)
