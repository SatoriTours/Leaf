## Decode actual local file bytes supplied by the caller. This API never opens a URL.
import std/[base64, math, options, tables, unicode]
import ../[core, image_protocol]
export image_protocol

proc mediaAttributes*(source:GalleryImageSource,role:string,fit:ImageFit): Styles =
  result=style({"ui_role":role,"ui_image_fit": $fit})
  for offset in countup(0,source.bytes.high,GalleryMediaChunkBytes):
    result[mediaKey(offset div GalleryMediaChunkBytes)]=
      encode(source.bytes[offset..<min(offset+GalleryMediaChunkBytes,source.bytes.len)])

proc image*(bytes,label:string,key="",fit=ImageFit.contain,width=240.0,height=128.0): Node =
  if label.len==0 or unicode.isSpace(label):fail("gallery image requires an accessible name")
  for size in [width,height]:
    if classify(size) in {fcNan,fcInf,fcNegInf} or size<=0 or size>GalleryImageMaxDip:
      fail("gallery image size must be positive and within DIP budget")
  let source=galleryImageSource(bytes)
  let caption=if source.isSome:label else:label & " · 图片不可用"
  let attrs=if source.isSome:mediaAttributes(source.get,"galleryImage",fit)
    else:style({"ui_role":"galleryImage"})
  core.ui(NodeKind.text,key=key,text=caption,attributes=attrs,
    styles=style({"width": $width,"height": $height}))

proc readLocalFile(file:File,limit:int):string =
  # Do not advance the caller's file beyond one byte past the byte budget.
  if file==nil:return ""
  try:
    result=newString(limit+1)
    let count=file.readBuffer(addr result[0],result.len)
    if count>limit:result.setLen(0)
    else:result.setLen(count)
  except IOError:
    result=""

proc readImageFile*(file:File):string =
  ## Reads from the current position of a caller-owned file, never opens or closes it.
  readLocalFile(file,GalleryImageInputBytes)

proc readBitmapFile*(file:File):string =
  ## Legacy helper for the smaller portable BMP decoder.
  readLocalFile(file,GalleryBitmapBytes)
