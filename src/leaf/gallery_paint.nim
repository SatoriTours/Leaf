## Shared Gallery paint error and cleanup semantics. No platform handles.
import ./core

proc requireGalleryPaint*(ok:bool,operation:string) =
  if not ok:fail("Gallery paint: " & operation & " failed")

template galleryPaintCleanup*(cleanup, body:untyped) =
  block:
    var primary: ref Exception
    try:
      body
    except CatchableError as error:
      primary=error
      raise error
    except Defect as error:
      primary=error
      raise error
    finally:
      try:
        cleanup
      except UiError as secondary:
        if primary==nil:raise secondary
        primary.msg.add("; cleanup: " & secondary.msg)
