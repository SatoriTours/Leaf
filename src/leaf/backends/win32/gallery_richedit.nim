## Owned system RichEdit and a small typed C bridge (no stream/RTF ingestion).
import std/[os,strutils,widestrs,unicode]
import ../../[core,gallery_document_protocol,native_theme]
import ./[api,measure,skin,gallery_tabs]

const RichHeader=(currentSourcePath.parentDir/"gallery_richedit.h").replace('\\','/')
{.compile:"gallery_richedit.c".}
{.passL:"-lgdi32 -luser32".}

const
  RichClass* = "RICHEDIT50W"
  richEventMask* = 0x445'u32
  richSelectionNotice* = cast[UINT](- 0'i32) + 0x702'u32 # EN_SELCHANGE
  richLinkNotice* = 0x70b'u32
  richReadOnly* = 0x00cf'u32
  richLimit* = 0x435'u32
  richUndoLimit = 0x452'u32 # EM_SETUNDOLIMIT (WM_USER + 82)
  richCtrl = 0x11'i32
  richShift = 0x10'i32

type
  RichPaint {.importc:"PAINTSTRUCT",header:"<windows.h>",bycopy.}=object
    hdc:HDC
  CharRange {.importc:"CHARRANGE",header:"<richedit.h>",bycopy.} = object
    cpMin,cpMax:int32
  RichLinkNotice {.importc:"ENLINK",header:"<richedit.h>",bycopy.}=object
    nmhdr:TabNotice
    msg:UINT
    wParam:WPARAM
    lParam:LPARAM
    chrg:CharRange
  NativeSpan* {.importc:"LeafRichSpan",header:RichHeader,bycopy.}=object
    first,last,style:int32
    color:uint32
  RichFormat* = object
    starts:seq[int32]
    hidden:seq[NativeSpan]

proc loadRichEdit*():pointer {.importc:"leaf_rich_load",header:RichHeader,cdecl.}
proc unloadRichEdit*(module:pointer):int32 {.importc:"leaf_rich_unload",header:RichHeader,cdecl.}
proc readRich(window:HWND,buffer:WidePtr,capacity:int32):int32 {.importc:"leaf_rich_read",header:RichHeader,cdecl.}
proc replaceRich(window:HWND,buffer:WidePtr,readOnly,mode:int32):int32 {.importc:"leaf_rich_replace",header:RichHeader,cdecl.}
proc formatRich(window:HWND,length:int32,spans:ptr NativeSpan,count:int32,ink,paper:uint32,
    mode,points:int32):int32 {.importc:"leaf_rich_format",header:RichHeader,cdecl.}
proc paintGutter(window,editor:HWND,dc:HDC,starts:ptr int32,count:int32,hidden:ptr NativeSpan,
    hiddenCount:int32,ink,paper:uint32,gap:int32):int32 {.importc:"leaf_rich_gutter",header:RichHeader,cdecl.}

proc BeginPaint(w:HWND,p:ptr RichPaint):HDC {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc EndPaint(w:HWND,p:ptr RichPaint):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc keyState*(key:int32):int16 {.stdcall,dynlib:"user32.dll",importc:"GetKeyState",raises:[].}
proc sysColor(index:int32):DWORD {.stdcall,dynlib:"user32.dll",importc:"GetSysColor",raises:[].}

proc documentPalette(theme:NativeTheme):tuple[ink,paper,mute,link,stringColor,number,added,removed:uint32] =
  if highContrastActive() or theme==systemTheme:
    let ink=sysColor(8)
    return (ink,sysColor(5),ink,sysColor(26),ink,ink,ink,ink)
  if theme.isDarkTheme:
    (0x00f6ede7'u32,0x002d231c'u32,0x00b5a690'u32,0x00ffc1a4'u32,0x00aadd98'u32,
     0x00eed3a4'u32,0x00a4e3ab'u32,0x00a9a0ff'u32)
  else:
    (0x00312620'u32,0x00ffffff'u32,0x00786456'u32,0x00cb521c'u32,0x00436b26'u32,
     0x0090481f'u32,0x00457024'u32,0x00352bb1'u32)

proc prepareRich*(window:HWND,mode:DocumentMode) =
  discard SendMessageW(window,0x45b,0,0) # EM_AUTOURLDETECT off
  discard SendMessageW(window,richEventMask,0,0x04080001) # LINK | SELCHANGE | CHANGE
  discard SendMessageW(window,richLimit,0,
    LPARAM(if mode==DocumentMode.editor:MaxDocumentBytes else:MaxDocumentDisplayBytes))
  discard SendMessageW(window,richUndoLimit,100,0)

proc richText*(window:HWND):string =
  let n=GetWindowTextLengthW(window)
  if n<0 or n>2*MaxDocumentDisplayBytes:fail("invalid RichEdit length")
  let capacity=n+4
  let buffer=newWideCString(int(capacity))
  let read=readRich(window,cast[WidePtr](unsafeAddr buffer[0]),capacity)
  if read<0 or read>=capacity-1:fail("RichEdit read failed or truncated")
  newlineText($buffer)

proc replaceRichText*(window:HWND,value:string,readOnly:bool,mode:int) =
  let text=checkedWide(value.replace("\n","\r"))
  if replaceRich(window,unsafeAddr text[0],int32(ord(readOnly)),int32(mode))==0 or
      richText(window)!=value:
    fail("RichEdit plain text replacement failed")

proc richSelection*(window:HWND):TextRange =
  var area:CharRange
  discard SendMessageW(window,0x434,0,cast[LPARAM](addr area))
  TextRange(first:int(area.cpMin),last:int(area.cpMax))

proc setRichSelection*(window:HWND,selected:TextRange,reveal=false) =
  var area=CharRange(cpMin:int32(selected.first),cpMax:int32(selected.last))
  discard SendMessageW(window,0x437,0,cast[LPARAM](addr area))
  if reveal:discard SendMessageW(window,0x00b7,0,0) # EM_SCROLLCARET

proc linkNoticeRange*(lp:LPARAM):tuple[click:bool,range:TextRange] =
  let n=cast[ptr RichLinkNotice](lp)
  (n.msg==0x0202,TextRange(first:int(n.chrg.cpMin),last:int(n.chrg.cpMax)))

proc pasteUnicode*(window:HWND) =
  discard SendMessageW(window,0x440,13,0) # EM_PASTESPECIAL / CF_UNICODETEXT

proc applyRichFormat*(window:HWND,text:string,d:DocumentProps,theme:NativeTheme):RichFormat =
  let p=documentPalette(theme)
  var records:seq[NativeSpan]
  for span in d.spans:
    let color=case span.format
      of DocFormat.link:p.link
      of DocFormat.string:p.stringColor
      of DocFormat.number,DocFormat.literal:p.number
      of DocFormat.added:p.added
      of DocFormat.removed:p.removed
      else:p.mute
    let native=NativeSpan(first:int32(span.first),last:int32(span.last),style:int32(ord(span.format)),color:color)
    records.add(native)
    if span.format==DocFormat.hidden:result.hidden.add(native)
  let data=if records.len==0:nil else:addr records[0]
  let length=utf16Length(text)
  if formatRich(window,int32(length),data,int32(records.len),p.ink,p.paper,
      int32(ord(d.mode)),10)==0:fail("RichEdit format transaction failed")
  if d.mode==DocumentMode.editor:
    var position=0'i32
    result.starts.add(position)
    for c in text.runes:
      position+=(if c.int>0xffff:2 else:1)
      if c.int==10:result.starts.add(position)

proc drawRichGutter*(window,peer:HWND,message:UINT,wp:WPARAM,model:RichFormat,theme:NativeTheme) =
  var paint:RichPaint
  let dc=if message==0x0318:cast[HDC](wp) else:BeginPaint(window,addr paint)
  if dc==nil:fail("RichEdit gutter DC unavailable")
  defer:
    if message==0x000f:discard EndPaint(window,addr paint)
  let p=documentPalette(theme)
  let starts=if model.starts.len==0:nil else:unsafeAddr model.starts[0]
  let hidden=if model.hidden.len==0:nil else:unsafeAddr model.hidden[0]
  if paintGutter(window,peer,dc,starts,int32(model.starts.len),hidden,int32(model.hidden.len),
      p.mute,p.paper,max(3'i32,int32(GetDpiForWindow(window)) div 16))==0:
    fail("RichEdit gutter paint failed")
