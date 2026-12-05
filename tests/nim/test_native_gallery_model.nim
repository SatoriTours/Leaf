import std/[options, strutils, unittest]
import leaf/[core, backend, styles, host_protocol, native_edit, native_theme]
import leaf/ui as ui
import leaf/ui/gallery
import leaf/backends/win32/capabilities
import ../../examples/component_gallery/[model, catalog, view]

suite "controlled native gallery":
  test "typed mixed checkbox keeps old Boolean nodes intact":
    let legacy = normalizeProps(ui.checkbox("旧", true))
    check legacy.control.checked == some(true)
    check legacy.control.checkState.isNone
    let mixed = ui.checkbox("部分", CheckState.mixed)
    for policy in [hostCompatible, nativeStrict]:
      let props = normalizeHostProps(mixed, policy).normalized
      check props.control.checkState == some(CheckState.mixed)
      check props.accessibility.value == some("mixed")
      expect UiError:
        discard checkTypedCapabilities("mixed", mixed.kind, props, win32Capabilities(systemTheme), strict)
    let initial = ControlValue(isCheck: true, checkState: some(CheckState.mixed))
    var state = newEditorState(initial)
    state.observeEditor(ControlValue(isCheck:true,checkState:some(CheckState.off)),
      compositionNone, Selection16(), 1)
    let effects = state.settleEditor(1)
    check effects.len == 1
    check effects[0].value == initial
  test "draft goes through validation, refusal and navigation without being erased":
    var model = initialModel()
    model.draft = ""
    check model.submitDraft().error.len > 0
    model.draft = "中文草稿".repeat(32)
    let skipped = model.selectDemo("button").selectDemo("form")
    check skipped.draft == model.draft
    check model.submitDraft().saved == model.draft
    check model.requestCheck(CheckState.on).check == CheckState.mixed
    model.acceptChecks = true
    check model.requestCheck(CheckState.on).check == CheckState.on
    let cancelled = model.submitDraft().editDraft("unsaved").cancelDraft()
    check cancelled.draft == model.draft and cancelled.reset == 1

  test "draft validates Unicode whitespace without rewriting accepted text":
    let previous = initialModel().editDraft("已保存").submitDraft()
    for whitespace in ["", " \t\r\n ", "　", "\u00A0", "\u00A0　\t"]:
      let rejected = previous.editDraft(whitespace).submitDraft()
      check rejected.error.len > 0
      check rejected.draft == whitespace
      check rejected.saved == previous.saved
      let cancelled = rejected.cancelDraft()
      check cancelled.error.len == 0
      check cancelled.draft == previous.saved
      check cancelled.saved == previous.saved
      check cancelled.reset == rejected.reset + 1
    for accepted in ["  中文 名称　", "\u00A0Leaf Gallery  ", "中文与 English"]:
      var editing = previous.editDraft(accepted).selectDemo("button")
      editing.dark = not editing.dark
      editing = editing.selectDemo("form")
      check editing.draft == accepted
      check editing.reset == previous.reset
      let saved = editing.submitDraft()
      check saved.saved == accepted
      check saved.draft == accepted
      check saved.error.len == 0

  test "all seventy native directory entries build valid keyed views":
    proc visit(node: Node) =
      let props = normalizeHostProps(node,nativeStrict).normalized
      check checkTypedCapabilities(node.key,node.kind,props,win32Capabilities(galleryLight),strict).len == 0
      for child in node.children: visit(child)
    let noop: GalleryAction = proc(edit: proc(m: var GalleryModel,e: Event)): Callback =
      proc(e: Event) = discard
    check componentCatalog.len == 70
    for item in componentCatalog:
      var m = initialModel()
      m.category = item.category
      let root = galleryView(m.selectDemo(item.id),noop)
      discard mount(root) # duplicate keys and invalid identity must fail
      visit(root)

  test "loading and disabled gallery buttons have no business handler":
    let noop: Callback = proc(e: Event)=discard
    for node in [gallery.button("忙碌",noop,loading=true),gallery.button("禁用",noop,disabled=true)]:
      let normalized=normalizeHostProps(node,nativeStrict)
      check node.disabled and node.handler(click)==nil
      check (normalized.eventMask and EventClickMask)==0
