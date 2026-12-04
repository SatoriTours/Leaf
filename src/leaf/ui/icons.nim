## Finite stock vector symbols; a separate caption is retained for accessibility.
import std/unicode
import ../[core, styles]
export ButtonIcon

const GalleryGlyphSize* = 16.0

proc icon*(glyph: ButtonIcon, label: string, key = ""): Node =
  if glyph == ButtonIcon.none or label.len == 0 or unicode.isSpace(label):
    fail("gallery icon requires a glyph and accessible name")
  core.ui(NodeKind.text, key=key, text=label,
    styles=style({"width": $GalleryGlyphSize, "height": $GalleryGlyphSize}),
    attributes=style({"ui_role":"galleryIcon", "button_icon": $glyph}))
