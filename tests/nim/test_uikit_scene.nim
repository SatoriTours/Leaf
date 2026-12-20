import leaf/components
## Calls the same scene ingress as UIApplication. Only UIKit controls are replaced.
when defined(linux):
  import std/[json, os, tempfiles, unittest]
  import leaf
  import leaf/[app_resources, core, ios_build, project]
  import leaf/backends/uikit/scene
  import ../../src/leaf/templates/app as demo
  import ../fixtures/uikit_bare_app as bare
  {.compile: "../fixtures/uikit_controls_stub.c".}
  proc cConnect(id: uint64, bundle: cstring): cint {.importc: "stub_connect".}
  proc created(): cint {.importc: "stub_created".}
  proc dropped(): cint {.importc: "stub_dropped".}
  proc liveOnRelease(): cint {.importc: "stub_live_on_release".}
  proc nativeView(caption: cstring): pointer {.importc: "stub_view".}
  proc tap(scene, epoch: uint64, button: pointer): cint {.importc: "stub_tap".}
  proc count(): cint {.importc: "stub_count".}
  proc failure(mode: cint) {.importc: "stub_failure".}
  proc refs(): cint {.importc: "stub_refs".}
  proc y(view: pointer): cdouble {.importc: "stub_y".}
  proc primary(view: pointer): cint {.importc: "stub_primary".}
  proc placements(view: pointer): cint {.importc: "stub_placements".}
  proc x(view: pointer): cdouble {.importc: "stub_x".}
  proc font(view: pointer): cdouble {.importc: "stub_font".}

  suite "UIKit production scene callbacks, no Apple SDK":
    test "template assets, safe turns, safe area, old activations and retired scenes":
      let tmp = createTempDir("leaf-ui-scene-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      var saved: HostResources
      var runtime: Runtime
      setUIKitFactory(proc(resources: HostResources): Application =
        saved = resources
        demo.projectDemoApp(resources))
      require connectScene(1, cast[pointer](1), bundle.cstring, 350, 600, 3) == 1
      runtime = sceneRuntime()
      let revision = runtime.acceptedRevision
      check count() == 4 and refs() == 1
      check nativeView("多文件应用 · 资源随发布包迁移\n") != nil
      check font(nativeView("Leaf Project")) == 26 and x(nativeView("Leaf Project")) == 24
      createSymlink(tmp, bundle / "assets/outside")
      expect UiError: discard saved.readAsset("outside/Counter/leaf.json")
      expect UiError: discard saved.readAsset("../leaf.json")
      let button = nativeView("Add")
      let counter = nativeView("Count: 0")
      require button != nil and counter != nil
      check primary(button) == 1 and y(counter) - y(nativeView("Leaf Project")) == 36
      activateScene(1, 1)
      for n in 1..2:
        require tap(1, 1, button) == 1
        check runtime.acceptedRevision == revision + uint64(n-1)
        turnScene(1, 1, 350, 600)
        check nativeView(("Count: " & $n).cstring) == counter and nativeView("Add") == button
        check runtime.acceptedRevision == revision + uint64(n)
      require tap(1, 1, button) == 1
      suspendScene(1, 1)
      check tap(1, 1, button) == 0
      activateScene(1, 2)
      let beforeResize = placements(counter)
      turnScene(1, 1, 400, 600)
      check placements(counter) == beforeResize
      turnScene(1, 2, 400, 600)
      check placements(counter) == beforeResize + 1
      check nativeView("Count: 2") == counter
      disconnectScene(1)
      check count() == 0 and refs() == 0
      check runtime.committerOwner == 0 and runtime.runtimeClosedInternal
      expect UiError: discard saved.readAsset("message.txt")
      require connectScene(2, cast[pointer](2), bundle.cstring, 350, 600, 3) == 1
      activateScene(2, 1)
      disconnectScene(1)
      check actionScene(1, 1, 1, 1) == 0
      suspendScene(1, 1)
      require tap(2, 1, nativeView("Add")) == 1
      turnScene(1, 1, 350, 600)
      check nativeView("Count: 0") != nil
      turnScene(2, 1, 350, 600)
      check nativeView("Count: 1") != nil
      disconnectScene(2)
    test "partial attach cleanup, rollback, retry and disconnect inside apply":
      let tmp = createTempDir("leaf-ui-fault-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      setUIKitFactory(demo.projectDemoApp)
      failure(1)
      check connectScene(3, cast[pointer](3), bundle.cstring, 350, 600, 2) == 0
      check count() == 0 and refs() == 0
      require connectScene(4, cast[pointer](4), bundle.cstring, 350, 600, 2) == 1
      activateScene(4, 1)
      let rt = sceneRuntime()
      let rev = rt.acceptedRevision
      failure(2)
      require tap(4, 1, nativeView("Add")) == 1
      require tap(4, 1, nativeView("Add")) == 1
      turnScene(4, 1, 350, 600)
      check rt.acceptedRevision == rev and nativeView("Count: 0") != nil
      require tap(4, 1, nativeView("Add")) == 1
      turnScene(4, 1, 350, 600)
      check rt.acceptedRevision == rev + 1 and nativeView("Count: 1") != nil
      failure(3)
      require tap(4, 1, nativeView("Add")) == 1
      require tap(4, 1, nativeView("Add")) == 1
      turnScene(4, 1, 350, 600)
      check rt.acceptedRevision == rev + 2 and rt.runtimeClosedInternal
      check rt.committerOwner == 0 and count() == 0 and refs() == 0

    test "nested main-loop turn gets another safe turn":
      let tmp = createTempDir("leaf-ui-retry-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      setUIKitFactory(demo.projectDemoApp)
      require connectScene(5, cast[pointer](5), bundle.cstring, 350, 600, 2) == 1
      activateScene(5, 1)
      let rt = sceneRuntime()
      let rev = rt.acceptedRevision
      failure(4)
      require tap(5, 1, nativeView("Add")) == 1
      check turnScene(5, 1, 350, 600) == 1
      check rt.acceptedRevision == rev + 1
      check turnScene(5, 1, 350, 600) == 0
      check rt.acceptedRevision == rev + 2 and nativeView("Count: 2") != nil
      disconnectScene(5)
      check count() == 0 and refs() == 0

    test "terminal mount and runtime cleanup refusal: retry only the exact retired owner":
      let tmp = createTempDir("leaf-ui-retire-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      var refusals, disposed = 0
      var resources: HostResources
      let probe = defineComponent[int, int]("UIKitDisposeRegression",
        proc(ctx: MountContext, props: int): int =
          ctx.onDispose(proc(event: LifecycleContext) = inc disposed)
          0,
        proc(ctx: ComponentContext, props, model: int): UiDescription = host(text("probe")))
      setUIKitFactory(proc(host: HostResources): Application =
        resources = host
        result = componentApplication(component(probe, 0), "probe", 350, 600)
        result.executionScope = proc(body: proc() {.closure.}) =
          if refusals > 0:
            dec refusals
            fail("scope refused cleanup")
          body())
      require connectScene(6, cast[pointer](6), bundle.cstring, 350, 600, 2) == 1
      let rt = sceneRuntime()
      refusals = 2 # Mount and then Runtime both reject their scope before its body.
      disconnectScene(6)
      check refusals == 0 and sceneRuntime() == rt and rt.committerOwner == 0 and disposed == 0
      check count() == 0 and refs() == 0
      check actionScene(6, 1, 1, 1) == 0
      disconnectScene(6)
      disconnectScene(6)
      check sceneRuntime() == nil and rt.runtimeClosedInternal and disposed == 1
      expect UiError: discard resources.readAsset("message.txt")

    test "an unrecoverable native restore tells the controller to reconnect next activation":
      let tmp = createTempDir("leaf-ui-remount-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      setUIKitFactory(demo.projectDemoApp)
      require connectScene(7, cast[pointer](7), bundle.cstring, 350, 600, 2) == 1
      activateScene(7, 1)
      let old = sceneRuntime()
      failure(5)
      require tap(7, 1, nativeView("Add")) == 1
      check turnScene(7, 1, 350, 600) == -1
      check old.runtimeClosedInternal and old.committerOwner == 0 and count() == 0
      require connectScene(8, cast[pointer](8), bundle.cstring, 350, 600, 2) == 1
      activateScene(8, 1)
      check nativeView("Count: 0") != nil
      disconnectScene(8)

    test "post-write scope defect drops every wrapper before owner and permits a fresh mount":
      let tmp = createTempDir("leaf-ui-mount-unwind-", "")
      defer: removeDir(tmp)
      let bundle = tmp / "Counter"
      initProject(bundle)
      var failed: Runtime
      var resources: HostResources
      var injected = false
      var defect = true
      setUIKitFactory(proc(host: HostResources): Application =
        resources = host
        result = demo.projectDemoApp(host)
        result.executionScope = proc(body: proc() {.closure.}) =
          body()
          if not injected and count() == 4:
            injected = true
            failed = sceneRuntime()
            if defect: raise newException(AssertionDefect, "probe post-write scope defect")
            raise newException(ValueError, "probe post-write scope refusal"))
      let beforeCreate = created()
      let beforeDrop = dropped()
      check cConnect(9, bundle.cstring) == 0
      echo "post-write Defect: created=", created()-beforeCreate, " dropped=", dropped()-beforeDrop,
        " live=", count(), " refs=", refs(), " live-at-owner-release=", liveOnRelease()
      check injected and created() - beforeCreate == 4
      check dropped() - beforeDrop == 4 and liveOnRelease() == 0
      require count() == 0 and refs() == 0
      check failed.runtimeClosedInternal and failed.committerOwner == 0
      expect UiError: discard resources.readAsset("message.txt")
      require cConnect(10, bundle.cstring) == 1
      activateScene(10, 1)
      require tap(10, 1, nativeView("Add")) == 1
      turnScene(10, 1, 341, 579)
      check nativeView("Count: 1") != nil
      disconnectScene(10)
      check created() == dropped() and refs() == 0 and liveOnRelease() == 0
      defect = false
      injected = false
      let beforeControl = created()
      check cConnect(11, bundle.cstring) == 0
      check injected and created() - beforeControl == 4 and created() == dropped()
      check count() == 0 and refs() == 0 and liveOnRelease() == 0

    test "staged project without assets mounts; only actual reads require an asset":
      let tmp = createTempDir("leaf-ui-optional-assets-", "")
      defer: removeDir(tmp)
      let projectRoot = tmp / "Bare"
      initProject(projectRoot)
      var manifest = parseFile(projectRoot / "leaf.json")
      manifest["include"] = %*["src"]
      writeFile(projectRoot / "leaf.json", $manifest)
      removeDir(projectRoot / "assets")
      const BareSource = staticRead("../fixtures/uikit_bare_app.nim")
      writeFile(projectRoot / "src/app.nim", BareSource)
      let bundle = tmp / "contents"
      stageIosContents(readProject(projectRoot), bundle)
      check not dirExists(bundle / "assets")
      var calls = 0
      var readOnMount = false
      var saved: HostResources
      setUIKitFactory(proc(resources: HostResources): Application =
        inc calls
        saved = resources
        if readOnMount: discard resources.readAsset("missing.txt")
        bare.projectDemoApp(resources))
      require cConnect(21, bundle.cstring) == 1
      check calls == 1 and nativeView("No assets") != nil
      expect UiError: discard saved.readAsset("missing.txt")
      expect UiError: discard saved.readAsset("../Info.plist")
      disconnectScene(21)
      readOnMount = true
      check cConnect(22, bundle.cstring) == 0
      check calls == 2 and refs() == 0 and count() == 0
      try:
        discard saved.readAsset("missing.txt")
        check false
      except UiError as e: check e.msg == "resource host is closed"
      check not dirExists(bundle / "assets")
      readOnMount = false
      writeFile(bundle / "assets", "not a directory")
      check cConnect(23, bundle.cstring) == 0
      removeFile(bundle / "assets")
      createSymlink(tmp, bundle / "assets")
      check cConnect(24, bundle.cstring) == 0
      check calls == 2 and refs() == 0 and count() == 0

      removeFile(bundle / "assets")
      createDir(bundle / "assets")
      require cConnect(25, bundle.cstring) == 1
      removeDir(bundle / "assets")
      createSymlink(tmp, bundle / "assets")
      expect UiError: discard saved.readAsset("Bare/leaf.json")
      disconnectScene(25)
      check count() == 0 and refs() == 0 and liveOnRelease() == 0
