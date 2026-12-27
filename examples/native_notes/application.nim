## Shared Leaf Notes application: desktop three-pane split layout and mobile
## list -> detail -> edit navigation over one Notebook business model and SQLite store.
## Store is borrowed until run() returns unless ownStorage=true (Android).
import std/[options, strutils, unicode]
import leaf/[core, widgets, components, native_theme, reading]
from leaf/ui/icons import icon
import ./store

type NotesConfig = object
  storage: NotesStore
  mobileTheme: NativeTheme
  mobile: bool
  persistDrafts: bool
  ownStorage: bool

type Notebook = object
  drafts, saved: seq[Note]
  selected: int
  editing: bool
  editorVersion: uint64
  query, tag, status: string
  view: NotesView

type MobileNotebookModel = ref object
  state: State[Notebook]
  router: ComponentRouter
  renderModel: Notebook

proc snapshot(model: Notebook): Notebook =
  result = model
  result.drafts = @[]
  result.saved = @[]
  for note in model.drafts: result.drafts.add(note)
  for note in model.saved: result.saved.add(note)

proc indexOf(model: Notebook, id: int): int =
  for index, note in model.drafts:
    if note.id == id: return index
  -1

proc savedIndexOf(model: Notebook, id: int): int =
  for index, note in model.saved:
    if note.id == id: return index
  -1

proc dirty(model: Notebook, note: Note): bool =
  for saved in model.saved:
    if saved.id == note.id: return note != saved
  true

proc firstDirtyNote(model: Notebook): Option[Note] =
  for note in model.drafts:
    if model.dirty(note): return some(note)
  none(Note)

proc bumpEditorVersion(model: var Notebook) =
  if model.editorVersion < high(uint64): inc model.editorVersion
  else: model.editorVersion = 1

proc visible(model: Notebook): seq[Note] =
  let needle = unicode.toLower(strutils.strip(model.query))
  for note in model.drafts:
    let inView = case model.view
      of notesAll: not note.archived
      of notesFavorites: note.favorite and not note.archived
      of notesArchive: note.archived
    if inView and (model.tag.len == 0 or note.tag == model.tag) and
        (needle.len == 0 or unicode.toLower(note.title & "\n" & note.body).contains(needle)):
      result.add(note)

proc reconcileSelection(model: var Notebook) =
  let shown = model.visible()
  for note in shown:
    if note.id == model.selected: return
  model.selected = if shown.len > 0: shown[0].id else: 0
  model.editing = false
  model.bumpEditorVersion()

proc viewLabel(view: NotesView): string =
  case view
  of notesAll: "全部笔记"
  of notesFavorites: "已收藏"
  of notesArchive: "归档"

proc mobileViewLabel(view: NotesView): string =
  case view
  of notesAll: "全部"
  of notesFavorites: "收藏"
  of notesArchive: "归档"

proc excerpt(value: string): string =
  for line in value.splitLines():
    let paragraph = strutils.strip(line)
    if paragraph.len > 0: return paragraph
  "还没有正文"

proc syncPersistedDraft(storage: NotesStore, note: Note, isDirty: bool, persistDrafts: bool): string =
  ## Persist or clear an uncommitted draft in the separate `note_drafts` table only.
  ## Formal `notes` rows are never touched here; errors are returned visibly to the UI.
  if not persistDrafts or storage == nil: return ""
  try:
    if isDirty: storage.saveDraft(note)
    else: storage.clearDraft(note.id)
    ""
  except CatchableError as error:
    "草稿未持久化：" & error.msg

proc loadInitialNotebook(storage: NotesStore, persistDrafts: bool): Notebook =
  let openNotes = storage.notes()
  let records = openNotes & storage.notes(view=notesArchive)
  result = Notebook(
    drafts: records,
    saved: records,
    selected: (if openNotes.len > 0: openNotes[0].id else: 0),
    editorVersion: 1'u64)
  if persistDrafts:
    try:
      for recovered in storage.loadDrafts():
        let idx = result.indexOf(recovered.noteId)
        if idx >= 0:
          result.drafts[idx].title = recovered.title
          result.drafts[idx].body = recovered.body
    except CatchableError as error:
      result.status = "草稿恢复失败：" & error.msg

proc cancelEdit(model: Notebook, storage: NotesStore, persistDrafts = false, targetId = 0): Notebook =
  ## Revert uncommitted draft changes back to the last saved SQLite record without writing formal data.
  ## If persisted draft cleanup fails, keep the draft and surface the error visibly instead of faking success.
  result = model.snapshot()
  let id = if targetId > 0: targetId else: model.selected
  if persistDrafts and storage != nil and id > 0:
    try:
      storage.clearDraft(id)
    except CatchableError as error:
      result.status = "取消草稿失败：" & error.msg
      return
  let draftIdx = result.indexOf(id)
  let savedIdx = result.savedIndexOf(id)
  if draftIdx >= 0 and savedIdx >= 0:
    result.drafts[draftIdx] = result.saved[savedIdx]
  result.editing = false
  result.status = ""
  result.bumpEditorVersion()

proc persist(model: Notebook, storage: NotesStore, favorite = false, archive = false,
             persistDrafts = false): Notebook =
  discard persistDrafts
  result = model.snapshot()
  let index = model.indexOf(model.selected)
  if index < 0: return
  var note = model.drafts[index]
  try:
    let flagOnly = favorite or archive
    var stored = if flagOnly: storage.loadNote(note.id) else: note
    if favorite:
      stored.favorite = not note.favorite
      note.favorite = stored.favorite
    if archive:
      stored.archived = not note.archived
      note.archived = stored.archived
    # Full save updates formal `notes` and clears `note_drafts` atomically in one transaction.
    # Flag-only saves leave any pending `note_drafts` untouched.
    storage.save(stored, clearDraft = not flagOnly)
    stored = storage.loadNote(note.id)
    if not flagOnly:
      note = stored
    else:
      note.updated = stored.updated
    result.drafts[index] = note
    for i in 0 ..< result.saved.len:
      if result.saved[i].id == note.id: result.saved[i] = stored
    result.status = ""
    if not flagOnly:
      result.editing = false
      result.bumpEditorVersion()
    result.reconcileSelection()
  except CatchableError as error:
    result.status = "保存失败：" & error.msg

proc navAction(target: NotesView, state: State[Notebook]): Callback =
  ## Bind the target by parameter. Capturing the loop-local value made every
  ## navigation button act on the final enum value (archive).
  result = proc(e: Event) =
    discard state.update(proc(value: Notebook): Notebook =
      result = value
      result.view = target
      result.tag = ""
      result.status = ""
      result.reconcileSelection())

proc tagAction(filter: string, state: State[Notebook]): Callback =
  ## Same reason as navAction: capture the filter by parameter.
  result = proc(e: Event) =
    discard state.update(proc(value: Notebook): Notebook =
      result = value
      result.view = notesAll
      result.tag = filter
      result.status = ""
      result.reconcileSelection())

let
  navigationControl = style({"width":"full", "height":"32"})
  paneTitle = style({"width":"full", "min_width":"64", "height":"32", "font_size":"16", "weight":"semibold"})
  editorCommand = style({"width":"76", "max_width":"96", "flex_grow":"1", "height":"32"})
  # At 1184 DIP the spare width restores the 212/288 reference proportions.
  # Smaller windows first give up spare width, not the native command sizes.
  editorPane = style({"width":"278", "flex_grow":"0.607", "height":"full"})
  panelContent = style({"width":"full", "height":"full", "padding":"12", "gap":"4"})

proc usesRoundedLayout(theme: NativeTheme): bool = theme.isShadcn or theme.isPinePaper

proc desktopToolbar(theme: NativeTheme, items: seq[Node], key: string, inset = "6"): Node =
  row(items, key=key, styles=style({"width":"full",
    "height":(if theme.usesRoundedLayout: "56" else: "48"),
    "px":inset, "py":(if theme.usesRoundedLayout: "12" else: "8"), "gap":"4", "align":"center"}))

proc mobileToolbar(items: seq[Node], key: string): Node =
  row(items, key=key, styles=style({"width":"full", "height":"52",
    "padding":"8", "gap":"6", "align":"center"}))

proc divider(key: string): Node =
  separator(key=key, styles=style({"width":"full", "height":"1"}))

proc navigationStyle(theme: NativeTheme, selected = false): Styles =
  if not theme.usesRoundedLayout: return navigationControl
  style({"width":"full", "height":"36", "font_size":"14",
    "weight":(if selected: "semibold" else: "normal")})

proc navigationItem(label, key: string, selected: bool, action: Callback,
                    theme: NativeTheme, icon: ButtonIcon): Node =
  let variant = if not selected: "default"
    elif theme.isWorkbench or theme.usesRoundedLayout: "selected"
    else: "primary"
  column(@[button(label, key=key, variant="ghost", styles=theme.navigationStyle(selected),
    onClick=action, icon=icon, leading=true)], key=key & "-surface", variant=variant,
    styles=style({"width":"full"}))

proc noteCard(note: Note, selected: bool, isDirty: bool, theme: NativeTheme,
              desktop: bool, onSelect: Callback): Node =
  let paper = desktop and theme.usesRoundedLayout
  let id = note.id
  let previewDate = if note.updated.len >= 10: note.updated[5 .. 9].replace("-", "/")
    else: note.updated
  let titleStyle = if theme.usesRoundedLayout:
      style({"width":"full", "height":"32", "font_size":(if paper: "15" else: "14"),
        "weight":(if selected: "semibold" else: "medium")})
    else: navigationControl
  let card = column(@[
    button(note.title, key="note-" & $id, variant="ghost", styles=titleStyle, leading=true,
      onClick=onSelect),
    column(@[
      text(note.body.excerpt, key="excerpt-" & $id, variant="secondary", singleLine=true,
        styles=(if paper: style({"width":"full", "height":"18", "font_size":"13"})
                else: style({"width":"full", "height":"18"}))),
      row(@[
        text(note.tag & (if isDirty: " · 未保存"
          elif note.favorite: " · 已收藏" else: ""), key="meta-" & $id,
          variant="secondary", singleLine=true,
          styles=style({"width":"full", "height":"18"})),
        text(previewDate, key="date-" & $id, variant="secondary", singleLine=true,
          styles=style({"width":"40", "height":"18"}))],
        styles=style({"width":"full", "height":"18", "gap":"4"}))],
      key="details-" & $id,
      styles=(if paper: style({"width":"full", "px":"8", "gap":"4"})
              else: style({"width":"full", "px":"8", "py":"4", "gap":"4"})))],
    key="card-" & $id, variant=(if not selected: "secondary"
    elif theme.isWorkbench or theme.usesRoundedLayout: "selected" else: "primary"),
    # Keep the native title and metadata inside both rounded corners.
    styles=(if paper: style({"width":"full", "height":"88", "py":"8"})
            else: style({"width":"full", "height":"80"})))
  column(@[card], key="row-" & $id, variant="secondary",
    styles=(if paper: style({"width":"full", "height":"92", "px":"8", "py":"2"})
            else: style({"width":"full", "height":"86", "padding":"3"})))

proc buildEditFields(note: Note, metadata: string, editorVersion: uint64,
                     state: State[Notebook], storage: NotesStore,
                     persistDrafts: bool, desktop = false): Node =
  let noteId = note.id
  let invalidTitle = desktop and strutils.strip(note.title).len == 0
  column(@[
    input(note.title, key="title", placeholder="给这份笔记起个名字",
      resetToken=editorVersion, variant=(if invalidTitle: "danger" else: "primary"),
      styles=(if desktop: style({"width":"full", "height":"44", "font_size":"22", "weight":"semibold"})
              else: style({"width":"full", "height":"44"})),
      onChange=proc(e: Event) =
        discard state.update(proc(value: Notebook): Notebook =
          result = value
          let i = result.indexOf(noteId)
          if i >= 0:
            result.drafts[i].title = e.value
            result.status = syncPersistedDraft(storage, result.drafts[i], result.dirty(result.drafts[i]), persistDrafts)
          else:
            result.status = "")),
    row(@[text(metadata, key="noteTag", variant="secondary", singleLine=true,
      styles=style({"width":"full", "height":"18"}))],
      styles=style({"width":"full", "height":"24", "px":"10", "align":"center"})),
    input(note.body, key="body", multiline=true, resetToken=editorVersion, variant="ghost",
      styles=style({"width":"full", "height":"full", "flex_grow":"1"}),
      onChange=proc(e: Event) =
        discard state.update(proc(value: Notebook): Notebook =
          result = value
          let i = result.indexOf(noteId)
          if i >= 0:
            result.drafts[i].body = e.value.replace("\r\n", "\n")
            result.status = syncPersistedDraft(storage, result.drafts[i], result.dirty(result.drafts[i]), persistDrafts)
          else:
            result.status = ""))], key="editing", styles=panelContent)

let NotebookView = defineComponent[NotesConfig, State[Notebook]]("LeafNotes",
  proc(ctx: MountContext, cfg: NotesConfig): State[Notebook] =
    if cfg.ownStorage:
      let owned = cfg.storage
      ctx.onDispose(proc(e: LifecycleContext) = owned.close())
    ctx.state(loadInitialNotebook(cfg.storage, cfg.persistDrafts), snapshot=snapshot),
  proc(ctx: ComponentContext, cfg: NotesConfig, state: State[Notebook]): UiDescription =
    let storage = cfg.storage
    let theme = ctx.applicationTheme
    let model = ctx.value(state)
    let shown = model.visible()
    let currentIndex = model.indexOf(model.selected)
    var navigation = @[
      input(model.query, key="search", placeholder="搜索笔记",
        styles=style({"width":"full", "height":"36"}),
        onChange=proc(e: Event) =
          discard state.update(proc(value: Notebook): Notebook =
            result = value; result.query = e.value; result.status = ""
            result.reconcileSelection()))]
    var views: seq[Node]
    for view in NotesView:
      let key = case view
        of notesAll: "nav-all"
        of notesFavorites: "nav-favorites"
        of notesArchive: "nav-archive"
      let icon = case view
        of notesAll: ButtonIcon.notebook
        of notesFavorites: ButtonIcon.star
        of notesArchive: ButtonIcon.archive
      views.add(navigationItem(view.viewLabel, key,
        model.view == view and model.tag.len == 0, navAction(view, state), theme, icon))
    views.add(button("新建笔记", key="new", variant="ghost", styles=theme.navigationStyle(),
      icon=ButtonIcon.plus, leading=true,
      onClick=proc(e: Event) =
        var next = state.read().snapshot()
        try:
          let id = storage.createNote()
          let note = storage.loadNote(id)
          next.drafts.insert(note, 0)
          next.saved.insert(note, 0)
          next.selected = id
          next.editing = true
          next.bumpEditorVersion()
          next.query = ""; next.tag = ""; next.view = notesAll; next.status = ""
        except CatchableError as error:
          next.status = "新建失败：" & error.msg
        discard state.set(next)))
    navigation.add(column(views, key="views", styles=style({"width":"full", "gap":"2"})))
    navigation.add(text("标签", key="tagsLabel", variant="secondary",
      styles=style({"width":"full", "height":"26"})))
    var tags: seq[Node]
    for label in ["项目", "日常", "阅读", "灵感"]:
      tags.add(navigationItem(label, "tag-" & label, model.tag == label,
        tagAction(label, state), theme, ButtonIcon.dot))
    navigation.add(column(tags, key="tags", styles=style({"width":"full", "gap":"2"})))
    navigation.add(column(@[], key="navSpace", styles=style({"height":"full"})))
    navigation.add(text("仅存于本机", key="local", variant="secondary",
      styles=style({"width":"full", "height":"22"})))

    var keys: seq[string]
    for note in shown: keys.add($note.id)
    let list = virtualList("notes", keys,
      proc(index: int): Node =
        let note = shown[index]
        let id = note.id
        noteCard(note, id == model.selected, model.dirty(note), theme, true,
          proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value
              if value.selected != id:
                result.selected = id
                result.editing = false
                result.status = ""
                result.bumpEditorVersion())),
      rowHeight=(if theme.usesRoundedLayout: 92 else: 86), overscan=1,
      styles=style({"width":"full", "height":"full", "flex_grow":"1"}))
    let listHeader = theme.desktopToolbar(@[
      text((if model.tag.len > 0: model.tag else: model.view.viewLabel),
        key="listHeading", variant="primary", styles=paneTitle, singleLine=true),
      text($shown.len & " 份笔记", key="resultCount", variant="secondary",
        styles=style({"width":"48", "flex_grow":"0.25", "max_width":"72", "height":"18"}),
        singleLine=true)], "listHeader")
    var listChildren = @[listHeader, divider("listDivider")]
    if shown.len == 0:
      listChildren.add(text("没有找到笔记\n试试其他关键词，或新建一份。", key="emptyNotes",
        variant="secondary", styles=style({"width":"full", "height":"64", "padding":"12"})))
    else: listChildren.add(list)

    var editor: Node
    if currentIndex < 0:
      editor = column(@[
        theme.desktopToolbar(@[text("笔记正文", variant="secondary", styles=navigationControl)], "editorToolbar"),
        divider("editorDivider"),
        column(@[text("未选择笔记", key="emptyEditor", variant="primary", styles=navigationControl),
        text("从列表选择笔记，或新建一份。", key="emptyHint", variant="secondary",
          styles=style({"width":"full", "height":"44"})),
        text(model.status, key="saveStatus", variant="danger",
          styles=style({"width":"full", "height":"28"}))], styles=panelContent)], key="editor",
        variant="primary", styles=editorPane)
    else:
      let note = model.drafts[currentIndex]
      let isDirty = model.dirty(note)
      let status = if model.status.len > 0: model.status
        elif isDirty: "更改尚未保存 · 关闭前请保存"
        else: "所有更改已保存"
      let metadata = note.tag & "  ·  更新于 " & note.updated
      var commands = @[text("笔记", key="editorPath", variant="secondary",
        styles=style({"width":"full", "min_width":"24", "height":"18"}), singleLine=true)]
      var content: Node
      if model.editing:
        commands.add(button("取消", key="cancel", variant="ghost", styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.set(state.read().cancelEdit(storage, cfg.persistDrafts))))
        commands.add(button("阅读", key="read", styles=editorCommand, variant="secondary",
          onClick=proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value; result.editing = false; result.status = "")))
        commands.add(button("保存", key="save", icon=ButtonIcon.save, styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.set(state.read().persist(storage, persistDrafts=cfg.persistDrafts))))
        content = buildEditFields(note, metadata, model.editorVersion, state, storage,
          cfg.persistDrafts, desktop=true)
      else:
        commands.add(button((if note.favorite: "取消收藏" else: "收藏"), key="favorite",
          variant="ghost", icon=ButtonIcon.star, styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.set(state.read().persist(storage, favorite=true, persistDrafts=cfg.persistDrafts))))
        commands.add(button((if note.archived: "移回笔记" else: "归档"), key="archive",
          variant="ghost", icon=(if note.archived: ButtonIcon.restore else: ButtonIcon.archive),
          styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.set(state.read().persist(storage, archive=true, persistDrafts=cfg.persistDrafts))))
        commands.add(button("编辑", key="edit", icon=ButtonIcon.edit, styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value; result.editing = true; result.status = "")))
        let title = if strutils.strip(note.title).len == 0: "未命名笔记" else: note.title
        content = column(@[readingView(title, note.body, "reading", metadata)],
          # Key the parent by document so a new note never inherits scroll offset.
          key="read-document-" & $note.id,
          styles=style({"width":"full", "height":"full",
            "px":(if theme.usesRoundedLayout: "31" else: "17"),
            "py":(if theme.usesRoundedLayout: "26" else: "20"), "align":"center"}))
      editor = column(@[theme.desktopToolbar(commands, "editorToolbar"), divider("editorDivider"), content,
        divider("statusDivider"),
        row(@[text(status, key="saveStatus", variant=(if model.status.len > 0: "danger" else: "secondary"),
          singleLine=true, styles=style({"width":"full", "height":"18"}))],
          styles=style({"width":"full", "height":"32", "py":"6",
            "px":(if theme.usesRoundedLayout: "16" else: "6")}))],
        key="editor", variant="primary", styles=editorPane)
    var heading: seq[Node]
    if theme.usesRoundedLayout:
      heading.add(icon(ButtonIcon.leaf, "叶", key="leafMark"))
    heading.add(text("笔记库", key="space", variant="primary", styles=paneTitle, singleLine=true))
    host(row(@[
      column(@[
        theme.desktopToolbar(heading, "navigationHeader", if theme.usesRoundedLayout: "12" else: "6"),
        divider("navigationDivider"),
        column(navigation, styles=(if theme.usesRoundedLayout:
          style({"width":"full", "height":"full", "padding":"12", "gap":"12"})
          else: panelContent))],
        key="navigation",
        styles=style({"width":"112", "flex_grow":"0.151", "height":"full"})),
      column(listChildren, key="noteList", variant="secondary",
        styles=style({"width":"128", "flex_grow":"0.242", "height":"full"})),
      editor], key="notebook", styles=style({"width":"full", "height":"full", "gap":"1"}))))

proc buildMobileListPage(cfg: NotesConfig, holder: MobileNotebookModel): UiDescription =
  let storage = cfg.storage
  let state = holder.state
  let router = holder.router
  let model = holder.renderModel
  let shown = model.visible()
  let heading = if model.tag.len > 0: model.tag else: model.view.viewLabel
  var body: seq[Node] = @[
    mobileToolbar(@[
      text(heading, key="listHeading", variant="primary", singleLine=true,
        styles=style({"width":"full", "flex_grow":"1", "height":"28"})),
      text($shown.len & " 份笔记", key="resultCount", variant="secondary", singleLine=true,
        styles=style({"width":"72", "height":"20"})),
      button("新建", key="new", styles=style({"width":"76", "height":"36"}),
        onClick=proc(e: Event) =
          var next = state.read().snapshot()
          var created = false
          try:
            let id = storage.createNote()
            let note = storage.loadNote(id)
            next.drafts.insert(note, 0)
            next.saved.insert(note, 0)
            next.selected = id
            next.editing = true
            next.bumpEditorVersion()
            next.query = ""; next.tag = ""; next.view = notesAll; next.status = ""
            created = true
          except CatchableError as error:
            next.status = "新建失败：" & error.msg
          discard state.set(next)
          if created:
            discard router.push("detail")
            discard router.push("edit"))], "listHeader")]

  let pendingDraft = model.firstDirtyNote()
  if pendingDraft.isSome:
    let draftNote = pendingDraft.get
    let draftId = draftNote.id
    let draftTitle = if strutils.strip(draftNote.title).len == 0: "未命名笔记" else: draftNote.title
    body.add(column(@[
      text("未保存草稿：" & draftTitle, key="draftBannerText", variant="primary", singleLine=true,
        styles=style({"width":"full", "height":"22"})),
      row(@[
        button("恢复编辑", key="resume-draft", styles=style({"width":"96", "height":"36"}),
          onClick=proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value
              result.selected = draftId
              result.editing = true
              result.status = ""
              result.bumpEditorVersion())
            discard router.push("detail")
            discard router.push("edit")),
        button("放弃草稿", key="discard-draft", variant="ghost", styles=style({"width":"96", "height":"36"}),
          onClick=proc(e: Event) =
            discard state.set(state.read().cancelEdit(storage, cfg.persistDrafts, targetId=draftId)))],
        key="draftBannerActions", styles=style({"width":"full", "height":"36", "gap":"8"}))],
      key="draftBanner", variant="secondary",
      styles=style({"width":"full", "padding":"8", "gap":"4"})))

  body.add(column(@[
    input(model.query, key="search", placeholder="搜索笔记",
      styles=style({"width":"full", "height":"40"}),
      onChange=proc(e: Event) =
        discard state.update(proc(value: Notebook): Notebook =
          result = value; result.query = e.value; result.status = ""
          result.reconcileSelection()))],
    key="searchBox", styles=style({"width":"full", "padding":"8"})))

  var viewButtons: seq[Node]
  for view in NotesView:
    let key = case view
      of notesAll: "nav-all"
      of notesFavorites: "nav-favorites"
      of notesArchive: "nav-archive"
    viewButtons.add(button(view.mobileViewLabel, key=key,
      variant=(if model.view == view and model.tag.len == 0: "primary" else: "ghost"),
      styles=style({"width":"64", "flex_grow":"1", "height":"36"}),
      onClick=navAction(view, state)))
  body.add(row(viewButtons, key="views", styles=style({"width":"full", "height":"44", "padding":"4", "gap":"6"})))

  var tagButtons = @[
    button("全部标签", key="tag-all",
      variant=(if model.tag.len == 0: "primary" else: "ghost"),
      styles=style({"width":"64", "flex_grow":"1", "height":"32"}),
      onClick=tagAction("", state))]
  for label in ["项目", "日常", "阅读", "灵感"]:
    tagButtons.add(button(label, key="tag-" & label,
      variant=(if model.tag == label: "primary" else: "ghost"),
      styles=style({"width":"48", "flex_grow":"1", "height":"32"}),
      onClick=tagAction(label, state)))
  body.add(row(tagButtons, key="tags", styles=style({"width":"full", "height":"40", "padding":"4", "gap":"4"})))
  body.add(divider("listDivider"))

  if shown.len == 0:
    body.add(text("没有找到笔记\n试试其他关键词，或新建一份。", key="emptyNotes",
      variant="secondary", styles=style({"width":"full", "height":"64", "padding":"12"})))
  else:
    var keys: seq[string]
    for note in shown: keys.add($note.id)
    body.add(virtualList("notes", keys,
      proc(index: int): Node =
        let note = shown[index]
        let id = note.id
        noteCard(note, id == model.selected, model.dirty(note), cfg.mobileTheme, false,
          proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value
              if value.selected != id:
                result.selected = id
                result.bumpEditorVersion()
              result.editing = false
              result.status = "")
            discard router.push("detail")),
      rowHeight=86, overscan=1,
      styles=style({"width":"full", "height":"full", "flex_grow":"1"})))

  if model.status.len > 0:
    body.add(row(@[text(model.status, key="saveStatus", variant="danger", singleLine=true,
      styles=style({"width":"full", "height":"18"}))],
      styles=style({"width":"full", "height":"32", "padding":"6"})))

  host(column(body, key="mobileList", styles=style({"width":"full", "height":"full"})))

proc buildMobileDetailPage(cfg: NotesConfig, holder: MobileNotebookModel): UiDescription =
  let storage = cfg.storage
  let state = holder.state
  let router = holder.router
  let model = holder.renderModel
  let currentIndex = model.indexOf(model.selected)
  if currentIndex < 0:
    return host(column(@[
      mobileToolbar(@[
        button("返回", key="back", variant="ghost", styles=style({"width":"72", "height":"36"}),
          onClick=proc(e: Event) = discard router.pop()),
        text("笔记详情", key="editorPath", variant="secondary", singleLine=true,
          styles=style({"width":"full", "flex_grow":"1", "height":"24"}))], "editorToolbar"),
      divider("editorDivider"),
      column(@[
        text("未选择笔记", key="emptyEditor", variant="primary", styles=navigationControl),
        text("返回列表选择笔记，或新建一份。", key="emptyHint", variant="secondary",
          styles=style({"width":"full", "height":"44"}))], styles=panelContent)],
      key="mobileDetail", styles=style({"width":"full", "height":"full"})))

  let note = model.drafts[currentIndex]
  let isDirty = model.dirty(note)
  let status = if model.status.len > 0: model.status
    elif isDirty: "更改尚未保存 · 关闭前请保存"
    else: "所有更改已保存"
  let metadata = note.tag & "  ·  更新于 " & note.updated
  let title = if strutils.strip(note.title).len == 0: "未命名笔记" else: note.title
  let noteId = note.id

  host(column(@[
    mobileToolbar(@[
      button("返回", key="back", variant="ghost", styles=style({"width":"68", "height":"36"}),
        onClick=proc(e: Event) =
          discard state.update(proc(value: Notebook): Notebook =
            result = value; result.editing = false; result.status = "")
          discard router.pop()),
      button((if note.favorite: "取消收藏" else: "收藏"), key="favorite", variant="ghost",
        styles=style({"width":"72", "flex_grow":"1", "height":"36"}),
        onClick=proc(e: Event) =
          let next = state.read().persist(storage, favorite=true, persistDrafts=cfg.persistDrafts)
          discard state.set(next)
          if next.status.len == 0 and next.selected != noteId:
            discard router.pop()),
      button((if note.archived: "移回笔记" else: "归档"), key="archive", variant="ghost",
        styles=style({"width":"72", "flex_grow":"1", "height":"36"}),
        onClick=proc(e: Event) =
          let next = state.read().persist(storage, archive=true, persistDrafts=cfg.persistDrafts)
          discard state.set(next)
          if next.status.len == 0 and next.selected != noteId:
            discard router.pop()),
      button("编辑", key="edit", styles=style({"width":"72", "height":"36"}),
        onClick=proc(e: Event) =
          discard state.update(proc(value: Notebook): Notebook =
            result = value; result.editing = true; result.status = "")
          discard router.push("edit"))], "editorToolbar"),
    divider("editorDivider"),
    column(@[readingView(title, note.body, "reading", metadata)],
      key="read-document-" & $note.id,
      styles=style({"width":"full", "height":"full", "flex_grow":"1", "padding":"12"})),
    divider("statusDivider"),
    row(@[text(status, key="saveStatus", variant=(if model.status.len > 0: "danger" else: "secondary"),
      singleLine=true, styles=style({"width":"full", "height":"18"}))],
      styles=style({"width":"full", "height":"32", "padding":"6"}))],
    key="mobileDetail", variant="primary", styles=style({"width":"full", "height":"full"})))

proc buildMobileEditPage(cfg: NotesConfig, holder: MobileNotebookModel): UiDescription =
  let storage = cfg.storage
  let state = holder.state
  let router = holder.router
  let model = holder.renderModel
  let currentIndex = model.indexOf(model.selected)
  if currentIndex < 0:
    return host(column(@[
      mobileToolbar(@[
        button("返回", key="back", variant="ghost", styles=style({"width":"72", "height":"36"}),
          onClick=proc(e: Event) = discard router.pop())], "editorToolbar"),
      text("未选择笔记", key="emptyEditor", variant="primary", styles=panelContent)],
      key="mobileEdit", styles=style({"width":"full", "height":"full"})))

  let note = model.drafts[currentIndex]
  let isDirty = model.dirty(note)
  let status = if model.status.len > 0: model.status
    elif isDirty: "更改尚未保存 · 关闭前请保存"
    else: "所有更改已保存"
  let metadata = note.tag & "  ·  更新于 " & note.updated

  host(column(@[
    # Keep action bar at the top so the Android soft keyboard never obscures Cancel/Save/Back.
    mobileToolbar(@[
      button("返回", key="back", variant="ghost", styles=style({"width":"72", "height":"36"}),
        onClick=proc(e: Event) =
          discard state.update(proc(value: Notebook): Notebook =
            result = value; result.editing = false; result.status = "")
          discard router.pop()),
      button("取消", key="cancel", variant="ghost", styles=style({"width":"72", "flex_grow":"1", "height":"36"}),
        onClick=proc(e: Event) =
          let next = state.read().cancelEdit(storage, cfg.persistDrafts)
          discard state.set(next)
          if next.status.len == 0:
            discard router.pop()),
      button("保存", key="save", styles=style({"width":"72", "flex_grow":"1", "height":"36"}),
        onClick=proc(e: Event) =
          let next = state.read().persist(storage, persistDrafts=cfg.persistDrafts)
          discard state.set(next)
          if next.status.len == 0:
            discard router.pop())], "editorToolbar"),
    divider("editorDivider"),
    buildEditFields(note, metadata, model.editorVersion, state, storage, cfg.persistDrafts),
    divider("statusDivider"),
    row(@[text(status, key="saveStatus", variant=(if model.status.len > 0: "danger" else: "secondary"),
      singleLine=true, styles=style({"width":"full", "height":"18"}))],
      styles=style({"width":"full", "height":"32", "padding":"6"}))],
    key="mobileEdit", variant="primary", styles=style({"width":"full", "height":"full"})))

let MobileNotebookView = defineComponent[NotesConfig, MobileNotebookModel]("LeafNotesMobile",
  proc(ctx: MountContext, cfg: NotesConfig): MobileNotebookModel =
    if cfg.ownStorage:
      let owned = cfg.storage
      ctx.onDispose(proc(e: LifecycleContext) = owned.close())
    let holder = MobileNotebookModel(
      state: ctx.state(loadInitialNotebook(cfg.storage, cfg.persistDrafts), snapshot=snapshot))
    holder.router = newComponentRouter(ctx, @[
      Route(name: "list", path: "/", page: "list", view: "main"),
      Route(name: "detail", path: "/detail", page: "detail", view: "main"),
      Route(name: "edit", path: "/edit", page: "edit", view: "main")], @[
      ComponentPageDefinition(name: "list", views: @["main"],
        retention: PageRetention.retainState,
        build: proc(view: string): UiDescription = buildMobileListPage(cfg, holder)),
      ComponentPageDefinition(name: "detail", views: @["main"],
        retention: PageRetention.disposeOnLeave,
        build: proc(view: string): UiDescription = buildMobileDetailPage(cfg, holder)),
      ComponentPageDefinition(name: "edit", views: @["main"],
        retention: PageRetention.disposeOnLeave,
        build: proc(view: string): UiDescription = buildMobileEditPage(cfg, holder))],
      initial = "list")
    holder,
  proc(ctx: ComponentContext, cfg: NotesConfig, holder: MobileNotebookModel): UiDescription =
    holder.renderModel = ctx.value(holder.state)
    renderNavigation(ctx, holder.router, key = "navigation"))

proc notesApp*(storage: NotesStore, theme = shadcnLight,
               mobile = defined(android), persistDrafts = mobile,
               ownStorage = false): Application =
  let cfg = NotesConfig(storage: storage, mobileTheme: theme, mobile: mobile,
    persistDrafts: persistDrafts, ownStorage: ownStorage)
  if mobile:
    app(component(MobileNotebookView, cfg), title = "Leaf Notes", width = 412, height = 800)
  else:
    app(component(NotebookView, cfg), title = "Leaf Notes", width = 1184, height = 776).withNativeTheme(theme)
