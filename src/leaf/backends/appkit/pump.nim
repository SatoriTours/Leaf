## Shared AppKit pump/ABI boundary. The macOS entry supplies the real bridge;
## Linux pump regression tests link a narrow C implementation of the same ABI.
import std/[os, options]
import ../../[core, diagnostics, styles, backend, backend_session, native_layout, ui_thread]
import ../../native_theme
from ../../ui/tokens import UiBodyFontSize, UiControlHeight, UiControlRadius
import ./host

const Header = currentSourcePath.parentDir / "bridge.h"

{.push cdecl, header: Header, raises: [].}
proc isMainThread(): cint {.importc: "leaf_appkit_main_thread".}
proc openWindow(title: cstring, length: csize_t, width, height: cdouble): pointer
  {.importc: "leaf_appkit_open".}
proc neutralWindow(owner: pointer, dark: cint, canvas, ink, accent, pressed, onAccent: uint32,
                   font, height, radius: cdouble) {.importc: "leaf_appkit_neutral".}
proc contentSize(owner: pointer, width, height, scale: ptr cdouble)
  {.importc: "leaf_appkit_content".}
proc showWindow(owner: pointer) {.importc: "leaf_appkit_show".}
proc windowStatus(owner: pointer): cint {.importc: "leaf_appkit_status".}
proc step(owner: pointer): cint {.importc: "leaf_appkit_step".}
proc takeClick(owner: pointer, handle, binding: ptr uint64): cint
  {.importc: "leaf_appkit_click".}
proc closeWindow(owner: pointer) {.importc: "leaf_appkit_close".}
proc createView(owner: pointer, button: cint, handle, binding: uint64): pointer
  {.importc: "leaf_appkit_create".}
proc writeView(view: pointer, text: cstring, length: csize_t, font: cdouble,
               enabled, primary, singleLine: cint): cint {.importc: "leaf_appkit_write".}
proc measureView(view: pointer, available: cdouble, width, height: ptr cdouble)
  {.importc: "leaf_appkit_measure".}
proc placeView(owner, view: pointer, index: csize_t, x, y, w, h, cx, cy, cw, ch: cdouble)
  {.importc: "leaf_appkit_place".}
proc dropView(view: pointer) {.importc: "leaf_appkit_drop".}
{.pop.}

proc windowPorts(owner: pointer): AppKitPorts =
  AppKitPorts(
    create: proc(handle: NodeHandle, kind: NodeKind, binding: uint64): pointer =
      createView(owner, cint(kind == NodeKind.button), handle.raw, binding),
    write: proc(view: pointer, entity: MountedEntity) =
      let caption = entity.props.accessibility.label.get("")
      let control = entity.props.control
      if writeView(view, caption.cstring, csize_t(caption.len),
          entity.props.decoration.fontSize.get(0.0), cint(control.enabled.get(true)),
          cint(control.variant.get(variantDefault) == variantPrimary), cint(control.singleLine)) == 0:
        fail("AppKit could not set the native caption: " & entity.nodeId),
    measure: proc(view: pointer, available: DipSize): DipSize =
      measureView(view, available.width, addr result.width, addr result.height),
    place: proc(view: pointer, frame, clip: DipRect, index: int) =
      placeView(owner, view, csize_t(index), frame.x, frame.y, frame.width, frame.height,
        clip.x, clip.y, clip.width, clip.height),
    drop: proc(view: pointer) {.raises: [].} = dropView(view))

proc isOpen(status: cint): bool =
  case status
  of 0: false
  of 1: true
  else: fail("AppKit input queue capacity exceeded")

proc runAppKit*(app: Application, diagnostics: Diagnostics = nil,
                cleanupOwner: ptr Runtime = nil): int =
  if cleanupOwner != nil and cleanupOwner[] != nil: fail("cleanup owner slot must be empty")
  if isMainThread() == 0: fail("AppKit must run on the process main thread")
  let guarded = guardUiApplication(app, proc(): uint64 {.raises: [].} = uint64(isMainThread()))
  var runtime: Runtime
  try:
    runtime = newRuntime(guarded, diagnostics = diagnostics)
  except RuntimeCleanupError as failure:
    if cleanupOwner != nil and failure.cleanupRuntime != nil:
      cleanupOwner[] = failure.cleanupRuntime
    raise

  var primary: ref CatchableError
  var window: pointer
  var mount: AppKitMount
  try:
    window = openWindow(app.title.cstring, csize_t(app.title.len), float64(app.width), float64(app.height))
    if window == nil: fail("could not open AppKit window")
    if app.nativeTheme.isShadcn:
      let colors = app.nativeTheme.palette
      neutralWindow(window, cint(app.nativeTheme.isDarkTheme), colors.canvas, colors.ink,
        colors.accent, app.nativeTheme.buttonColors(primary=true, pressed=true).fill,
        colors.onAccent, UiBodyFontSize, UiControlHeight, UiControlRadius)
    var content: DipSize
    var scale: cdouble
    contentSize(window, addr content.width, addr content.height, addr scale)
    mount = mountAppKit(runtime, windowPorts(window), content, scale)
    # Query only the native owner's facts. Do not pump or tear down while a
    # business handler or its candidate is in flight.
    let canDeliver: DeliveryGate = proc(): bool = windowStatus(window) == 1
    var status = windowStatus(window)
    if status.isOpen() and not runtime.runtimeClosedInternal:
      showWindow(window)
      status = windowStatus(window)
    while status.isOpen() and not runtime.runtimeClosedInternal:
      if not step(window).isOpen(): break
      var handle, binding: uint64
      while canDeliver() and takeClick(window, addr handle, addr binding) != 0:
        discard mount.queueClick(NodeHandle(handle), binding)
      mount.safeTurnWithGate(canDeliver)
      if mount.session.faulted: fail("AppKit could not restore the accepted native tree")
      # Also inspect close/fault after the last delivery, without another
      # step that could run AppKit callbacks on a closing window.
      status = windowStatus(window)
  except CatchableError as error:
    primary = error
  finally:
    defer:
      if window != nil: closeWindow(window)
    try: mount.close()
    except CatchableError as cleanup:
      if primary == nil: primary = cleanup
      else: primary.msg.add("; AppKit mount cleanup failed: " & cleanup.msg)
  try:
    runtime.closeRuntime()
  except CatchableError as cleanup:
    if cleanupOwner != nil: cleanupOwner[] = runtime
    let failure = newException(RuntimeCleanupError, if primary == nil: cleanup.msg
      else: primary.msg & "; Runtime cleanup failed: " & cleanup.msg)
    failure.parent = if primary == nil: cleanup else: primary
    failure.cleanupRuntime = runtime
    raise failure
  if primary != nil: raise primary
  0
