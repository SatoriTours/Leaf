## Compatibility entry point for the AppKit pump and its consumers.
import ../apple_views
import ../../[core, native_layout]
export apple_views.session, apple_views.queueClick, apple_views.safeTurn,
       apple_views.safeTurnWithGate, apple_views.close

type
  AppKitPorts* = ApplePorts
  AppKitMount* = AppleMount

proc mountAppKit*(runtime: Runtime, ports: AppKitPorts, content: DipSize,
                  scale: float64): AppKitMount =
  mountApple(runtime, ports, content, scale, "AppKit")
