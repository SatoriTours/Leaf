## macOS desktop entry. AppKit callbacks never call Nim: they only record
## input/close facts. A main-thread pump submits those facts after sendEvent.
when not (defined(macosx) and not defined(ios)):
  {.error: "AppKit desktop host requires macOS, not iOS".}
import ./appkit/pump
export pump.runAppKit

{.compile("appkit/bridge.m", "-fno-objc-arc").}
{.passL: "-framework AppKit -framework Foundation -lobjc".}
