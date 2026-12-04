## The existing Host/Runtime remain the only cleanup owners on this thread.
import std/[options,os,strutils]
import leaf
import leaf/backends/win32/[api,host,measure]
import ./gallery_launch

const header=(currentSourcePath.parentDir/"gallery_recovery.h").replace('\\','/')
{.compile:"gallery_recovery.c".}
{.passL:"-lcomctl32 -lgdi32 -luser32".}

type
  NativeRecovery {.importc:"LeafGalleryRecovery",header:header,incompleteStruct.}=object
  NativeAuthorization {.importc:"LeafRecoveryAuthorization",header:header,bycopy.}=object
    surface,epoch:uint64
  RecoveryProbe* = proc(window,button:HWND,stage:int):bool {.closure.}

proc newSurface():ptr NativeRecovery {.importc:"leaf_gallery_recovery_new",header:header,cdecl,raises:[].}
proc openSurface(view:ptr NativeRecovery,title:WidePtr,compact:cint):cint
  {.importc:"leaf_gallery_recovery_open",header:header,cdecl,raises:[].}
proc present(view:ptr NativeRecovery,token:NativeAuthorization,message,label:WidePtr):cint
  {.importc:"leaf_gallery_recovery_present",header:header,cdecl,raises:[].}
proc wait(view:ptr NativeRecovery,event:ptr NativeAuthorization):cint
  {.importc:"leaf_gallery_recovery_wait",header:header,cdecl,raises:[].}
proc closeSurface(view:ptr NativeRecovery):cint {.importc:"leaf_gallery_recovery_close",header:header,cdecl,raises:[].}
proc freeSurface(view:ptr NativeRecovery) {.importc:"leaf_gallery_recovery_free",header:header,cdecl,raises:[].}

when defined(leafProtocolProbes):
  {.passC:"-DLEAF_GALLERY_RECOVERY_PROBES".}
  const wmGalleryRecoveryProbe* = WM_APP+52
  type NativeProbe=proc(data:pointer,window,button:HWND,stage:cint):cint {.cdecl,raises:[].}
  proc setProbe(view:ptr NativeRecovery,probe:NativeProbe,data:pointer)
    {.importc:"leaf_gallery_recovery_probe",header:header,cdecl,raises:[].}
  proc freshRecoveryForTest*(event,birth:uint32):cint
    {.importc:"leaf_gallery_recovery_fresh",header:header,cdecl,raises:[].}
  proc callProbe(data:pointer,window,button:HWND,stage:cint):cint {.cdecl,raises:[].} =
    try:cint(ord(cast[ptr RecoveryProbe](data)[](window,button,int(stage))))
    except Exception:0

proc recoverOnOwner(runGallery:proc():int {.closure.},probe:RecoveryProbe):int =
  var native:ptr NativeRecovery
  var unclosed=false
  var retained:ref Win32RunError
  var probeOwner=probe
  defer:
    if native!=nil:
      when defined(leafProtocolProbes):native.setProbe(nil,nil)
      freeSurface(native) # C only frees after native release is confirmed.
  proc factory(compact:bool):RecoverySurface =
    if unclosed:fail("Previous Gallery recovery surface could not be released")
    if native==nil:
      native=newSurface()
      if native==nil:fail("Could not allocate independent Gallery recovery")
      when defined(leafProtocolProbes):
        if probeOwner!=nil:native.setProbe(callProbe,addr probeOwner)
    let title=checkedWide("Leaf · 重试清理")
    if openSurface(native,unsafeAddr title[0],cint(ord(compact)))==0:
      unclosed=closeSurface(native)==0
      fail("Could not create independent Gallery recovery window")
    result.present=proc(state:GalleryRecovery,authorization:RecoveryAuthorization) =
      let heading=if state.closeHost!=nil:"设备关闭未确认，当前资源仍待清理。"
        else:"设备已清理，应用运行时仍待释放。"
      let body=checkedWide(heading & "\n\n请选择「重试清理」（可用 Tab 定位、空格激活）。" &
        "\n关闭和取消不会重试。已明确尝试 " & $state.attempts & " 次。")
      let label=checkedWide("重试清理")
      let token=NativeAuthorization(surface:authorization.surface,epoch:authorization.epoch)
      if native.present(token,unsafeAddr body[0],unsafeAddr label[0])==0:
        fail("Could not bind this Gallery recovery action")
    result.wait=proc():RecoveryAuthorization =
      var event:NativeAuthorization
      if native.wait(addr event)==0:fail("Gallery recovery message transport failed")
      RecoveryAuthorization(surface:event.surface,epoch:event.epoch)
    result.close=proc() =
      if native.closeSurface()==0:
        unclosed=true
        fail("Independent Gallery recovery UI cleanup not confirmed")
  var ops:GalleryLaunchOps
  ops.run=runGallery
  ops.retain=proc(error:ref CatchableError):GalleryRecovery =
    if not (error of Win32RunError):return
    let candidate=cast[ref Win32RunError](error)
    let original=candidate.cleanupHost
    if original==nil or not (original.cleanupFailureInternal() of ExplicitHostCleanup):return
    retained=candidate
    # Hiding is not disposal, and no business/timer pump is entered again.
    try:discard ShowWindow(original.windowHandle,SW_HIDE)
    except UiError:discard # The independent UI does not require a live business HWND.
    result=GalleryRecovery(exitCode:candidate.exitStatus.get(1))
    result.closeHost=proc() =
      original.destroyHost()
      if not original.resourcesReleasedInternal():fail("Gallery Host cleanup unconfirmed")
      candidate.cleanupHost=nil
    if candidate.cleanupRuntime!=nil:
      result.closeRuntime=proc() =
        candidate.cleanupRuntime.closeRuntime()
        candidate.cleanupRuntime=nil
  ops.primary=proc():RecoverySurface=factory(false)
  ops.fallback=proc():RecoverySurface=factory(true)
  try:
    result=launchGallery(ops)
  except CatchableError as error:
    if retained!=nil and error==retained and (retained.cleanupHost!=nil or retained.cleanupRuntime!=nil):
      # Infrastructure failure is not release; preserve the same diagnostic
      # owners in the error for the caller. No hidden retry or WM_CLOSE path.
      retained.msg.add("; Gallery recovery transport unavailable, cleanup owners retained")
    raise

proc launchGalleryWin32*(runGallery:proc():int {.closure.}):int =
  recoverOnOwner(runGallery,nil)

when defined(leafProtocolProbes):
  proc launchGalleryWin32*(runGallery:proc():int {.closure.},probe:RecoveryProbe):int =
    recoverOnOwner(runGallery,probe)
