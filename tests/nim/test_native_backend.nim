import ../fixture_app
import std/[unittest, json, tables, options, strutils]
import leaf/[core, widgets, styles, backend, backend_session, native_edit, native_layout, select_protocol, popover_protocol, overlay_protocol]
import leaf/components
import leaf/backends/[headless, apple_views]

proc app(render: proc(): Node): Application =
  fixtureApplication(render, "backend", 800, 600)

proc listApp(items: seq[string], builder: proc(index: int): UiDescription): Application =
  let Page = defineComponent[int, int]("BackendListPage",
    proc(ctx: MountContext, p: int): int = p,
    proc(ctx: ComponentContext, p, m: int): UiDescription =
      hostShell(column(@[], key = "root"), @[
        componentList("list", items, builder, rowHeight = 1, overscan = 0)]))
  componentApplication(component(Page, 0), "backend", 800, 600)

proc makeHost(sessionId = 7'u64, mountGeneration = 1'u64): HostContext =
  HostContext(sessionId: sessionId, mountGeneration: mountGeneration,
    contentWidth: 800, contentHeight: 600, scale: 1.0)

proc userEvent(session: BackendSession, handle: NodeHandle, sequence: uint64,
               event: Event, observedRevision = 0'u64): EventEnvelope =
  EventEnvelope(session: session.sessionId, mountGeneration: session.mountGeneration,
    handle: handle, sequence: sequence, observedRevision: observedRevision,
    source: sourceUser, event: event)

suite "Recording backend sessions":
  test "stable input unrelated update creates no entities":
    var label = "A"
    proc render(): Node =
      column(@[
        text(label, key = "label"),
        input("x", key = "field"),
        button("go", key = "go", onClick = proc(e: Event) = label = "B")], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let fieldHandle = session.handleFor(runtime.find("field").id)
    recording.inputState[fieldHandle] = "select:1-3"
    let createsBefore = recording.creates

    check runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.find("label").node.text == "B"
    check recording.inputState.getOrDefault(fieldHandle) == "select:1-3"
    check recording.creates == createsBefore
    check session.acceptedEntities.hasKey(fieldHandle)

  test "prepare rejection publishes nothing":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let createsBefore = recording.creates
    let before = runtime.snapshot.toJson()
    let revisionBefore = runtime.acceptedRevision

    recording.failPrepare = true
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.snapshot.toJson() == before
    check runtime.acceptedRevision == revisionBefore
    check recording.creates == createsBefore
    check recording.discardCalls > 0
    check not session.faulted
    check not runtime.eventsFrozen

  test "partial apply restores accepted tree":
    var a, b = 0
    proc render(): Node =
      column(@[
        text($a, key = "a"), text($b, key = "b"),
        button("go", key = "go", onClick = proc(e: Event) =
          inc a; inc b)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let generationBefore = session.mountGeneration
    let entitiesBefore = recording.entities.len

    recording.failApplyAt = 2
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.find("a").node.text == "0"
    check runtime.find("b").node.text == "0"
    check recording.restoreCalls > 0
    check session.mountGeneration == generationBefore + 1
    check recording.entities.len == entitiesBefore
    check not session.faulted

    recording.failApplyAt = 0
    check runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.find("a").node.text == "2"
    check runtime.find("b").node.text == "2"

  test "failed restore blocks events":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    recording.failApply = true
    recording.failRestore = true
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    check session.faulted
    check runtime.eventsFrozen
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    let handle = session.handleFor(runtime.find("go").id)
    check not session.enqueue(userEvent(session, handle, 1, Event(kind: click)))

  test "setter notifications never recurse":
    var count = 0
    var setterCalls = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    recording.onSetter = proc(handle: NodeHandle) =
      inc setterCalls
      discard session.enqueue(EventEnvelope(session: session.sessionId,
        mountGeneration: session.mountGeneration, handle: handle, sequence: 1,
        observedRevision: runtime.acceptedRevision, source: sourceSetter,
        event: Event(kind: change)))
    check runtime.dispatchRefresh("go", Event(kind: click))
    check setterCalls > 0
    check session.queuedEvents == 0

  test "queued events are revalidated":
    var clicks = 0
    var hasHandler = true
    proc render(): Node =
      let callback = if hasHandler: (proc(e: Event) = inc clicks) else: nil
      column(@[
        button("go", key = "go", onClick = callback),
        button("off", key = "off", onClick = proc(e: Event) = hasHandler = false)],
        key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let handle = session.handleFor(runtime.find("go").id)
    check session.enqueue(userEvent(session, handle, 1, Event(kind: click)))
    check runtime.dispatchRefresh("off", Event(kind: click))
    session.drainEvents()
    check clicks == 0

  test "old revision listener remains usable":
    var clicks = 0
    proc render(): Node =
      button("go", key = "go", onClick = proc(e: Event) = inc clicks)

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let handle = session.handleFor(runtime.find("go").id)
    check runtime.dispatchRefresh("go", Event(kind: click))
    check clicks == 1
    check runtime.acceptedRevision > 1
    check session.enqueue(userEvent(session, handle, 2, Event(kind: click),
      observedRevision = 1))
    session.drainEvents()
    check clicks == 2

  test "removed handle event is rejected":
    var showNote = true
    proc render(): Node =
      var children: seq[Node]
      if showNote: children.add(text("note", key = "note"))
      children.add(button("hide", key = "hide", onClick = proc(e: Event) =
        showNote = false))
      column(children, key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let noteHandle = session.handleFor(runtime.find("note").id)
    check runtime.dispatchRefresh("hide", Event(kind: click))
    check not session.enqueue(userEvent(session, noteHandle, 1, Event(kind: click)))

  test "dispose invalidates session":
    var clicks = 0
    proc render(): Node =
      button("go", key = "go", onClick = proc(e: Event) = inc clicks)

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let handle = session.handleFor(runtime.find("go").id)
    dispose(session)
    check recording.disposeCalls == 1
    check not session.enqueue(userEvent(session, handle, 1, Event(kind: click)))
    session.drainEvents()
    check clicks == 0
    dispose(session)
    check recording.disposeCalls == 1
    check runtime.dispatchRefresh("go", Event(kind: click))
    check clicks == 1

  test "drain keeps accepted tree when commit fails and does not repeat callbacks":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let handle = session.handleFor(runtime.find("go").id)
    check session.enqueue(userEvent(session, handle, 1, Event(kind: click)))
    recording.failPrepare = true
    session.drainEvents()
    check count == 1
    check runtime.find("count").node.text == "0"
    check session.queuedEvents == 0
    recording.failPrepare = false
    session.drainEvents()
    check count == 1

  test "initial apply failure leaves no session":
    proc render(): Node = button("go", key = "go")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    recording.failApply = true
    expect UiError:
      discard attachBackend(runtime, recording.backend, makeHost())
    check recording.disposeCalls == 1
    let retry = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, retry.backend, makeHost())
    check session.acceptedEntities.len > 0
    dispose(session)

  test "capabilities are validated before any apply":
    proc render(): Node = progress(50.0)
    var capabilities = fullCapabilities()
    capabilities.kinds = capabilities.kinds - {NodeKind.progress}
    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(capabilities)
    expect UiError:
      discard attachBackend(runtime, recording.backend, makeHost())
    check recording.creates == 0
    check recording.applyCalls == 0

  test "only a host declaring untitled containers rejects their owned text":
    let props = normalizeProps(ui(NodeKind.column,text="Group title"))
    var caps = fullCapabilities()
    for mode in [compatible,strict]:
      check checkTypedCapabilities("group",column,props,caps,mode,text="Group title").len == 0
    caps.untitledContainersOnly = true
    for mode in [compatible,strict]:
      expect UiError:
        discard checkTypedCapabilities("group",column,props,caps,mode,text="Group title")
      check checkTypedCapabilities("group",column,props,caps,mode).len == 0
      check checkTypedCapabilities("child",text,normalizeProps(text("child")),caps,mode,text="child").len == 0

  test "named semantic groups require an exact title role opt-in":
    let roles = {UiRole.alert, UiRole.galleryGroupBox, UiRole.radioGroup}
    for mode in [compatible, strict]:
      for role in roles:
        for kind in [NodeKind.column, NodeKind.row]:
          if kind == NodeKind.row and role != UiRole.radioGroup: continue
          var attributes = style({"ui_role": $role})
          if role == UiRole.radioGroup: attributes["radio_value"] = ""
          let props = normalizeProps(ui(kind, text="中文标题", attributes=attributes))
          var caps = fullCapabilities()
          caps.untitledContainersOnly = true
          # Existing untitled hosts (Apple and DOM included) opt in to nothing.
          check caps.titledContainerRoles == {}
          expect UiError:
            discard checkTypedCapabilities("group", kind, props, caps, mode, text="中文标题")
          caps.titledContainerRoles = roles
          discard checkTypedCapabilities("group", kind, props, caps, mode, text="中文标题")
          expect UiError:
            discard checkTypedCapabilities("group", kind, props, caps, mode, text="Other title")
          if role != UiRole.radioGroup:
            expect UiError:
              discard checkTypedCapabilities("group", NodeKind.row, props, caps, mode, text="中文标题")
          caps.standardUi.excl(role)
          expect UiError:
            discard checkTypedCapabilities("group", kind, props, caps, mode, text="中文标题")
      var caps = fullCapabilities()
      caps.untitledContainersOnly = true
      caps.titledContainerRoles = roles + {UiRole.card}
      for attrs in [default(Styles), style({"ui_role": "card"})]:
        let runtime = newRuntime(app(proc():Node=ui(NodeKind.column,text="not supported",attributes=attrs)))
        let recording = newRecordingBackend(caps)
        expect UiError: discard attachBackend(runtime, recording.backend, makeHost(), mode)
        check recording.creates == 0 and recording.applyCalls == 0
        runtime.closeRuntime()

  test "typed popup titles cannot borrow another sidecar or role":
    for mode in [compatible,strict]:
      var caps = fullCapabilities()
      caps.untitledContainersOnly = true
      caps.titledContainerRoles = {UiRole.select,UiRole.popover}
      caps.selects = {sfSingle}
      caps.popovers = {pfNonModal}
      caps.controls.incl(cfGalleryStructuredInputs)
      let popup = PopoverProps(name:"日期")
      let panel = normalizeProps(ui(column,text=popup.name,attributes=style({"ui_role":"popover"}),popover=some(popup)))
      for editable in [false,true]:
        let choice = SelectProps(label:"地区",placeholder:"请选择",editable:editable,
          value:"a",options: @[SelectOption(key:"a",label:"杭州")])
        let name = if editable: choice.label else: choice.accessibleName
        let props = normalizeProps(ui(column,text=name,attributes=style({"ui_role":"select"}),select=some(choice)))
        template selectCheck(c,k,p,n,s,pop,ov:untyped):untyped =
          checkTypedCapabilities("select",k,p,c,mode,text=n,select=s,popover=pop,overlay=ov)
        discard selectCheck(caps,column,props,name,some(choice),none(PopoverProps),none(OverlayProps))
        for missing in 0..3:
          var c=caps
          case missing
          of 0:c.titledContainerRoles.excl(UiRole.select)
          of 1:c.standardUi.excl(UiRole.select)
          of 2:c.selects.excl(sfSingle)
          else:
            if not editable:continue
            c.controls.excl(cfGalleryStructuredInputs)
          expect UiError:discard selectCheck(c,column,props,name,some(choice),none(PopoverProps),none(OverlayProps))
        expect UiError:discard selectCheck(caps,row,props,name,some(choice),none(PopoverProps),none(OverlayProps))
        expect UiError:discard selectCheck(caps,column,props,name,none(SelectProps),none(PopoverProps),none(OverlayProps))
        expect UiError:discard selectCheck(caps,column,props,name,some(choice),some(popup),none(OverlayProps))
        expect UiError:discard selectCheck(caps,column,props,name,some(choice),none(PopoverProps),some(OverlayProps()))
        expect UiError:discard selectCheck(caps,column,panel,popup.name,some(choice),none(PopoverProps),none(OverlayProps))
        expect UiError:discard selectCheck(caps,column,normalizeProps(ui(column,text=name)),name,some(choice),none(PopoverProps),none(OverlayProps))
        var bad=choice
        bad.width=1
        expect UiError:discard selectCheck(caps,column,props,name,some(bad),none(PopoverProps),none(OverlayProps))
        var mismatched=choice
        mismatched.label="另一个标签"
        expect UiError:discard selectCheck(caps,column,props,name,some(mismatched),none(PopoverProps),none(OverlayProps))
      discard checkTypedCapabilities("popup",column,panel,caps,mode,text=popup.name,popover=some(popup))
      var noPopup=caps
      noPopup.popovers.excl(pfNonModal)
      expect UiError:discard checkTypedCapabilities("popup",column,panel,noPopup,mode,text=popup.name,popover=some(popup))
      expect UiError:discard checkTypedCapabilities("popup",column,panel,caps,mode,text=popup.name,popover=some(PopoverProps(name:"其他")))
      noPopup=caps
      noPopup.titledContainerRoles.excl(UiRole.popover)
      expect UiError:discard checkTypedCapabilities("popup",column,panel,noPopup,mode,text=popup.name,popover=some(popup))
      expect UiError:discard checkTypedCapabilities("popup",row,panel,caps,mode,text=popup.name,popover=some(popup))
      expect UiError:discard checkTypedCapabilities("popup",column,panel,caps,mode,text=popup.name,popover=some(PopoverProps(name:popup.name,width:1)))
      # Full managed attach must fail before a single native widget is made.
      let runtime=newRuntime(app(proc():Node=ui(column,text="wrong",attributes=style({"ui_role":"popover"}),popover=some(popup))))
      let recording=newRecordingBackend(caps)
      expect UiError:discard attachBackend(runtime,recording.backend,makeHost(),mode)
      check recording.applyCalls==0 and recording.creates==0
      runtime.closeRuntime()

  test "named modal root requires its exclusive exact overlay kind":
    for mode in [compatible,strict]:
      for kind in [overlayDialog,overlayAlertDialog]:
        let role = if kind==overlayDialog:UiRole.dialog else:UiRole.alertDialog
        let sidecar = defaultOverlayProps(kind)
        let props = normalizeProps(ui(column,text="归档",attributes=style({"ui_role": $role}),overlay=some(sidecar)))
        var caps = fullCapabilities()
        caps.untitledContainersOnly=true
        caps.titledContainerRoles={role}
        template verify(k,p,c,n,s,sel,pop:untyped):untyped =
          checkTypedCapabilities("modal",k,p,c,mode,text=n,overlay=some(s),select=sel,popover=pop)
        discard verify(column,props,caps,"归档",sidecar,none(SelectProps),none(PopoverProps))
        expect UiError:discard verify(row,props,caps,"归档",sidecar,none(SelectProps),none(PopoverProps))
        expect UiError:discard verify(column,props,caps,"错误标题",sidecar,none(SelectProps),none(PopoverProps))
        let wrong=defaultOverlayProps(if kind==overlayDialog:overlayAlertDialog else:overlayDialog)
        expect UiError:discard verify(column,props,caps,"归档",wrong,none(SelectProps),none(PopoverProps))
        expect UiError:discard verify(column,props,caps,"归档",sidecar,some(SelectProps()),none(PopoverProps))
        expect UiError:discard verify(column,props,caps,"归档",sidecar,none(SelectProps),some(PopoverProps(name:"归档")))
        var invalid=sidecar
        invalid.scrim=false
        expect UiError:discard verify(column,props,caps,"归档",invalid,none(SelectProps),none(PopoverProps))
        if kind==overlayDialog:
          var sheet=sidecar
          sheet.dockRight=true
          expect UiError:discard verify(column,props,caps,"归档",sheet,none(SelectProps),none(PopoverProps))
          caps.controls.incl(cfGalleryActions)
          discard verify(column,props,caps,"归档",sheet,none(SelectProps),none(PopoverProps))
        for missing in 0..2:
          var c=caps
          case missing
          of 0:c.standardUi.excl(role)
          of 1:c.titledContainerRoles.excl(role)
          else:c.overlays.excl(kind)
          expect UiError:discard verify(column,props,c,"归档",sidecar,none(SelectProps),none(PopoverProps))

  test "named navigation containers require the exact role, kind and viewport mode":
    for mode in [compatible,strict]:
      for role in [UiRole.galleryStepperRail,UiRole.galleryTabPanel,UiRole.galleryStatusBar,UiRole.galleryToolbar,UiRole.scrollArea]:
        let kind=if role in {UiRole.galleryStatusBar,UiRole.galleryToolbar}:NodeKind.row else:NodeKind.column
        var p=normalizeProps(ui(kind,text="导航",styles=style({"height":"96"}),attributes=style({"ui_role": $role})))
        var caps=fullCapabilities()
        caps.controls.incl(cfGalleryNavigation)
        caps.untitledContainersOnly=true
        caps.titledContainerRoles={role}
        if role==UiRole.scrollArea:p.standardUi.get.galleryScrollable=true
        template verify(k,props,c:untyped):untyped =
          checkTypedCapabilities("nav",k,props,c,mode,text="导航")
        discard verify(kind,p,caps)
        expect UiError:discard verify((if kind==NodeKind.row:NodeKind.column else:NodeKind.row),p,caps)
        for cap in 0..2:
          var c=caps
          case cap
          of 0:c.controls.excl(cfGalleryNavigation)
          of 1:c.titledContainerRoles.excl(role)
          else:c.standardUi.excl(role)
          expect UiError:discard verify(kind,p,c)
        for sidecar in 0..2:
          expect UiError:discard checkTypedCapabilities("nav",kind,p,caps,mode,text="导航",
            select=(if sidecar==0:some(SelectProps()) else:none(SelectProps)),
            popover=(if sidecar==1:some(PopoverProps(name:"导航")) else:none(PopoverProps)),
            overlay=(if sidecar==2:some(defaultOverlayProps(overlayDialog)) else:none(OverlayProps)))
        if role==UiRole.scrollArea:
          p.standardUi.get.galleryScrollable=false
          expect UiError:discard verify(kind,p,caps)
          p.standardUi.get.toolbarCount=4
          discard verify(kind,p,caps)
          var noBar=caps
          noBar.standardUi.excl(UiRole.galleryToolbar)
          expect UiError:discard verify(kind,p,noBar)
          p.standardUi.get.galleryScrollable=true
          expect UiError:discard verify(kind,p,caps)
          p.standardUi.get.galleryScrollable=false
          for invalid in [-1,33]:
            p.standardUi.get.toolbarCount=invalid
            expect UiError:discard verify(kind,p,caps)
          p.standardUi.get.toolbarCount=2
          var noScroll=caps
          noScroll.scrollAreas.excl(saVertical)
          expect UiError:discard verify(kind,p,noScroll)
          p.layout.height=default(typeof(p.layout.height))
          expect UiError:discard verify(kind,p,caps)

  test "restricted workspace titles belong only to typed roots and panel bodies":
    let meta=WorkspaceMeta(panels: @[PanelSpec(id:"p",minWidth:140,minHeight:100)],
      layout:WorkspaceLayout(dock: @[DockNode(tabs: @["p"],active:"p")]))
    let body=WorkspacePiece(part:WorkspacePart.body,id:"p")
    for mode in [compatible,strict]:
      for root in [true,false]:
        let role=if root:UiRole.galleryWorkspace else:UiRole.galleryWorkspacePanel
        var caps=fullCapabilities()
        caps.untitledContainersOnly=true
        caps.titledContainerRoles={role}
        caps.controls.incl(cfGalleryWorkspace)
        var p=normalizeProps(ui(column,text="标题"))
        p.standardUi=some(StandardUiProps(role:role))
        p.control.label=some("标题");p.accessibility.label=some("标题")
        if root:p.standardUi.get.workspace=some(meta)
        else:p.standardUi.get.workspacePiece=some(body)
        template verify(k,pp,c,n:untyped):untyped=checkTypedCapabilities("workspace",k,pp,c,mode,text=n)
        discard verify(NodeKind.column,p,caps,"标题")
        for title in ["","别名"]:
          expect UiError:discard verify(NodeKind.column,p,caps,title)
        expect UiError:discard verify(NodeKind.row,p,caps,"标题")
        for missing in 0..2:
          var c=caps
          case missing
          of 0:c.controls.excl(cfGalleryWorkspace)
          of 1:c.titledContainerRoles={}
          else:c.standardUi.excl(role)
          expect UiError:discard verify(NodeKind.column,p,c,"标题")
        for shape in 0..8:
          var q=p
          case shape
          of 0:q.standardUi=none(StandardUiProps)
          of 1:q.control.label=some("其他")
          of 2:q.accessibility.label=none(string)
          of 3:q.standardUi.get.workspace=some(meta);q.standardUi.get.workspacePiece=some(body)
          of 4:q.standardUi=some(StandardUiProps(role:role))
          of 5:
            if root:q.standardUi.get.workspace.get.layout.dock[0].active="absent"
            else:q.standardUi.get.workspacePiece.get.part=WorkspacePart.commands
          of 6:
            if root:q.standardUi.get.role=UiRole.galleryWorkspacePanel
            else:q.standardUi.get.workspacePiece.get.id="bad id"
          of 7:q.standardUi.get.toolbarCount=2
          else:q.standardUi.get.historyGeneration=some(0'u64)
          expect UiError:discard verify(NodeKind.column,q,caps,"标题")
        for other in 0..2:
          expect UiError:discard checkTypedCapabilities("workspace",column,p,caps,mode,text="标题",
            select=(if other==0:some(SelectProps()) else:none(SelectProps)),
            popover=(if other==1:some(PopoverProps(name:"标题")) else:none(PopoverProps)),
            overlay=(if other==2:some(defaultOverlayProps(overlayDialog)) else:none(OverlayProps)))

  test "named message viewport cannot borrow a navigation or unnamed scroll root":
    for mode in [compatible,strict]:
      var caps=fullCapabilities()
      caps.untitledContainersOnly=true
      caps.namedMessageViewport=true
      caps.titledContainerRoles={UiRole.scrollArea}
      caps.controls.incl(cfGalleryMessages)
      caps.controls.excl(cfGalleryNavigation)
      let raw=ui(column,text="消息",styles=style({"height":"160"}),attributes=style({"ui_role":"scrollArea","ui_message_tail":"0"}))
      let p=normalizeProps(raw)
      template verify(k,pp,c,n:untyped):untyped=checkTypedCapabilities("messages",k,pp,c,mode,text=n)
      discard verify(NodeKind.column,p,caps,"消息")
      for title in ["","别名"]:
        expect UiError:discard verify(NodeKind.column,p,caps,title)
      expect UiError:discard verify(NodeKind.row,p,caps,"消息")
      for missing in 0..4:
        var c=caps
        case missing
        of 0:c.namedMessageViewport=false
        of 1:c.controls.excl(cfGalleryMessages)
        of 2:c.scrollAreas.excl(saVertical)
        of 3:c.titledContainerRoles={}
        else:c.standardUi.excl(UiRole.scrollArea)
        expect UiError:discard verify(NodeKind.column,p,c,"消息")
      caps.controls.incl(cfGalleryNavigation)
      for shape in 0..6:
        var pp=p
        case shape
        of 0:pp.standardUi.get.messageTail=none(uint64)
        of 1:pp.standardUi.get.galleryScrollable=true
        of 2:pp.standardUi.get.toolbarCount=2
        of 3:pp.accessibility.label=some("其他")
        of 4:pp.control.label=some("其他")
        of 5:pp.layout.height=default(typeof(pp.layout.height))
        else:pp.standardUi.get.role=UiRole.galleryStepperRail
        expect UiError:discard verify(NodeKind.column,pp,caps,"消息")
      for sidecar in 0..2:
        expect UiError:discard checkTypedCapabilities("messages",column,p,caps,mode,text="消息",
          select=(if sidecar==0:some(SelectProps()) else:none(SelectProps)),
          popover=(if sidecar==1:some(PopoverProps(name:"消息")) else:none(PopoverProps)),
          overlay=(if sidecar==2:some(defaultOverlayProps(overlayDialog)) else:none(OverlayProps)))

  test "direct managed message and popover roots validate raw input on mount and refresh":
    for mode in [compatible,strict]:
      for popup in [false,true]:
        var caps=fullCapabilities()
        caps.untitledContainersOnly=true
        caps.namedMessageViewport=true
        caps.controls.incl(cfGalleryMessages)
        caps.titledContainerRoles={UiRole.scrollArea,UiRole.popover}
        caps.popovers={pfNonModal}
        var name="阅读区"
        var serial=0
        proc render():Node =
          let child=button("更新",key="rename",onClick=proc(e:Event)=
            name="新阅读区";inc serial)
          if popup:
            return ui(column,key="owner",text=name,children= @[child],attributes=style({"ui_role":"popover"}),
              popover=some(PopoverProps(name:name)))
          ui(column,key="owner",text=name,styles=style({"height":"160"}),attributes=style({
            "ui_role":"scrollArea","ui_message_tail": $serial}),
            children= @[ui(column,attributes=style({"ui_role":"scrollAreaContent"}),children= @[child])])
        let parent=defineComponent[int,int]("Owner",
          proc(c:MountContext,p:int):int=0,
          proc(c:ComponentContext,p,m:int):UiDescription=hostShell(column(@[]),@[host(render())]))
        let runtime=if popup:newRuntime(componentApplication(component(parent,0),"owner",400,300))
          else:newRuntime(app(render))
        let recording=newRecordingBackend(caps)
        let session=attachBackend(runtime,recording.backend,makeHost(),mode)
        let handle=session.handleFor(runtime.find("owner").id)
        check session.acceptedEntities[handle].props.control.label==some("阅读区")
        let creates=recording.creates
        check runtime.dispatchRefresh("rename",Event(kind:click))
        check recording.creates==creates
        check session.acceptedEntities[handle].props.control.label==some("新阅读区")
        session.dispose();runtime.closeRuntime()
      for invalid in 0..2:
        let node=if invalid==2:ui(column,text="普通具名容器")
          else:ui(column,text=(if invalid==0:"" else:"消息"),styles=style({"height":"160"}),
            attributes=style({"ui_role":"scrollArea","ui_message_tail":"0"}),
            popover=(if invalid==1:some(PopoverProps(name:"消息")) else:none(PopoverProps)))
        var caps=fullCapabilities()
        caps.untitledContainersOnly=true;caps.namedMessageViewport=true
        caps.controls.incl(cfGalleryMessages);caps.titledContainerRoles={UiRole.scrollArea}
        let recording=newRecordingBackend(caps)
        expect UiError:
          let runtime=newRuntime(app(proc():Node=node))
          defer:runtime.closeRuntime()
          discard attachBackend(runtime,recording.backend,makeHost(),mode)
        check recording.creates==0 and recording.applyCalls==0

  test "Apple plain ports reject a named container before creating any views":
    var creates = 0
    let ports = ApplePorts(
      create: proc(h:NodeHandle,k:NodeKind,b:uint64):pointer =
        inc creates
        nil,
      write: proc(v:pointer,e:MountedEntity)=discard,
      measure: proc(v:pointer,a:DipSize):DipSize=a,
      place: proc(v:pointer,frame,clip:DipRect,i:int)=discard,
      drop: proc(v:pointer) {.raises:[].}=discard)
    for attrs in [default(Styles), style({"ui_role": "galleryGroupBox"})]:
      let runtime = newRuntime(app(proc():Node=ui(column,text="组",attributes=attrs)))
      expect UiError: discard mountApple(runtime,ports,DipSize(width:320,height:240),1,"Apple test")
      check creates == 0
      runtime.closeRuntime()

  test "accepted group title update reaches the existing native binding":
    var title = "原始标题"
    let runtime = newRuntime(app(proc():Node =
      ui(NodeKind.column,key="group",text=title,attributes=style({"ui_role":"galleryGroupBox"}),
        children= @[button("rename",key="rename",onClick=proc(e:Event)=title="更新后")])) )
    var caps = fullCapabilities()
    caps.untitledContainersOnly = true
    caps.titledContainerRoles = {UiRole.galleryGroupBox}
    let recording = newRecordingBackend(caps)
    let session = attachBackend(runtime, recording.backend, makeHost(), strict)
    let group = session.handleFor(runtime.find("group").id)
    check session.acceptedEntities[group].props.accessibility.label == some("原始标题")
    let creates = recording.creates
    check runtime.dispatchRefresh("rename", Event(kind: click))
    check session.acceptedEntities[group].props.accessibility.label == some("更新后")
    check recording.creates == creates
    session.dispose()
    runtime.closeRuntime()

  test "100000 rows mount only viewport":
    var items: seq[string]
    for index in 0..<100_000: items.add("item-" & $index)
    var builds = 0
    let runtime = newRuntime(listApp(items, proc(index: int): UiDescription =
      inc builds
      host(text(items[index], key = "row"))))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let listHandle = session.handleFor(runtime.find("list").id)
    check builds == 0

    var source = runtime.find("list").node.listSource
    discard session.requestRows(listHandle, source.generation, 0, 20)
    check builds == 20
    check recording.entities.len == 22

    source = runtime.find("list").node.listSource
    discard session.requestRows(listHandle, source.generation, 20, 40)
    check builds == 40
    check recording.entities.len == 22

    source = runtime.find("list").node.listSource
    discard session.requestRows(listHandle, source.generation, 0, 20)
    check builds == 40

  test "reordered component list follows item keys":
    var items = @["a", "b", "c", "d"]
    var clickCounts: Table[string, int]
    let Page = defineComponent[int, State[int]]("BackendReorderPage",
      proc(ctx: MountContext, p: int): State[int] = ctx.state(0),
      proc(ctx: ComponentContext, p: int, revision: State[int]): UiDescription =
        discard ctx.value(revision)
        hostShell(column(@[]), @[
          componentList("list", items, proc(index: int): UiDescription =
            let item = items[index]
            host(button(item, key = "row",
              onClick=(proc(e: Event) = clickCounts[item] = clickCounts.getOrDefault(item) + 1))),
            rowHeight = 1, overscan = 0),
          host(button("reorder", key = "reorder",
            onClick=(proc(e: Event) =
              items = @["c", "a", "b", "d"]
              discard revision.update(proc(v: int): int = v + 1))))]))
    let runtime = newRuntime(componentApplication(component(Page, 0), "backend", 800, 600))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let listHandle = session.handleFor(runtime.find("list").id)
    var source = runtime.find("list").node.listSource
    discard session.requestRows(listHandle, source.generation, 0, 2)

    check runtime.dispatch("reorder", Event(kind: click))
    let list = runtime.find("list")
    check list.children.len == 2
    var visibleKeys: seq[string]
    for child in list.children:
      visibleKeys.add(list.node.listSource.itemKey(child.listIndex))
    check visibleKeys == @["a", "b"]

    discard runtime.dispatch(list.children[0].id, Event(kind: click))
    check clickCounts.getOrDefault("a") == 1
    check clickCounts.getOrDefault("c") == 0

  test "capability warning emitted once":
    var label = "A"
    proc render(): Node =
      column(@[
        text(label, key = "label", styles = style({"background": "#ffffff"})),
        button("go", key = "go", onClick = proc(e: Event) = label = "B")],
        key = "root")

    var capabilities = fullCapabilities()
    capabilities.decorations = capabilities.decorations - {dfBackground}
    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(capabilities)
    let session = attachBackend(runtime, recording.backend, makeHost(), compatible)
    check session.capabilityIssues.len == 1
    check session.capabilityIssues[0].property == "background"
    check runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.dispatchRefresh("go", Event(kind: click))
    check session.capabilityIssues.len == 1

    let secondRuntime = newRuntime(app(render))
    let secondRecording = newRecordingBackend(capabilities)
    let second = attachBackend(secondRuntime, secondRecording.backend, makeHost(),
      compatible)
    check second.capabilityIssues.len == 1

  test "unsupported decoration stays effective and produces no spurious updates":
    var decorated = true
    proc render(): Node =
      let styles = if decorated: style({"background": "#ffffff"}) else: default(Styles)
      column(@[
        text("hi", key = "label", styles = styles),
        button("go", key = "go", onClick = proc(e: Event) = decorated = false)],
        key = "root")

    var capabilities = fullCapabilities()
    capabilities.decorations = capabilities.decorations - {dfBackground}
    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(capabilities)
    let session = attachBackend(runtime, recording.backend, makeHost(), compatible)
    let labelHandle = session.handleFor(runtime.find("label").id)
    check session.acceptedEntities[labelHandle].props.decoration.background.isNone

    let updatesBefore = recording.updates
    check runtime.dispatchRefresh("go", Event(kind: click))
    check recording.updates == updatesBefore
  test "failed second attach keeps the existing session hooks":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let first = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, first.backend, makeHost())
    let applyCalls = first.applyCalls
    let second = newRecordingBackend(fullCapabilities())
    expect UiError:
      discard attachBackend(runtime, second.backend, makeHost(sessionId = 8))
    check second.applyCalls == 0
    check runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.find("count").node.text == "1"
    check first.applyCalls > applyCalls
    dispose(session)

  test "old session dispose does not remove a newer session hook":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recA = newRecordingBackend(fullCapabilities())
    let sessionA = attachBackend(runtime, recA.backend, makeHost())
    runtime.setCommitter(nil)
    runtime.setPreparer(nil)
    let recB = newRecordingBackend(fullCapabilities())
    let sessionB = attachBackend(runtime, recB.backend, makeHost(sessionId = 9))
    dispose(sessionA)
    check runtime.dispatchRefresh("go", Event(kind: click))
    check runtime.find("count").node.text == "1"
    check recB.applyCalls > 1
    dispose(sessionB)

  test "busy dispose is explicitly rejected and remains retryable":
    var count = 0
    var sessionRef: BackendSession
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) =
          inc count
          dispose(sessionRef))], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    sessionRef = session
    var message = ""
    try:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    except UiError as error:
      message = error.msg
    # A single close request during a commit is explicitly rejected, not lost.
    check "dispose" in message
    check recording.disposeCalls == 0
    check not session.disposed
    check runtime.committerOwner != 0
    # Retrying on a safe tick completes the release.
    dispose(session)
    check session.disposed
    check recording.disposeCalls == 1

  test "backend dispose failure stays retryable":
    proc render(): Node = button("go", key = "go")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    recording.failDispose = true
    expect UiError:
      dispose(session)
    check not session.disposed
    check recording.disposeCalls == 1
    recording.failDispose = false
    dispose(session)
    check session.disposed
    check recording.disposeCalls == 2

  test "busy drain keeps queued user events for a later drain":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let handle = session.handleFor(runtime.find("go").id)
    var injected = false
    var duringApply = -1
    recording.onSetter = proc(h: NodeHandle) =
      if not injected:
        injected = true
        discard session.enqueue(userEvent(session, handle, 1, Event(kind: click),
          observedRevision = runtime.acceptedRevision))
        session.drainEvents()
        duringApply = session.queuedEvents
    check runtime.dispatchRefresh("go", Event(kind: click))
    check duringApply == 1
    check count == 1
    check session.queuedEvents == 1
    session.drainEvents()
    check count == 2
    check session.queuedEvents == 0

  test "every mandatory backend hook is validated before apply":
    proc render(): Node = button("go", key = "go")
    for missing in ["prepare", "apply", "discardPrepared", "restore", "dispose"]:
      let runtime = newRuntime(app(render))
      let recording = newRecordingBackend(fullCapabilities())
      case missing
      of "prepare": recording.backend.prepare = nil
      of "apply": recording.backend.apply = nil
      of "discardPrepared": recording.backend.discardPrepared = nil
      of "restore": recording.backend.restore = nil
      of "dispose": recording.backend.dispose = nil
      else: discard
      expect UiError:
        discard attachBackend(runtime, recording.backend, makeHost())
      check recording.applyCalls == 0

  test "cleanup failure does not skip restore":
    var a, b = 0
    proc render(): Node =
      column(@[
        text($a, key = "a"), text($b, key = "b"),
        button("go", key = "go", onClick = proc(e: Event) =
          inc a; inc b)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    recording.failApplyAt = 2
    recording.failDiscard = true
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    check recording.restoreCalls > 0
    check runtime.find("a").node.text == "0"
    check session.faulted

    recording.failApplyAt = 2
    recording.failDiscard = true
    recording.failRestore = true
    expect UiError:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    check session.faulted
    check runtime.eventsFrozen

  test "prepare failure with cleanup exception keeps the primary error":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")

    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let before = runtime.snapshot.toJson()
    recording.failPrepare = true
    recording.failDiscard = true
    var message = ""
    try:
      discard runtime.dispatchRefresh("go", Event(kind: click))
    except UiError as error:
      message = error.msg
    check message.len > 0
    check runtime.snapshot.toJson() == before

  test "duplicate attach preserves the active Backend resource owner":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")
    let runtime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, recording.backend, makeHost())
    let before = runtime.snapshot.toJson()
    let entitiesBefore = recording.entities
    let revisionBefore = runtime.acceptedRevision
    let committerBefore = runtime.committerOwner
    let preparerBefore = runtime.preparerOwner
    let preparesBefore = recording.prepareCalls
    let appliesBefore = recording.applyCalls
    expect UiError:
      discard attachBackend(runtime, recording.backend, makeHost(sessionId = 8))
    check recording.prepareCalls == preparesBefore
    check recording.applyCalls == appliesBefore
    check recording.disposeCalls == 0
    check not recording.disposed
    check recording.entities == entitiesBefore
    check runtime.snapshot.toJson() == before
    check runtime.acceptedRevision == revisionBefore
    check runtime.committerOwner == committerBefore
    check runtime.preparerOwner == preparerBefore
    # Avoid cascading an expected RED into an uncaught disposed-backend error.
    if not recording.disposed:
      check runtime.dispatchRefresh("go", Event(kind: click))
      check runtime.find("count").node.text == "1"
      check runtime.acceptedRevision == revisionBefore + 1
      dispose(session)

  test "another Runtime cannot acquire an active Backend instance":
    var count = 0
    proc render(): Node =
      column(@[
        text($count, key = "count"),
        button("go", key = "go", onClick = proc(e: Event) = inc count)], key = "root")
    let firstRuntime = newRuntime(app(render))
    let secondRuntime = newRuntime(app(render))
    let recording = newRecordingBackend(fullCapabilities())
    let session = attachBackend(firstRuntime, recording.backend, makeHost())
    let entitiesBefore = recording.entities
    expect UiError:
      discard attachBackend(secondRuntime, recording.backend, makeHost(sessionId = 8))
    check recording.prepareCalls == 1
    check recording.applyCalls == 1
    check recording.disposeCalls == 0
    check recording.entities == entitiesBefore
    check secondRuntime.committerOwner == 0
    check secondRuntime.preparerOwner == 0
    if not recording.disposed:
      check firstRuntime.dispatchRefresh("go", Event(kind: click))
      check firstRuntime.find("count").node.text == "1"
      dispose(session)

  test "occupied Runtime rejects a new Backend without acquiring resources":
    proc render(): Node = text("x", key = "x")
    let runtime = newRuntime(app(render))
    let first = newRecordingBackend(fullCapabilities())
    let session = attachBackend(runtime, first.backend, makeHost())
    let other = newRecordingBackend(fullCapabilities())
    expect UiError:
      discard attachBackend(runtime, other.backend, makeHost(sessionId = 8))
    check other.prepareCalls == 0
    check other.applyCalls == 0
    check other.discardCalls == 0
    check other.disposeCalls == 0
    # The rejected Backend remains available to an unoccupied Runtime.
    if not other.disposed:
      let secondRuntime = newRuntime(app(render))
      let second = attachBackend(secondRuntime, other.backend, makeHost(sessionId = 8))
      check second.acceptedEntities.len == 1
      dispose(second)
    dispose(session)

  # Removed obsolete contracts: raw BackendSession preparer/install lifecycle,
  # pending-install discard and A1 accepted/settle matrices. Their current
  # managed equivalents live in test_component_commit, test_gpui_v2_session and
  # the Windows host suites; this file keeps backend-neutral accepted/entity,
  # failure, capability and ownership behavior above.
