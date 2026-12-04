## The native bridge owns WIC interfaces for one synchronous decode.
import std/[options, os, strutils]
import ../../image_protocol
import ./api

const Header=(currentSourcePath.parentDir/"gallery_media.h").replace('\\','/')
{.compile:"gallery_media.c".}
{.passL:"-lole32 -lmsimg32 -lgdi32".}

proc decode(bytes:pointer,length:uint32,format:int32,edge,pixels,width,height:uint32,
    cover:int32,capacity:uint32,output:ptr pointer,outW,outH:ptr uint32):int32
    {.importc:"leaf_gallery_decode",header:Header.}
proc freePixels(pixels:pointer) {.importc:"leaf_gallery_free",header:Header.}
proc blend(dc:HDC,x,y,w,h,sw,sh:int32,bytes:pointer,failBlend:int32):int32
    {.importc:"leaf_gallery_blend",header:Header.}

proc decodeGalleryMedia*(source:GalleryImageSource,width,height:int,fit:ImageFit):Option[GalleryImagePixels] =
  if source.bytes.len==0 or source.bytes.len>GalleryImageInputBytes or
      min(width,height)<=0 or max(width,height)>65535:return
  let edge=max(width,height)
  let w=if edge>GalleryImageOutputEdge:max(1,int(int64(width)*GalleryImageOutputEdge div edge)) else:width
  let h=if edge>GalleryImageOutputEdge:max(1,int(int64(height)*GalleryImageOutputEdge div edge)) else:height
  var pixels:pointer
  var outW,outH:uint32
  if decode(unsafeAddr source.bytes[0],uint32(source.bytes.len),int32(ord(source.format)),
      GalleryImageSourceEdge,GalleryImageSourcePixels,uint32(w),uint32(h),
      int32(ord(fit==ImageFit.cover)),uint32(w*h*4),addr pixels,addr outW,addr outH)==0:return
  defer:freePixels(pixels)
  if pixels==nil or outW==0 or outH==0 or outW>uint32(w) or outH>uint32(h):return
  var data=newString(int(outW*outH*4))
  copyMem(addr data[0],pixels,data.len)
  some(GalleryImagePixels(width:int(outW),height:int(outH),bgra:data))

proc blendGalleryMedia*(dc:HDC,x,y,w,h:int32,bitmap:GalleryImagePixels,failBlend:bool):bool =
  if min(bitmap.width,bitmap.height)<=0 or max(bitmap.width,bitmap.height)>GalleryImageOutputEdge or
      bitmap.bgra.len!=bitmap.width*bitmap.height*4:return false
  blend(dc,x,y,w,h,int32(bitmap.width),int32(bitmap.height),unsafeAddr bitmap.bgra[0],int32(ord(failBlend)))!=0
