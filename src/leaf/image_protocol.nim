## Typed bitmap payload. No paths, streams, decoder handles or platform state.
import std/options

const
  GalleryBitmapLimit* = 384
  GalleryBitmapBytes* = 54 + GalleryBitmapLimit * GalleryBitmapLimit * 4
  GalleryBitmapEncodedLimit* = (GalleryBitmapBytes + 2) div 3 * 4
  GalleryImageMaxDip* = 4096.0
  GalleryImageInputBytes* = 8 * 1024 * 1024
  GalleryImageSourceEdge* = 10_000
  GalleryImageSourcePixels* = 32_000_000
  GalleryImageOutputEdge* = 1024
  # A multiple of three; the Base64 chunk fits the independent UI string budget.
  GalleryMediaChunkBytes* = 768 * 1024
  GalleryMediaChunks* = (GalleryImageInputBytes + GalleryMediaChunkBytes - 1) div GalleryMediaChunkBytes

type
  ImageFit* {.pure.} = enum contain, cover
  GalleryBitmap* = object
    width*, height*: int
    pixels*: string ## Top-down DWORD-aligned BGRX, alpha ignored.
  ImageBox* = tuple[x,y,width,height:int]
  GalleryImageFormat* {.pure.} = enum png, jpeg, bmp
  GalleryImageSource* = object
    format*: GalleryImageFormat
    bytes*: string
  GalleryImagePixels* = object
    width*, height*: int
    bgra*: string ## Top-down 32-bit premultiplied BGRA.

func mediaKey*(i:int): string = "ui_media_" & $i

func withinImageSourceBudget*(width,height:uint32): bool =
  width>0 and height>0 and width<=GalleryImageSourceEdge and height<=GalleryImageSourceEdge and
    uint64(width)*uint64(height)<=GalleryImageSourcePixels

proc galleryImageSource*(bytes:string): Option[GalleryImageSource] =
  ## A bounded container preflight, not a decoder. Win32 verifies the frame.
  if bytes.len<4 or bytes.len>GalleryImageInputBytes:return
  func word(offset:int,little:bool):uint32 =
    for i in 0..3:
      result=(result shl 8) or uint32(ord(bytes[offset+(if little:3-i else:i)]))
  var format:GalleryImageFormat
  if bytes.len>=45 and bytes[0..7]=="\x89PNG\r\n\x1a\n":
    if word(8,false)!=13 or bytes[12..15]!="IHDR" or
        not withinImageSourceBudget(word(16,false),word(20,false)):return
    var pos=33
    var data=false
    while pos<=bytes.len-12:
      let n=word(pos,false)
      if n>uint32(bytes.len-pos-12):return
      case bytes[pos+4..pos+7]
      of "IDAT":data=true
      of "IEND":
        if n!=0 or pos+12!=bytes.len or not data:return
        return some(GalleryImageSource(format:GalleryImageFormat.png,bytes:bytes))
      of "acTL","fdAT","fcTL":return # single still frame only
      else:discard
      pos+=int(n)+12
    return
  elif bytes[0..2]=="\xff\xd8\xff" and bytes[^2..^1]=="\xff\xd9":
    format=GalleryImageFormat.jpeg
  elif bytes.len>=26 and bytes[0..1]=="BM" and word(2,true)==uint32(bytes.len) and
      word(10,true)>=26 and word(10,true)<uint32(bytes.len):
    format=GalleryImageFormat.bmp
  else:return
  some(GalleryImageSource(format:format,bytes:bytes))

proc decodeBitmap*(bytes: string): Option[GalleryBitmap] =
  ## P2 subset: Windows BITMAPINFOHEADER BMP, uncompressed 24/32-bit only.
  if bytes.len < 54 or bytes.len > GalleryBitmapBytes or bytes[0..1]!="BM": return
  proc le(offset,size:int): uint32 =
    for i in 0..<size: result = result or (uint32(ord(bytes[offset+i])) shl (i*8))
  if le(2,4)!=uint32(bytes.len) or le(14,4)!=40 or le(26,2)!=1 or le(30,4)!=0: return
  let bits=le(28,2)
  if bits notin [24'u32,32'u32]: return
  let start=le(10,4)
  let w=cast[int32](le(18,4))
  let signedH=cast[int32](le(22,4))
  if start<54 or start>uint32(bytes.len) or w<=0 or w>GalleryBitmapLimit or
      signedH==0 or signedH < -GalleryBitmapLimit or signedH>GalleryBitmapLimit: return
  let h=int(abs(signedH))
  let width=int(w)
  let stride=(width*int(bits) div 8+3) and not 3
  let size=stride*h
  if int(start)+size!=bytes.len or le(34,4) notin [0'u32,uint32(size)]: return
  var resultPixels=newString(width*h*4)
  for y in 0..<h:
    let row=int(start)+(if signedH>0: h-1-y else: y)*stride
    for x in 0..<width:
      let src=row+x*(int(bits) div 8)
      let dst=(y*width+x)*4
      for c in 0..2: resultPixels[dst+c]=bytes[src+c]
      resultPixels[dst+3]='\0'
  some(GalleryBitmap(width:width,height:h,pixels:resultPixels))

proc imagePlacement*(srcW,srcH,destW,destH:int,fit:ImageFit): ImageBox =
  ## Centered destination rectangle in physical pixels. Cover is clipped by the target.
  if min(min(srcW,srcH),min(destW,destH))<=0 or max(srcW,srcH)>GalleryImageOutputEdge or
      max(destW,destH)>65535:return
  let xScale=float64(destW)/float64(srcW)
  let yScale=float64(destH)/float64(srcH)
  let scale=if fit==ImageFit.contain: min(xScale,yScale) else: max(xScale,yScale)
  result.width=max(1,int(float64(srcW)*scale+0.5))
  result.height=max(1,int(float64(srcH)*scale+0.5))
  result.x=(destW-result.width) div 2
  result.y=(destH-result.height) div 2
