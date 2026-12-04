## UIKit Simulator entry; application code supplies only its resource-aware factory.
when not defined(ios):
  {.error: "leaf/ios requires an iOS target".}
import std/os
import ./backends/uikit/scene
export UIKitFactory
{.compile("backends/uikit/bridge.m", "-fobjc-arc").}
{.passL: "-framework UIKit -framework Foundation -framework CoreGraphics -framework CoreFoundation -framework QuartzCore -lobjc".}
proc applicationMain(argc: cint, argv: cstringArray): cint {.importc: "leaf_ui_main",
  header: currentSourcePath.parentDir / "backends/uikit/bridge.h".}

proc runUIKit*(factory: UIKitFactory): int =
  setUIKitFactory(factory)
  let args = @[getAppFilename()] & commandLineParams()
  let argv = allocCStringArray(args)
  defer: deallocCStringArray(argv)
  int(applicationMain(cint(args.len), argv))
