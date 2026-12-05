import std/[options,sequtils,tables,unittest]
import leaf
import leaf/[backend,backend_session,host_protocol,native_layout,styles]
import leaf/backends/[headless,win32/capabilities]
import leaf/ui as standard
import leaf/ui/gallery_workspace
import ../../examples/component_gallery/[main,model,catalog]

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc verify(n:MountedNode,theme:NativeTheme) =
  let typed=normalizeHostProps(n.node,nativeStrict)
  discard checkTypedCapabilities(n.id,n.node.kind,typed.normalized,win32Capabilities(theme),strict)
  for child in n.children:child.verify(theme)

proc submit(rt:Runtime,action:WorkspaceAction) =
  discard rt.dispatch("workspace-board",Event(kind:change,workspaceAction:some(action)))

proc mount(rt:Runtime):BackendSession =
  let log=newRecordingBackend(win32Capabilities(galleryLight))
  attachBackend(rt,log.backend,HostContext(sessionId:1,mountGeneration:1,contentWidth:1050,contentHeight:900,scale:1))

proc view(rt:Runtime):WorkspaceLayout =
  normalizeProps(rt.find("workspace-board").node).standardUi.get.workspace.get.layout

proc findBox(session:BackendSession,h:NodeHandle):LayoutBox =
  for box in layoutTree(session.acceptedEntities,DipSize(width:1050,height:900),
       proc(e:MountedEntity,a:DipSize):DipSize=DipSize(width:min(a.width,200),height:min(a.height,34))):
    if box.handle==h:return box

suite "P8c public workspace host path":
  test "Dock accepts or refuses complete proposals, moving only the geometry of keyed content":
    let rt=demo("dock")
    let session=rt.mount()
    defer:session.dispose();rt.closeRuntime()
    rt.find("gallery-root").verify(galleryLight)
    let notes=session.handleFor(rt.find("workspace-edit").id)
    let rich=session.handleFor(rt.find("document").id)
    let parent=session.acceptedEntity(rich).parent
    let noteParent=session.acceptedEntity(notes).parent
    require session.findBox(notes).clip.width>0
    let before=session.findBox(rich).rect
    let original=rt.view()
    let move=WorkspaceAction(op:WorkspaceOp.dockTab,panel:"source",target:"notes")
    discard rt.dispatch("workspace-edit",Event(kind:change,value:"键入后保留"))
    discard rt.dispatch("workspace-reject",Event(kind:change,checked:true))
    rt.submit(move)
    check rt.view()==original and session.findBox(rich).rect==before
    discard rt.dispatch("workspace-reject",Event(kind:change,checked:false))
    rt.submit(move)
    check rt.view()!=original and session.findBox(rich).rect!=before
    check session.findBox(notes).clip.width==0
    check session.handleFor(rt.find("workspace-edit").id)==notes
    check session.handleFor(rt.find("document").id)==rich
    check session.acceptedEntity(rich).parent==parent and session.acceptedEntity(notes).parent==noteParent
    discard rt.dispatch("tab-notes",Event(kind:click))
    check session.findBox(rich).clip.width==0 and session.findBox(notes).clip.width>0
    check rt.find("workspace-edit").node.text=="键入后保留"
    discard rt.dispatch("workspace-roundtrip",Event(kind:click))
    rt.find("gallery-root").verify(galleryDark)

  test "Grid clicks the actual menu action, preserves EDIT identity, and refuses collisions":
    let rt=demo("grid-layout")
    let session=rt.mount()
    defer:session.dispose();rt.closeRuntime()
    rt.find("gallery-root").verify(galleryLight)
    let notes=session.handleFor(rt.find("workspace-edit").id)
    let pose=session.findBox(notes).rect
    let original=rt.view()
    rt.submit(WorkspaceAction(op:WorkspaceOp.moveCell,panel:"notes",col:1))
    check rt.view()==original
    discard rt.dispatch("commands-notes",Event(kind:click,value:"1")) # named down command
    check rt.view().cells[0].row==1
    check session.handleFor(rt.find("workspace-edit").id)==notes
    check session.findBox(notes).rect.y>pose.y
    discard rt.dispatch("workspace-lock",Event(kind:change,checked:true))
    let locked=rt.view()
    rt.submit(WorkspaceAction(op:WorkspaceOp.moveCell,panel:"notes",col:0,row:0))
    check rt.view()==locked

  test "non-capable hosts reject a workspace; mounting budgets are checked before capabilities":
    let p=WorkspacePanel(id:"only",label:"名称",content:standard.input("草稿"))
    let model=WorkspaceLayout(dock: @[DockNode(tabs: @["only"],active:"only")])
    let widget=dock("停靠",[p],model,nil)
    let typed=normalizeProps(widget)
    expect UiError:
      discard checkTypedCapabilities("dock",widget.kind,typed,win32Capabilities(systemTheme),strict)
    var heavy=p
    var kids=newSeq[Node](512)
    for n in kids.mitems:n=standard.fieldDescription("文本")
    heavy.content=core.ui(NodeKind.column,children=kids)
    expect UiError:discard dock("停靠",[heavy],model,nil)
