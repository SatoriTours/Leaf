## Stock SysTabControl32: ID/draft state is owned by the caller, not USER32.
import ../../[core,gallery_navigation_protocol]
import ./[api,measure]

const
  tabSelect* = 0x130c'u32 # TCM_SETCURSEL
  tabSelected* = 0x130b'u32
  tabSetFocus* = 0x1330'u32
  tabFocusIndex* = 0x132f'u32

type
  TabItem {.importc:"TCITEMW",header:CommonControlsHeader,bycopy.}=object
    mask,dwState,dwStateMask:UINT
    pszText:WidePtr
    cchTextMax,iImage:int32
    lParam:LPARAM
  TabHit {.importc:"TCHITTESTINFO",header:CommonControlsHeader,bycopy.}=object
    pt:POINT
    flags:UINT
  TabNotice* {.importc:"NMHDR",header:CommonControlsHeader,bycopy.}=object
    hwndFrom*:HWND
    idFrom*:UINT_PTR
    code*:UINT

proc tabReplace*(window:HWND,items:openArray[NavigationChoice]) =
  if SendMessageW(window,0x1309,0,0)==0:fail("TCM_DELETEALLITEMS failed")
  for i,item in items:
    let text=checkedWide(item.label & (if item.disabled:"（不可用）" else:""))
    var entry=TabItem(mask:1,pszText:unsafeAddr text[0])
    if SendMessageW(window,0x133e,WPARAM(i),cast[LPARAM](addr entry))<0:
      fail("TCM_INSERTITEMW failed")

proc tabHitIndex*(window:HWND,point:LPARAM):int =
  var hit=TabHit(pt:POINT(x:int32(cast[int16](point and 0xffff)),y:int32(cast[int16]((point shr 16) and 0xffff))))
  int(SendMessageW(window,0x130d,0,cast[LPARAM](addr hit)))
