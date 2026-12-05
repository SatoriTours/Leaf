import std/unittest
import leaf/[core,gallery_paint]

suite "Gallery paint scope":
  test "early successful paint exits still release the saved DC":
    var cleaned=0
    proc paint():bool =
      galleryPaintCleanup(inc cleaned):
        return true
    check paint()
    check cleaned==1

  test "a failed paint operation is not reported as success":
    requireGalleryPaint(true,"nothing needed")
    try:
      requireGalleryPaint(false,"SaveDC (media)")
      check false
    except UiError as error:
      check error.msg=="Gallery paint: SaveDC (media) failed"

  test "inner restore failure skips fallback and performs outer cleanup":
    var steps:seq[string]
    try:
      galleryPaintCleanup(
        steps.add("EndPaint"),
        galleryPaintCleanup(
          steps.add("outer RestoreDC"),
          block:
            galleryPaintCleanup(
              requireGalleryPaint(false,"RestoreDC (clip)"),
              steps.add("try bitmap"))
            steps.add("unsafe fallback")))
      check false
    except UiError as error:
      check error.msg=="Gallery paint: RestoreDC (clip) failed"
    check steps== @["try bitmap","outer RestoreDC","EndPaint"]

  test "later cleanup failures retain the primary error and are counted once":
    var attempts=0
    try:
      galleryPaintCleanup(
        block:
          inc attempts
          requireGalleryPaint(false,"EndPaint"),
        galleryPaintCleanup(
          block:
            inc attempts
            requireGalleryPaint(false,"RestoreDC (media)"),
          requireGalleryPaint(false,"SaveDC (clip)")))
      check false
    except UiError as error:
      check error.msg=="Gallery paint: SaveDC (clip) failed; cleanup: Gallery paint: RestoreDC (media) failed; cleanup: Gallery paint: EndPaint failed"
    check attempts==2
