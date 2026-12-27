import ./cleanup_support
import std/[unittest, os, tempfiles, tables, strutils, options]
import leaf/[core, components, backend, native_layout, native_theme, styles, host_protocol]
import leaf/backend_session
import leaf/backends/headless
import leaf/backends/win32/capabilities
import ../../examples/native_notes/[store, application]

let base = createTempDir("leaf-notes-app-", "")
removeDirectoryOnExit(base)

proc notebookBoxes(root: MountedNode, width: float64): Table[string, LayoutBox] =
  var entities: Table[NodeHandle, MountedEntity]
  var keys: Table[NodeHandle, string]
  proc collect(node: MountedNode, parent: NodeHandle, index: int) =
    let handle = NodeHandle(uint64(entities.len + 1))
    keys[handle] = node.node.key
    entities[handle] = MountedEntity(handle: handle, parent: parent, index: index,
      nodeId: node.id, kind: node.node.kind, props: normalizeProps(node.node))
    for i, child in node.children: collect(child, handle, i)
  collect(root, NoHandle, 0)
  # The critical boxes use explicit sizes or fill. Deliberately offer a large
  # intrinsic measure so text must not take width away from the commands.
  proc measure(entity: MountedEntity, available: DipSize): DipSize =
    DipSize(width: 600, height: 24)
  for box in layoutTree(entities, DipSize(width: width, height: 560), measure):
    result[keys[box.handle]] = box

proc enterEdit(rt: Runtime) =
  discard rt.dispatch("edit", Event(kind: click))

proc readingTitle(rt: Runtime): string =
  discard rt.materialize("reading", 0, 1)
  rt.find("reading-text-0").node.text

suite "Leaf Notes real application":
  test "reading is the default and mode changes preserve an unsaved native draft":
    let path = base / "reading-mode.sqlite3"
    let noteStore = openNotesStore(path)
    let rt = newRuntime(notesApp(noteStore))
    let seed = noteStore.notes()[0]
    check rt.find("reading") != nil
    expect UiError: discard rt.find("body")
    discard rt.dispatch("edit", Event(kind: click))
    check rt.find("body").node.kind == NodeKind.input
    discard rt.dispatch("body", Event(kind: change, value: "没有保存的草稿\n> 仍然保留"))
    discard rt.dispatch("read", Event(kind: click))
    check rt.find("saveStatus").node.text.contains("尚未保存")
    discard rt.materialize("reading", 0, 4)
    check rt.find("reading-text-2").node.text == "没有保存的草稿"
    check rt.find("reading-text-3").node.text == "仍然保留"
    check normalizeProps(rt.find("reading-text-3").node).control.readingRole == ReadingRole.quote
    check noteStore.loadNote(seed.id).body == seed.body
    discard rt.dispatch("edit", Event(kind: click))
    check rt.find("body").node.text == "没有保存的草稿\n> 仍然保留"
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("reading") != nil
    expect UiError: discard rt.find("body")
    rt.closeRuntime()
    noteStore.close()
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(seed.id).body == "没有保存的草稿\n> 仍然保留"

  test "a library containing only archived notes does not open a hidden note":
    let db = openNotesStore(base / "archive-only.sqlite3")
    defer: db.close()
    for existing in db.notes():
      var archived = existing
      archived.archived = true
      db.save(archived)
    let rt = newRuntime(notesApp(db))
    defer: rt.closeRuntime()
    check rt.find("resultCount").node.text == "0 份笔记"
    expect UiError: discard rt.find("reading")
    discard rt.dispatch("nav-archive", Event(kind: click))
    check rt.find("reading") != nil
    check rt.find("resultCount").node.text == "7 份笔记"

  test "editor commands share a baseline and stay fully visible in a narrow window":
    let store = openNotesStore(base / "layout.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    for width in [1184.0, 1000.0, 720.0, 600.0, 520.0]:
      let boxes = notebookBoxes(rt.find("notebook"), width)
      if width == 1184:
        check abs(boxes["navigation"].rect.width - 212) < 1
        check abs(boxes["noteList"].rect.width - 288) < 1
      let first = boxes["favorite"].rect
      check first.width >= 72
      check first.height >= 32
      for key in ["favorite", "archive", "edit"]:
        let box = boxes[key]
        check box.rect.width == first.width
        check box.rect.height == first.height
        check box.rect.y == first.y
        check box.rect.x + box.rect.width <= box.clip.x + box.clip.width
    rt.enterEdit()
    for width in [1184.0, 600.0, 520.0]:
      let boxes = notebookBoxes(rt.find("notebook"), width)
      let save = boxes["save"]
      let read = boxes["read"]
      check read.rect.y == save.rect.y
      check save.rect.height == 32
      check save.rect.x + save.rect.width <= save.clip.x + save.clip.width
      check boxes["body"].rect.width >= 250
      check boxes["body"].rect.height >= 220

  test "workbench search and aligned headers belong to the three real panes":
    let store = openNotesStore(base / "workbench.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    let boxes = notebookBoxes(rt.find("notebook"), 1200)
    check boxes["search"].rect.x < 212
    require boxes.hasKey("navigationHeader")
    require boxes.hasKey("listHeader")
    check boxes["navigationHeader"].rect.y == boxes["listHeader"].rect.y
    check boxes["listHeader"].rect.y == boxes["editorToolbar"].rect.y
    check boxes["navigationHeader"].rect.height == boxes["editorToolbar"].rect.height

  test "Neutral and Pine Paper navigation and list keep selection and metadata in both modes":
    let store = openNotesStore(base / "paper.sqlite3")
    defer: store.close()
    check notesApp(store).nativeTheme == shadcnLight
    let first = $store.notes()[0].id
    let second = $store.notes()[1].id
    for theme in [shadcnLight, shadcnDark, leafLight, leafDark]:
      let rt = newRuntime(notesApp(store, theme))
      defer: rt.closeRuntime()
      discard rt.materialize("notes", 0, 2)
      check normalizeProps(rt.find("nav-all-surface").node).control.variant == some(variantSelected)
      check normalizeProps(rt.find("card-" & first).node).control.variant == some(variantSelected)
      check normalizeProps(rt.find("card-" & second).node).control.variant == some(variantSecondary)
      for width in [520.0, 600.0, 1184.0]:
        let boxes = notebookBoxes(rt.find("notebook"), width)
        check boxes["search"].rect.height >= 36
        check boxes["space"].rect.width >= 48
        check boxes["listHeading"].rect.width >= 64
        check boxes["nav-all"].rect.width >= 88
        check boxes["new"].rect.height == boxes["nav-all"].rect.height
        check boxes["new"].rect.height >= 36
        check boxes["local"].rect.y + boxes["local"].rect.height <= 560
        check boxes["new"].rect.width == boxes["nav-all"].rect.width
        check boxes["editorPath"].rect.width >= 24
        check boxes["editor"].rect.x + boxes["editor"].rect.width <= width + 0.01
        check boxes["resultCount"].rect.width >= 48
        if width == 1184:
          check boxes["edit"].rect.width == 96
          check boxes["resultCount"].rect.width >= 60
      let row = notebookBoxes(rt.find("row-" & first), 240)
      let card = row["card-" & first].rect
      check card.x >= 8
      check card.x + card.width <= 232
      check row["note-" & first].rect.y >= card.y + PineControlRadius
      check row["date-" & first].rect.y + row["date-" & first].rect.height <= card.y + card.height - PineControlRadius
      check normalizeProps(rt.find("nav-all").node).decoration.weight.isSome
      let details = notebookBoxes(rt.find("details-" & first), 110)
      let meta = details["meta-" & first].rect
      let date = details["date-" & first].rect
      check date.width >= 36
      check date.y == meta.y
      check date.x >= meta.x + meta.width + 4
      check details["excerpt-" & first].rect.x == meta.x
      let mark = normalizeHostProps(rt.find("leafMark").node, hostCompatible)
      check mark.normalized.control.buttonIcon == ButtonIcon.leaf
      discard rt.materialize("reading", 0, 3)
      let blocks = rt.find("reading").children
      require blocks.len >= 3
      let title = notebookBoxes(blocks[0], 250)["reading-text-0"].rect
      let metadata = notebookBoxes(blocks[1], 250)["reading-metadata"].rect
      let paragraph = notebookBoxes(blocks[2], 250)["reading-text-2"].rect
      check title.x == metadata.x
      check paragraph.x == metadata.x
      discard rt.dispatch("note-" & second, Event(kind: click))
      discard rt.materialize("notes", 0, 2)
      check normalizeProps(rt.find("card-" & second).node).control.variant == some(variantSelected)
      rt.enterEdit()
      discard rt.dispatch("title", Event(kind: change, value: "  "))
      discard rt.dispatch("save", Event(kind: click))
      check normalizeProps(rt.find("title").node).control.variant == some(variantDanger)
      check normalizeProps(rt.find("body").node).control.multiline == some(true)
      discard rt.dispatch("title", Event(kind: change, value: "修正标题"))
      check normalizeProps(rt.find("title").node).control.variant == some(variantPrimary)

  test "Notes follows the final application theme in both override directions":
    let store = openNotesStore(base / "theme-overrides.sqlite3")
    defer: store.close()
    let first = $store.notes()[0].id
    let paper = notesApp(store)
    let classic = notesApp(store, systemTheme)
    for app in [paper, classic, notesApp(store, workbenchDark),
        paper.withNativeTheme(workbenchDark), paper.withTheme(graphiteTheme()),
        classic.withNativeTheme(leafLight), classic.withTheme(pinePaperTheme(ThemeMode.dark)),
        paper.withNativeTheme(systemTheme)]:
      let theme = app.nativeTheme
      checkpoint $theme
      let rt = newRuntime(app)
      defer: rt.closeRuntime()
      let sink = newRecordingBackend(win32Capabilities(theme))
      let session = attachBackend(rt, sink.backend,
        HostContext(sessionId: 1, mountGeneration: 1, contentWidth: 520,
          contentHeight: 560, scale: 1), compatible)
      defer: session.dispose()
      let branded = theme in {shadcnLight, shadcnDark, leafLight, leafDark}
      let selected = if branded or theme.isWorkbench: variantSelected else: variantPrimary
      check rt.find("navigationHeader").children.len == (if branded: 2 else: 1)
      check rt.find("space").node.text == "笔记库"
      check normalizeProps(rt.find("nav-all-surface").node).control.variant == some(selected)
      discard rt.materialize("notes", 0, 1)
      check normalizeProps(rt.find("card-" & first).node).control.variant == some(selected)
      check normalizeProps(rt.find("note-" & first).node).decoration.weight.isSome == branded
      rt.enterEdit()
      check rt.find("navigationHeader").children.len == (if branded: 2 else: 1)
      check normalizeProps(rt.find("body").node).control.multiline == some(true)

  test "real workbench navigation preserves icon, name and selection through host normalization":
    let store = openNotesStore(base / "native-appearance.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    let nav = rt.find("nav-all").node
    check nav.text == "全部笔记"
    check nav.attributes.getOrDefault("button_icon") == "notebook"
    let selected = normalizeHostProps(rt.find("nav-all-surface").node, hostCompatible)
    check selected.normalized.control.variant == some(variantSelected)
    let favorite = rt.find("favorite").node
    let archive = rt.find("archive").node
    check favorite.attributes.getOrDefault("variant") == "ghost"
    check archive.attributes.getOrDefault("variant") == "ghost"
    check archive.attributes.getOrDefault("button_icon") == "archive"
    check rt.find("edit").node.attributes.getOrDefault("variant") == "primary"
    rt.enterEdit()
    check rt.find("save").node.attributes.getOrDefault("variant") == "primary"

  test "list titles do not wrap and full summaries are available for native ellipsis":
    let store = openNotesStore(base / "summary.sqlite3")
    defer: store.close()
    let note = store.notes("街区散步地图")[0]
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    discard rt.materialize("notes", 0, 7)
    let excerpt = rt.find("excerpt-" & $note.id).node
    check excerpt.text == note.body.splitLines()[0]
    check excerpt.attributes.getOrDefault("single_line") == "true"
    check rt.find("listHeading").node.attributes.getOrDefault("single_line") == "true"
    let boxes = notebookBoxes(rt.find("notebook"), 600)
    check boxes["listHeading"].rect.width >= 64
    check rt.find("editorPath").node.text == "笔记"

  test "edits stay draft across note changes and only save persists across reopen":
    let path = base / "drafts.sqlite3"
    let store = openNotesStore(path)
    let rt = newRuntime(notesApp(store))
    let first = store.notes()[0].id
    let second = store.notes()[1].id
    discard rt.materialize("notes", 0, 4)
    rt.enterEdit()
    discard rt.dispatch("title", Event(kind: change, value: "新的中文标题 😀"))
    discard rt.dispatch("body", Event(kind: change, value: "多行\n正文"))
    check store.loadNote(first).title == "给读书摘记做一次减法"
    discard rt.dispatch("note-" & $second, Event(kind: click))
    discard rt.dispatch("note-" & $first, Event(kind: click))
    check rt.readingTitle() == "新的中文标题 😀"
    rt.enterEdit()
    check rt.find("title").node.text == "新的中文标题 😀"
    check rt.find("body").node.text == "多行\n正文"
    check rt.find("saveStatus").node.text.contains("未保存")
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("saveStatus").node.text == "所有更改已保存"
    rt.closeRuntime()
    store.close()
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(first).title == "新的中文标题 😀"
    check reopened.loadNote(first).body == "多行\n正文"

  test "saving a draft outside the current search updates selection only on success":
    let path = base / "search-commit.sqlite3"
    let store = openNotesStore(path)
    let rt = newRuntime(notesApp(store))
    let id = store.notes()[0].id
    discard rt.dispatch("search", Event(kind: change, value: "给读书摘记"))
    check rt.find("resultCount").node.text == "1 份笔记"
    rt.enterEdit()
    discard rt.dispatch("title", Event(kind: change, value: " "))
    check rt.find("title").node.text == " "
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("title").node.text == " "
    check rt.find("saveStatus").node.text.contains("标题不能为空")
    discard rt.dispatch("title", Event(kind: change, value: "不匹配的新标题"))
    check rt.find("title").node.text == "不匹配的新标题"
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("resultCount").node.text == "0 份笔记"
    expect UiError: discard rt.find("reading")
    rt.closeRuntime()
    store.close()
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(id).title == "不匹配的新标题"

  test "search empty state recovers and new note is selectable":
    let store = openNotesStore(base / "search.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    discard rt.dispatch("search", Event(kind: change, value: "找不到的笔记"))
    check rt.find("emptyNotes") != nil
    expect UiError: discard rt.find("reading")
    discard rt.dispatch("search", Event(kind: change, value: ""))
    check rt.find("reading") != nil
    discard rt.dispatch("new", Event(kind: click))
    check store.notes().len == 8
    check rt.find("title").node.text == "未命名笔记"

  test "favorite archive and restore use real persisted records":
    let store = openNotesStore(base / "organize.sqlite3")
    defer: store.close()
    let id = store.notes()[0].id
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    discard rt.dispatch("favorite", Event(kind: click))
    check not store.loadNote(id).favorite
    discard rt.dispatch("archive", Event(kind: click))
    check store.loadNote(id).archived
    discard rt.dispatch("nav-archive", Event(kind: click))
    check rt.readingTitle() == "给读书摘记做一次减法"
    discard rt.dispatch("archive", Event(kind: click))
    check not store.loadNote(id).archived
    check rt.find("emptyNotes") != nil

  test "organizing a note never silently saves an edited title or body":
    let store = openNotesStore(base / "metadata.sqlite3")
    defer: store.close()
    let original = store.notes()[0]
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    rt.enterEdit()
    discard rt.dispatch("title", Event(kind: change, value: "未保存的新标题"))
    discard rt.dispatch("body", Event(kind: change, value: "未保存的正文"))
    discard rt.dispatch("read", Event(kind: click))
    discard rt.dispatch("favorite", Event(kind: click))
    check store.loadNote(original.id).title == original.title
    check store.loadNote(original.id).body == original.body
    check rt.readingTitle() == "未保存的新标题"
    rt.enterEdit()
    check rt.find("title").node.text == "未保存的新标题"
    check rt.find("body").node.text == "未保存的正文"
    check rt.find("saveStatus").node.text.contains("未保存")

  test "blank title and failed writes preserve current draft and expose errors":
    let store = openNotesStore(base / "failure.sqlite3")
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    rt.enterEdit()
    discard rt.dispatch("title", Event(kind: change, value: "  "))
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("saveStatus").node.text.contains("标题不能为空")
    check rt.find("title").node.text == "  "
    discard rt.dispatch("title", Event(kind: change, value: "不要丢失"))
    store.close()
    discard rt.dispatch("save", Event(kind: click))
    check rt.find("saveStatus").node.text.contains("保存失败")
    check rt.find("title").node.text == "不要丢失"

  test "favourite views follow persisted flags and keep the search filter":
    # Mirrors the failing live step: seeds already carry two favourites, a new
    # note favourited in-session must appear in the favourites view, and the
    # search query survives a view change (it is not cleared by nav).
    let store = openNotesStore(base / "favorites-view.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    check store.notes(view = notesFavorites).len == 2
    discard rt.dispatch("nav-favorites", Event(kind: click))
    check rt.find("listHeading").node.text == "已收藏"
    check rt.find("resultCount").node.text == "2 份笔记"
    discard rt.dispatch("nav-all", Event(kind: click))
    discard rt.dispatch("new", Event(kind: click))
    discard rt.dispatch("read", Event(kind: click))
    discard rt.dispatch("favorite", Event(kind: click))
    check store.notes(view = notesFavorites).len == 3
    discard rt.dispatch("nav-favorites", Event(kind: click))
    check rt.find("resultCount").node.text == "3 份笔记"
    check rt.find("reading") != nil
    discard rt.dispatch("search", Event(kind: change, value: "摘记"))
    check rt.find("resultCount").node.text == "1 份笔记"
    discard rt.dispatch("nav-all", Event(kind: click))
    check rt.find("resultCount").node.text == "1 份笔记"

  test "unfavouriting the selected note keeps the editor in the visible view":
    let store = openNotesStore(base / "remove-favorite.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    discard rt.dispatch("nav-favorites", Event(kind: click))
    let removed = rt.readingTitle()
    discard rt.dispatch("favorite", Event(kind: click))
    check rt.find("resultCount").node.text == "1 份笔记"
    check rt.readingTitle() != removed
    check rt.readingTitle() == store.notes(view=notesFavorites)[0].title

  test "nav and tag bindings target their own view":
    # RED matrix for the loop-captured callbacks: every nav button and every tag
    # button must act on its own value, also after a re-render.
    let store = openNotesStore(base / "nav-matrix.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    let view = proc(key: string): tuple[heading: string, count: string] =
      discard rt.dispatch(key, Event(kind: click))
      result.heading = rt.find("listHeading").node.text
      result.count = rt.find("resultCount").node.text
    var seen = view("nav-all")
    check seen.heading == "全部笔记"
    check seen.count == "7 份笔记"
    seen = view("nav-favorites")
    check seen.heading == "已收藏"
    check seen.count == "2 份笔记"
    seen = view("nav-archive")
    check seen.heading == "归档"
    check seen.count == "0 份笔记"
    check rt.find("emptyNotes") != nil
    # second pass after re-renders must still resolve per key
    seen = view("nav-favorites")
    check seen.count == "2 份笔记"
    seen = view("nav-all")
    check seen.count == "7 份笔记"
    seen = view("nav-favorites")
    check seen.count == "2 份笔记"
    # The independently selected tags are reflected in the list.
    seen = view("tag-灵感")
    check seen.heading == "灵感"
    check seen.count == "1 份笔记"
    seen = view("tag-日常")
    check seen.heading == "日常"
    check seen.count == "2 份笔记"
    seen = view("tag-项目")
    check seen.heading == "项目"
    check seen.count == "2 份笔记"
    seen = view("nav-all")
    check seen.heading == "全部笔记"
    check seen.count == "7 份笔记"

  test "selection and query stay consistent across nav and tags":
    let store = openNotesStore(base / "nav-query.sqlite3")
    defer: store.close()
    let rt = newRuntime(notesApp(store))
    defer: rt.closeRuntime()
    discard rt.dispatch("search", Event(kind: change, value: "摘记"))
    check rt.find("resultCount").node.text == "1 份笔记"
    discard rt.dispatch("nav-favorites", Event(kind: click))
    check rt.find("resultCount").node.text == "1 份笔记"
    check rt.find("reading") != nil
    discard rt.dispatch("tag-项目", Event(kind: click))
    check rt.find("listHeading").node.text == "项目"
    check rt.find("resultCount").node.text == "1 份笔记"
    discard rt.dispatch("search", Event(kind: change, value: ""))
    check rt.find("resultCount").node.text == "2 份笔记"

  test "desktop cancel discards unsaved draft without writing SQLite and stays aligned in narrow window":
    let path = base / "desktop-cancel.sqlite3"
    let store = openNotesStore(path)
    let original = store.notes()[0]
    let rt = newRuntime(notesApp(store))
    rt.enterEdit()
    for width in [1184.0, 600.0, 520.0]:
      let boxes = notebookBoxes(rt.find("notebook"), width)
      let cancelBox = boxes["cancel"]
      let readBox = boxes["read"]
      let saveBox = boxes["save"]
      check cancelBox.rect.y == saveBox.rect.y
      check readBox.rect.y == saveBox.rect.y
      check cancelBox.rect.height == 32
      check cancelBox.rect.width >= 72
      check cancelBox.rect.x + cancelBox.rect.width <= cancelBox.clip.x + cancelBox.clip.width
    discard rt.dispatch("title", Event(kind: change, value: "桌面取消前标题"))
    discard rt.dispatch("body", Event(kind: change, value: "桌面取消前正文\n第二行"))
    check store.loadNote(original.id).title == original.title
    discard rt.dispatch("cancel", Event(kind: click))
    check rt.find("reading") != nil
    check rt.readingTitle() == original.title
    check rt.find("saveStatus").node.text == "所有更改已保存"
    check store.loadNote(original.id).title == original.title
    check store.loadNote(original.id).body == original.body
    # Re-enter edit and verify original text is restored
    rt.enterEdit()
    check rt.find("title").node.text == original.title
    check rt.find("body").node.text == original.body
    rt.closeRuntime()
    store.close()

    # Reopen after cancel confirms formal SQLite record is unchanged
    let reopenedAfterCancel = openNotesStore(path)
    check reopenedAfterCancel.loadNote(original.id).title == original.title
    check reopenedAfterCancel.loadNote(original.id).body == original.body

    # Explicit save on seeded record and reopen verifies persistence
    let rt2 = newRuntime(notesApp(reopenedAfterCancel))
    rt2.enterEdit()
    discard rt2.dispatch("title", Event(kind: change, value: "桌面保存中文标题"))
    discard rt2.dispatch("body", Event(kind: change, value: "保存第一行\n保存第二行"))
    discard rt2.dispatch("save", Event(kind: click))
    check rt2.find("saveStatus").node.text == "所有更改已保存"
    rt2.closeRuntime()
    reopenedAfterCancel.close()

    let reopenedAfterSave = openNotesStore(path)
    defer: reopenedAfterSave.close()
    check reopenedAfterSave.loadNote(original.id).title == "桌面保存中文标题"
    check reopenedAfterSave.loadNote(original.id).body == "保存第一行\n保存第二行"
