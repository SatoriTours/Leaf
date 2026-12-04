## Gallery-specific retained-owner recovery. Transport and cleanup are separate.
type
  RecoveryAuthorization* = object
    surface*,epoch*:uint64
  RecoveryAttempt* {.pure.}=enum ignored, pending, complete
  GalleryRecovery* = ref object
    primary*, latest*, latestCleanup*:ref CatchableError
    closeHost*, closeRuntime*:proc() {.closure.}
    exitCode*, attempts*:int
    attempting:bool
    armed:RecoveryAuthorization
  RecoverySurface* = object
    present*:proc(state:GalleryRecovery,authorization:RecoveryAuthorization) {.closure.}
    wait*:proc():RecoveryAuthorization {.closure.}
    close*:proc() {.closure.}
  GalleryLaunchOps* = object
    run*:proc():int {.closure.}
    retain*:proc(error:ref CatchableError):GalleryRecovery {.closure.}
    primary*,fallback*:proc():RecoverySurface {.closure.}

var nextSurface {.threadvar.}:uint64

proc complete*(state:GalleryRecovery):bool =
  state.closeHost==nil and state.closeRuntime==nil

proc retryOnce*(state:GalleryRecovery,authorization:RecoveryAuthorization):RecoveryAttempt =
  if authorization.surface==0 or authorization.epoch==0 or
      state.armed!=authorization or state.complete or state.attempting:
    return RecoveryAttempt.ignored
  state.armed=RecoveryAuthorization() # Spend before calling any native/managed cleanup.
  state.attempting=true
  defer:state.attempting=false
  if state.attempts<high(int):inc state.attempts
  try:
    if state.closeHost!=nil:
      state.closeHost()
      state.closeHost=nil
    if state.closeRuntime!=nil:
      state.closeRuntime()
      state.closeRuntime=nil
  except CatchableError as error:
    state.latest=error
    state.latestCleanup=error
  if state.complete:RecoveryAttempt.complete else:RecoveryAttempt.pending

proc driveRecovery(state:GalleryRecovery,view:RecoverySurface) =
  if nextSurface==high(uint64):
    raise newException(ValueError,"Gallery recovery surface identity exhausted")
  inc nextSurface
  let surface=nextSurface
  var epoch=0'u64
  defer:state.armed=RecoveryAuthorization()
  while not state.complete:
    if epoch==high(uint64):
      raise newException(ValueError,"Gallery recovery epoch exhausted")
    inc epoch
    let auth=RecoveryAuthorization(surface:surface,epoch:epoch)
    view.present(state,auth)
    state.armed=auth
    while true:
      if state.retryOnce(view.wait())!=RecoveryAttempt.ignored:break

proc launchGallery*(ops:GalleryLaunchOps):int =
  try:return ops.run()
  except CatchableError as first:
    if ops.retain==nil:raise first
    let state=ops.retain(first)
    if state==nil or state.complete:raise first
    state.primary=first
    for index in 0..1:
      let factory=if index==0:ops.primary else:ops.fallback
      if factory==nil:break
      try:
        let view=factory()
        try:state.driveRecovery(view)
        finally:
          if view.close!=nil:view.close()
        return state.exitCode
      except CatchableError as error:
        state.latest=error
        if state.complete:raise first
    raise first
