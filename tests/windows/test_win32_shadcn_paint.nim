when not defined(windows): {.error: "Win32 paint tests require Windows".}
import ../fixture_app
import std/[unittest, options, strutils, widestrs]
import leaf/[core, widgets, styles, native_layout, native_theme, ui_thread]
import leaf/ui as ui
import leaf/backend as protocol
import leaf/backends/win32/[api, host, backend, skin, gdiplus_draw]

{.push stdcall, dynlib: "gdi32.dll", importc, raises: [].}
proc CreateCompatibleDC(source: HDC): HDC
proc CreateCompatibleBitmap(source: HDC, width, height: int32): HGDIOBJ
proc DeleteDC(dc: HDC): BOOL
proc GetPixel(dc: HDC, x, y: int32): DWORD
proc GetDeviceCaps(dc: HDC, index: int32): int32
proc GetBkColor(dc: HDC): DWORD
{.pop.}
type ScrollBarInfo {.bycopy.} = object
  size: DWORD
  bounds: RECT
  lineButton, thumbTop, thumbBottom, reserved: int32
  state: array[6, DWORD]

{.push stdcall, dynlib: "user32.dll", importc, raises: [].}
proc GetCaretPos(position: ptr POINT): BOOL
proc GetSysColor(index: int32): DWORD
proc UpdateWindow(window: HWND): BOOL
proc GetScrollBarInfo(window: HWND, id: int32, info: ptr ScrollBarInfo): BOOL
proc GetWindowDC(window: HWND): HDC
proc HideCaret(window: HWND): BOOL
proc ShowCaret(window: HWND): BOOL
{.pop.}

var children: seq[HWND]
proc collect(window: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  children.add(window)
  1

proc find(parent: HWND, caption: string): HWND =
  children.setLen(0)
  discard EnumChildWindows(parent, collect, 0)
  for child in children:
    let buf = newWideCString(256)
    discard GetWindowTextW(child, cast[WidePtr](unsafeAddr buf[0]), 256)
    if $buf == caption: return child

template memorySurface(window: HWND, w, h: int32, dc: untyped, body: untyped) =
  block:
    let screen = GetDC(window)
    require screen != nil
    defer: discard ReleaseDC(window, screen)
    let dc = CreateCompatibleDC(screen)
    require dc != nil
    defer: discard DeleteDC(dc)
    let bitmap = CreateCompatibleBitmap(screen, w, h)
    require bitmap != nil
    defer: discard DeleteObject(bitmap)
    let previous = SelectObject(dc, bitmap)
    defer: discard SelectObject(dc, previous)
    body

when defined(leafProtocolProbes):
  proc surfacePixels(dc: HDC, bounds: RECT): seq[DWORD] =
    for y in 0'i32..<bounds.bottom:
      for x in 0'i32..<bounds.right:
        result.add GetPixel(dc, x, y)

  proc editPixels(window: HWND, minLines: int): seq[DWORD] =
    var bounds: RECT
    require GetClientRect(window, addr bounds) != 0
    memorySurface(window, bounds.right, bounds.bottom, dc):
      editDirectWriteLinesForTest = 0
      discard SendMessageW(window, 0x0318, cast[WPARAM](dc), 4) # WM_PRINTCLIENT / PRF_CLIENT
      if minLines > 0: check editDirectWriteLinesForTest >= minLines
      else: check editDirectWriteLinesForTest == 0
      result = surfacePixels(dc, bounds)

  proc screenEditPixels(window: HWND): seq[DWORD] =
    var bounds: RECT
    require GetClientRect(window, addr bounds) != 0
    let hidden = GetFocus() == window and HideCaret(window) != 0
    defer:
      if hidden: discard ShowCaret(window)
    let dc = GetDC(window)
    require dc != nil
    defer: discard ReleaseDC(window, dc)
    surfacePixels(dc, bounds)

  proc verticalGutter(window: HWND): tuple[bounds: RECT, flat: bool] =
    require UpdateWindow(window) != 0
    var bar = ScrollBarInfo(size: DWORD(sizeof(ScrollBarInfo)))
    var outer: RECT
    require GetScrollBarInfo(window, -5, addr bar) != 0 # OBJID_VSCROLL
    require GetWindowRect(window, addr outer) != 0
    require bar.bounds.right > bar.bounds.left and bar.bounds.bottom > bar.bounds.top
    let dc = GetWindowDC(window)
    require dc != nil
    defer: discard ReleaseDC(window, dc)
    require SendMessageW(GetParent(window), SkinCtlColorEdit, cast[WPARAM](dc), cast[LPARAM](window)) != 0
    let background = GetBkColor(dc)
    result = (bar.bounds, true)
    for y in bar.bounds.top..<bar.bounds.bottom:
      for x in bar.bounds.left..<bar.bounds.right:
        if GetPixel(dc, x - outer.left, y - outer.top) != background:
          result.flat = false
          return

  proc nativeText(window: HWND): string =
    let size = GetWindowTextLengthW(window) + 1
    let value = newWideCString(int(size))
    discard GetWindowTextW(window, cast[WidePtr](unsafeAddr value[0]), size)
    $value

  proc editX(position: LRESULT): int32 =
    int32(cast[int16](uint16(position and 0xffff)))

  proc hasInk(pixels: seq[DWORD], width: int32, box: RECT,
              left, right: int32, background: DWORD): bool =
    for y in box.top..<box.bottom:
      for x in left..<right:
        if pixels[y * width + x] != background: return true

suite "Neutral desktop paint":
  test "one-pixel outline stays inside a smooth, symmetric silhouette":
    memorySurface(nil, 52, 28, dc):
      require aaRoundRect(dc, 0, 0, 52, 28, 0, argb(0xffffff), 0, stroke=false)
      require aaRoundRect(dc, 2, 2, 50, 26, 6, argb(0xf5f5f5), argb(0))
      check GetPixel(dc, 25, 1) == 0xffffff
      check GetPixel(dc, 25, 2) == 0
      check GetPixel(dc, 25, 3) == 0xf5f5f5
      check GetPixel(dc, 25, 25) == 0
      check GetPixel(dc, 25, 26) == 0xffffff
      check GetPixel(dc, 2, 2) == 0xffffff
      var partial = 0
      for y in 2'i32..7:
        for x in 2'i32..7:
          let pixel = GetPixel(dc, x, y)
          if pixel != 0 and pixel != 0xffffff and pixel != 0xf5f5f5: inc partial
      check partial >= 4

  test "mixed Chinese and Latin text uses fine grayscale on actual native labels":
    require not highContrastActive()
    const sample = "条件筛选  Leaf 0123"
    for theme in [shadcnLight, shadcnDark]:
      let app = fixtureApplication(proc(): Node = column(@[
        text(sample, key="label", singleLine=true, styles=style({"width":"220","height":"32"})),
        checkbox("已完成", true, key="done"),
        button("保存", key="save", icon=ButtonIcon.save, leading=true),
        input("本月计划", key="memo", variant="ghost", styles=style({"width":"220","height":"36"}))
      ], key="root", styles=style({"width":"full","padding":"20","gap":"12"})),
        "Paint", 320, 220).withNativeTheme(theme)
      let activity = newUiScopeActivity()
      let runtime = newRuntime(guardUiApplication(app,
        proc(): uint64 = uint64(GetCurrentThreadId()), activity))
      let h = createHost(app.title, DipSize(width:320, height:220), theme=theme)
      h.setStartupScope(proc(): bool = activity.busy or runtime.installingUpdate or runtime.installingHook)
      let win = newWin32Backend(h)
      try:
        let session = win.attachWin32Backend(runtime, protocol.strict)
        win.bindSession(session)
        h.bindSession(session, proc(): bool = activity.busy)
        let label = find(h.windowHandle, sample)
        let done = find(h.windowHandle, "已完成")
        require label != nil and done != nil and find(h.windowHandle, "保存") != nil
        check standardRole(done) == some(UiRole.checkbox)
        check (GetWindowLongW(done, GWL_STYLE) and 0xf) == int32(BS_AUTOCHECKBOX)
        check SendMessageW(done, BM_GETCHECK, 0, 0) == 1
        var bounds: RECT
        require GetClientRect(label, addr bounds) != 0
        memorySurface(label, bounds.right, bounds.bottom, dc):
          when defined(leafProtocolProbes): captionDirectWriteForTest = false
          discard SendMessageW(label, 0x0318, cast[WPARAM](dc), 0) # WM_PRINTCLIENT
          when defined(leafProtocolProbes):
            echo theme, " DirectWrite ", captionDirectWriteForTest, " bpp ", GetDeviceCaps(dc, 12)
            check captionDirectWriteForTest
          var shades: set[uint8]
          for y in 0'i32..<bounds.bottom:
            for x in 0'i32..<bounds.right:
              let rgb = GetPixel(dc, x, y)
              shades.incl uint8(rgb and 0xff)
          echo theme, " text shades ", shades.card
          check shades.card > 17 # legacy GDI grayscale has at most 17 levels
        when defined(leafProtocolProbes):
          let memo = find(h.windowHandle, "本月计划")
          require memo != nil
          discard SetFocus(done)
          discard memo.editPixels(1)
      finally:
        h.destroyHost()
        runtime.closeRuntime()
      check win.diagnostics.liveWindows == 0
      check win.diagnostics.liveFonts == 0

  when defined(leafProtocolProbes):
    test "stock EDIT smooths actual focus, typing, selection, undo and visible scroll":
      require not highContrastActive()
      const ordinary = "本月计划 Leaf 0123"
      const standard = "表单内容 Leaf 0123"
      const paragraph = "第一行 Roadmap " & "wrap words ".repeat(5) &
        "\n第二行 Notes\n第三行 Plan\n第四行 Edit\n第五行 Leaf\n第六行 End\n第七行 Last"
      for theme in [shadcnLight, shadcnDark]:
        let app = fixtureApplication(proc(): Node = column(@[
          input(ordinary, key="ordinary", styles=style({"width":"220","height":"36"})),
          ui.field(@[ui.label("名称"), ui.input(standard, key="standard")]),
          ui.textarea(paragraph, key="textarea", height=102),
          button("Next", key="next")
        ], key="root", styles=style({"width":"full","padding":"20","gap":"12"})),
          "EDIT paint", 320, 320).withNativeTheme(theme)
        let activity = newUiScopeActivity()
        let runtime = newRuntime(guardUiApplication(app,
          proc(): uint64 = uint64(GetCurrentThreadId()), activity))
        let h = createHost(app.title, DipSize(width:320, height:320), theme=theme)
        h.setStartupScope(proc(): bool = activity.busy or runtime.installingUpdate or runtime.installingHook)
        let win = newWin32Backend(h)
        try:
          let session = win.attachWin32Backend(runtime, protocol.strict)
          win.bindSession(session)
          h.bindSession(session, proc(): bool = activity.busy)
          let next = find(h.windowHandle, "Next")
          let area = find(h.windowHandle, paragraph.replace("\n", "\r\n"))
          require next != nil and area != nil
          for value in [ordinary, standard, paragraph.replace("\n", "\r\n")]:
            let edit = find(h.windowHandle, value)
            require edit != nil and IsWindowVisible(edit) != 0
            let minLines = if edit == area: 2 else: 1
            discard SetFocus(next)
            let idle = edit.editPixels(minLines)
            discard SetFocus(edit)
            require GetFocus() == edit
            discard SendMessageW(edit, EM_SETSEL, 0, 0)
            var caret, after: POINT
            require GetCaretPos(addr caret) != 0
            check edit.editPixels(minLines) == idle
            check GetCaretPos(addr after) != 0 and after == caret
            var shades: set[uint8]
            for pixel in idle: shades.incl uint8(pixel and 0xff)
            check shades.card > 17
            editDirectWriteLinesForTest = 0
            discard SendMessageW(edit, WM_CHAR, WPARAM(ord('Q')), 1)
            check edit.nativeText == "Q" & value
            if edit != area: require UpdateWindow(edit) != 0
            check editDirectWriteLinesForTest >= 1
            let typed = edit.editPixels(minLines)
            check typed != idle
            discard SendMessageW(edit, EM_SETSEL, 0, 4)
            let selected = edit.editPixels(minLines)
            check selected != typed
            check GetSysColor(13) in selected # COLOR_HIGHLIGHT
            var first, last: uint32
            discard SendMessageW(edit, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
            check first == 0 and last == 4
            discard SetFocus(next)
            require GetFocus() == next
            check edit.editPixels(minLines) == typed
            discard SetFocus(edit)
            require SendMessageW(edit, EM_CANUNDO, 0, 0) != 0
            check edit.nativeText == "Q" & value
            require SendMessageW(edit, EM_UNDO, 0, 0) != 0
            check edit.nativeText == value

          discard SendMessageW(area, WM_VSCROLL, 6, 0) # SB_TOP
          let top = area.editPixels(2)
          discard SendMessageW(area, WM_VSCROLL, 7, 0) # SB_BOTTOM
          check SendMessageW(area, 0x00ce, 0, 0) > 0 # EM_GETFIRSTVISIBLELINE
          var scroll = SCROLLINFO(cbSize: UINT(sizeof(SCROLLINFO)), fMask: SIF_POS)
          check GetScrollInfo(area, SB_VERT, addr scroll) != 0 and scroll.nPos > 0
          check area.editPixels(2) != top

          # Keep the HWND, client geometry and system scrollbar while the
          # content crosses from fitting to overflowing and back.
          const shortText = "Fits on one line"
          const emGetLineCount = 0x00ba'u32
          let fits = newWideCString(shortText)
          let overflow = "Scroll content\r\n".repeat(12) & "Last line"
          let overflowWide = newWideCString(overflow)
          let areaStyle = GetWindowLongW(area, GWL_STYLE)
          var originalClient, returnedClient: RECT
          require GetClientRect(area, addr originalClient) != 0
          require SetWindowTextW(area, cast[WidePtr](unsafeAddr fits[0])) != 0
          let shortGutter = area.verticalGutter()
          let shortPixels = area.editPixels(1)
          check shortGutter.flat
          require GetClientRect(area, addr returnedClient) != 0
          check returnedClient == originalClient and GetWindowLongW(area, GWL_STYLE) == areaStyle
          discard SendMessageW(area, EM_SETSEL, 0, -1)
          discard SendMessageW(area, 0x00c2, 1, cast[LPARAM](unsafeAddr overflowWide[0])) # EM_REPLACESEL
          require area.nativeText == overflow
          let activeGutter = area.verticalGutter()
          check activeGutter.bounds == shortGutter.bounds and not activeGutter.flat
          require GetClientRect(area, addr returnedClient) != 0
          check returnedClient == originalClient and GetWindowLongW(area, GWL_STYLE) == areaStyle
          let bar = activeGutter.bounds
          let x = (bar.left + bar.right) div 2
          let y = (bar.top + bar.bottom) div 2
          check SendMessageW(area, 0x0084, 0, LPARAM((x and 0xffff) or ((y and 0xffff) shl 16))) == 7
          discard SendMessageW(area, WM_VSCROLL, SB_TOP, 0)
          discard SendMessageW(area, WM_VSCROLL, SB_LINEDOWN, 0)
          check GetScrollInfo(area, SB_VERT, addr scroll) != 0 and scroll.nPos > 0

          discard SetFocus(area)
          require GetFocus() == area
          discard SendMessageW(area, EM_SETSEL, WPARAM(overflow.len), LPARAM(overflow.len))
          discard SendMessageW(area, 0x00b7, 0, 0) # EM_SCROLLCARET
          let firstBeforeEnter = SendMessageW(area, 0x00ce, 0, 0)
          discard SendMessageW(area, WM_CHAR, 13, 1)
          check SendMessageW(area, 0x00ce, 0, 0) > firstBeforeEnter
          # No pump or UpdateWindow between sent input and inspection.
          for ch in "New last line":
            editDirectWriteLinesForTest = 0
            discard SendMessageW(area, WM_CHAR, WPARAM(ord(ch)), 1)
            check editDirectWriteLinesForTest == 1
          check area.nativeText == overflow & "\r\nNew last line"
          check SendMessageW(area, emGetLineCount, 0, 0) >= 2
          check area.screenEditPixels() == area.editPixels(2)
          editDirectWriteLinesForTest = 0
          require SendMessageW(area, EM_CANUNDO, 0, 0) != 0
          check area.nativeText == overflow & "\r\nNew last line"
          check editDirectWriteLinesForTest == 0
          require SendMessageW(area, EM_UNDO, 0, 0) != 0
          # Stock EDIT groups the replacement and subsequent typing in one undo.
          check editDirectWriteLinesForTest == 1
          require area.nativeText == shortText
          require SendMessageW(area, emGetLineCount, 0, 0) == 1
          check area.screenEditPixels() == area.editPixels(1)
          check editDirectWriteLinesForTest == 1
          check area.verticalGutter() == shortGutter
          scroll.fMask = SIF_RANGE or SIF_PAGE or SIF_POS
          require GetScrollInfo(area, SB_VERT, addr scroll) != 0
          check scroll.nPos == scroll.nMin
          check int64(scroll.nMax) - max(0'i64, int64(scroll.nPage) - 1) <= int64(scroll.nMin)
          editDirectWriteLinesForTest = 0
          discard SetFocus(next)
          require GetFocus() == next
          check editDirectWriteLinesForTest == 1
          check area.nativeText == shortText
          check SendMessageW(area, emGetLineCount, 0, 0) == 1
          check area.screenEditPixels() == shortPixels
          check area.editPixels(1) == shortPixels
          check editDirectWriteLinesForTest == 1
          check area.verticalGutter() == shortGutter
          require GetClientRect(area, addr returnedClient) != 0
          check returnedClient == originalClient and GetWindowLongW(area, GWL_STYLE) == areaStyle

          let edit = find(h.windowHandle, ordinary)
          require edit != nil
          const
            emGetFirstVisibleLine = 0x00ce'u32
            emPosFromChar = 0x00d6'u32
            emScrollCaret = 0x00b7'u32
            prefix = "START"
            tail = "FINISH"
            gap = " ".repeat(240)
            tailIndex = prefix.len + gap.len
            endIndex = tailIndex + tail.len
          let longValue = newWideCString(prefix & gap & tail)
          require SetWindowTextW(edit, cast[WidePtr](unsafeAddr longValue[0])) != 0
          discard SetFocus(edit)
          require GetFocus() == edit
          require (GetWindowLongW(edit, GWL_STYLE) and 0x84) == 0x80 # single-line ES_AUTOHSCROLL
          require GetWindowTextLengthW(edit) == endIndex
          var client, box: RECT
          require GetClientRect(edit, addr client) != 0
          discard SendMessageW(edit, EM_GETRECT, 0, cast[LPARAM](addr box))
          box.left = max(client.left, box.left)
          box.top = max(client.top, box.top)
          box.right = min(client.right, box.right)
          box.bottom = min(client.bottom, box.bottom)
          require box.right > box.left and box.bottom > box.top

          discard SendMessageW(edit, EM_SETSEL, 0, 0)
          discard SendMessageW(edit, emScrollCaret, 0, 0)
          let head = SendMessageW(edit, emPosFromChar, 0, 0)
          let before = SendMessageW(edit, emPosFromChar, tailIndex, 0)
          require head != -1 and editX(head) in box.left..<box.right
          var homeCaret: POINT
          require GetCaretPos(addr homeCaret) != 0
          let atStart = edit.editPixels(1)
          let background = atStart[box.top * client.right + box.right - 1]
          check atStart.hasInk(client.right, box, editX(head), box.right, background)

          discard SendMessageW(edit, EM_SETSEL, endIndex, endIndex)
          discard SendMessageW(edit, emScrollCaret, 0, 0)
          require GetFocus() == edit
          let firstVisible = SendMessageW(edit, emGetFirstVisibleLine, 0, 0)
          let scrolledHead = SendMessageW(edit, emPosFromChar, 0, 0)
          let after = SendMessageW(edit, emPosFromChar, tailIndex, 0)
          var caret: POINT
          require GetCaretPos(addr caret) != 0
          echo theme, " single-line scroll first=", firstVisible, " head x=",
            editX(head), " -> ", editX(scrolledHead), " tail x=",
            editX(before), " -> ", editX(after), " caret x=", caret.x, " clip=", box
          require scrolledHead != -1 and editX(scrolledHead) < box.left
          require after != -1 and after != before
          let tailX = editX(after)
          let lastGlyph = SendMessageW(edit, emPosFromChar, endIndex - 1, 0)
          require lastGlyph != -1 and tailX > box.left + 1
          check editX(lastGlyph) in tailX..<box.right
          require caret.x > editX(lastGlyph) and caret.x <= client.right
          check before == -1 or editX(before) notin box.left..<box.right
          var first, last: uint32
          discard SendMessageW(edit, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
          check first == uint32(endIndex) and last == uint32(endIndex)
          editDirectWriteLinesForTest = 0
          require UpdateWindow(edit) != 0
          check editDirectWriteLinesForTest == 1
          let atEnd = edit.editPixels(1)
          check atEnd != atStart
          check atEnd.hasInk(client.right, box, tailX, min(caret.x, box.right), background)
          check not atEnd.hasInk(client.right, box, box.left, tailX - 1, background)
          discard SendMessageW(edit, WM_IME_STARTCOMPOSITION, 0, 0)
          discard edit.editPixels(0)
          discard SendMessageW(edit, WM_IME_ENDCOMPOSITION, 0, 0)
          discard edit.editPixels(1)

          # Home through the stock EDIT's caret and scroll messages.
          discard SendMessageW(edit, EM_SETSEL, 0, 0)
          discard SendMessageW(edit, emScrollCaret, 0, 0)
          require GetFocus() == edit
          check SendMessageW(edit, emPosFromChar, 0, 0) == head
          check SendMessageW(edit, emPosFromChar, tailIndex, 0) == before
          check GetCaretPos(addr caret) != 0 and caret == homeCaret
          discard SendMessageW(edit, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
          check first == 0 and last == 0
          editDirectWriteLinesForTest = 0
          require UpdateWindow(edit) != 0
          check editDirectWriteLinesForTest == 1
          check edit.editPixels(1) == atStart
          let complex = newWideCString("原生回退 😀")
          require SetWindowTextW(edit, cast[WidePtr](unsafeAddr complex[0])) != 0
          discard edit.editPixels(0)
        finally:
          h.destroyHost()
          runtime.closeRuntime()
        check win.diagnostics.liveWindows == 0
        check win.diagnostics.liveFonts == 0
