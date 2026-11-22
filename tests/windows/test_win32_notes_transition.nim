## Integration regression: the real seeded Notes application, built with the v6
## manifest, uses the normal runNative loop. Only the outer test input is sent
## with native messages. No manufactured getClientRect/SetScrollInfo answers.
when not defined(windows): {.error: "Requires real Win32".}
import std/[widestrs, monotimes, times]
import leaf/[native_theme, core]
import leaf/backends/win32 as desktop
import leaf/backends/win32/api
import ../../examples/native_notes/[application, store]

const
  title = "Leaf Notes"
  sample = "给读书摘记做一次减法"
  mark = "一条摘记只留三样东西"

proc EnumThreadWindows(thread: DWORD, callback: proc(w: HWND, data: LPARAM): BOOL
                       {.stdcall, raises: [].}, data: LPARAM): BOOL
    {.stdcall, dynlib: "user32.dll", importc, raises: [].}

var root, rail: HWND
var nativeChildren: seq[HWND]
var ticks, phase, readyTicks: int
var completed: bool
var error: string
var lastAdvance: MonoTime

proc caption(w: HWND): string =
  let units = newWideCString(512)
  discard GetWindowTextW(w, cast[WidePtr](unsafeAddr units[0]), 512)
  $units

proc findRoot(w: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  if IsWindowVisible(w)!=0 and caption(w)==title:
    root=w
    return 0
  1

proc gather(w: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  if IsWindowVisible(w)!=0: nativeChildren.add(w)
  1

proc nativeClass(w: HWND): string =
  let cls=newWideCString(32)
  discard GetClassNameW(w, cast[WidePtr](unsafeAddr cls[0]), 32)
  $cls

proc under(w, parent: HWND): bool =
  if parent==nil: return false
  var ancestor=GetParent(w)
  while ancestor!=nil:
    if ancestor==parent: return true
    if ancestor==root: break
    ancestor=GetParent(ancestor)

proc direct(parent: HWND): seq[HWND] =
  if parent==nil: return
  for w in nativeChildren:
    if GetParent(w)==parent: result.add(w)

proc uniqueCaption(parent: HWND, classType, text: string, directOnly=false): HWND =
  if parent==nil: return
  for w in nativeChildren:
    if (if directOnly: GetParent(w)==parent else: w.under(parent)) and
        nativeClass(w)==classType and caption(w)==text:
      if result!=nil: fail("duplicate visible HWND in expected scope " & classType & "/" & text)
      result=w

proc modeWindows(): tuple[editCmd, readCmd: HWND, readReady, editReady: bool] =
  var fields: seq[HWND]
  for w in nativeChildren:
    if nativeClass(w)=="Edit": fields.add(w)
  # Initial reading has exactly one EDIT: the search under navigation content.
  # Its keyed side pane remains a sibling of list and editor across toggles.
  if rail==nil:
    if fields.len!=1: return
    rail=GetParent(GetParent(fields[0]))
  let notebook=GetParent(rail)
  if notebook==nil or GetParent(notebook)!=root: return
  let panes=direct(notebook)
  if panes.len!=3 or rail notin panes: return

  var listPane, editor: HWND
  for pane in panes:
    if pane==rail: continue
    for child in direct(pane):
      if nativeClass(child)=="Static" and
          (uint32(GetWindowLongW(child,GWL_STYLE)) and WS_TABSTOP)!=0:
        if listPane!=nil: fail("ambiguous native list pane")
        listPane=pane
  if listPane==nil: return
  for pane in panes:
    if pane!=rail and pane!=listPane: editor=pane
  if editor==nil: return

  # Reading/editing commands are direct BUTTON children of one editor toolbar.
  # No other direct editor child has any BUTTON child in either state.
  var toolbar, reader: HWND
  for group in direct(editor):
    var hasCommands=false
    for child in direct(group):
      let cls=nativeClass(child)
      if cls=="Button": hasCommands=true
      if cls=="Static" and (uint32(GetWindowLongW(child,GWL_STYLE)) and WS_TABSTOP)!=0:
        if reader!=nil: fail("ambiguous native reading viewport")
        reader=child
    if hasCommands:
      if toolbar!=nil: fail("ambiguous native editor toolbar")
      toolbar=group
  if toolbar==nil: return

  result.editCmd=uniqueCaption(toolbar,"Button","编辑",directOnly=true)
  result.readCmd=uniqueCaption(toolbar,"Button","阅读",directOnly=true)
  let save=uniqueCaption(toolbar,"Button","保存",directOnly=true)
  var searchCount, mainCount: int
  var titleEdit, bodyEdit: HWND
  for field in fields:
    if field.under(rail): inc searchCount
    if not field.under(editor): continue
    inc mainCount
    if (uint32(GetWindowLongW(field,GWL_STYLE)) and 4'u32)!=0:
      if bodyEdit!=nil: fail("duplicate multiline EDIT in editor")
      bodyEdit=field
    else:
      if titleEdit!=nil: fail("duplicate title EDIT in editor")
      titleEdit=field
  result.readReady=fields.len==1 and searchCount==1 and result.editCmd!=nil and
    uniqueCaption(reader,"Static",sample)!=nil and uniqueCaption(reader,"Static",mark)!=nil
  result.editReady=fields.len==3 and searchCount==1 and mainCount==2 and
    titleEdit!=nil and bodyEdit!=nil and caption(titleEdit)==sample and
    result.readCmd!=nil and save!=nil

proc go(next: int, what: string) =
  phase=next
  readyTicks=0
  lastAdvance=getMonoTime()
  echo "transition phase=", next, " operation=",what
  stdout.flushFile()

proc resize(width: int32, client: RECT) =
  var outer: RECT
  if GetWindowRect(root, addr outer)==0 or
      SetWindowPos(root,nil,0,0,width+(outer.right-outer.left)-(client.right-client.left),
      outer.bottom-outer.top,0x0016'u32)==0:
    fail("Native resize failed")

proc step() =
  if (getMonoTime()-lastAdvance).inMilliseconds>3000:
    fail("Timed out at transition phase " & $phase)
  if root==nil: discard EnumThreadWindows(GetCurrentThreadId(),findRoot,0)
  if root==nil: return
  if IsWindow(root)==0: fail("Notes root vanished")
  var client: RECT
  if GetDpiForWindow(root)!=96 or GetClientRect(root,addr client)==0 or client.bottom!=776:
    fail("Requires real 96 DPI, 776 DIP client height")
  nativeChildren.setLen(0)
  discard EnumChildWindows(root,gather,0)
  let mode=modeWindows()
  let width=client.right-client.left
  let expectedWidth=if phase==0: 1184'i32 elif phase<=3: 720'i32 else: 600'i32
  let ready=(if phase in {2,5}: mode.editReady else: mode.readReady) and width==expectedWidth
  if not ready: readyTicks=0; return
  inc readyTicks
  if readyTicks<3:return # let ordinary paint/geometry messages drain before next posted input
  case phase
  of 0:
    go(1,"resize=720");resize(720,client)
  of 1,4:
    go(phase+1,"click=编辑")
    if PostMessageW(mode.editCmd,BM_CLICK,0,0)==0: fail("could not click edit")
  of 2,5:
    go(phase+1,"click=阅读")
    if PostMessageW(mode.readCmd,BM_CLICK,0,0)==0: fail("could not click read")
  of 3:
    go(4,"resize=600");resize(600,client)
  of 6:
    completed=true
    go(7,"close")
    if PostMessageW(root,WM_CLOSE,0,0)==0: fail("could not close owned root")
  else: discard

proc observe(window: HWND, message: UINT, id: UINT_PTR, whenMs: DWORD) {.stdcall, raises: [].} =
  try:
    inc ticks
    if ticks>140: fail("overall 7-second timer budget exhausted")
    if not completed: step()
  except CatchableError as issue:
    error=issue.msg
    discard KillTimer(nil,id)
    if root==nil or PostMessageW(root,WM_CLOSE,0,0)==0: PostQuitMessage(97)

proc run() =
  let storage=openNotesStore(":memory:")
  defer: storage.close()
  let saved=storage.notes()
  doAssert saved.len==7
  lastAdvance=getMonoTime()
  let timer=SetTimer(nil,0,50,observe)
  if timer==0: fail("test timer unavailable")
  defer: discard KillTimer(nil,timer)
  let rc=desktop.runNative(notesApp(storage,workbenchLight))
  if rc!=0 or not completed or error.len!=0:
    fail("native transition incomplete at phase " & $phase & ": " & error)
  doAssert storage.notes()==saved
  echo "NOTES.TRANSITION.PASS unchanged SQLite records"

when isMainModule: run()
