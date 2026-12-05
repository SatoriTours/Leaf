when not defined(windows) or not defined(leafProtocolProbes):
  {.error:"P8a requires Windows and leafProtocolProbes".}
import std/[options,sequtils,strutils,unittest,widestrs]
import leaf
import leaf/[ui_thread,native_layout,backend_session,native_theme,styles]
import leaf/backend as protocol
import leaf/ui as standard
import leaf/ui/gallery_documents
import ../fixture_app
import leaf/backends/win32/[api,host,backend,gallery_richedit]
import ../../examples/component_gallery/[main,model,catalog]

{.compile:"richedit_range_probe.c".}
proc rangeHidden(w:HWND,first,last:int32):int32
  {.importc:"leaf_test_rich_range_hidden",cdecl.}

type Fixture=tuple[h:Win32Host,w:Win32Backend,s:BackendSession,rt:Runtime]

proc mountApp(a:Application,width=850.0,height=720.0):Fixture =
  let activity=newUiScopeActivity()
  let rt=newRuntime(guardUiApplication(a,proc():uint64=uint64(GetCurrentThreadId()),activity))
  let h=createHost(a.title,DipSize(width:width,height:height),theme=galleryLight)
  h.setStartupScope(proc():bool=activity.busy or rt.installingUpdate or rt.installingHook)
  let w=newWin32Backend(h)
  let s=w.attachWin32Backend(rt,protocol.strict)
  w.bindSession(s)
  h.bindSession(s,proc():bool=activity.busy)
  discard ShowWindow(h.windowHandle,SW_SHOW)
  w.safeListTurn()
  (h,w,s,rt)

proc mountPage(id:string):Fixture =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  mountApp(galleryApplication(m))

proc close(f:Fixture) =
  f.h.destroyHost()
  f.rt.closeRuntime()
  let d=f.w.diagnostics
  check (d.liveWindows,d.liveRoots,d.liveOverlays,d.livePopovers,d.liveSelects)==(0,0,0,0,0)
proc id(f:Fixture,key:string):NodeHandle=f.s.handleFor(f.rt.find(key).id)
proc hwnd(f:Fixture,key:string):HWND=f.w.nativeWindowForTest(f.id(key))
proc turns(f:Fixture) =
  for i in 0..2:f.w.safeListTurn()
proc click(w:HWND) =
  require w!=nil
  discard SendMessageW(w,BM_CLICK,0,0)
proc key(w:HWND,v:WPARAM) =
  require w!=nil
  discard SendMessageW(w,WM_KEYDOWN,v,0)
proc edit(w:HWND,text:string) =
  let wide=newWideCString(text)
  discard SendMessageW(w,EM_SETSEL,0,-1)
  discard SendMessageW(w,0xc2,1,cast[LPARAM](unsafeAddr wide[0]))



type
  NativeNotice {.importc:"NMHDR",header:"<commctrl.h>",bycopy.}=object
    hwndFrom:HWND
    idFrom:UINT_PTR
    code:UINT
  NativeRange {.importc:"CHARRANGE",header:"<richedit.h>",bycopy.}=object
    cpMin,cpMax:int32
  NativeLink {.importc:"ENLINK",header:"<richedit.h>",bycopy.}=object
    nmhdr:NativeNotice
    msg:UINT
    chrg:NativeRange
  NativeFormat {.importc:"CHARFORMAT2W",header:"<richedit.h>",bycopy.}=object
    cbSize,dwMask,dwEffects:DWORD
    crTextColor:DWORD

proc className(w:HWND):string =
  let value=newWideCString(64)
  require GetClassNameW(w,cast[WidePtr](unsafeAddr value[0]),64)>0
  $value

proc chosen(w:HWND):string =
  let range=w.richSelection()
  let buffer=newWideCString(range.last-range.first+2)
  discard SendMessageW(w,0x43e,0,cast[LPARAM](unsafeAddr buffer[0]))
  $buffer

proc format(w:HWND,r:TextRange):NativeFormat =
  let before=w.richSelection()
  w.setRichSelection(r)
  result.cbSize=DWORD(sizeof(NativeFormat))
  discard SendMessageW(w,0x43a,1,cast[LPARAM](addr result))
  w.setRichSelection(before)

proc notifyLink(w:HWND,r:TextRange) =
  var notice=NativeLink(nmhdr:NativeNotice(hwndFrom:w,idFrom:UINT_PTR(GetDlgCtrlID(w)),code:richLinkNotice),
    msg:0x0202,chrg:NativeRange(cpMin:int32(r.first),cpMax:int32(r.last)))
  discard SendMessageW(GetParent(w),0x004e,WPARAM(notice.nmhdr.idFrom),cast[LPARAM](addr notice))

proc GetKeyboardState(keys:ptr byte):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}
proc SetKeyboardState(keys:ptr byte):BOOL {.stdcall,dynlib:"user32.dll",importc,raises:[].}

proc ctrlEnter(w:HWND,index:int) =
  discard SetFocus(w)
  w.setRichSelection(TextRange(first:index,last:index))
  var saved:array[256,byte]
  require GetKeyboardState(addr saved[0])!=0
  var pressed=saved
  pressed[0x11]=0x80
  require SetKeyboardState(addr pressed[0])!=0
  defer:discard SetKeyboardState(addr saved[0])
  w.key(13)

suite "P8a Windows system RichEdit documents":
  test "TextView exposes actual selected Unicode data and emits only issued links":
    let f=mountPage("text-view")
    try:
      let control=f.hwnd("document")
      require control.className.toUpperAscii==RichClass
      discard SetFocus(control)
      setRichSelection(control,TextRange(first:0,last:6))
      check control.chosen=="组件排版说明"
      let typed=normalizeProps(f.rt.find("document").node).standardUi.get.document.get
      let linking=typed.spans.filterIt(it.format==DocFormat.link)
      require linking.len==1
      let region=TextRange(first:linking[0].first,last:linking[0].last)
      check (control.format(region).dwEffects and 0x20'u32)!=0 # CFE_LINK
      control.notifyLink(TextRange(first:0,last:1));f.turns()
      check not f.rt.find("p8-link-result").node.text.contains("https")
      control.notifyLink(region);f.turns()
      check f.rt.find("p8-link-result").node.text.contains("https://example.org/docs")
      check richText(control).contains("<script>这一行只是文本。</script>")
      discard SendMessageW(control,0x000c,0,0) # Raw external WM_SETTEXT is refused.
      check richText(control).len>0
    finally:f.close()

  test "Editor first installs empty and Unicode values, readonly state and UTF-16 selection":
    for (value,readOnly,selected) in [
      ("",false,TextRange(first:0,last:0)),
      ("甲😀\n乙",true,TextRange(first:1,last:3))]:
      let accept:EditorRequest=proc(_:EditorChange)=discard
      let app=fixtureApplication(proc():Node=editor("文档",value,accept,
        selection=some(selected),readOnly=readOnly), "Native Editor first install",650,500)
        .withNativeTheme(galleryLight)
      let f=mountApp(app)
      try:
        let control=f.hwnd("document")
        check richText(control)==value and richSelection(control)==selected
        check ((GetWindowLongW(control,GWL_STYLE) and 0x800)!=0)==readOnly
        check SendMessageW(control,0x00c6,0,0)==0 # Initial display is not a user edit.
      finally:f.close()

  test "Editor preserves the native document and Undo across format, theme, folding and selection":
    let f=mountPage("editor")
    try:
      let control=f.hwnd("document")
      require control.className.toUpperAscii==RichClass and f.hwnd("line-numbers")!=nil
      let original=richText(control)
      require original.len>0 and original==f.rt.find("document").node.text
      check SendMessageW(control,0x00c6,0,0)==0 # Initial display clears only the initial record.
      discard SetFocus(control)
      let start=TextRange(first:utf16Length(original),last:utf16Length(original))
      setRichSelection(control,start)
      f.turns()
      let inserted=newWideCString("中😀")
      discard SendMessageW(control,0x00c2,1,cast[LPARAM](unsafeAddr inserted[0]))
      check SendMessageW(control,0x00c6,0,0)!=0 # Before the accepted text/format turn.
      f.turns()
      let modified=original & "中😀"
      check richText(control)==modified and f.rt.find("document").node.text==modified
      let initialSelection=richSelection(control)
      require SendMessageW(control,0x00c6,0,0)!=0 # EM_CANUNDO
      let typed=normalizeProps(f.rt.find("document").node).standardUi.get.document.get
      let number=typed.spans.filterIt(it.format==DocFormat.number)[0]
      let colored=control.format(TextRange(first:number.first,last:number.last))
      check (colored.dwMask and 0x40000000'u32)!=0 # CFM_COLOR
      discard f.rt.dispatch("p8-fold",Event(kind:click))
      f.turns()
      let folded=normalizeProps(f.rt.find("document").node).standardUi.get.document.get.spans.filterIt(it.format==DocFormat.hidden)
      require folded.len==1
      let inside=TextRange(first:folded[0].first,last:folded[0].first+1)
      check rangeHidden(control,int32(inside.first),int32(inside.last)) == -1 # tomTrue # CFE_HIDDEN
      check richText(control)==modified and richSelection(control)==initialSelection
      discard f.rt.dispatch("window-theme",Event(kind:click))
      f.turns()
      check f.hwnd("document")==control and GetFocus()==control
      discard f.rt.dispatch("p8-fold",Event(kind:click))
      f.turns()
      check rangeHidden(control,int32(inside.first),int32(inside.last)) == 0 # tomFalse
      discard SendMessageW(control,0x00c7,0,0) # Native Undo
      f.turns()
      check richText(control)==original
      discard SendMessageW(control,0x454,0,0) # Native Redo
      f.turns()
      check richText(control)==modified
      discard f.rt.dispatch("p8-query",Event(kind:change,value:"radius"))
      discard f.rt.dispatch("p8-next-match",Event(kind:click))
      # The current caret is at the end; reverse search requests a real selection.
      discard f.rt.dispatch("p8-prev-match",Event(kind:click))
      f.turns()
      check control.chosen=="radius"
      discard f.rt.dispatch("p8-reject-edit",Event(kind:change,checked:true))
      let surprise=newWideCString("拒绝")
      discard SendMessageW(control,0x00c2,1,cast[LPARAM](unsafeAddr surprise[0]))
      f.turns()
      check richText(control)==modified
    finally:f.close()

  test "Editor defers folds during native IME messages; Diff stays readonly and selectable":
    let f=mountPage("editor")
    try:
      let control=f.hwnd("document")
      discard SetFocus(control)
      let source=richText(control)
      discard SendMessageW(control,WM_IME_STARTCOMPOSITION,0,0)
      discard f.rt.dispatch("p8-fold",Event(kind:click))
      let hidden=normalizeProps(f.rt.find("document").node).standardUi.get.document.get.spans.filterIt(it.format==DocFormat.hidden)
      require hidden.len==1
      let inside=TextRange(first:hidden[0].first,last:hidden[0].first+1)
      check rangeHidden(control,int32(inside.first),int32(inside.last)) == 0 # tomFalse
      discard SendMessageW(control,WM_IME_ENDCOMPOSITION,0,0)
      f.turns()
      check richText(control)==source and IsWindow(control)!=0
      check rangeHidden(control,int32(inside.first),int32(inside.last)) == -1 # tomTrue
    finally:f.close()
    let d=mountPage("diff")
    try:
      let control=d.hwnd("document")
      let body=richText(control)
      check body.contains("删除") and body.contains("新增")
      discard SetFocus(control)
      control.setRichSelection(TextRange(first:0,last:5))
      check control.chosen.startsWith("1 / 1")
      let blocked=newWideCString("不可改")
      discard SendMessageW(control,0x00c2,1,cast[LPARAM](unsafeAddr blocked[0]))
      d.turns()
      check richText(control)==body
    finally:d.close()

  test "TextView rejects stale displays and queues under the same HWND, even if the label/range never change":
    const A="https://a.example/"
    const B="https://b.example/"
    var target=A
    var height=180.0
    var modal=false
    var received:seq[string]
    let accept:DocumentLink=proc(url:string)=received.add(url)
    let app=fixtureApplication(proc():Node =
      core.ui(NodeKind.column,key="root",children= @[
        textView("文档","[甲😀](" & target & ")",markdown=true,onLink=accept,height=height),
        standard.dialog("模态层",modal,content= @[standard.fieldDescription("锁定背景")],key="modal")]),
      "TextView receipt regression").withNativeTheme(galleryLight)
    let f=mountApp(app)
    try:
      let handle=f.id("document")
      let w=f.hwnd("document")
      let link=TextRange(first:0,last:3)
      require richText(w)=="甲😀"
      let oldBinding=f.w.controlBindingForTest(handle)
      w.notifyLink(link) # Queued against the actual A display.
      f.w.holdTextViewSyncForTest(true)
      target=B
      discard f.rt.refresh()
      require f.hwnd("document")==w and richText(w)=="甲😀"
      let accepted=normalizeProps(f.rt.find("document").node).standardUi.get.document.get
      check accepted.spans[0].target==B
      w.notifyLink(link)
      w.ctrlEnter(0)
      f.turns()
      check received.len==0 # Old applied A is not allowed to dispatch B or queued A.
      f.w.holdTextViewSyncForTest(false)
      height+=1 # Ordinary controlled render, not a link-triggered flush.
      discard f.rt.refresh()
      require f.hwnd("document")==w and f.w.controlBindingForTest(handle)!=oldBinding
      w.notifyLink(link); f.turns()
      w.ctrlEnter(0); f.turns()
      check received== @[B,B]

      f.w.alterTextViewForTest(handle,"乙😀") # Same geometry, actual HWND text mismatch.
      w.notifyLink(link)
      w.ctrlEnter(0)
      f.turns()
      check received== @[B,B]
      f.w.alterTextViewForTest(handle,"甲😀")
      target=A
      discard f.rt.refresh()
      require f.hwnd("document")==w
      w.notifyLink(link) # This A must not reappear after A -> B -> A.
      target=B
      discard f.rt.refresh()
      target=A
      discard f.rt.refresh()
      f.turns()
      check received== @[B,B]

      discard EnableWindow(w,0)
      w.notifyLink(link); w.ctrlEnter(0)
      f.turns()
      check received== @[B,B]
      discard EnableWindow(w,1)
      f.w.withoutTextViewCookieForTest(handle,proc()=w.notifyLink(link))
      f.turns()
      check received== @[B,B]
      w.notifyLink(link) # Gate genuinely becomes modal before queue delivery.
      modal=true
      discard f.rt.refresh()
      w.notifyLink(link)
      f.turns()
      check received== @[B,B]
      modal=false
      discard f.rt.refresh()
      f.turns()
      w.notifyLink(link);f.turns()
      check received== @[B,B,A]
    finally:f.close()

  test "A failed native format transaction leaves no applied receipt and never releases a queued old link":
    const A="https://a.example/"
    const B="https://b.example/"
    var target=A
    var reached=false
    var received:seq[string]
    let accept:DocumentLink=proc(url:string)=received.add(url)
    let app=fixtureApplication(proc():Node=textView("文档","[甲😀](" & target & ")",
      markdown=true,onLink=accept),"TextView failed apply").withNativeTheme(galleryLight)
    let f=mountApp(app)
    try:
      let old=f.hwnd("document")
      let link=TextRange(first:0,last:3)
      old.notifyLink(link)
      f.w.beforeTextViewFormatForTest(proc(window:HWND,published:bool)=
        reached=true
        check window==old and not published # Invalidate before native mutation.
        window.notifyLink(link)
        fail("injected format failure"))
      target=B
      expect UiError:discard f.rt.refresh()
      check reached
      target=A
      f.turns()
      check received.len==0
      let restored=f.hwnd("document")
      require restored!=nil and richText(restored)=="甲😀"
      restored.notifyLink(link)
      f.turns()
      check received== @[A]
    finally:f.close()
