## Stage 3: axial padding (px/py), adaptive spacer(), desktop shell templates,
## and full view:/component DSL integration.
import std/[unittest, options, tables, math]
import leaf
import leaf/components
import leaf/[styles, backend, backend_session, native_layout, native_theme]
import leaf/backends/headless
import leaf/backends/win32/capabilities
import leaf/ui as ui

proc fixedMeasure(entity: MountedEntity, available: DipSize): DipSize =
  if entity.kind == NodeKind.button:
    return DipSize(width: 80.0, height: 32.0)
  if entity.kind == NodeKind.text:
    return DipSize(width: min(available.width, 140.0), height: 20.0)
  if entity.kind == NodeKind.tag:
    return DipSize(width: 44.0, height: 22.0)
  if entity.kind == NodeKind.input:
    return DipSize(width: min(available.width, 180.0), height: 34.0)
  if entity.kind == NodeKind.toggle or entity.kind == NodeKind.checkbox:
    return DipSize(width: 110.0, height: 20.0)
  if entity.kind == NodeKind.separator:
    return DipSize(width: min(available.width, 1.0), height: 1.0)
  DipSize(width: 0.0, height: 0.0)

proc boxByKey(rt: Runtime, session: BackendSession,
    boxes: seq[LayoutBox], key: string): DipRect =
  let handle = session.handleFor(rt.find(key).id)
  for box in boxes:
    if box.handle == handle: return box.rect
  raise newException(ValueError, "missing layout box for key: " & key)

proc makeHost(w = 960.0, h = 640.0): HostContext =
  HostContext(sessionId: 303, mountGeneration: 1, contentWidth: w,
    contentHeight: h, scale: 1.0)

const DemoDocs = @["文档甲", "文档乙"]

component SettingsShell:
  state:
    section = "general"
    workspaceName = "松石工作区"
    dark = false
    selectedDoc = "a"
    notice = ""
  view:
    ui.theme (if dark: UiColorMode.dark else: UiColorMode.light), key = "root-theme":
      child:
        ui.appShell:
          key: "shell"
          sidebarWidth: 220
          sidebar:
            ui.navSection "导航", key = "nav-main":
              ui.navItem "常规", key = "nav-general", icon = ButtonIcon.settings,
                  active = section == "general":
                onClick: section = "general"
              ui.navItem "文档", key = "nav-docs", icon = ButtonIcon.folder,
                  active = section == "docs", badge = $DemoDocs.len:
                onClick: section = "docs"
              ui.navItem "归档", key = "nav-empty", icon = ButtonIcon.archive,
                  active = section == "empty":
                onClick: section = "empty"
          ui.pageHeader "桌面工作台", subtitle = "A1 松石纸感母版", key = "hdr":
            button "重置", key = "reset-btn", variant = "secondary":
              workspaceName = "松石工作区"
              notice = "已重置"
          if section == "general":
            ui.sectionCard "工作区设置", description = "使用 px/py 与弹性占位", key = "card-general":
              ui.settingRow "名称", description = "展示在标题栏", key = "row-name":
                textField workspaceName, key = "name-input", placeholder = "输入名称"
              ui.settingRow "深色模式", description = "运行期切换颜色", key = "row-dark":
                button (if dark: "已开启" else: "已关闭"), key = "toggle-dark", variant = "secondary":
                  dark = not dark
              row:
                key: "footer-bar"
                px: 4
                py: 2
                text workspaceName:
                  key: "preview-name"
                spacer(key = "footer-spacer")
                button "保存", key = "save-btn":
                  notice = "已保存：" & workspaceName
              text notice:
                key: "notice-text"
          elif section == "docs":
            ui.sectionCard "文档列表", description = "嵌套受管虚拟列表", key = "card-docs":
              ui.listRow "置顶说明", subtitle = "点击可选中", meta = "置顶",
                  selected = selectedDoc == "pin", key = "doc-pin":
                onClick: selectedDoc = "pin"
              list DemoDocs, key = "managed-list", rowHeight = 36,
                  styles = style({"height": "96", "width": "full"}):
                text item:
                  key: "managed-item-" & item
          else:
            ui.emptyState "暂无归档", description = "已归档的项目会显示在这里。", key = "empty-archive":
              button "新建项目", key = "create-from-empty":
                section = "general"
                notice = "已返回新建"

suite "Axial padding (px/py) and layout contract":
  test "px and py override padding independently while preserving legacy padding":
    let legacy = normalizeProps(column(@[], styles = style({"padding": "16"})))
    check legacy.layout.padding == some(16.0)
    check legacy.layout.paddingX.isNone
    check legacy.layout.paddingY.isNone
    check legacy.layout.effectivePaddingX == 16.0
    check legacy.layout.effectivePaddingY == 16.0

    let overrideX = normalizeProps(column(@[], styles = style({"padding": "16", "px": "24"})))
    check overrideX.layout.effectivePaddingX == 24.0
    check overrideX.layout.effectivePaddingY == 16.0

    let overrideZero = normalizeProps(column(@[], styles = style({"padding": "16", "px": "0"})))
    check overrideZero.layout.paddingX == some(0.0)
    check overrideZero.layout.effectivePaddingX == 0.0
    check overrideZero.layout.effectivePaddingY == 16.0

    let onlyAxes = normalizeProps(column(@[], styles = style({"px": "20", "py": "8"})))
    check onlyAxes.layout.padding.isNone
    check onlyAxes.layout.effectivePaddingX == 20.0
    check onlyAxes.layout.effectivePaddingY == 8.0

  test "invalid px and py values are rejected":
    for bad in [{"px": "-1"}, {"py": "-0.5"}, {"px": "NaN"}, {"py": "Inf"},
        {"px": "1000001"}, {"py": "abc"}]:
      expect UiError:
        discard normalizeProps(column(@[], styles = style(bad)))

  test "px and py require lfPadding capability on native backends":
    var noPad = fullCapabilities()
    noPad.layouts.excl(lfPadding)
    for st in [{"px": "12"}, {"py": "8"}]:
      expect UiError:
        discard checkCapabilities(mount(column(@[], styles = style(st))), noPad, compatible)
      expect UiError:
        discard checkCapabilities(mount(column(@[], styles = style(st))), noPad, strict)
    check checkCapabilities(mount(column(@[], styles = style({"px": "20", "py": "12"}))),
      win32Capabilities(leafLight), strict).len == 0

  test "layoutTree computes asymmetric px and py geometry accurately":
    var entities: Table[NodeHandle, MountedEntity]
    entities[NodeHandle(1)] = MountedEntity(handle: NodeHandle(1), parent: NoHandle,
      nodeId: "root", kind: column, index: 0,
      props: normalizeProps(column(@[], styles = style({"px": "20", "py": "8"}))))
    entities[NodeHandle(2)] = MountedEntity(handle: NodeHandle(2), parent: NodeHandle(1),
      nodeId: "child", kind: text, index: 0,
      props: normalizeProps(text("x", styles = style({"width": "full", "height": "24"}))))
    let boxes = layoutTree(entities, DipSize(width: 200, height: 100), fixedMeasure)
    check boxes[1].rect == DipRect(x: 20, y: 8, width: 160, height: 24)
    # Preferred intrinsic size also adds 2*px horizontally (140+40=180) and 2*py vertically (24+16=40).
    let measured = measureSubtree(entities, NodeHandle(1),
      DipSize(width: 200, height: 100), fixedMeasure)
    check measured == DipSize(width: 180, height: 40)

suite "Adaptive spacer()":
  test "spacer pushes trailing items horizontally in a row and vertically in a column":
    let hTree = view:
      row:
        key: "r"
        width: fill
        height: 40
        button "左", key = "left", styles = style({"width": "60", "height": "32"})
        spacer(key = "sp-h")
        button "右", key = "right", styles = style({"width": "80", "height": "32"})
    let rtH = newRuntime(componentApplication(
      component(defineComponent[int, int]("H",
        proc(c: MountContext, p: int): int = 0,
        proc(c: ComponentContext, p, s: int): UiDescription = host(hTree)), 0),
      "H", 400, 40))
    defer: rtH.closeRuntime()
    let recH = newRecordingBackend(win32Capabilities(leafLight))
    let sesH = attachBackend(rtH, recH.backend, makeHost(400, 40))
    defer: dispose(sesH)
    let boxesH = layoutTree(sesH.acceptedEntities, DipSize(width: 400, height: 40), fixedMeasure)
    check boxByKey(rtH, sesH, boxesH, "left").x == 0.0
    check boxByKey(rtH, sesH, boxesH, "sp-h").width == 260.0
    check boxByKey(rtH, sesH, boxesH, "right").x == 320.0

    let vTree = view:
      column:
        key: "c"
        width: 200
        height: fill
        text "顶", key = "top", styles = style({"height": "24"})
        spacer(key = "sp-1", flex = 1.0)
        spacer(key = "sp-2", flex = 3.0)
        text "底", key = "bottom", styles = style({"height": "26"})
    let rtV = newRuntime(componentApplication(
      component(defineComponent[int, int]("V",
        proc(c: MountContext, p: int): int = 0,
        proc(c: ComponentContext, p, s: int): UiDescription = host(vTree)), 0),
      "V", 200, 250))
    defer: rtV.closeRuntime()
    let recV = newRecordingBackend(win32Capabilities(leafLight))
    let sesV = attachBackend(rtV, recV.backend, makeHost(200, 250))
    defer: dispose(sesV)
    let boxesV = layoutTree(sesV.acceptedEntities, DipSize(width: 200, height: 250), fixedMeasure)
    check boxByKey(rtV, sesV, boxesV, "sp-1").height == 50.0
    check boxByKey(rtV, sesV, boxesV, "sp-2").height == 150.0
    check boxByKey(rtV, sesV, boxesV, "bottom").y == 224.0

  test "spacer rejects invalid flex and checks capabilities":
    expect UiError: discard spacer(flex = -1.0)
    expect UiError: discard spacer(flex = NaN)
    expect UiError: discard spacer(flex = Inf)
    check checkCapabilities(mount(spacer()), win32Capabilities(leafLight), strict).len == 0
    var noGrow = fullCapabilities()
    noGrow.layouts.excl(lfFlexGrow)
    expect UiError:
      discard checkCapabilities(mount(spacer()), noGrow, compatible)

suite "Desktop shell templates and view: DSL":
  test "standalone view: supports layout properties and desktop templates":
    var clicked = 0
    let tree = view:
      ui.sidebarLayout:
        key: "desk"
        sidebarWidth: 200
        sidebar:
          ui.navSection "分组", key = "sec":
            ui.navItem "首页", key = "home", active = true, icon = ButtonIcon.home:
              onClick(e): inc clicked
        column:
          px: 12
          py: 8
          gap: 10
          ui.pageHeader "总览", subtitle = "系统状态", key = "pg"
          ui.sectionCard "卡片", description = "说明", key = "sc":
            ui.settingRow "同步", description = "自动同步本地数据", key = "sr":
              button "立即同步", key = "sync-btn"
            ui.listRow "最近记录", subtitle = "本地 SQLite", meta = "刚刚",
                selected = true, key = "lr"
    check tree.key == "desk"
    check checkCapabilities(mount(tree), win32Capabilities(leafLight), strict).len == 0
    check checkCapabilities(mount(tree), win32Capabilities(leafDark), strict).len == 0
    check checkCapabilities(mount(tree), win32Capabilities(cobaltDark), strict).len == 0
    # Classic system theme refuses required modern standard roles.
    expect UiError:
      discard checkCapabilities(mount(tree), win32Capabilities(systemTheme), compatible)
    # Trigger real click callback on navItem (plain non-managed callback).
    let rt = newRuntime(componentApplication(
      component(defineComponent[int, int]("S",
        proc(c: MountContext, p: int): int = 0,
        proc(c: ComponentContext, p, s: int): UiDescription = host(tree)), 0),
      "S", 960, 640))
    defer: rt.closeRuntime()
    discard rt.dispatch("home", Event(kind: click))
    check clicked == 1

    # Property-block slots (control:, action:) also expand cleanly in view:.
    let slotTree = view:
      column:
        ui.settingRow "通知", description = "桌面提醒":
          control:
            button "配置", key = "cfg"
        ui.emptyState "空列表", description = "点击添加":
          action:
            button "添加", key = "add-one"
    check slotTree.children.len == 2
    check checkCapabilities(mount(slotTree), win32Capabilities(leafLight), strict).len == 0

  test "component DSL nests state bindings, action blocks and managed lists inside templates":
    let rt = newRuntime(app(SettingsShell, title = "工作台", width = 960, height = 640)
      .withTheme(defaultTheme()))
    defer: rt.closeRuntime()
    let rec = newRecordingBackend(win32Capabilities(leafLight))
    let ses = attachBackend(rt, rec.backend, makeHost(960, 640))
    defer: dispose(ses)

    # Check strict capability acceptance and clean layout in both wide and narrow windows.
    for size in [DipSize(width: 960, height: 640), DipSize(width: 560, height: 640)]:
      let boxes = layoutTree(ses.acceptedEntities, size, fixedMeasure)
      let sidebar = boxByKey(rt, ses, boxes, "shell-sidebar")
      let content = boxByKey(rt, ses, boxes, "shell-content")
      check sidebar.width == 220.0
      check content.x == 221.0
      check abs((sidebar.width + 1.0 + content.width) - size.width) < 0.001
      let saveBox = boxByKey(rt, ses, boxes, "save-btn")
      let previewBox = boxByKey(rt, ses, boxes, "preview-name")
      check saveBox.x > previewBox.x

    # State binding via textField + action block button inside sectionCard/settingRow.
    check rt.dispatch("name-input", Event(kind: change, value: "青松纸本"))
    check rt.find("preview-name").node.text == "青松纸本"
    check rt.dispatch("save-btn", Event(kind: click))
    check rt.find("notice-text").node.text == "已保存：青松纸本"

    # Switch to docs section containing both listRow and managed virtual list inside sectionCard.
    check rt.dispatch("nav-docs", Event(kind: click))
    check rt.find("doc-pin").node.text == "置顶说明"
    check rt.dispatch("doc-pin", Event(kind: click))
    check rt.find("doc-pin-row").node.attributes["variant"] == "selected"
    let rows = rt.materialize("managed-list", 0, 2)
    check rows.len == 2

    # Switch to archive emptyState and return via nested action button.
    check rt.dispatch("nav-empty", Event(kind: click))
    check rt.find("empty-archive-title").node.text == "暂无归档"
    check rt.dispatch("create-from-empty", Event(kind: click))
    check rt.find("notice-text").node.text == "已返回新建"

  test "block-valued non-slot callbacks and direct componentView px/py shorthands work":
    template makeHandler(body: untyped): Callback =
      (proc(e: Event) = body)

    var viewClicks = 0
    let vNode = view:
      column:
        px: 12
        py: 8
        button "视图回调", key = "v-btn":
          onClick:
            makeHandler:
              inc viewClicks
    let vRt = newRuntime(componentApplication(
      component(defineComponent[int, int]("VCallback",
        proc(c: MountContext, p: int): int = 0,
        proc(c: ComponentContext, p, s: int): UiDescription = host(vNode)), 0),
      "VCallback", 400, 200))
    defer: vRt.closeRuntime()
    discard vRt.dispatch("v-btn", Event(kind: click))
    check viewClicks == 1

    var cvClicks = 0
    let cvDesc = componentView:
      column:
        key: "cv-root"
        px: 16
        py: 10
        gap: 6
        width: fill
        row:
          key: "cv-row"
          px: 4
          py: 2
          width: fill
          text "左", key = "cv-left"
          spacer(key = "cv-sp")
          button "组件视图回调", key = "cv-btn":
            onClick:
              makeHandler:
                inc cvClicks
    let cvRt = newRuntime(componentApplication(
      component(defineComponent[int, int]("CVDirect",
        proc(c: MountContext, p: int): int = 0,
        proc(c: ComponentContext, p, s: int): UiDescription = cvDesc), 0),
      "CVDirect", 400, 200))
    defer: cvRt.closeRuntime()
    let rec = newRecordingBackend(win32Capabilities(leafLight))
    let ses = attachBackend(cvRt, rec.backend, makeHost(400, 200))
    defer: dispose(ses)
    let boxes = layoutTree(ses.acceptedEntities, DipSize(width: 400, height: 200), fixedMeasure)
    let rowBox = boxByKey(cvRt, ses, boxes, "cv-row")
    check rowBox.x == 16.0
    check rowBox.y == 10.0
    check rowBox.width == 368.0
    let btnBox = boxByKey(cvRt, ses, boxes, "cv-btn")
    check btnBox.x == 300.0 # 16 + 368 - 4 (row px) - 80 (btn width)
    discard cvRt.dispatch("cv-btn", Event(kind: click))
    check cvClicks == 1

  test "invalid template arguments fail explicitly":
    expect UiError: discard ui.appShell(nil, text("x"))
    expect UiError: discard ui.appShell(text("s"), nil)
    expect UiError: discard ui.appShell(text("s"), text("c"), sidebarWidth = 40.0)
    expect UiError: discard ui.navItem("   ")
    expect UiError: discard ui.pageHeader("")
    expect UiError:
      discard ui.pageHeader("t", actions = @[button("a")], children = @[button("b")])
    expect UiError: discard ui.settingRow("")
    expect UiError:
      discard ui.settingRow("t", control = button("a"), children = @[button("b")])
    expect UiError: discard ui.listRow(" ")
    expect UiError:
      discard ui.listRow("t", trailing = button("a"), children = @[button("b")])
    expect UiError: discard ui.emptyState("")
    expect UiError:
      discard ui.emptyState("t", action = button("a"), children = @[button("b")])
