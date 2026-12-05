when not defined(windows): {.error: "Native desktop shell tests require Windows".}
import std/[unittest, widestrs]
import leaf
import leaf/[ui_thread, native_layout, native_theme, backend_session]
import leaf/backend as protocol
import leaf/backends/win32/[api, host, backend]
import leaf/ui as ui

var children: seq[HWND]
proc collect(w: HWND, data: LPARAM): BOOL {.stdcall, raises: [].} =
  children.add(w)
  1

proc findByText(root: HWND, name: string): HWND =
  children.setLen(0)
  discard EnumChildWindows(root, collect, 0)
  for w in children:
    let s = newWideCString(256)
    discard GetWindowTextW(w, cast[WidePtr](unsafeAddr s[0]), 256)
    if $s == name: return w

component Win32DesktopShellDemo:
  state:
    page = "settings"
    dark = false
    titleText = "松石桌面"
    saved = ""
  view:
    ui.theme (if dark: UiColorMode.dark else: UiColorMode.light), key = "root-theme":
      child:
        ui.appShell:
          key: "desk-shell"
          sidebarWidth: 200
          sidebar:
            ui.navSection "工作区", key = "nav-sec":
              ui.navItem "设置", key = "nav-settings", icon = ButtonIcon.settings,
                  active = page == "settings":
                onClick: page = "settings"
              ui.navItem "归档", key = "nav-empty", icon = ButtonIcon.archive,
                  active = page == "empty":
                onClick: page = "empty"
          ui.pageHeader "桌面母版", subtitle = "浅深主题与自适应间距", key = "hdr":
            ui.button (if dark: "浅色模式" else: "深色模式"), key = "mode-toggle",
                variant = UiVariant.outline:
              onClick: dark = not dark
          if page == "settings":
            ui.sectionCard "基本配置", description = "验证 px/py 与 spacer()", key = "card":
              ui.settingRow "工作区标题", description = "切换深浅主题保留 EDIT 选区", key = "row-title":
                textField titleText, key = "title-edit"
              ui.listRow "默认方案", subtitle = "A1 松石纸感", meta = "当前",
                  selected = true, key = "row-preset"
              row:
                key: "bar"
                width: fill
                align: "center"
                px: 4
                py: 2
                text saved:
                  key: "saved-label"
                spacer(key = "bar-spacer")
                ui.button "保存", key = "save-action":
                  onClick: saved = "已保存：" & titleText
          else:
            ui.emptyState "暂无归档", description = "切回设置页可继续编辑。", key = "empty-view":
              ui.button "返回设置", key = "back-settings":
                onClick: page = "settings"

type Fixture = tuple[h: Win32Host, win: Win32Backend, s: BackendSession, runtime: Runtime]

proc mounted(width, height: float64): Fixture =
  let activity = newUiScopeActivity()
  let application = app(Win32DesktopShellDemo, title = "Desktop Shell",
    width = int(width), height = int(height)).withTheme(defaultTheme())
  let runtime = newRuntime(guardUiApplication(application,
    proc(): uint64 = uint64(GetCurrentThreadId()), activity))
  let h = createHost(application.title, DipSize(width: width, height: height),
    theme = application.nativeTheme)
  h.setStartupScope(proc(): bool =
    activity.busy or runtime.installingUpdate or runtime.installingHook)
  let win = newWin32Backend(h)
  let session = win.attachWin32Backend(runtime, protocol.strict)
  win.bindSession(session)
  h.bindSession(session, proc(): bool = activity.busy)
  (h, win, session, runtime)

proc close(f: Fixture) =
  f.h.destroyHost()
  f.runtime.closeRuntime()
  check f.win.diagnostics.liveWindows == 0
  check f.win.diagnostics.liveFonts == 0
  check f.win.diagnostics.liveRoots == 0

proc click(f: Fixture, key: string) =
  discard f.runtime.dispatch(key, Event(kind: EventKind.click))
  f.win.safeListTurn()

proc insideClient(root: HWND) =
  var client: RECT
  var origin: POINT
  require GetClientRect(root, addr client) != 0
  require ClientToScreen(root, addr origin) != 0
  children.setLen(0)
  discard EnumChildWindows(root, collect, 0)
  for w in children:
    var rect: RECT
    require GetWindowRect(w, addr rect) != 0
    if rect.right > rect.left and rect.bottom > rect.top:
      check rect.left >= origin.x
      check rect.top >= origin.y
      check rect.right <= origin.x + client.right
      check rect.bottom <= origin.y + client.bottom

proc GetPropW(w: HWND, name: WidePtr): HANDLE {.stdcall, dynlib: "user32.dll", importc, raises: [].}

proc requireVisible(root: HWND, name: string): HWND =
  result = findByText(root, name)
  require result != nil
  check IsWindowVisible(result) != 0
  var rect: RECT
  require GetWindowRect(result, addr rect) != 0
  check rect.right > rect.left
  check rect.bottom > rect.top

suite "Win32 desktop shell templates":
  test "renders in wide and narrow windows, switches light/dark preserving EDIT selection, and cleans up":
    for dims in [(960.0, 640.0), (560.0, 640.0)]:
      let f = mounted(dims[0], dims[1])
      defer: f.close()
      insideClient(f.h.windowHandle)
      # Unified theme must install button presentation (icon + leading) on navItem buttons.
      let navBtn = requireVisible(f.h.windowHandle, "设置")
      let propName = newWideCString("Leaf.Btn")
      let presentation = cast[uint](GetPropW(navBtn, cast[WidePtr](unsafeAddr propName[0])))
      check (presentation and 0x100'u) != 0'u
      check (presentation and 0xff'u) == uint(ord(ButtonIcon.settings))
      # Every card section child must be visible with a non-empty rect.
      discard requireVisible(f.h.windowHandle, "默认方案")
      discard requireVisible(f.h.windowHandle, "A1 松石纸感")
      discard requireVisible(f.h.windowHandle, "当前")
      let saveBtn = requireVisible(f.h.windowHandle, "保存")
      let edit = requireVisible(f.h.windowHandle, "松石桌面")
      discard SendMessageW(edit, EM_SETSEL, 1, 3)
      f.click("mode-toggle")
      check f.h.nativeTheme == leafDark
      check findByText(f.h.windowHandle, "松石桌面") == edit
      var first, last: uint32
      discard SendMessageW(edit, EM_GETSEL, cast[WPARAM](addr first), cast[LPARAM](addr last))
      check (first, last) == (1'u32, 3'u32)
      f.click("save-action")
      let savedLbl = requireVisible(f.h.windowHandle, "已保存：松石桌面")
      var savedRect, saveRect: RECT
      require GetWindowRect(savedLbl, addr savedRect) != 0
      require GetWindowRect(saveBtn, addr saveRect) != 0
      # spacer() pushes the save button past the saved label to the trailing edge.
      check saveRect.left > savedRect.right + 20
      f.click("nav-empty")
      insideClient(f.h.windowHandle)
      discard requireVisible(f.h.windowHandle, "暂无归档")
      f.click("back-settings")
      insideClient(f.h.windowHandle)
