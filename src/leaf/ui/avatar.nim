import std/[unicode, sequtils, options, tables]
import ../core
import ./[icons, gallery_image]

const GalleryAvatarSize* = 36.0

proc avatarInitials*(name: string): string =
  let parts = name.splitWhitespace().filterIt(it.len != 0)
  if parts.len == 0: return ""
  let first = parts[0].runeAt(0)
  if int(first) > 127: return $first
  result = $first.toUpper()
  if parts.len > 1: result.add($parts[^1].runeAt(0).toUpper())

proc avatar*(name: string, key = ""): Node =
  # Nim 2.2.6 unicode.strip can raise on all-whitespace input.
  let caption = if name.len==0 or unicode.isSpace(name): "" else: unicode.strip(name)
  let attrs = if caption.len == 0:
      style({"ui_role":"galleryAvatar","button_icon": $ButtonIcon.person})
    else: style({"ui_role":"galleryAvatar"})
  # The stock STATIC's text is its accessible name; the skin displays initials.
  core.ui(NodeKind.text,key=key,text=(if caption.len == 0: "默认头像" else: caption),
    attributes=attrs,styles=style({"width": $GalleryAvatarSize,"height": $GalleryAvatarSize}))

proc avatarImage*(name, bytes: string, key = ""): Node =
  let fallback=avatar(name,key)
  let source=galleryImageSource(bytes)
  if source.isNone:return fallback
  var attrs=mediaAttributes(source.get,"galleryAvatar",ImageFit.cover)
  if "button_icon" in fallback.attributes:attrs["button_icon"]= $ButtonIcon.person
  core.ui(NodeKind.text,key=key,text=fallback.text,attributes=attrs,styles=fallback.styles)
