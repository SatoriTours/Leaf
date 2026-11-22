## A real three-pane Leaf application. Store is borrowed until run() returns.
import std/[strutils, unicode]
import leaf/[core, widgets, components, native_theme, reading]
import ./store

type NotesConfig = object
  storage: NotesStore
  theme: NativeTheme

type Notebook = object
  drafts, saved: seq[Note]
  selected: int
  editing: bool
  query, tag, status: string
  view: NotesView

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

proc dirty(model: Notebook, note: Note): bool =
  for saved in model.saved:
    if saved.id == note.id: return note != saved
  true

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

proc viewLabel(view: NotesView): string =
  case view
  of notesAll: "全部笔记"
  of notesFavorites: "已收藏"
  of notesArchive: "归档"

proc excerpt(value: string): string =
  for line in value.splitLines():
    let paragraph = strutils.strip(line)
    if paragraph.len > 0: return paragraph
  "还没有正文"

proc persist(model: Notebook, storage: NotesStore, favorite = false, archive = false): Notebook =
  result = model.snapshot()
  let index = model.indexOf(model.selected)
  if index < 0: return
  var note = model.drafts[index]
  try:
    var stored = if favorite or archive: storage.loadNote(note.id) else: note
    if favorite:
      stored.favorite = not note.favorite
      note.favorite = stored.favorite
    if archive:
      stored.archived = not note.archived
      note.archived = stored.archived
    storage.save(stored)
    stored = storage.loadNote(note.id)
    if not favorite and not archive: note = stored
    else: note.updated = stored.updated
    result.drafts[index] = note
    for i in 0 ..< result.saved.len:
      if result.saved[i].id == note.id: result.saved[i] = stored
    result.status = ""
    if not favorite and not archive: result.editing = false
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
  editorCommand = style({"width":"84", "height":"32"})
  # At 1184 DIP the spare width restores the 212/288 reference proportions.
  # Smaller windows first give up spare width, not the native command sizes.
  editorPane = style({"width":"280", "flex_grow":"0.607", "height":"full"})
  panelContent = style({"width":"full", "height":"full", "padding":"12", "gap":"4"})

proc strip(items: seq[Node], key: string): Node =
  row(items, key=key, styles=style({"width":"full", "height":"48",
    "padding":"8", "gap":"4", "align":"center"}))

proc divider(key: string): Node =
  separator(key=key, styles=style({"width":"full", "height":"1"}))

proc navigationItem(label, key: string, selected: bool, action: Callback,
                    theme: NativeTheme, icon: ButtonIcon): Node =
  let variant = if not selected: "default"
    elif theme.isWorkbench: "selected"
    else: "primary"
  column(@[button(label, key=key, variant="ghost", styles=navigationControl,
    onClick=action, icon=icon, leading=true)], key=key & "-surface", variant=variant, styles=navigationControl)

let NotebookView = defineComponent[NotesConfig, State[Notebook]]("LeafNotes",
  proc(ctx: MountContext, cfg: NotesConfig): State[Notebook] =
    let openNotes = cfg.storage.notes()
    let records = openNotes & cfg.storage.notes(view=notesArchive)
    ctx.state(Notebook(drafts: records, saved: records,
      selected: (if openNotes.len > 0: openNotes[0].id else: 0)), snapshot=snapshot),
  proc(ctx: ComponentContext, cfg: NotesConfig, state: State[Notebook]): UiDescription =
    let storage = cfg.storage
    let model = ctx.value(state)
    let shown = model.visible()
    let currentIndex = model.indexOf(model.selected)
    var navigation = @[
      input(model.query, key="search", placeholder="搜索笔记", styles=navigationControl,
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
        model.view == view and model.tag.len == 0, navAction(view, state), cfg.theme, icon))
    views.add(button("新建笔记", key="new", variant="ghost", styles=navigationControl,
      icon=ButtonIcon.plus, leading=true,
      onClick=proc(e: Event) =
        var next = model.snapshot()
        try:
          let id = storage.createNote()
          let note = storage.loadNote(id)
          next.drafts.insert(note, 0)
          next.saved.insert(note, 0)
          next.selected = id
          next.editing = true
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
        tagAction(label, state), cfg.theme, ButtonIcon.dot))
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
        let selected = id == model.selected
        let previewDate = if note.updated.len >= 10: note.updated[5 .. 9].replace("-", "/")
          else: note.updated
        let card = column(@[
          button(note.title, key="note-" & $id, variant="ghost",
            styles=style({"width":"full", "height":"28"}), leading=true,
            onClick=proc(e: Event) =
              discard state.update(proc(value: Notebook): Notebook =
                result = value
                if value.selected != id:
                  result.selected = id
                  result.editing = false
                  result.status = "")),
          column(@[
            text(note.body.excerpt, key="excerpt-" & $id, variant="secondary", singleLine=true,
              styles=style({"width":"full", "height":"18"})),
            row(@[
              text(note.tag & (if model.dirty(note): " · 未保存"
                elif note.favorite: " · 已收藏" else: ""), key="meta-" & $id,
                variant="secondary", singleLine=true,
                styles=style({"width":"full", "height":"18"})),
              text(previewDate, key="date-" & $id, variant="secondary", singleLine=true,
                styles=style({"width":"40", "height":"18"}))],
              styles=style({"width":"full", "height":"18"}))],
            key="details-" & $id, styles=style({"width":"full", "padding":"8"}))],
          key="card-" & $id, variant=(if not selected: "secondary"
          elif cfg.theme.isWorkbench: "selected" else: "primary"),
          styles=style({"width":"full", "height":"80"}))
        column(@[card], key="row-" & $id, variant="secondary",
          styles=style({"width":"full", "height":"86", "padding":"3"})),
      rowHeight=86, overscan=1,
      styles=style({"width":"full", "height":"full", "flex_grow":"1"}))
    let listHeader = strip(@[
      text((if model.tag.len > 0: model.tag else: model.view.viewLabel),
        key="listHeading", variant="primary", styles=navigationControl, singleLine=true),
      text($shown.len & " 份笔记", key="resultCount", variant="secondary",
        styles=style({"width":"56", "height":"18"}), singleLine=true)], "listHeader")
    var listChildren = @[listHeader, divider("listDivider")]
    if shown.len == 0:
      listChildren.add(text("没有找到笔记\n试试其他关键词，或新建一份。", key="emptyNotes",
        variant="secondary", styles=style({"width":"full", "height":"64", "padding":"12"})))
    else: listChildren.add(list)

    var editor: Node
    if currentIndex < 0:
      editor = column(@[
        strip(@[text("笔记正文", variant="secondary", styles=navigationControl)], "editorToolbar"),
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
        styles=navigationControl, singleLine=true)]
      var content: Node
      if model.editing:
        commands.add(button("阅读", key="read", styles=editorCommand, variant="secondary",
          onClick=proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value; result.editing = false; result.status = "")))
        commands.add(button("保存", key="save", styles=editorCommand,
          onClick=proc(e: Event) = discard state.set(model.persist(storage))))
        content = column(@[
          input(note.title, key="title", placeholder="给这份笔记起个名字",
            resetToken=uint64(note.id), variant="primary",
            styles=style({"width":"full", "height":"44"}),
            onChange=proc(e: Event) =
              discard state.update(proc(value: Notebook): Notebook =
                result = value; let i = result.indexOf(note.id)
                if i >= 0: result.drafts[i].title = e.value
                result.status = "")),
          text(metadata, key="noteTag", variant="secondary",
            styles=style({"width":"full", "height":"24"})),
          input(note.body, key="body", multiline=true, resetToken=uint64(note.id), variant="ghost",
            styles=style({"width":"full", "height":"full", "flex_grow":"1"}),
            onChange=proc(e: Event) =
              discard state.update(proc(value: Notebook): Notebook =
                result = value; let i = result.indexOf(note.id)
                if i >= 0: result.drafts[i].body = e.value.replace("\r\n", "\n")
                result.status = ""))], key="editing", styles=panelContent)
      else:
        commands.add(button((if note.favorite: "取消收藏" else: "收藏"), key="favorite",
          variant="ghost", icon=ButtonIcon.star, styles=editorCommand,
          onClick=proc(e: Event) = discard state.set(model.persist(storage, favorite=true))))
        commands.add(button((if note.archived: "移回笔记" else: "归档"), key="archive",
          variant="ghost", icon=(if note.archived: ButtonIcon.restore else: ButtonIcon.archive),
          styles=editorCommand,
          onClick=proc(e: Event) = discard state.set(model.persist(storage, archive=true))))
        commands.add(button("编辑", key="edit", styles=editorCommand,
          onClick=proc(e: Event) =
            discard state.update(proc(value: Notebook): Notebook =
              result = value; result.editing = true; result.status = "")))
        let title = if strutils.strip(note.title).len == 0: "未命名笔记" else: note.title
        content = column(@[readingView(title, note.body, "reading", metadata)],
          # Key the parent by document so a new note never inherits scroll offset.
          key="read-document-" & $note.id,
          styles=style({"width":"full", "height":"full", "padding":"20", "align":"center"}))
      editor = column(@[strip(commands, "editorToolbar"), divider("editorDivider"), content,
        divider("statusDivider"),
        row(@[text(status, key="saveStatus", variant=(if model.status.len > 0: "danger" else: "secondary"),
          singleLine=true, styles=style({"width":"full", "height":"18"}))],
          styles=style({"width":"full", "height":"32", "padding":"6"}))],
        key="editor", variant="primary", styles=editorPane)
    host(row(@[
      column(@[
        strip(@[text("笔记库", key="space", variant="primary", styles=navigationControl, singleLine=true)], "navigationHeader"),
        divider("navigationDivider"),
        column(navigation, styles=panelContent)],
        key="navigation",
        styles=style({"width":"112", "flex_grow":"0.151", "height":"full"})),
      column(listChildren, key="noteList", variant="secondary",
        styles=style({"width":"128", "flex_grow":"0.242", "height":"full"})),
      editor], key="notebook", styles=style({"width":"full", "height":"full", "gap":"1"}))))

proc notesApp*(storage: NotesStore, theme = workbenchDark): Application =
  let cfg = NotesConfig(storage: storage, theme: theme)
  componentApplication(component(NotebookView, cfg), "Leaf Notes", 1184, 776).withNativeTheme(theme)
