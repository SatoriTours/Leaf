import std/unittest
import leaf
import ../../examples/component_gallery/gallery_launch

suite "Gallery recovery authorization":
  test "old close, duplicate, reentry and stale epoch do not spend a fresh gesture":
    let first=newException(UiError,"original unconfirmed close")
    let nextFailure=newException(UiError,"still unconfirmed")
    var calls=1 # initial normal close was already attempted
    var stage,managed,shown:int
    var current,previous:RecoveryAuthorization
    let held=GalleryRecovery(exitCode:7)
    held.closeHost=proc() =
      inc calls
      check held.retryOnce(current)==RecoveryAttempt.ignored
      if calls==2:raise nextFailure
    held.closeRuntime=proc() =
      check calls==3
      inc managed
    let opts=GalleryLaunchOps(run:proc():int=raise first,
      retain:proc(_:ref CatchableError):GalleryRecovery=held,
      primary:proc():RecoverySurface =
        result.present=proc(state:GalleryRecovery,token:RecoveryAuthorization) =
          inc shown
          previous=current
          current=token
          check state.primary==first
          if shown==2:check state.latestCleanup==nextFailure and managed==0
        result.wait=proc():RecoveryAuthorization =
          inc stage
          case stage
          of 1,2: # queued shutdown gestures are not recovery tokens
            check calls==1
            RecoveryAuthorization()
          of 3:
            check calls==1
            current
          of 4,5: # an extra old click and an Invoke already stamped on old epoch
            check calls==2
            previous
          of 6:
            check calls==2
            current
          else:raise newException(UiError,"unexpected retry"))
    check launchGallery(opts)==7
    check calls==3 and shown==2 and stage==6 and managed==1

  test "a bounded replacement presentation rejects the abandoned surface token":
    let first=newException(UiError,"native owner retained")
    let bad=newException(UiError,"surface failed")
    var host,runtime,waits:int
    var abandoned,current:RecoveryAuthorization
    let state=GalleryRecovery(exitCode:1)
    state.closeHost=proc()=inc host
    state.closeRuntime=proc()=inc runtime
    var opts:GalleryLaunchOps
    opts.run=proc():int=raise first
    opts.retain=proc(_:ref CatchableError):GalleryRecovery=state
    opts.primary=proc():RecoverySurface =
      result.present=proc(_:GalleryRecovery,auth:RecoveryAuthorization) =
        abandoned=auth
        raise bad
    opts.fallback=proc():RecoverySurface =
      result.present=proc(s:GalleryRecovery,auth:RecoveryAuthorization) =
        check s.latest==bad and s.primary==first
        current=auth
      result.wait=proc():RecoveryAuthorization =
        inc waits
        check host==0
        if waits==1:abandoned else:current
    check launchGallery(opts)==1
    check host==1 and runtime==1 and waits==2 and abandoned.surface!=current.surface

  test "ordinary errors do not enter recovery and failed transports keep ownership":
    let original=newException(UiError,"ordinary")
    var began=0
    var opts=GalleryLaunchOps(run:proc():int=raise original,
      retain:proc(_:ref CatchableError):GalleryRecovery=nil,
      primary:proc():RecoverySurface=inc began)
    try:discard launchGallery(opts)
    except UiError as e:check e==original
    check began==0
    let state=GalleryRecovery(closeHost:proc()=discard)
    opts.retain=proc(_:ref CatchableError):GalleryRecovery=state
    opts.primary=proc():RecoverySurface=fail("primary display")
    opts.fallback=proc():RecoverySurface=fail("fallback display")
    try:discard launchGallery(opts)
    except UiError as e:check e==original
    check not state.complete and state.attempts==0 and state.latest.msg=="fallback display"

  test "retrying Runtime never repeats a confirmed Host release":
    let first=newException(UiError,"original")
    var host,runtime:int
    var current:RecoveryAuthorization
    let state=GalleryRecovery(exitCode:1)
    state.closeHost=proc()=inc host
    state.closeRuntime=proc()=
      inc runtime
      if runtime==1:fail("runtime fails once")
    let opts=GalleryLaunchOps(run:proc():int=raise first,
      retain:proc(_:ref CatchableError):GalleryRecovery=state,
      primary:proc():RecoverySurface =
        result.present=proc(_:GalleryRecovery,auth:RecoveryAuthorization)=current=auth
        result.wait=proc():RecoveryAuthorization=current)
    check launchGallery(opts)==1
    check host==1 and runtime==2
