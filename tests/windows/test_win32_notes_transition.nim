## Integration regression: the real seeded Notes application, built with the v6
## manifest, uses the normal runNative loop. Only the outer test input is sent
## with native messages. No manufactured getClientRect/SetScrollInfo answers.
when not defined(windows): {.error: "Requires real Win32".}
import std/[widestrs, monotimes, times, os, tempfiles, strutils, algorithm]
import leaf/[native_theme, native_layout, core, sqlite]
from leaf/backends/win32/overlay_host import monitorWorkArea
from leaf/backends/win32/calls import systemWin32Calls
import leaf/backends/win32 as desktop
import leaf/backends/win32/api
import ../../examples/native_notes/[application, store]
from ../../examples/bookshelf/main import bookshelfApp

const
  startWidth = 1184
  startHeight = 776

proc EnumThreadWindows(thread: DWORD, callback: proc(w: HWND, data: LPARAM): BOOL
                       {.stdcall, raises: [].}, data: LPARAM): BOOL
    {.stdcall, dynlib: "user32.dll", importc, raises: [].}

proc GetWindowThreadProcessId(w: HWND, pid: ptr DWORD): DWORD
    {.stdcall, dynlib: "user32.dll", importc, raises: [].}

proc owned(w: HWND): bool =
  w!=nil and GetWindowThreadProcessId(w,nil)==GetCurrentThreadId()

type Task = enum layout, editNote, reopenNote, filterShelf
var task: Task
var targetTitle: string
var db: NotesStore
var layoutMarker: string
var original: Note
var baseline: seq[Note]
var witness: Database
var beforeEdit: int

proc dataVersion(): int = witness.query("PRAGMA data_version")[0][0].asInt
var root, rail: HWND
var nativeChildren: seq[HWND]
var ticks, phase, readyTicks: int
var completed: bool
var error: string
var lastAdvance: MonoTime
var initialClient: tuple[width, height: int32]
var observation = "root not found"

proc clientPixels(width, height: int, dpi: UINT): tuple[width, height: int32] =
  let edges = pixelEdges(DipRect(width: float64(width), height: float64(height)), int(dpi))
  (int32(edges.right), int32(edges.bottom))

static: # Calculation only; the transition below always uses a real window.
  doAssert clientPixels(720, 776, 120) == (900'i32, 970'i32)
  doAssert clientPixels(600, 776, 144).width == 900'i32

proc caption(w: HWND): string =
  let capacity = GetWindowTextLengthW(w) + 1
  let units = newWideCString(int(capacity))
  discard GetWindowTextW(w, cast[WidePtr](unsafeAddr units[0]), capacity)
  $units

proc findRoot(w: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  if owned(w) and IsWindowVisible(w)!=0 and caption(w)==targetTitle:
    root=w
    return 0
  1

proc gather(w: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  if owned(w) and IsWindowVisible(w)!=0: nativeChildren.add(w)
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

type NoteControls = tuple[editCmd, readCmd, cancel, save, titleEdit, bodyEdit, reader, search: HWND,
                          readReady, editReady: bool]
proc modeWindows(): NoteControls =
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
  result.cancel=uniqueCaption(toolbar,"Button","取消",directOnly=true)
  result.save=uniqueCaption(toolbar,"Button","保存",directOnly=true)
  var searchCount, mainCount: int
  var titleEdit, bodyEdit: HWND
  for field in fields:
    if field.under(rail):
      inc searchCount
      result.search=field
    if not field.under(editor): continue
    inc mainCount
    if (uint32(GetWindowLongW(field,GWL_STYLE)) and 4'u32)!=0:
      if bodyEdit!=nil: fail("duplicate multiline EDIT in editor")
      bodyEdit=field
    else:
      if titleEdit!=nil: fail("duplicate title EDIT in editor")
      titleEdit=field
  result.titleEdit=titleEdit
  result.bodyEdit=bodyEdit
  result.reader=reader
  result.readReady=fields.len==1 and searchCount==1 and result.editCmd!=nil and reader!=nil
  result.editReady=fields.len==3 and searchCount==1 and mainCount==2 and
    titleEdit!=nil and bodyEdit!=nil and
    result.readCmd!=nil and result.save!=nil and result.cancel!=nil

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

proc closeOwned() =
  if not owned(root) or PostMessageW(root, WM_CLOSE, 0, 0)==0: fail("could not close owned window")
  completed=true

proc click(w: HWND) =
  if not owned(root) or not owned(w) or IsChild(root,w)==0 or PostMessageW(w,BM_CLICK,0,0)==0:
    fail("could not click owned BUTTON")

proc replaceText(w: HWND, text: string) =
  if not owned(root) or not owned(w) or IsChild(root,w)==0 or nativeClass(w)!="Edit": fail("expected owned EDIT")
  let value=newWideCString(text.replace("\n","\r\n"))
  discard SendMessageW(w,EM_SETSEL,0,-1)
  # Unlike WM_SETTEXT on a multiline EDIT, EM_REPLACESEL notifies its parent.
  discard SendMessageW(w,0x00c2,1,cast[LPARAM](unsafeAddr value[0]))

const
  draftTitle = "尚未保存的测试标题"
  draftBody = "只存在草稿里的第一段\n\n只存在草稿里的第二段"
  savedTitle = "显式保存的测试标题"
  savedBody = "保存后的第一段中文\n\n重开仍在的第二段中文"

proc edits(m: NoteControls, name, body: string): bool =
  m.editReady and caption(m.titleEdit)==name and
    caption(m.bodyEdit).replace("\r\n","\n")==body

proc reading(m: NoteControls, name, body: string): bool =
  if not m.readReady or uniqueCaption(m.reader,"Static",name)==nil: return false
  for paragraph in body.split("\n\n"):
    if uniqueCaption(m.reader,"Static",paragraph)==nil: return false
  true

proc noteStep(m: NoteControls) =
  if task==reopenNote:
    # A changed timestamp can move the note in the list. Search by the saved
    # title instead of assuming the initial selection or relying on seed order.
    if phase==0 and m.readReady:
      replaceText(m.search,savedTitle); go(1,"search reopened notebook")
    elif phase==1 and reading(m,savedTitle,savedBody):
      click(m.editCmd); go(2,"inspect reopened native EDITs")
    elif phase==2 and edits(m,savedTitle,savedBody): closeOwned()
    return
  observation="Notes phase=" & $phase & " readReady=" & $m.readReady & " editReady=" & $m.editReady
  if phase<=7 and (dataVersion()!=beforeEdit or db.notes()!=baseline or db.loadDrafts().len!=0):
    fail("read/edit/cancel wrote to the private notebook before Save")
  case phase
  of 0:
    if m.readReady and uniqueCaption(m.reader,"Static",original.title)!=nil:
      click(m.editCmd); go(1,"edit original")
  of 1:
    if edits(m,original.title,original.body):
      replaceText(m.titleEdit,draftTitle); replaceText(m.bodyEdit,draftBody)
      go(2,"type unsaved draft")
  of 2:
    if edits(m,draftTitle,draftBody): click(m.readCmd); go(3,"read draft")
  of 3:
    if reading(m,draftTitle,draftBody): click(m.editCmd); go(4,"resume draft")
  of 4:
    if edits(m,draftTitle,draftBody): click(m.cancel); go(5,"cancel draft")
  of 5:
    if reading(m,original.title,original.body.splitLines()[0]) and
        uniqueCaption(m.reader,"Static",draftTitle)==nil:
      click(m.editCmd); go(6,"check original fields immediately after cancel")
  of 6:
    if edits(m,original.title,original.body):
      replaceText(m.titleEdit,savedTitle); replaceText(m.bodyEdit,savedBody)
      go(7,"type multiline save")
  of 7:
    if edits(m,savedTitle,savedBody): click(m.save); go(8,"explicit Save")
  of 8:
    if reading(m,savedTitle,savedBody):
      let record=db.loadNote(original.id)
      if dataVersion()==beforeEdit or record.title!=savedTitle or record.body!=savedBody:
        fail("Save did not commit both fields")
      closeOwned()
  else: fail("unexpected Notes task phase")

proc shelfStep() =
  const books = [("设计心理学","唐纳德·诺曼"), ("写给大家看的设计书","罗宾·威廉姆斯"),
                 ("小王子","安托万·德·圣埃克苏佩里"), ("人月神话","弗雷德里克·布鲁克斯")]
  var port,search: HWND
  for w in nativeChildren:
    if nativeClass(w)=="Edit":
      if search!=nil: fail("ambiguous bookshelf search")
      search=w
    if nativeClass(w)=="Static" and (uint32(GetWindowLongW(w,GWL_STYLE)) and WS_TABSTOP)!=0:
      if port!=nil: fail("ambiguous bookshelf viewport")
      port=w
  if port==nil or search==nil: return
  let count=if phase==1: 2 else: 4
  if caption(search)!=(if phase==1: "设计" else: ""): return
  # Match each actual row, including author and order, not just a title count.
  var actual: seq[(int32,seq[string])]
  for row in direct(port):
    var labels: seq[string]
    for w in nativeChildren:
      if w.under(row) and nativeClass(w)=="Static" and caption(w)!="": labels.add(caption(w))
    var rect: RECT
    if GetWindowRect(row,addr rect)==0: fail("cannot locate bookshelf row")
    labels.sort()
    actual.add((rect.top,labels))
  actual.sort(proc(a,b: (int32,seq[string])): int = cmp(a[0],b[0]))
  observation="bookshelf expected rows=" & $count & " actual=" & $actual
  if actual.len!=count: return
  for i in 0..<count:
    var expected = @[books[i][0],books[i][1]]
    expected.sort()
    if actual[i][1]!=expected: return
  echo "bookshelf phase=",phase," actual rows=",actual
  case phase
  of 0: replaceText(search,"设计"); go(1,"filter owned search")
  of 1: replaceText(search,""); go(2,"clear owned search")
  of 2: closeOwned()
  else: fail("unexpected shelf phase")

proc step() =
  if (getMonoTime()-lastAdvance).inMilliseconds>3000:
    fail("Timed out at transition phase " & $phase)
  if root==nil: discard EnumThreadWindows(GetCurrentThreadId(),findRoot,0)
  if root==nil: return
  if not owned(root) or caption(root)!=targetTitle: fail("owned application window vanished")
  nativeChildren.setLen(0)
  discard EnumChildWindows(root,gather,0)
  if task==filterShelf: shelfStep(); return
  if task!=layout: noteStep(modeWindows()); return
  var client: RECT
  let dpi=GetDpiForWindow(root)
  let rectOk=GetClientRect(root,addr client)
  let size=(width: client.right-client.left, height: client.bottom-client.top)
  observation="dpi=" & $dpi & " GetClientRect=" & $rectOk & " rectPx=" & $client
  if dpi==0 or rectOk==0 or size.width<=0 or size.height<=0:
    fail("Invalid native client geometry")
  let scale=float64(dpi)/96.0
  observation.add(" clientDip=" & $(float64(size.width)/scale, float64(size.height)/scale))
  if phase==0 and initialClient!=size:
    # Windows grants the initial client size; only the DIP request is fixed.
    initialClient=size
    readyTicks=0
    let systemDpi=GetDpiForSystem()
    if systemDpi==0: fail("GetDpiForSystem failed")
    echo "startup requestedDip=", (startWidth,startHeight), " requestedPx=",
      clientPixels(startWidth,startHeight,systemDpi), " systemDpi=",systemDpi,
      " workAreaDip=",monitorWorkArea(systemWin32Calls(),root), " ",observation
  let mode=modeWindows()
  let medium=clientPixels(720,0,dpi).width
  let narrow=clientPixels(600,0,dpi).width
  let expectedWidth=if phase==0: initialClient.width elif phase<=3: medium else: narrow
  let expected=(expectedWidth,initialClient.height)
  observation.add(" expectedPx=" & $expected & " readReady=" & $mode.readReady &
    " editReady=" & $mode.editReady & " previousReadyTicks=" & $readyTicks)
  let ready=(if phase in {2,5}: mode.editReady and caption(mode.titleEdit)==original.title
    else: reading(mode,original.title,layoutMarker)) and size==expected
  if not ready: readyTicks=0; return
  inc readyTicks
  if readyTicks<3:return # let ordinary paint/geometry messages drain before next posted input
  echo "phase=",phase," ",observation
  case phase
  of 0:
    go(1,"resize=720 DIP");resize(medium,client)
  of 1,4:
    go(phase+1,"click=编辑")
    click(mode.editCmd)
  of 2,5:
    go(phase+1,"click=阅读")
    click(mode.readCmd)
  of 3:
    go(4,"resize=600 DIP");resize(narrow,client)
  of 6:
    go(7,"close")
    closeOwned()
  else: discard

proc observe(window: HWND, message: UINT, id: UINT_PTR, whenMs: DWORD) {.stdcall, raises: [].} =
  try:
    inc ticks
    if ticks>140: fail("overall 7-second timer budget exhausted")
    if not completed: step()
  except Exception as issue: # No Nim exception may cross the USER32 TIMERPROC.
    error=issue.msg & "; last observation: " & observation
    discard KillTimer(nil,id)
    if not owned(root) or PostMessageW(root,WM_CLOSE,0,0)==0: PostQuitMessage(97)

proc runWindow(app: Application, scenario: Task) =
  task=scenario; targetTitle=app.title
  observation="waiting for owned " & targetTitle
  root=nil; rail=nil; completed=false; phase=0; ticks=0; readyTicks=0; error=""
  lastAdvance=getMonoTime()
  let timer=SetTimer(nil,0,50,observe)
  if timer==0: fail("test timer unavailable")
  defer: discard KillTimer(nil,timer)
  let rc=desktop.runNative(app)
  if rc!=0 or not completed or error.len!=0 or IsWindow(root)!=0:
    fail("native task " & $task & " incomplete at phase " & $phase & ": " & error)

proc run() =
  let dir=createTempDir("leaf-win32-notes-", "")
  defer: removeDir(dir)
  let path=dir / "notes.sqlite3"
  db=openNotesStore(path)
  try:
    baseline=db.notes()
    doAssert baseline.len==7
    original=baseline[0]
    layoutMarker=original.body.splitLines()[0]
    for line in original.body.splitLines():
      if line.startsWith("## "):
        layoutMarker=line[3..^1]
        break
    let app=notesApp(db,workbenchLight)
    doAssert (app.width,app.height)==(startWidth,startHeight)
    runWindow(app,layout)
    doAssert db.notes()==baseline
    echo "NOTES.TRANSITION.PASS unchanged SQLite records"
    witness=openDatabaseReadOnly(path)
    try:
      beforeEdit=dataVersion() # same independent connection across read/cancel/save
      runWindow(notesApp(db,workbenchLight),editNote)
    finally: witness.close()
  finally: db.close()
  db=openNotesStore(path)
  try:
    let record=db.loadNote(original.id)
    doAssert not db.seeded and record.title==savedTitle and record.body==savedBody
    runWindow(notesApp(db,workbenchLight),reopenNote)
  finally: db.close()
  echo "NOTES.TASK.PASS read draft, cancel, save, reopen SQLite and HWND"
  runWindow(bookshelfApp(),filterShelf)
  echo "BOOKSHELF.TASK.PASS actual title/author rows 4 -> 2 -> 4"

when isMainModule: run()
