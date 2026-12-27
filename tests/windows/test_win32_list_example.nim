## Exercise the actual examples/native_list application, not a second fixture.
## Native EDIT/checkbox/save -> SQLite -> close/reopen -> a fresh native window.
when not defined(windows) or not defined(leafProtocolProbes):
  {.error: "Requires Windows and leafProtocolProbes".}
import std/[os, tables, options, algorithm, strutils]
import leaf/[core, backend, backend_session, ui_thread, native_layout]
import leaf/backends/win32/[api, host, backend, skin]
import ../../examples/native_list/[store, application]

# Read the installed window region, not just WS_VISIBLE/handle existence.
proc GetWindowRgnBox(window: HWND, rect: ptr RECT): int32 {.
  stdcall, dynlib: "user32.dll", importc, raises: [].}

proc GetNextDlgTabItem(dialog, control: HWND, previous: BOOL): HWND {.
  stdcall, dynlib: "user32.dll", importc, raises: [].}
proc UpdateWindow(window: HWND): BOOL {.stdcall, dynlib: "user32.dll", importc, raises: [].}

type TestFailure = object of CatchableError
proc require(ok: bool, why: string) =
  if not ok: raise newException(TestFailure, why)

var children: seq[HWND]
proc collect(window: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  children.add(window)
  BOOL(1)
proc caption(window: HWND): string =
  let size = GetWindowTextLengthW(window) + 1
  let value = newWideCString(int(size))
  discard GetWindowTextW(window, cast[WidePtr](unsafeAddr value[0]), size)
  $value
proc className(window: HWND): string =
  let value = newWideCString(64)
  require(GetClassNameW(window, cast[WidePtr](unsafeAddr value[0]), 64) != 0,
    "GetClassNameW")
  $value
proc control(root: HWND, class, text: string, byText = true): HWND =
  children.setLen(0)
  discard EnumChildWindows(root, collect, 0)
  for window in children:
    if cmpIgnoreCase(className(window), class) == 0 and
        (not byText or caption(window) == text):
      require(result == nil, "ambiguous actual control " & class & "/" & text)
      result = window
  require(result != nil and IsWindowVisible(result) != 0,
    "visible actual control " & class & "/" & text)

proc post(window: HWND, message: UINT, value: WPARAM, name: string) =
  require(IsWindow(window) != 0, name & " live target")
  let ok = PostMessageW(window, message, value, 0)
  echo "post=", name, " target=", cast[uint](window), " result=", ok
  require(ok != 0, name & " PostMessageW")

proc deadline(window: HWND, message: UINT, timer: UINT_PTR,
              time: DWORD) {.stdcall, raises: [].} =
  discard KillTimer(nil, timer)
  PostQuitMessage(97)

proc runWindow(storage: ListStore, reopen: bool) =
  let activity = newUiScopeActivity()
  let app = nativeListApp(storage)
  let runtime = newRuntime(guardUiApplication(app,
    proc(): uint64 = uint64(GetCurrentThreadId()), activity))
  var h: Win32Host
  var primary, secondary: ref CatchableError
  var timer: UINT_PTR
  var ticks, phase: int
  var complete = false
  try:
    h = createHost("Leaf Native List", DipSize(width: 1000, height: 620), theme=app.nativeTheme)
    h.setStartupScope(proc(): bool = activity.busy or runtime.installingUpdate or
      runtime.installingHook)
    let win = newWin32Backend(h)
    let session = win.attachWin32Backend(runtime)
    win.bindSession(session)
    h.bindSession(session, proc(): bool = activity.busy)
    var port, edit, check, save: HWND
    var list = NoHandle
    var source: uint64

    proc rowWindow(index: int): HWND =
      for entity in session.acceptedEntities().values:
        if entity.row.isSome and entity.row.get.itemIndex == index:
          require(entity.row.get.listHandle == list and
            entity.row.get.itemKey == $index and
            entity.row.get.sourceGeneration == source, "typed stable row identity")
          result = win.rowWindowForTest(entity.handle)
          require(result != nil and IsWindow(result) != 0, "real typed row HWND")
          return

    proc checkRows(first, finish: int) =
      var indices: seq[int]
      for entity in session.acceptedEntities().values:
        if entity.row.isSome:
          let binding = entity.row.get
          require(binding.listHandle == list and binding.itemKey == $binding.itemIndex and
            binding.sourceGeneration == source, "no cross-source binding")
          indices.add(binding.itemIndex)
      indices.sort()
      require(indices.len == finish - first, "bounded real rows, including overscan")
      for n, index in indices: require(index == first + n, "contiguous row identity")
      echo "rows=", indices, " source=", source

    proc checkVisibleRows(first: int) =
      var viewport: RECT
      require(GetClientRect(port, addr viewport) != 0, "viewport client rect")
      for index in first ..< first + 8:
        let row = rowWindow(index)
        require(row != nil, "visible row " & $index)
        var rowRect: RECT
        require(GetWindowRect(row, addr rowRect) != 0, "row screen rect")
        discard MapWindowPoints(nil, port, cast[ptr POINT](addr rowRect), 2)
        require(rowRect.top == int32((index - first) * 60) and
          rowRect.bottom == rowRect.top + 60, "distinct visible row position")
        children.setLen(0)
        discard EnumChildWindows(row, collect, 0)
        let subtree = @[row] & children
        for window in subtree:
          var rect, region: RECT
          require(GetWindowRect(window, addr rect) != 0, "subtree screen rect")
          let width = rect.right - rect.left
          let height = rect.bottom - rect.top
          if width <= 0 or height <= 0: continue # empty status text
          let kind = GetWindowRgnBox(window, addr region)
          echo "row=", index, " control=", className(window),
            " region_kind=", kind, " region=", region,
            " extent=", width, "x", height
          require(kind == 2 and region.left == 0 and region.top == 0 and
            region.right == width and region.bottom == height,
            "fully exposed native subtree region for row " & $index & "/" & className(window))
          discard MapWindowPoints(nil, port, cast[ptr POINT](addr rect), 2)
          require(rect.left >= viewport.left and rect.top >= viewport.top and
            rect.right <= viewport.right and rect.bottom <= viewport.bottom,
            "native subtree lies inside actual viewport")

    proc observe() =
      inc ticks
      echo "window_reopen=", reopen, " tick=", ticks, " phase=", phase
      if phase == 0:
        for entity in session.acceptedEntities().values:
          if entity.kind == NodeKind.virtualList:
            list = entity.handle
            source = entity.list.get.sourceGeneration
        if list == NoHandle: return
        let row = rowWindow(0)
        if row == nil: return
        port = GetParent(row)
        require(GetDpiForWindow(port) == 96, "fixed fixture requires 96 DPI")
        var client: RECT
        require(GetClientRect(port, addr client) != 0 and client.bottom == 480,
          "actual 480px list viewport")
        # Real STATIC hit testing must expose its native scrollbar, otherwise
        # physical/system mouse input passes through the painted scroll strip.
        # Message-only WM_VSCROLL tests cannot catch that missing input route.
        var portScreen: RECT
        require(GetWindowRect(port, addr portScreen) != 0, "viewport screen rect")
        let hitX = portScreen.right - 8
        let hitY = portScreen.top + 40
        let screenPoint = LPARAM((uint32(hitX) and 0xFFFF'u32) or
          ((uint32(hitY) and 0xFFFF'u32) shl 16))
        let scrollHit = SendMessageW(port, 0x0084, 0, screenPoint) # WM_NCHITTEST
        echo "scrollbar_hit=", scrollHit, " expected=7"
        require(scrollHit == 7, "actual scrollbar hit test must return HTVSCROLL, not pass through")
        # Exercise USER32's non-client down-arrow dispatch, not a fabricated
        # WM_VSCROLL. Queue release first so native modal tracking is bounded
        # without moving the physical cursor or requiring a held mouse button.
        # This is a message-path regression, not real mouse/visual acceptance.
        let arrowPoint = LPARAM((uint32(hitX) and 0xFFFF'u32) or
          ((uint32(portScreen.bottom - 8) and 0xFFFF'u32) shl 16))
        require(PostMessageW(port, 0x0202, 0, 0) != 0, "queue native tracking release")
        discard SendMessageW(port, 0x00A1, 7, arrowPoint) # WM_NCLBUTTONDOWN / HTVSCROLL
        let arrowIntent = win.listIntentForTest(list)
        echo "native_arrow_intent=", arrowIntent.desiredOffset
        require(arrowIntent.valid and arrowIntent.desiredOffset > 0,
          "native scrollbar down-arrow must produce scroll intent")
        require(GetCapture() != port, "queued release ends native scrollbar capture")
        discard SendMessageW(port, WM_VSCROLL, SB_TOP, 0)
        require(win.listIntentForTest(list).desiredOffset == 0,
          "restore unscrolled fixture after native arrow dispatch")
        checkRows(0, 9)
        checkVisibleRows(0)
        edit = control(row, "EDIT", "", false)
        check = control(row, "BUTTON", "完成")
        save = control(row, "BUTTON", "保存")
        # IsDialogMessage/GetNextDlgTabItem can loop inside USER32 when focus is
        # inside a descendant of a viewport missing WS_EX_CONTROLPARENT. Fail
        # the premise first, instead of hanging this in-process test forever.
        discard SetFocus(edit)
        require(GetFocus() == edit, "focus actual row EDIT")
        require((GetWindowLongW(port, -20) and 0x00010000) != 0,
          "row focus must enable recursive native dialog traversal")
        require(GetNextDlgTabItem(h.windowHandle, edit, 0) == check,
          "real dialog traversal reaches the next row control without looping")
        require(GetNextDlgTabItem(h.windowHandle, check, 0) == save,
          "Tab proceeds from the checkbox to this row's save button")
        var editBounds, checkBounds, saveBounds, rowBounds: RECT
        require(GetWindowRect(edit, addr editBounds) != 0 and
          editBounds.bottom-editBounds.top == 36, "themed list uses full 36px EDIT")
        require(GetWindowRect(check, addr checkBounds) != 0 and
          GetWindowRect(save, addr saveBounds) != 0 and GetWindowRect(row, addr rowBounds) != 0,
          "read native row action positions")
        require(checkBounds.top == saveBounds.top and checkBounds.bottom == saveBounds.bottom and
          saveBounds.bottom - saveBounds.top == 36 and
          saveBounds.top + saveBounds.bottom == editBounds.top + editBounds.bottom,
          "completion and save share a centered 36px hit area")
        require(checkBounds.left - editBounds.right >= 12 and saveBounds.left - checkBounds.right >= 12 and
          rowBounds.right - saveBounds.right >= 12, "row action gaps and scrollbar gutter")
        if reopen:
          require(caption(edit) == "x" and SendMessageW(check, 0x00F0, 0, 0) == 1,
            "fresh native window displays the SQLite values")
          complete = true
          h.requestClose()
        else:
          require(caption(edit) == "" and SendMessageW(check, 0x00F0, 0, 0) == 0,
            "initial unsaved defaults")
          discard SetFocus(edit)
          require(GetFocus() == edit, "focus actual native EDIT")
          phase = 1
          post(edit, WM_CHAR, WPARAM(ord('x')), "edit-x")
      elif phase == 1:
        if runtime.find("edit-0").node.text != "x": return
        require(caption(edit) == "x" and storage.loadItem(0) == ListItem(id: 0),
          "native edit enters row State without auto-save")
        require(GetFocus() == edit, "row keeps actual focus after the accepted edit")
        editDirectWriteLinesForTest = 0
        require(InvalidateRect(edit, nil, 0) != 0 and UpdateWindow(edit) != 0,
          "paint the accepted value on the real row EDIT")
        require(editDirectWriteLinesForTest == 1, "focused list EDIT uses DirectWrite")
        phase = 2
        post(check, BM_CLICK, 0, "checkbox")
      elif phase == 2:
        if runtime.find("done-0").node.attributes.getOrDefault("checked") != "true": return
        require(SendMessageW(check, 0x00F0, 0, 0) == 1 and
          storage.loadItem(0) == ListItem(id: 0), "checkbox is not auto-saved")
        phase = 3
        post(save, BM_CLICK, 0, "save")
      elif phase == 3:
        if runtime.find("status-0").node.text != "已保存": return
        require(storage.loadItem(0) == ListItem(id: 0, note: "x", done: true),
          "real Save callback persisted both values under id zero")
        # Release row focus before navigating; do not mistake protected row zero
        # for an unbounded visible range or inject an artificial extra turn.
        discard SetFocus(h.windowHandle)
        require(GetFocus() == h.windowHandle, "focus outside the list")
        require((GetWindowLongW(port, -20) and 0x00010000) == 0,
          "leaving row focus restores the viewport keyboard entry")
        phase = 4
        post(port, WM_VSCROLL, WPARAM(SB_BOTTOM), "bottom")
      elif phase == 4:
        let intent = win.listIntentForTest(list)
        if intent.appliedOffset != 599520.0: return
        checkRows(9991, 10000)
        checkVisibleRows(9992)
        let last = rowWindow(9999)
        require(last != nil and caption(control(last, "EDIT", "", false)) == "末行 中文 😀",
          "actual final row reads its own persisted id")
        require(storage.loadItem(0) == ListItem(id: 0, note: "x", done: true),
          "scrolling does not overwrite the saved first id")
        echo "bottom_offset=", intent.appliedOffset, " row9999=末行 中文 😀"
        complete = true
        h.requestClose()

    h.setSafeTick(proc() =
      require(ticks < 32, "ordinary native turn limit")
      win.safeListTurn()
      observe())
    timer = SetTimer(nil, 0, 10_000, deadline)
    require(timer != 0, "deadline timer")
    let exitCode = h.pump()
    require(exitCode == 0 and complete, "natural pump completed all window phases")
    echo "window_reopen=", reopen, " pump_exit=", exitCode, " ticks=", ticks
  except CatchableError as error: primary = error
  finally:
    if timer != 0: discard KillTimer(nil, timer)
    if h != nil:
      try:
        h.destroyHost()
        require(h.resourcesReleasedInternal(), "host resources released")
      except CatchableError as error: secondary = error
    if secondary == nil:
      try: runtime.closeRuntime()
      except CatchableError as error: secondary = error
  if secondary != nil:
    echo "actual_secondary=", secondary.msg
    if primary == nil: primary = secondary
  if primary != nil: raise primary

proc main(): int =
  try:
    let path = getAppDir() / "native-list-example.sqlite3"
    require(not fileExists(path), "new isolated evidence database")
    let storage = openListStore(path)
    try:
      storage.saveItem(ListItem(id: 9999, note: "末行 中文 😀"))
      runWindow(storage, false)
    finally: storage.close()
    let reopened = openListStore(path)
    try:
      require(reopened.loadItem(0) == ListItem(id: 0, note: "x", done: true),
        "closed/reopened SQLite retains actual native edits by id")
      runWindow(reopened, true)
    finally: reopened.close()
    echo "test_win32_list_example status=PASS-example"
    return 0
  except CatchableError as error:
    echo "actual_primary=", error.msg
    echo "test_win32_list_example status=FAIL-example"
    return 1

when isMainModule: quit(main())
