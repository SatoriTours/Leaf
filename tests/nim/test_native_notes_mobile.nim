## Mobile Notes (Android layout & lifecycle) tests using the real SQLite store,
## shared Notebook business model, ComponentRouter navigation, and Android ABI8
## adapter (MobileHost + newAndroidAdapter).
## Note: This verifies Nim application logic, Android capability/layout/navigation
## contracts, and lifecycle recovery — not real Android device UI interaction.
import ./cleanup_support
import std/[unittest, os, tempfiles, tables, strutils, options]
import leaf/[core, backend, backend_session, native_layout, components,
  managed_runtime, mobile_host, navigation_protocol, host_protocol, native_edit]
import leaf/backends/android/backend as android_backend
import ../../examples/native_notes/[store, application]

let base = createTempDir("leaf-notes-mobile-", "")
removeDirectoryOnExit(base)

type
  MockAndroidViews = ref object
    platform: AndroidPlatform
    staged: AndroidFrame
    visible: Table[NodeHandle, MountedEntity]
    boxes: Table[NodeHandle, LayoutBox]
    editorValues: Table[NodeHandle, string]
    restores, stages: int

proc installOp(v: MockAndroidViews, op: UpdateOp) =
  case op.kind
  of opCreate:
    v.visible[op.handle] = MountedEntity(handle: op.handle, parent: op.parent,
      index: op.index, nodeId: op.nodeId, kind: op.nodeKind, props: op.props,
      list: op.list, row: op.row, navigation: op.navigation)
  of opUpdate:
    v.visible[op.handle].props = op.props
    v.visible[op.handle].list = op.list
    v.visible[op.handle].row = op.row
    v.visible[op.handle].navigation = op.navigation
  of opMove:
    v.visible[op.handle].parent = op.parent
    v.visible[op.handle].index = op.index
    v.visible[op.handle].row = op.row
  of opRemove:
    v.visible.del(op.handle)
    v.editorValues.del(op.handle)

proc applyFrame(v: MockAndroidViews, frame: AndroidFrame) =
  for op in frame.ops: v.installOp(op)
  v.boxes.clear()
  for box in frame.boxes: v.boxes[box.handle] = box
  for write in frame.editorWrites:
    for effect in write.effects:
      if effect.kind == setText:
        v.editorValues[write.handle] = effect.value.text

proc newMockAndroidViews(): MockAndroidViews =
  let v = MockAndroidViews()
  v.platform.withControls = true
  v.platform.withLists = true
  v.platform.withNavigation = true
  v.platform.withMultiline = true
  v.platform.withFontSize = true
  v.platform.withFontWeight = true
  v.platform.measure = proc(entity: MountedEntity, available: DipSize): DipSize =
    case entity.kind
    of NodeKind.text: DipSize(width: min(available.width, 200.0), height: 24.0)
    of NodeKind.button: DipSize(width: min(available.width, 84.0), height: 40.0)
    of NodeKind.input:
      let h = if entity.props.control.multiline.get(false): 160.0 else: 44.0
      DipSize(width: available.width, height: h)
    of NodeKind.separator: DipSize(width: available.width, height: 1.0)
    else: DipSize(width: min(available.width, 100.0), height: 40.0)
  v.platform.stage = proc(frame: AndroidFrame) =
    inc v.stages
    v.staged = frame
  v.platform.apply = proc() =
    v.applyFrame(v.staged)
  v.platform.discardStage = proc() = v.staged = AndroidFrame()
  v.platform.restore = proc(frame: AndroidFrame) =
    inc v.restores
    v.visible.clear()
    v.editorValues.clear()
    v.applyFrame(frame)
  v.platform.restoreGeometry = proc(frame: AndroidFrame) =
    v.boxes.clear()
    for box in frame.boxes: v.boxes[box.handle] = box
  v.platform.rebind = proc(session, mount: uint64) = discard
  v.platform.editEffects = proc(write: AndroidEditorWrite) =
    for effect in write.effects:
      if effect.kind == setText:
        v.editorValues[write.handle] = effect.value.text
  v.platform.editorsActive = proc(active: bool) = discard
  v.platform.editorSelection = proc(handle: NodeHandle): Selection16 = Selection16()
  v.platform.dispose = proc() =
    v.visible.clear()
    v.boxes.clear()
    v.editorValues.clear()
  v

proc navEntity(v: MockAndroidViews): MountedEntity =
  for entity in v.visible.values:
    if entity.kind == NodeKind.navigation: return entity
  fail("navigation container is missing")

proc backFact(owner: MobileHost, mount: MobileMount, v: MockAndroidViews,
    sequence: uint64, phase: NavigationBackPhase, request: uint64): NavigationBackFact =
  let session = owner.backendSession(mount)
  let nav = v.navEntity()
  NavigationBackFact(
    sessionId: session.sessionId,
    mountGeneration: session.mountGeneration,
    handle: nav.handle.raw,
    bindingGeneration: 1,
    observedRevision: owner.runtime.acceptedRevision,
    sequence: sequence,
    requestId: request,
    navigation: nav.navigation.get,
    phase: phase)

proc performSystemBack(owner: MobileHost, mount: MobileMount, v: MockAndroidViews,
    seqCounter: var uint64, reqCounter: var uint64) =
  inc reqCounter
  inc seqCounter
  require owner.queueNavigation(mount, owner.backFact(mount, v, seqCounter, NavigationBackPhase.begin, reqCounter))
  inc seqCounter
  require owner.queueNavigation(mount, owner.backFact(mount, v, seqCounter, NavigationBackPhase.confirm, reqCounter))
  require owner.safeTurn(mount)

proc readingTitle(rt: Runtime): string =
  discard rt.materialize("reading", 0, 1)
  rt.find("reading-text-0").node.text

proc mountAndroid(owner: MobileHost, views: MockAndroidViews,
    width = 412.0, height = 800.0): tuple[mount: MobileMount, adapter: AndroidAdapter] =
  let adapter = newAndroidAdapter(views.platform, DipSize(width: width, height: height), scale = 2.625)
  let mount = owner.attach(adapter.protocol, width, height, 2.625)
  require owner.resume(mount)
  discard adapter.queueListViewports(owner.backendSession(mount))
  require owner.safeTurn(mount)
  (mount, adapter)

suite "Leaf Notes mobile flow and Android lifecycle":
  test "list -> detail -> edit -> system back preserves unsaved draft without writing formal SQLite":
    let path = base / "mobile-back-draft.sqlite3"
    let store = openNotesStore(path)
    defer: store.close()
    let seed = store.notes()[0]
    let owner = newMobileHost(proc(): Application = notesApp(store, mobile = true))
    defer: owner.close()
    let views = newMockAndroidViews()
    let (mount, adapter) = owner.mountAndroid(views)
    let rt = owner.runtime

    # Starts on list route (depth 1)
    check views.navEntity().navigation.get.depth == 1
    check rt.find("search") != nil
    discard rt.materialize("notes", 0, 7)
    check rt.find("note-" & $seed.id) != nil
    expect UiError: discard rt.find("reading")
    expect UiError: discard rt.find("body")

    # Tap note -> detail route (depth 2)
    discard rt.dispatch("note-" & $seed.id, Event(kind: click))
    check views.navEntity().navigation.get.depth == 2
    check rt.readingTitle() == seed.title
    expect UiError: discard rt.find("body")

    # Tap edit -> edit route (depth 3)
    discard rt.dispatch("edit", Event(kind: click))
    check views.navEntity().navigation.get.depth == 3
    check rt.find("title").node.text == seed.title
    check rt.find("body").node.text == seed.body

    # Edit Chinese title & multiline body (draft only!)
    discard rt.dispatch("title", Event(kind: change, value: "安卓返回草稿"))
    discard rt.dispatch("body", Event(kind: change, value: "第一行中文\n第二行草稿"))
    check store.loadNote(seed.id).title == seed.title
    check store.loadNote(seed.id).body == seed.body

    # System Back from edit -> detail (depth 2): keeps draft, does NOT save to formal SQLite
    var seqNo, reqNo: uint64
    owner.performSystemBack(mount, views, seqNo, reqNo)
    check views.navEntity().navigation.get.depth == 2
    check store.loadNote(seed.id).title == seed.title
    check store.loadNote(seed.id).body == seed.body
    check rt.readingTitle() == "安卓返回草稿"
    check rt.find("saveStatus").node.text.contains("尚未保存")

    # System Back from detail -> list (depth 1): still keeps draft
    owner.performSystemBack(mount, views, seqNo, reqNo)
    check views.navEntity().navigation.get.depth == 1
    discard rt.materialize("notes", 0, 7)
    check rt.find("note-" & $seed.id).node.text == "安卓返回草稿"
    check rt.find("meta-" & $seed.id).node.text.contains("未保存")
    check store.loadNote(seed.id).title == seed.title

    # Re-enter detail -> edit: draft recovered intact
    discard rt.dispatch("note-" & $seed.id, Event(kind: click))
    discard rt.dispatch("edit", Event(kind: click))
    check rt.find("title").node.text == "安卓返回草稿"
    check rt.find("body").node.text == "第一行中文\n第二行草稿"
    discard adapter

  test "cancel discards unsaved draft without writing formal SQLite and stays clean after reopen":
    let path = base / "mobile-cancel.sqlite3"
    let store = openNotesStore(path)
    let seed = store.notes()[0]
    let owner = newMobileHost(proc(): Application = notesApp(store, mobile = true))
    let views = newMockAndroidViews()
    discard owner.mountAndroid(views)
    let rt = owner.runtime

    discard rt.materialize("notes", 0, 7)
    discard rt.dispatch("note-" & $seed.id, Event(kind: click))
    discard rt.dispatch("edit", Event(kind: click))
    discard rt.dispatch("title", Event(kind: change, value: "应该被取消的标题"))
    discard rt.dispatch("body", Event(kind: change, value: "应该被取消的正文"))
    check store.loadNote(seed.id).title == seed.title

    # Cancel reverts draft and pops back to detail
    discard rt.dispatch("cancel", Event(kind: click))
    check views.navEntity().navigation.get.depth == 2
    check rt.readingTitle() == seed.title
    check rt.find("saveStatus").node.text == "所有更改已保存"
    check store.loadNote(seed.id).title == seed.title
    check store.loadNote(seed.id).body == seed.body
    check store.loadDrafts().len == 0

    # Re-enter edit immediately after cancel and verify original text is restored
    discard rt.dispatch("edit", Event(kind: click))
    check views.navEntity().navigation.get.depth == 3
    check rt.find("title").node.text == seed.title
    check rt.find("body").node.text == seed.body

    owner.close()
    store.close()

    # Reopen confirms formal note unchanged and no pending draft banner
    let reopened = openNotesStore(path)
    defer: reopened.close()
    check reopened.loadNote(seed.id).title == seed.title
    check reopened.loadNote(seed.id).body == seed.body
    check reopened.loadDrafts().len == 0
    let owner2 = newMobileHost(proc(): Application = notesApp(reopened, mobile = true))
    defer: owner2.close()
    let views2 = newMockAndroidViews()
    discard owner2.mountAndroid(views2)
    expect UiError: discard owner2.runtime.find("draftBanner")

  test "rotation (detach/attach) and pause/resume retain edit route and unsaved draft without saving":
    let path = base / "mobile-rotation.sqlite3"
    let store = openNotesStore(path)
    defer: store.close()
    let seed = store.notes()[0]
    let owner = newMobileHost(proc(): Application = notesApp(store, mobile = true))
    defer: owner.close()
    let portrait = newMockAndroidViews()
    let (mount1, _) = owner.mountAndroid(portrait, width = 412.0, height = 800.0)
    let rt = owner.runtime

    discard rt.materialize("notes", 0, 7)
    discard rt.dispatch("note-" & $seed.id, Event(kind: click))
    discard rt.dispatch("edit", Event(kind: click))
    discard rt.dispatch("title", Event(kind: change, value: "旋转前草稿"))
    discard rt.dispatch("body", Event(kind: change, value: "旋转保留内容\n第二行"))

    # Background pause refuses events and preserves draft
    check owner.pause(mount1)
    check not owner.safeTurn(mount1)
    check owner.resume(mount1)
    check owner.safeTurn(mount1)
    check store.loadNote(seed.id).title == seed.title

    # Rotation: detach portrait views, attach landscape views (800x412)
    check owner.detach(mount1)
    let landscape = newMockAndroidViews()
    let (mount2, _) = owner.mountAndroid(landscape, width = 800.0, height = 412.0)
    check landscape.navEntity().navigation.get.depth == 3
    check rt.find("title").node.text == "旋转前草稿"
    check rt.find("body").node.text == "旋转保留内容\n第二行"
    check store.loadNote(seed.id).title == seed.title

    # Edit toolbar and title remain within bounds in landscape
    var titleFound = false
    for handle, entity in landscape.visible:
      if entity.nodeId.endsWith("title") and entity.kind == NodeKind.input:
        titleFound = true
        let box = landscape.boxes[handle]
        check box.rect.width > 300
        check box.rect.y < 120
    check titleFound
    discard mount2

  test "process kill & reopen recovers unsaved draft without polluting formal SQLite, then saves cleanly":
    let path = base / "mobile-cold-recover.sqlite3"
    let store1 = openNotesStore(path)
    let seed = store1.notes()[0]
    let owner1 = newMobileHost(proc(): Application = notesApp(store1, mobile = true))
    let views1 = newMockAndroidViews()
    discard owner1.mountAndroid(views1)

    discard owner1.runtime.materialize("notes", 0, 7)
    discard owner1.runtime.dispatch("note-" & $seed.id, Event(kind: click))
    discard owner1.runtime.dispatch("edit", Event(kind: click))
    discard owner1.runtime.dispatch("title", Event(kind: change, value: "后台恢复中文标题"))
    discard owner1.runtime.dispatch("body", Event(kind: change, value: "冷启动恢复正文\n不误写正式库"))

    # Simulate process termination WITHOUT clicking Save
    owner1.close()
    store1.close()

    # Formal SQLite record MUST still be untouched!
    let store2 = openNotesStore(path)
    check store2.loadNote(seed.id).title == seed.title
    check store2.loadNote(seed.id).body == seed.body
    check store2.loadDrafts().len == 1

    # Cold restart mounts mobile app with draft recovery banner
    let owner2 = newMobileHost(proc(): Application = notesApp(store2, mobile = true))
    let views2 = newMockAndroidViews()
    discard owner2.mountAndroid(views2)
    let rt2 = owner2.runtime
    check rt2.find("draftBanner") != nil
    check rt2.find("resume-draft") != nil
    check rt2.find("discard-draft") != nil

    # Tap resume-draft -> opens edit screen with recovered draft
    discard rt2.dispatch("resume-draft", Event(kind: click))
    check views2.navEntity().navigation.get.depth == 3
    check rt2.find("title").node.text == "后台恢复中文标题"
    check rt2.find("body").node.text == "冷启动恢复正文\n不误写正式库"
    check store2.loadNote(seed.id).title == seed.title

    # Save persists to formal SQLite and clears draft
    discard rt2.dispatch("save", Event(kind: click))
    check views2.navEntity().navigation.get.depth == 2
    check rt2.find("saveStatus").node.text == "所有更改已保存"
    check store2.loadNote(seed.id).title == "后台恢复中文标题"
    check store2.loadNote(seed.id).body == "冷启动恢复正文\n不误写正式库"
    check store2.loadDrafts().len == 0

    owner2.close()
    store2.close()

    # Reopen after save: formal note persisted, no draft banner
    let store3 = openNotesStore(path)
    defer: store3.close()
    check store3.loadNote(seed.id).title == "后台恢复中文标题"
    check store3.loadNote(seed.id).body == "冷启动恢复正文\n不误写正式库"
    check store3.loadDrafts().len == 0

  test "new note, blank-title save failure, and organize flags match shared desktop semantics":
    let path = base / "mobile-new-organize.sqlite3"
    let store = openNotesStore(path)
    defer: store.close()
    let owner = newMobileHost(proc(): Application = notesApp(store, mobile = true))
    defer: owner.close()
    let views = newMockAndroidViews()
    discard owner.mountAndroid(views)
    let rt = owner.runtime

    # Create new note -> lands on edit route (depth 3: list -> detail -> edit)
    discard rt.dispatch("new", Event(kind: click))
    check store.notes().len == 8
    check views.navEntity().navigation.get.depth == 3
    check rt.find("title").node.text == "未命名笔记"

    # Blank title fails save and stays on edit route preserving draft
    discard rt.dispatch("title", Event(kind: change, value: "   "))
    discard rt.dispatch("body", Event(kind: change, value: "不能丢失的新正文"))
    discard rt.dispatch("save", Event(kind: click))
    check views.navEntity().navigation.get.depth == 3
    check rt.find("saveStatus").node.text.contains("标题不能为空")
    check rt.find("body").node.text == "不能丢失的新正文"

    # Valid title saves and returns to detail
    discard rt.dispatch("title", Event(kind: change, value: "手机新建笔记"))
    discard rt.dispatch("save", Event(kind: click))
    check views.navEntity().navigation.get.depth == 2
    check rt.readingTitle() == "手机新建笔记"

    # Edit draft, go back to detail, toggle favorite -> formal title/body not overwritten
    let createdId = store.notes("手机新建笔记")[0].id
    discard rt.dispatch("edit", Event(kind: click))
    discard rt.dispatch("body", Event(kind: change, value: "未保存的草稿"))
    discard rt.dispatch("back", Event(kind: click))
    check views.navEntity().navigation.get.depth == 2
    discard rt.dispatch("favorite", Event(kind: click))
    check store.loadNote(createdId).favorite
    check store.loadNote(createdId).body == "不能丢失的新正文"

    # Archive from detail pops back to list so user never sees a vanished note
    discard rt.dispatch("archive", Event(kind: click))
    check store.loadNote(createdId).archived
    check views.navEntity().navigation.get.depth == 1

  test "discard-draft banner clears cold recovered draft and ABI7 (API 26-27) compact phone stays in bounds":
    let path = base / "mobile-discard-abi7.sqlite3"
    let store1 = openNotesStore(path)
    let seed = store1.notes()[0]
    let owner1 = newMobileHost(proc(): Application = notesApp(store1, mobile = true))
    let views1 = newMockAndroidViews()
    views1.platform.withFontWeight = false # API 26-27 ABI7
    discard owner1.mountAndroid(views1, width = 360.0, height = 640.0)
    discard owner1.runtime.materialize("notes", 0, 7)
    discard owner1.runtime.dispatch("note-" & $seed.id, Event(kind: click))
    discard owner1.runtime.dispatch("edit", Event(kind: click))
    # Verify all edit toolbar commands fit inside 360 DIP compact phone width
    for handle, entity in views1.visible:
      if entity.kind == NodeKind.button and
          (entity.nodeId.endsWith("back") or entity.nodeId.endsWith("cancel") or entity.nodeId.endsWith("save")):
        let box = views1.boxes[handle]
        check box.rect.width >= 60
        check box.rect.height == 36
        check box.rect.x + box.rect.width <= box.clip.x + box.clip.width
    discard owner1.runtime.dispatch("title", Event(kind: change, value: "待放弃草稿"))
    owner1.close()
    store1.close()

    let store2 = openNotesStore(path)
    defer: store2.close()
    let owner2 = newMobileHost(proc(): Application = notesApp(store2, mobile = true))
    defer: owner2.close()
    let views2 = newMockAndroidViews()
    views2.platform.withFontWeight = false
    discard owner2.mountAndroid(views2, width = 360.0, height = 640.0)
    check owner2.runtime.find("draftBanner") != nil
    discard owner2.runtime.dispatch("discard-draft", Event(kind: click))
    expect UiError: discard owner2.runtime.find("draftBanner")
    check store2.loadDrafts().len == 0
    check store2.loadNote(seed.id).title == seed.title

  test "cancel, discard-draft, and draft-sync failures stay visible and never fake success":
    let path = base / "mobile-cancel-failure.sqlite3"
    let store1 = openNotesStore(path)
    let seed = store1.notes()[0]
    let owner1 = newMobileHost(proc(): Application = notesApp(store1, mobile = true))
    let views1 = newMockAndroidViews()
    discard owner1.mountAndroid(views1)
    let rt1 = owner1.runtime

    discard rt1.materialize("notes", 0, 7)
    discard rt1.dispatch("note-" & $seed.id, Event(kind: click))
    discard rt1.dispatch("edit", Event(kind: click))
    discard rt1.dispatch("title", Event(kind: change, value: "关闭前草稿"))
    check store1.loadDrafts().len == 1

    # Simulate storage failure before cancel: must stay on edit and surface failure visibly.
    store1.close()
    discard rt1.dispatch("cancel", Event(kind: click))
    check views1.navEntity().navigation.get.depth == 3
    check rt1.find("title").node.text == "关闭前草稿"
    check rt1.find("saveStatus").node.text.contains("取消草稿失败")

    # Typing while storage is unavailable preserves in-memory draft and surfaces non-persistence visibly.
    discard rt1.dispatch("body", Event(kind: change, value: "仅内存草稿"))
    check rt1.find("body").node.text == "仅内存草稿"
    check rt1.find("saveStatus").node.text.contains("草稿未持久化")
    owner1.close()

    # Reopen confirms formal note untouched and prior persisted draft still recoverable.
    let store2 = openNotesStore(path)
    check store2.loadNote(seed.id).title == seed.title
    check store2.loadDrafts().len == 1
    let owner2 = newMobileHost(proc(): Application = notesApp(store2, mobile = true))
    defer: owner2.close()
    let views2 = newMockAndroidViews()
    discard owner2.mountAndroid(views2)
    check owner2.runtime.find("draftBanner") != nil

    # Failing discard-draft must keep the banner and report the error instead of pretending cleared.
    store2.close()
    discard owner2.runtime.dispatch("discard-draft", Event(kind: click))
    check owner2.runtime.find("draftBanner") != nil
    check owner2.runtime.find("saveStatus").node.text.contains("取消草稿失败")
