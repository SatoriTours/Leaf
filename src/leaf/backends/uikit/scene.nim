## Main-thread scene ingress. Target/action captures facts only. The deferred
## turn owns the Runtime; lifecycle reentry can revoke admission, not tear down
## a transaction while it is applying native writes.
import std/[os, options, math]
from std/posix import ENOENT
import ../../[core, backend, backend_session, styles, native_layout, project, app_resources, ui_thread]
import ../apple_views

const Header = currentSourcePath.parentDir / "bridge.h"

{.push cdecl, header: Header, raises: [].}
proc isMainThread(): cint {.importc: "leaf_ui_main_thread".}
proc retain(owner: pointer) {.importc: "leaf_ui_retain".}
proc release(owner: pointer) {.importc: "leaf_ui_release".}
proc logError(msg: cstring) {.importc: "leaf_ui_log".}
proc createView(owner: pointer, button: cint, handle, binding: uint64): pointer
  {.importc: "leaf_ui_create".}
proc writeView(view: pointer, text: cstring, length: csize_t, font: cdouble,
               enabled, primary, singleLine: cint): cint {.importc: "leaf_ui_write".}
proc measureView(view: pointer, available: cdouble, width, height: ptr cdouble)
  {.importc: "leaf_ui_measure".}
proc placeView(owner, view: pointer, index: csize_t, x, y, w, h, cx, cy, cw, ch: cdouble)
  {.importc: "leaf_ui_place".}
proc dropView(view: pointer) {.importc: "leaf_ui_drop".}
{.pop.}

proc windowPorts(owner: pointer): ApplePorts =
  ApplePorts(
    create: proc(handle: NodeHandle, kind: NodeKind, binding: uint64): pointer =
      createView(owner, cint(kind == NodeKind.button), handle.raw, binding),
    write: proc(view: pointer, entity: MountedEntity) =
      let caption = entity.props.accessibility.label.get("")
      let control = entity.props.control
      if writeView(view, caption.cstring, csize_t(caption.len),
          entity.props.decoration.fontSize.get(0.0), cint(control.enabled.get(true)),
          cint(control.variant.get(variantDefault) == variantPrimary), cint(control.singleLine)) == 0:
        fail("UIKit could not set the native caption: " & entity.nodeId),
    measure: proc(view: pointer, available: DipSize): DipSize =
      measureView(view, available.width, addr result.width, addr result.height),
    place: proc(view: pointer, frame, clip: DipRect, index: int) =
      placeView(owner, view, csize_t(index), frame.x, frame.y, frame.width, frame.height,
        clip.x, clip.y, clip.width, clip.height),
    drop: proc(view: pointer) {.raises: [].} = dropView(view))

type
  UIKitFactory* = proc(resources: HostResources): Application
  Click = tuple[handle: NodeHandle, binding, observedRevision: uint64]
  Scene = ref object
    id, epoch: uint64
    owner: pointer
    busy, active, closing, needsTurn: bool
    clicks: seq[Click]
    resources: HostResources
    runtime: Runtime
    mount: AppleMount

var current: Scene
var lastId: uint64
var factory: UIKitFactory

proc setUIKitFactory*(value: UIKitFactory) =
  if isMainThread() == 0 or value == nil or current != nil: fail("invalid UIKit factory registration")
  factory = value

proc sceneRuntime*(): Runtime =
  if isMainThread() == 0: fail("UIKit scene requires the main thread")
  if current != nil: current.runtime else: nil

proc validDimension(n: float64): bool =
  n > 0 and n.classify notin {fcNan, fcInf, fcNegInf}

proc live(s: Scene, id: uint64): bool =
  s != nil and s.id == id and not s.closing

proc admits(s: Scene, id, epoch: uint64): bool =
  s.live(id) and s.active and s.epoch == epoch

proc finish(s: Scene) =
  if s == nil or s.busy or not s.closing: return
  s.busy = true
  defer: s.busy = false
  try:
    s.mount.close()
  except Exception as e: logError(e.msg.cstring)
  if s.mount != nil and not s.mount.session.disposed: return # exact lease remains retryable
  s.mount = nil
  if s.owner != nil:
    release(s.owner)
    s.owner = nil
  if s.runtime != nil:
    s.runtime.closeRuntime() # retain this exact runtime/resources if its scope refuses
    s.runtime = nil
  if s.resources != nil: s.resources.close()
  current = nil

template callback(body: untyped) =
  ## No exception (including a Defect) may unwind through Objective-C.
  if isMainThread() != 0:
    try: body
    except Exception as e: logError(e.msg.cstring)

proc hasAssetDirectory(path: string): bool =
  try:
    case getFileInfo(path, followSymlink = false).kind
    of pcDir: return true
    of pcLinkToFile, pcLinkToDir: fail("UIKit asset root cannot be a symlink")
    of pcFile: fail("UIKit asset root must be a directory")
  except OSError as e:
    if e.errorCode != ENOENT: raise
    return false

proc connectScene*(id: uint64, owner: pointer, bundle: cstring,
                   width, height, scale: cdouble): cint {.cdecl, exportc: "leaf_ui_connect".} =
  callback:
    if id <= lastId: return 0
    if current != nil: current.finish()
    if current != nil or owner == nil or bundle == nil or factory == nil or
        not validDimension(width) or not validDimension(height) or not validDimension(scale): return 0
    lastId = id
    let s = Scene(id: id, owner: owner, busy: true)
    retain(owner)
    current = s
    try:
      let path = $bundle
      if not path.isAbsolute or not dirExists(path): fail("UIKit requires the absolute scene bundle")
      let assets = realPath(path) / "assets"
      let present = hasAssetDirectory(assets)
      s.resources = readOnlyResources(proc(relative: string, limit: int): string =
        if not present or not hasAssetDirectory(assets): fail("missing UIKit bundle asset: " & relative)
        readBoundedFileInternal(resolve(assets, relative), limit))
      let app = guardUiApplication(factory(s.resources), proc(): uint64 {.raises: [].} = uint64(isMainThread()))
      try: s.runtime = newRuntime(app)
      except RuntimeCleanupError as e:
        s.runtime = e.cleanupRuntime
        raise
      if not s.closing:
        s.mount = mountApple(s.runtime, windowPorts(owner), DipSize(width: width, height: height), scale, "UIKit")
      if not s.closing: result = 1
    except Exception as e:
      logError(e.msg.cstring)
      s.closing = true
    finally:
      s.busy = false
      s.finish()

proc activateScene*(id, epoch: uint64) {.cdecl, exportc: "leaf_ui_activate".} =
  callback:
    if current.live(id) and epoch > current.epoch:
      current.clicks.setLen(0)
      current.epoch = epoch
      current.active = true

proc suspendScene*(id, epoch: uint64) {.cdecl, exportc: "leaf_ui_suspend".} =
  callback:
    if current.admits(id, epoch):
      current.active = false
      current.clicks.setLen(0)

proc actionScene*(id, epoch, handle, binding: uint64): cint {.cdecl, exportc: "leaf_ui_action".} =
  callback:
    if current.admits(id, epoch) and handle != 0 and binding != 0:
      if current.clicks.len >= 256: fail("UIKit input queue capacity exceeded")
      current.clicks.add((NodeHandle(handle), binding, current.runtime.acceptedRevision))
      result = 1

proc turnScene*(id, epoch: uint64, width, height: cdouble): cint {.cdecl, discardable, exportc: "leaf_ui_turn".} =
  callback:
    let s = current
    if not s.admits(id, epoch) or not validDimension(width) or not validDimension(height): return
    if s.busy:
      s.needsTurn = true
      return
    s.needsTurn = false
    s.busy = true
    try:
      let pending = move(s.clicks)
      s.mount.resize(DipSize(width: width, height: height))
      for click in pending:
        if not s.admits(id, epoch): break
        if s.mount.queueClickAt(click.handle, click.binding, click.observedRevision):
          s.mount.safeTurn()
        if s.mount.session.faulted: fail("UIKit could not restore the accepted tree")
        if s.runtime.runtimeClosedInternal: s.closing = true
    except Exception as e:
      logError(e.msg.cstring)
      s.closing = true
    finally:
      s.busy = false
      result = if s.closing: -1 else: cint(s.active and (s.clicks.len != 0 or s.needsTurn))
      s.finish()

proc disconnectScene*(id: uint64) {.cdecl, exportc: "leaf_ui_disconnect".} =
  callback:
    let s = current
    if s != nil and s.id == id:
      s.closing = true
      s.active = false
      s.clicks.setLen(0)
      s.finish()
