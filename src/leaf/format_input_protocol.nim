## Strict ASCII code values and unassociated sRGB/RGBA channels.
import std/[options,strutils]

type Rgba8* = object
  r*,g*,b*,a*:uint8

func validOtp*(value:string,length:int):bool =
  if length notin 1..12 or value.len>length:return false
  for c in value:
    if c notin {'0'..'9'}:return false
  true

func completedOtp*(oldValue,newValue:string,length:int):bool =
  newValue!=oldValue and newValue.len==length and validOtp(newValue,length)

func parseRgba*(value:string):Option[Rgba8] =
  if value.len notin [7,9] or value[0]!='#':return
  var bytes:array[4,uint8]=[0'u8,0,0,255]
  for i in 1..<value.len:
    let c=value[i]
    let nibble=case c
      of '0'..'9':ord(c)-ord('0')
      of 'A'..'F':ord(c)-ord('A')+10
      of 'a'..'f':ord(c)-ord('a')+10
      else:return
    if i mod 2==1:bytes[(i-1) div 2]=uint8(nibble*16)
    else:bytes[(i-1) div 2]=bytes[(i-1) div 2] or uint8(nibble)
  some(Rgba8(r:bytes[0],g:bytes[1],b:bytes[2],a:bytes[3]))

func formatRgba*(color:Rgba8):string =
  "#" & toHex(color.r,2) & toHex(color.g,2) & toHex(color.b,2) & toHex(color.a,2)

func overChecker*(channel,alpha,background:uint8):uint8 =
  uint8((int(channel)*int(alpha)+int(background)*(255-int(alpha))+127) div 255)
