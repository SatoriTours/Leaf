## Narrow USER32/COMCTL32 adapter; model requests are owned by the normal Host.
import std/[strutils]
import ../../[core,gallery_action_protocol]
import ./[api,measure]

proc CreatePopupMenu():HMENU {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc AppendMenuW(menu:HMENU,flags:UINT,id:UINT_PTR,label:WidePtr):BOOL
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc DestroyMenu(menu:HMENU):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc TrackPopupMenuEx(menu:HMENU,flags:UINT,x,y:int32,parent:HWND,params:pointer):UINT
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc nativeMenu*(owner,trigger:HWND,items:openArray[ActionItem]):string =
  ## Native menu mode supplies keyboard, placement and genuine menu UIA/MSAA.
  var anchor:RECT
  if GetWindowRect(trigger,addr anchor)==0:fail("Gallery menu anchor is unavailable")
  let native=CreatePopupMenu()
  if native==nil:fail("CreatePopupMenu failed")
  defer:discard DestroyMenu(native)
  for i,item in items:
    # Mnemonics are not part of the API; display & literally.
    let label=checkedWide(item.label.replace("&","&&"))
    if AppendMenuW(native,(if item.disabled:3'u32 else:0'u32),uint(i+1),unsafeAddr label[0])==0:
      fail("AppendMenuW failed")
  setLastError(0)
  let selected=TrackPopupMenuEx(native,0x100 or 0x80,anchor.left,anchor.bottom,owner,nil)
  if selected==0:
    if lastError()!=0:fail("TrackPopupMenuEx failed")
    return ""
  if selected<=uint32(items.len) and not items[int(selected)-1].disabled:items[int(selected)-1].id
  else:""

type
  TrackMouse {.importc:"TRACKMOUSEEVENT",header:"<windows.h>",bycopy.}=object
    cbSize,dwFlags:DWORD
    hwndTrack:HWND
    dwHoverTime:DWORD
  TipInfo {.importc:"TOOLINFOW",header:CommonControlsHeader,bycopy.}=object
    cbSize,uFlags:UINT
    hwnd:HWND
    uId:UINT_PTR
    rect:RECT
    hinst:HINSTANCE
    lpszText:WidePtr
    lParam:LPARAM
    lpReserved:pointer
  NativeTip* = object
    window:HWND
    anchor:HWND
    text:seq[WCHAR]
    visible:bool

proc TrackMouseEvent(event:ptr TrackMouse):BOOL
  {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc trackTipMouse*(anchor:HWND,cancel=false):bool =
  var track=TrackMouse(cbSize:DWORD(sizeof(TrackMouse)),dwFlags:(if cancel:0x80000003'u32 else:3'u32),
    hwndTrack:anchor,dwHoverTime:350)
  TrackMouseEvent(addr track)!=0

proc info(t:var NativeTip):TipInfo =
  TipInfo(cbSize:UINT(sizeof(TipInfo)),uFlags:0x21,hwnd:t.anchor,uId:cast[UINT_PTR](t.anchor),
    lpszText:addr t.text[0]) # TTF_IDISHWND | TTF_TRACK

proc closeTip*(t:var NativeTip):bool =
  if t.window!=nil and IsWindow(t.window)!=0 and DestroyWindow(t.window)==0:return false
  t=NativeTip()
  true

proc tipPosition(t:NativeTip):bool =
  var r:RECT
  if GetWindowRect(t.anchor,addr r)==0 or r.left notin -32768'i32..32767'i32 or
      r.bottom notin -32768'i32..32767'i32:return false
  let pos=uint32(cast[uint16](int16(r.left))) or (uint32(cast[uint16](int16(r.bottom))) shl 16)
  discard SendMessageW(t.window,0x0412,0,LPARAM(pos)) # TTM_TRACKPOSITION
  true

proc showTip*(t:var NativeTip,anchor,owner:HWND,text:string) =
  if t.window==nil or IsWindow(t.window)==0:
    let cls=checkedWide("tooltips_class32")
    let empty=checkedWide("")
    t=NativeTip(anchor:anchor,text:checkedWide(text))
    t.window=CreateWindowExW(0x08000000,unsafeAddr cls[0],unsafeAddr empty[0],0x80000003'u32,
      0,0,0,0,owner,nil,GetModuleHandleW(nil),nil)
    if t.window==nil:fail("CreateWindowExW Tooltip failed")
    var tool=t.info()
    if SendMessageW(t.window,0x0432,0,cast[LPARAM](addr tool))==0: # TTM_ADDTOOLW
      if not t.closeTip():fail("TTM_ADDTOOLW and Tooltip cleanup failed")
      fail("TTM_ADDTOOLW failed")
    discard SendMessageW(t.window,0x0418,0,320) # TTM_SETMAXTIPWIDTH
  if not t.tipPosition():return
  if not t.visible:
    var tool=t.info()
    discard SendMessageW(t.window,0x0411,1,cast[LPARAM](addr tool)) # TTM_TRACKACTIVATE
    t.visible=true

proc hideTip*(t:var NativeTip) =
  if t.window!=nil and t.visible and IsWindow(t.window)!=0:
    var tool=t.info()
    discard SendMessageW(t.window,0x0411,0,cast[LPARAM](addr tool))
  t.visible=false

proc tipWindow*(t:NativeTip):HWND=t.window
