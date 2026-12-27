import leaf/components
## Runs the production AppKit pump on Linux, without Cocoa or an Apple SDK.
when defined(linux):
  import std/[unittest, strutils]
  import leaf
  import leaf/backends/appkit/pump

  {.compile("../fixtures/appkit_pump_stub.c", "-std=c11 -Wall -Wextra -Werror").}

  type
    Mode = enum Batch, CloseOnShow, CloseInStep, OverflowAndClose, WriteAndRestoreFail, OverflowDuringTurn
    Counter = enum Steps, Imported, Views, Created, Dropped, Windows, Caption, WritesFailed, Shows, Neutral

  proc begin(mode: cint) {.cdecl, importc: "leaf_probe_begin".}
  proc count(key: cint): cint {.cdecl, importc: "leaf_probe_count".}
  proc recordClose() {.cdecl, importc: "leaf_probe_close".}
  proc count(key: Counter): int = int(count(cint(key)))

  type Scenario = ref object
    closeAt, delivered, disposed: int
    finalRevision: uint64

  proc application(s: Scenario, scope: ExecutionScope = nil): Application =
    let Page = defineComponent[int, State[int]]("AppKitCloseRegression",
      proc(ctx: MountContext, props: int): State[int] =
        ctx.onDispose(proc(event: LifecycleContext) =
          inc s.disposed
          s.finalRevision = event.acceptedRevision)
        ctx.state(0),
      proc(ctx: ComponentContext, props: int, counter: State[int]): UiDescription =
        host(column(@[
          text("Count: " & $ctx.value(counter), key = "count"),
          button("Add", key = "add", onClick = proc(event: Event) =
            inc s.delivered
            discard counter.update(proc(old: int): int = old + 1)
            if s.delivered == s.closeAt: recordClose())])))
    componentApplication(component(Page, 0), "AppKit close regression", 400, 300,
      executionScope = scope)

  proc checkReleased() =
    check count(Views) == 0
    check count(Windows) == 0
    check count(Created) >= 2
    check count(Created) == count(Dropped)

  suite "AppKit production pump with a C-ABI window":
    test "Neutral tokens reach the native window before views unless explicitly overridden":
      for theme in [shadcnLight, shadcnDark, systemTheme]:
        begin(cint(CloseOnShow))
        let app = Scenario().application
        let selected = if theme == shadcnLight: app else: app.withNativeTheme(theme)
        check runAppKit(selected) == 0
        check count(Neutral) == (if theme == systemTheme: 0 elif theme == shadcnDark: 2 else: 1)
        checkReleased()

    test "a close inside the first handler stops the already imported second click":
      begin(cint(Batch))
      let s = Scenario(closeAt: 1)
      check runAppKit(s.application) == 0
      check count(Imported) == 2
      check s.delivered == 1
      check count(Caption) == 1
      check s.finalRevision == 2
      check s.disposed == 1
      check count(Steps) == 1
      checkReleased()

    test "an open batch still delivers Add/Add, with no native view replacement":
      begin(cint(Batch))
      let s = Scenario()
      check runAppKit(s.application) == 0
      check count(Imported) == 2 and s.delivered == 2
      check count(Caption) == 2 and s.finalRevision == 3 and s.disposed == 1
      check count(Steps) == 2
      check count(Created) == 2
      checkReleased()

    test "closing in the last handler commits it without another step":
      begin(cint(Batch))
      let s = Scenario(closeAt: 2)
      check runAppKit(s.application) == 0
      check count(Imported) == 2 and s.delivered == 2
      check count(Caption) == 2 and s.finalRevision == 3 and s.disposed == 1
      check count(Steps) == 1
      checkReleased()

    test "a close during mount prevents showing or pumping the window":
      begin(cint(Batch))
      let s = Scenario()
      var closedInScope = false
      let scope: ExecutionScope = proc(body: proc() {.closure.}) =
        body()
        if not closedInScope and count(Windows) == 1:
          closedInScope = true
          recordClose()
      check runAppKit(s.application(scope)) == 0
      check count(Shows) == 0
      check count(Steps) == 0
      check count(Imported) == 0 and s.delivered == 0
      check s.finalRevision == 1 and s.disposed == 1
      checkReleased()

    test "show-time and native step close do not admit clicks":
      for mode in [CloseOnShow, CloseInStep]:
        begin(cint(mode))
        let s = Scenario()
        check runAppKit(s.application) == 0
        check count(Imported) == 0 and s.delivered == 0
        check s.finalRevision == 1 and s.disposed == 1
        check count(Steps) == (if mode == CloseOnShow: 0 else: 1)
        checkReleased()

    test "backend restore failure is reported even if the handler closed the window":
      begin(cint(WriteAndRestoreFail))
      let s = Scenario(closeAt: 1)
      var reason = ""
      try: discard runAppKit(s.application)
      except UiError as error: reason = error.msg
      check "could not restore the accepted native tree" in reason
      check count(Imported) == 2 and s.delivered == 1
      check count(WritesFailed) == 2
      check count(Caption) == 0 and s.finalRevision == 1 and s.disposed == 1
      check count(Steps) == 1
      checkReleased()

    test "native input fault observed during delivery beats close without another step":
      begin(cint(OverflowDuringTurn))
      let s = Scenario(closeAt: 1)
      var reason = ""
      try: discard runAppKit(s.application)
      except UiError as error: reason = error.msg
      check "AppKit input queue capacity exceeded" in reason
      check count(Imported) == 2 and s.delivered == 1
      check count(Caption) == 1 and s.finalRevision == 2 and s.disposed == 1
      check count(Steps) == 1
      checkReleased()

    test "native fault stays primary and mount and Runtime cleanup errors stay visible":
      begin(cint(OverflowAndClose))
      let s = Scenario()
      var refuseRuntime = true
      let scope: ExecutionScope = proc(body: proc() {.closure.}) =
        if count(Steps) == 1:
          if count(Windows) != 0:
            body() # committer is removed before the scope's exit refusal.
            fail("probe mount cleanup refused scope exit")
          elif refuseRuntime:
            refuseRuntime = false
            fail("probe Runtime cleanup refused scope entry")
          else:
            body()
        else:
          body()
      var owner: Runtime
      var reason, parent: string
      try: discard runAppKit(s.application(scope), cleanupOwner = addr owner)
      except RuntimeCleanupError as error:
        reason = error.msg
        if error.parent != nil: parent = error.parent.msg
      check "AppKit input queue capacity exceeded" in reason
      check "probe mount cleanup refused scope exit" in reason
      check "probe Runtime cleanup refused scope entry" in reason
      check parent.startsWith("AppKit input queue capacity exceeded")
      require owner != nil
      check owner.committerOwner == 0 and s.disposed == 0
      check count(Steps) == 1 and count(Imported) == 0
      checkReleased()
      owner.closeRuntime()
      check s.disposed == 1 and s.finalRevision == 1

    test "terminal teardown retires its session even when both cleanup scopes refuse entry":
      begin(cint(CloseInStep))
      let s = Scenario()
      var mountRefusals, runtimeRefusals = 0
      let scope: ExecutionScope = proc(body: proc() {.closure.}) =
        if count(Steps) == 1:
          if count(Windows) == 1:
            inc mountRefusals
            fail("probe mount cleanup refused scope entry")
          if runtimeRefusals == 0:
            inc runtimeRefusals
            fail("probe Runtime cleanup refused scope entry")
        body()
      var owner: Runtime
      var failure: ref RuntimeCleanupError
      try: discard runAppKit(s.application(scope), cleanupOwner = addr owner)
      except RuntimeCleanupError as error: failure = error
      require failure != nil and owner != nil
      check failure.cleanupRuntime == owner
      check failure.parent != nil and "probe mount cleanup refused scope entry" in failure.parent.msg
      check "probe Runtime cleanup refused scope entry" in failure.msg
      check mountRefusals == 1 and runtimeRefusals == 1
      check s.disposed == 0 and s.delivered == 0
      check count(Steps) == 1 and count(Imported) == 0
      checkReleased()
      check owner.committerOwner == 0
      owner.closeRuntime()
      owner.closeRuntime()
      check s.disposed == 1 and s.finalRevision == 1
      check owner.committerOwner == 0
      checkReleased()
