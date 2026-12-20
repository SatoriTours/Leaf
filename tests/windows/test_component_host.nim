when not defined(windows): {.error: "Real component host test requires Windows".}
import std/unittest
import leaf/[core,widgets,components,backend_session,native_layout,ui_thread,styles]
import leaf/backends/win32/[api,host,backend]
let Counter=defineComponent[int,State[int]]("WindowsComponent",
  proc(ctx:MountContext,p:int):State[int]=ctx.state(0),
  proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription=
    let n=ctx.value(s)
    host(button($n,key="go",onClick=proc(e:Event)=s.set(n+1))))
suite "real Win32 managed host":
  test "empty deltas preserve revision, callback replacement and the next real change":
    var count: State[int]
    var delivered = -1
    let Stable = defineComponent[int, State[int]]("StableButton",
      proc(ctx: MountContext, p: int): State[int] =
        count = ctx.state(0)
        count,
      proc(ctx: ComponentContext, p: int, state: State[int]): UiDescription =
        let n = ctx.value(state)
        if n < 0:
          return host(ui(NodeKind.button, key="go", attributes=style({"unknown_legacy":"x"})))
        host(button((if n < 2: "same" else: $n), key="go", onClick=proc(e: Event) =
          delivered = n
          discard state.set(n+1))))
    let rt = newRuntime(componentApplication(component(Stable,0), "stable"),
      validator = proc(s: Snapshot) = validateProps(s.root))
    defer: rt.closeRuntime()
    let h = createHost("stable", DipSize(width:400,height:300))
    defer: h.destroyHost()
    h.setStartupScope(proc(): bool = false)
    let win = newWin32Backend(h)
    let session = win.attachWin32Backend(rt)
    win.bindSession(session)
    h.bindSession(session, proc():bool = false)
    rt.setValidator(nil)
    h.setSafeTick(proc() = win.safeListTurn())
    PostQuitMessage(0)
    check h.pump() == 0 # Publish the initial mount and settle pending geometry.
    let before = rt.updateStats()
    let baseline = win.diagnostics
    let revision = rt.acceptedRevision
    discard count.set(0)
    check rt.flush()
    check rt.dispatch("go", Event(kind:click))
    check delivered == 0
    check rt.acceptedRevision == revision + 2
    when defined(leafProtocolProbes):
      check win.diagnostics.revisionOnlyBatches == baseline.revisionOnlyBatches + 2
    check win.diagnostics.setTexts == baseline.setTexts
    check win.diagnostics.layouts == baseline.layouts
    discard SendMessageW(h.windowHandle, WM_SIZE, 0, 0)
    discard count.set(1)
    check rt.flush()
    when defined(leafProtocolProbes):
      check win.diagnostics.revisionOnlyBatches == baseline.revisionOnlyBatches + 2
    PostQuitMessage(0)
    check h.pump() == 0
    check win.diagnostics.layouts > baseline.layouts
    discard count.set(-1)
    expect UiError:
      discard rt.flush()
    check rt.acceptedRevision == revision + 3
    check rt.dispatch("go", Event(kind:click))
    check delivered == 1
    check rt.find("go").node.text == "2"
    check win.diagnostics.setTexts == baseline.setTexts + 1
    check rt.updateStats().snapshotExports == before.snapshotExports

  test "local commit and owner disposal preserve component State":
    let activity=newUiScopeActivity()
    let rt=newRuntime(guardUiApplication(componentApplication(component(Counter,0),"组件",width=400,height=300),
      proc():uint64=uint64(GetCurrentThreadId()),activity))
    let h=createHost("组件",DipSize(width:400,height:300))
    h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate)
    let win=newWin32Backend(h)
    discard win.attachWin32Backend(rt)
    let before=rt.updateStats()
    check rt.dispatch("go",Event(kind:click))
    check rt.find("go").node.text=="1"
    check rt.updateStats().snapshotExports==before.snapshotExports
    h.destroyHost()
    check rt.committerOwner==0
    check win.diagnostics.liveRoots==0
