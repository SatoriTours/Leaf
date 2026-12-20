when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P8d requires Windows and leafProtocolProbes".}

# Default test discovery includes this suite. The actual C call below is a
# metadata probe with a deliberately unmatched pin and cannot open an input.
import std/[options,strutils,unittest,widestrs]
import leaf
import leaf/components
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/ui as standard
import leaf/ui/[gallery_speech,gallery_workspace]
import ../fixture_app
import leaf/backends/win32/[api,calls,host,backend,gallery_speech]
import ../../examples/component_gallery/[main,model,catalog]

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountApp(a:Application,width=850.0,height=720.0,nativeCalls=systemWin32Calls(),driver=none(SpeechDriver),
    hostCalls=systemWin32Calls()):Fixture =
  let activity=newUiScopeActivity()
  let rt=newRuntime(guardUiApplication(a,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(a.title,DipSize(width:width,height:height),calls=hostCalls,theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h,nativeCalls)
  if driver.isSome:w.useSpeechDriverForTest(driver.get)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  discard ShowWindow(h.windowHandle,SW_SHOW)
  w.safeListTurn()
  (h,w,s,rt)

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveSpeechTimers,d.liveSpeechSessions)==(0,0,0,0)
proc id(f:Fixture,key:string):NodeHandle=f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND=f.w.nativeWindowForTest(f.id(key))
proc turns(f:Fixture) =
  for i in 0..2:f.w.safeListTurn()
proc click(w:HWND) =
  require w!=nil
  discard SendMessageW(w,BM_CLICK,0,0)

const fakePin=SpeechPin(locale:SpeechLocale.enUS,engineClsid:"{11223344-5566-7788-99AA-BBCCDDEEFF00}")
proc GetForegroundWindow():HWND {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetForegroundWindow(w:HWND):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc foreground(f:Fixture) =
  discard SetForegroundWindow(f.h.windowHandle)
  require GetForegroundWindow()==f.h.windowHandle

proc gallery(configured=false):Application =
  var m=initialModel().selectDemo("speech")
  for item in componentCatalog:
    if item.id=="speech":m.category=item.category
  if configured:
    m.speechEnabled=true
    m.speechPin=some(fakePin)
  galleryApplication(m)

proc phase(f:Fixture,key="speech-component"):SpeechPhase =
  f.w.speechStateForTest(f.id(key)).phase

proc notify(f:Fixture,key="speech-component",stale=0'u) =
  let id=f.w.speechNoticeIdentityForTest(f.id(key))
  discard SendMessageW(f.hwnd(key),wmSpeechReady,id.cookie,cast[LPARAM](if stale!=0:stale else:id.nonce))

suite "P8d Win32 Speech (no microphone or network)":
  test "real COM token allocation fault is metadata-only and does not leave an apartment":
    var kind,qualifier:int32
    proc CoGetApartmentType(k,q:ptr int32):int32 {.stdcall,dynlib:"ole32.dll",importc,raises:[].}
    let before=CoGetApartmentType(addr kind,addr qualifier)
    let result=speechTokenFailureForTest(fakePin)
    let after=CoGetApartmentType(addr kind,addr qualifier)
    check before==after
    check result.problem in {SpeechProblem.nativeFailure,SpeechProblem.engineMissing,SpeechProblem.apartment,
      SpeechProblem.permissionDenied}
    if result.problem==SpeechProblem.nativeFailure:
      check cast[uint32](result.code)==0x80004004'u32 # E_ABORT after real token allocation.

  test "C failure classification keeps SAPI and Win32 HRESULTs without opening audio":
    for (code,problem) in [
      (0x80045006'u32,SpeechProblem.busy), # SPERR_DEVICE_BUSY
      (0x80045014'u32,SpeechProblem.busy), # SPERR_ENGINE_BUSY
      (0x800700aa'u32,SpeechProblem.busy), # ERROR_BUSY
      (0x80070020'u32,SpeechProblem.busy), # ERROR_SHARING_VIOLATION
      (0x80045009'u32,SpeechProblem.noDevice), # SPERR_NO_DRIVER
      (0x8007048f'u32,SpeechProblem.noDevice), # ERROR_DEVICE_NOT_CONNECTED
      (0x80070005'u32,SpeechProblem.permissionDenied),
      (0x80004005'u32,SpeechProblem.nativeFailure)]:
      let result=speechFailureForTest(code,0x80004004'u32)
      check result.problem==problem and cast[uint32](result.code)==code
      check cast[uint32](result.cleanupCode)==0x80004004'u32 and not result.retained
    let missing=speechNoDeviceForTest()
    check missing.problem==SpeechProblem.noDevice and cast[uint32](missing.code)==0x8007048f'u32
    check not missing.retained and missing.cleanupCode==0

  test "actual C close-owned policy keeps COM quota on failure and releases exactly once on proof":
    for scenario in 0'u32..7'u32:
      let p=speechCloseProbeForTest(scenario)
      let held=scenario notin [2'u32,3'u32]
      check (p.keptFirst!=0)==held and p.firstFailure.retained==held
      check p.dropsFirst==ord(not held) and p.uninitFirst==ord(not held)
      if held and scenario!=4:check p.readableFirst==0
      if scenario==0:
        check cast[uint32](p.firstFailure.code)==0x80004004'u32
        check cast[uint32](p.firstFailure.cleanupCode)==0x80004005'u32
      if scenario==4:check p.firstFailure.problem==SpeechProblem.apartment and p.audioFirst==0
      if scenario==3:
        check p.nestedFailure.problem==SpeechProblem.busy and p.nestedFailure.retained
        check cast[uint32](p.nestedFailure.code)==0x800700aa'u32 # Leaf reentry, not a SAPI result.
      if scenario==5:
        check p.firstFailure.problem==SpeechProblem.permissionDenied
        check cast[uint32](p.firstFailure.code)==0x80070005'u32
        check cast[uint32](p.firstFailure.cleanupCode)==0x80004005'u32
      if scenario==1:
        check p.keptRetry==1 and p.retryFailure.retained and p.stop==1
        check p.audio==2 and p.statusCalls==2 and p.drops==0 and p.uninit==0
      else:
        check p.keptRetry==0 and not p.retryFailure.retained and p.drops==1 and p.uninit==1

  test "default Gallery remains unavailable and a safe C probe never activates an engine":
    let f=mountApp(gallery())
    defer:f.close()
    f.foreground()
    for a in SpeechAction:
      let button=f.hwnd("speech-" & $a)
      check IsWindowEnabled(button)==0
      button.click()
    f.turns()
    check f.phase==SpeechPhase.unavailable
    check f.w.diagnostics.liveSpeechSessions==0 and f.w.diagnostics.liveSpeechTimers==0
    let outcome=speechProbe(fakePin)
    check outcome.problem in {SpeechProblem.engineMissing,SpeechProblem.pinMismatch,
      SpeechProblem.languageMissing,SpeechProblem.apartment,SpeechProblem.permissionDenied}
    check outcome.code!=0
    check f.rt.find("speech-accepted").node.text==""

  test "permission is independent; valid notification, refusal, graceful stop and stale nonce":
    var opened,reads,closes:int
    var next:SpeechBatch
    var closeGraceful:seq[bool]
    proc opening(p:SpeechPin,g:uint64):SpeechFailure =
      inc opened
    proc reading():SpeechBatch =
      inc reads
      result=move(next)
    proc closing(graceful:bool):SpeechBatch =
      inc closes
      closeGraceful.add(graceful)
      if graceful:
        return SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.final,text:"stop fixture only")])
    let driver=SpeechDriver(probe:proc(p:SpeechPin):SpeechFailure=SpeechFailure(),
       open:opening,read:reading,close:closing)
    let f=mountApp(gallery(true),driver=some(driver))
    defer:f.close()
    f.foreground()
    f.hwnd("speech-start").click()
    f.hwnd("speech-allow").click()
    f.hwnd("speech-start").click() # Not a completed permission gesture yet.
    f.turns()
    check opened==0 and f.phase==SpeechPhase.ready
    f.hwnd("speech-start").click()
    f.hwnd("speech-start").click()
    f.turns()
    check opened==1 and f.phase==SpeechPhase.starting
    check f.w.diagnostics.liveSpeechTimers==1 and f.w.diagnostics.liveCarouselHosts==0
    let first=f.w.speechNoticeIdentityForTest(f.id("speech-component")).nonce
    f.notify(stale=first+1);f.turns()
    check reads==0
    next=SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.streamStarted),
      SpeechFact(kind:SpeechFactKind.partial,text:"partial fixture only")])
    f.notify();f.turns()
    check f.phase==SpeechPhase.listening and reads==1
    check f.rt.find("speech-partial").node.text.contains("partial fixture only")
    discard f.rt.dispatch("speech-reject",Event(kind:change,checked:true))
    next=SpeechBatch(facts: @[SpeechFact(kind:SpeechFactKind.final,text:"rejected fixture only")])
    f.notify();f.turns()
    check f.rt.find("speech-accepted").node.text==""
    discard f.rt.dispatch("speech-reject",Event(kind:change,checked:false))
    f.hwnd("speech-stop").click();f.turns()
    check f.phase==SpeechPhase.stopped and closes==1 and closeGraceful== @[true]
    check f.rt.find("speech-accepted").node.text=="stop fixture only"
    check f.w.diagnostics.liveSpeechTimers==0 and f.w.diagnostics.liveSpeechSessions==0
    f.hwnd("speech-start").click();f.turns()
    check opened==2
    f.notify(stale=first);f.turns()
    check reads==2 and f.phase==SpeechPhase.starting
    f.hwnd("speech-cancel").click();f.turns()
    check closes==2 and closeGraceful== @[true,false] and f.phase==SpeechPhase.cancelled
    check f.rt.find("speech-accepted").node.text=="stop fixture only"
    f.hwnd("speech-revoke").click();f.turns()
    check f.phase==SpeechPhase.unauthorized and IsWindowEnabled(f.hwnd("speech-start"))==0

  test "deadline, owner loss and cleanup error are independent of accepting a transcript":
    var builds,closes:int
    var closeFails=false
    proc opening(p:SpeechPin,g:uint64):SpeechFailure =
      inc builds
    proc closing(graceful:bool):SpeechBatch =
      inc closes
      if closeFails:return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,code: -71,cleanupCode: -72))
    let driver=SpeechDriver(probe:proc(p:SpeechPin):SpeechFailure=SpeechFailure(),open:opening,
      read:proc():SpeechBatch=SpeechBatch(),close:closing)
    let f=mountApp(gallery(true),driver=some(driver))
    defer:f.close()
    f.foreground()
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    require f.phase==SpeechPhase.starting
    f.w.expireSpeechForTest(f.id("speech-component"));f.turns()
    check closes==1 and f.phase==SpeechPhase.error and f.w.diagnostics.liveSpeechTimers==0
    check f.w.speechStateForTest(f.id("speech-component")).failure.problem==SpeechProblem.budget
    f.hwnd("speech-start").click();f.turns()
    check builds==1
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    check builds==2
    discard ShowWindow(f.h.windowHandle,SW_HIDE)
    f.turns()
    check closes==2 and f.phase==SpeechPhase.cancelled
    discard ShowWindow(f.h.windowHandle,SW_SHOW)
    f.foreground()
    f.turns()
    f.hwnd("speech-start").click();f.turns()
    check builds==2
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    require builds==3
    closeFails=true
    f.hwnd("speech-stop").click();f.turns()
    let state=f.w.speechStateForTest(f.id("speech-component"))
    check closes==3 and state.phase==SpeechPhase.error and state.failure.code== -71 and state.failure.cleanupCode== -72
    check IsWindowEnabled(f.hwnd("speech-start"))==0

  test "Dock hiding closes input before the next drain; showing and unload cannot revive it":
    let panel=defineComponent[bool,State[string]]("SpeechDockFixture",
      proc(ctx:MountContext,p:bool):State[string]=ctx.state("mic"),
      proc(ctx:ComponentContext,p:bool,active:State[string]):UiDescription =
        let request:WorkspaceRequest=proc(c:WorkspaceChange)=
          discard active.update(proc(_:string):string=c.layout.dock[0].active)
        host(dock("两页",[
          WorkspacePanel(id:"mic",label:"转写",content:speech("测试",SpeechConfig(enabled:true,pin:some(fakePin)))),
          WorkspacePanel(id:"other",label:"说明",content:standard.fieldDescription("不采集"))],
          WorkspaceLayout(dock: @[DockNode(tabs: @["mic","other"],active:ctx.value(active))]),
          request,key="dock",height=410)))
    var opened,closed,reads:int
    proc opening(p:SpeechPin,g:uint64):SpeechFailure=inc opened
    proc closing(graceful:bool):SpeechBatch=inc closed
    proc reading():SpeechBatch=inc reads
    let driver=SpeechDriver(probe:proc(p:SpeechPin):SpeechFailure=SpeechFailure(),open:opening,read:reading,close:closing)
    let f=mountApp(componentApplication(component(panel,false),"Hidden speech").withNativeTheme(galleryLight),driver=some(driver))
    var released=false
    defer:
      if not released:f.close()
    f.foreground()
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    let window=f.hwnd("speech")
    let old=f.w.speechNoticeIdentityForTest(f.id("speech")).nonce
    require opened==1
    discard f.rt.dispatch("tab-other",Event(kind:click))
    check closed==1 and IsWindowVisible(window)==0 and IsWindow(window)!=0
    discard f.rt.dispatch("tab-mic",Event(kind:click))
    f.notify("speech",stale=old);f.turns()
    check reads==0 and opened==1 and f.hwnd("speech")==window
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    require opened==2
    f.close()
    released=true
    check closed==2

  test "an injected timer setup failure cannot reach the audio open boundary":
    var attempts,opens:int
    proc opening(pin:SpeechPin,generation:uint64):SpeechFailure=inc opens
    let driver=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
      open:opening,read:proc():SpeechBatch=SpeechBatch(),close:proc(_:bool):SpeechBatch=SpeechBatch())
    var native=systemWin32Calls()
    native.setTimer=proc(w:HWND,id:UINT_PTR,interval:UINT,cb:TIMERPROC):UINT_PTR =
      inc attempts
      0
    let f=mountApp(gallery(true),nativeCalls=native,driver=some(driver))
    defer:f.close()
    f.foreground()
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    check attempts==1 and opens==0 and f.phase==SpeechPhase.error
    check f.w.diagnostics.liveSpeechTimers==0 and f.w.diagnostics.liveSpeechSessions==0


  test "unconfirmed device blocks a replacement node and never retries without explicit cleanup":
    for failOnOpen in [false,true]:
      var confirmed=false
      var opened,closed,reads:int
      proc opening(p:SpeechPin,g:uint64):SpeechFailure =
        inc opened
        if failOnOpen and opened==1:
          return SpeechFailure(problem:SpeechProblem.permissionDenied,code: -61,cleanupCode: -62,retained:true)
      proc closing(graceful:bool):SpeechBatch =
        inc closed
        if not confirmed:
          return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,code: -71,
            cleanupCode: -72,retained:true),facts: @[SpeechFact(kind:SpeechFactKind.final,text:"not delivered")])
      proc reading():SpeechBatch=inc reads
      let driver=SpeechDriver(probe:proc(p:SpeechPin):SpeechFailure=SpeechFailure(),open:opening,
        read:reading,close:closing)
      let scene=defineComponent[bool,State[bool]]("SpeechUnconfirmedHost",
        proc(ctx:MountContext,p:bool):State[bool]=ctx.state(false),
        proc(ctx:ComponentContext,p:bool,replace:State[bool]):UiDescription =
          let toggle:Callback=proc(_:Event)=discard replace.update(proc(v:bool):bool=not v)
          host(core.ui(NodeKind.column,key="page",children= @[
            standard.button("重建组件",toggle,key="replace"),
            speech("本地",SpeechConfig(enabled:true,pin:some(fakePin)),
              key=(if ctx.value(replace):"replacement" else:"speech-component"))])))
      let f=mountApp(componentApplication(component(scene,false),"Retained speech").withNativeTheme(galleryLight),
        driver=some(driver))
      defer:
        confirmed=true
        f.close()
      f.foreground()
      f.hwnd("speech-allow").click();f.turns()
      f.hwnd("speech-start").click();f.turns()
      let old=f.hwnd("speech-component")
      if not failOnOpen:
        let prior=f.w.speechNoticeIdentityForTest(f.id("speech-component")).nonce
        f.hwnd("speech-stop").click();f.turns()
        f.notify(stale=prior);f.turns()
      check reads==0 and opened==1 and closed==ord(not failOnOpen)
      check f.phase==SpeechPhase.closeUnconfirmed
      check f.w.diagnostics.liveSpeechSessions==1 and f.w.diagnostics.liveSpeechTimers==0
      let attempts=closed
      f.turns()
      check closed==attempts
      f.hwnd("replace").click();f.turns()
      check IsWindow(old)==0 and f.w.diagnostics.liveSpeechSessions==1
      check closed==attempts+1 # Unload is one explicit cleanup boundary.
      check IsWindowEnabled(f.hwnd("speech-start"))==0 and IsWindowEnabled(f.hwnd("speech-allow"))==0
      f.hwnd("speech-start").click();f.turns()
      check opened==1 and closed==attempts+1
      f.hwnd("speech-cleanup").click();f.turns()
      check closed==attempts+2 and f.w.diagnostics.liveSpeechSessions==1
      confirmed=true
      f.hwnd("speech-cleanup").click();f.turns()
      check closed==attempts+3 and f.w.diagnostics.liveSpeechSessions==0
      f.hwnd("speech-start").click();f.turns()
      check opened==1
      f.hwnd("speech-allow").click();f.turns()
      f.hwnd("speech-start").click();f.turns()
      check opened==2

  test "failed final Host close retains its owner until an explicit second close":
    var closes:int
    var confirm=false
    proc closing(graceful:bool):SpeechBatch =
      inc closes
      if not confirm:return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,
        code: -81,cleanupCode: -82,retained:true))
    let driver=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),
      open:proc(_:SpeechPin,g:uint64):SpeechFailure=SpeechFailure(),
      read:proc():SpeechBatch=SpeechBatch(),close:closing)
    var closeTimers=0
    var hostCalls=systemWin32Calls()
    let setTimer=hostCalls.setTimer
    hostCalls.setTimer=proc(w:HWND,id:UINT_PTR,ms:UINT,cb:TIMERPROC):UINT_PTR =
      inc closeTimers
      setTimer(w,id,ms,cb)
    let f=mountApp(gallery(true),driver=some(driver),hostCalls=hostCalls)
    defer:
      confirm=true
      f.close()
    f.foreground()
    f.hwnd("speech-allow").click();f.turns()
    f.hwnd("speech-start").click();f.turns()
    f.h.requestClose()
    expect ExplicitHostCleanup:discard f.h.pump()
    check closes==1 and closeTimers==0 and not f.h.resourcesReleasedInternal()
    check f.w.diagnostics.liveSpeechSessions==1 and f.w.diagnostics.liveSpeechTimers==0
    confirm=true
    f.h.destroyHost()
    check closes==2 and f.h.resourcesReleasedInternal()
    check f.w.diagnostics.liveSpeechSessions==0

  test "recovery source timestamps reject pre-boundary, equal and ambiguous wrap":
    check freshRecoveryForTest(10,10)==0
    check freshRecoveryForTest(9,10)==0
    check freshRecoveryForTest(11,10)==1
    check freshRecoveryForTest(0,high(uint32))==1
    check freshRecoveryForTest(high(uint32),0)==0
    check freshRecoveryForTest(0x80000000'u32,0)==0

  test "the real Gallery launcher requires new control operations after old queued close":
    for firstSurfaceFails in [false,true]:
      var setup,closes,presentations,actions,disposed:int
      var window,previousButton:HWND
      var originalRuntime:Runtime
      var originalHost:Win32Host
      var valid=true
      defer:
        if originalHost!=nil and not originalHost.resourcesReleasedInternal():
          closes=max(closes,2) # A fixture refusal must not strand the fake lease.
          originalHost.destroyHost()
          originalRuntime.closeRuntime()
      let ownerThread=GetCurrentThreadId()
      proc opening(p:SpeechPin,g:uint64):SpeechFailure=inc setup
      proc closing(graceful:bool):SpeechBatch =
        valid=valid and GetCurrentThreadId()==ownerThread
        if previousButton!=nil and IsWindow(previousButton)!=0:
          discard SendMessageW(previousButton,BM_CLICK,0,0) # Reentry during cleanup.
        inc closes
        if closes<3:return SpeechBatch(failure:SpeechFailure(problem:SpeechProblem.nativeFailure,
          code: -91,cleanupCode: -92,retained:true))
      let driver=SpeechDriver(probe:proc(_:SpeechPin):SpeechFailure=SpeechFailure(),open:opening,
        read:proc():SpeechBatch=SpeechBatch(),close:closing)
      let demo=defineComponent[bool,bool]("SpeechAuthorizedRecoveryFixture",
        proc(ctx:MountContext,p:bool):bool =
          ctx.onDispose(proc(_:LifecycleContext)=inc disposed)
          false,
        proc(ctx:ComponentContext,p:bool,state:bool):UiDescription=
          host(speech("测试",SpeechConfig(enabled:true,pin:some(fakePin)),key="speech-component")))
      proc Sleep(ms:DWORD) {.stdcall,dynlib:"kernel32.dll",importc,raises:[].}
      let probe:RecoveryProbe=proc(surface,button:HWND,stage:int):bool =
        valid=valid and GetCurrentThreadId()==ownerThread and IsWindow(window)!=0 and
          not originalHost.resourcesReleasedInternal() and disposed==0
        case stage
        of 0:
          inc presentations
          valid=valid and closes==actions+1 and button!=previousButton
          if firstSurfaceFails and presentations==1:
            # This control and its queued command must never authorize the
            # different fallback surface, even before its first cleanup.
            previousButton=button
            discard PostMessageW(button,BM_CLICK,0,0)
            return false
          # Those are old/insufficient input, not an explicit retry.
          discard PostMessageW(surface,WM_CLOSE,0,0)
          discard PostMessageW(surface,0x0112,0xf060,0) # SC_CLOSE
          discard PostMessageW(button,WM_KEYDOWN,13,0) # No default Enter.
          discard PostMessageW(button,WM_KEYDOWN,32,LPARAM(1 shl 30)) # Held key.
          discard PostMessageW(button,0x0101,32,0) # No valid down.
          discard PostMessageW(button,0x0202,0,0) # No valid pointer down.
          discard PostMessageW(button,BM_CLICK,0,0) # Posted, not accessible Invoke.
          discard PostMessageW(surface,0x0012,0,0) # WM_QUIT is not authorization.
          discard PostMessageW(surface,wmGalleryRecoveryProbe,1,0)
          true
        of 1:
          valid=valid and closes==actions+1 and IsWindow(button)!=0
          inc actions
          if actions==1:
            # A current accessible Invoke (sent command), with a same-epoch
            # duplicate plus a queued click/notification stamped with old ID.
            previousButton=button
            discard PostMessageW(button,BM_CLICK,0,0)
            discard PostMessageW(surface,WM_COMMAND,WPARAM(GetDlgCtrlID(button)),cast[LPARAM](button))
            discard SendMessageW(button,BM_CLICK,0,0)
            discard SendMessageW(button,BM_CLICK,0,0)
          elif actions==2:
            discard SetForegroundWindow(surface)
            discard SetFocus(button)
            # Only the test waits for a distinct production MSG.time tick.
            Sleep(35)
            if firstSurfaceFails:
              discard PostMessageW(button,0x0201,1,LPARAM((6 shl 16) or 8))
              discard PostMessageW(button,0x0202,0,LPARAM((6 shl 16) or 8))
            else:
              discard PostMessageW(button,WM_KEYDOWN,32,1)
              discard PostMessageW(button,0x0101,32,LPARAM(0xc0000001'u))
            discard PostMessageW(surface,wmGalleryRecoveryProbe,2,0)
          else:return false
          true
        else:false # A missing authentic action fails within a finite test.
      let code=launchGalleryWin32(proc():int =
        let app=componentApplication(component(demo,false),"Speech recovery").withNativeTheme(galleryLight)
        let f=mountApp(app,driver=some(driver))
        originalHost=f.h
        originalRuntime=f.rt
        window=f.h.windowHandle
        f.foreground()
        f.hwnd("speech-allow").click();f.turns()
        f.hwnd("speech-start").click();f.turns()
        require setup==1
        require PostMessageW(window,WM_CLOSE,0,0)!=0
        require PostMessageW(window,WM_CLOSE,0,0)!=0
        require PostMessageW(window,0x0104,0x73,LPARAM(1 shl 29))!=0 # Old Alt+F4.
        try:return f.h.pump()
        except ExplicitHostCleanup as first:
          let failure=newException(Win32RunError,first.msg)
          failure.parent=first
          failure.cleanupHost=f.h
          failure.cleanupRuntime=f.rt
          raise failure,probe)
      check code==1 and closes==3 and actions==2 and disposed==1 and valid
      check presentations==2+ord(firstSurfaceFails)
      check originalRuntime!=nil and originalHost.resourcesReleasedInternal() and IsWindow(window)==0
