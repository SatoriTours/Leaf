## P8c model keeps its drafts and layout independently; no disk storage.
import std/options
import leaf/[core,styles]
import leaf/ui as standard
import leaf/ui/[gallery,gallery_workspace,gallery_documents]
import ./[model,structured_examples]

proc p8cExample*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  let docked=id=="dock"
  let layout=if docked:m.dockLayout else:m.gridLayout
  let panels= @[
    WorkspacePanel(id:"notes",label:"记录与草稿",locked:m.workspaceLocked,
      content:gallery.input(m.workspaceDraft,bindAction(proc(v:var GalleryModel,e:Event)=
        v.workspaceDraft=e.value),key="workspace-edit")),
    WorkspacePanel(id:"source",label:"原生源代码编辑器",minWidth:200,minHeight:185,
      content:editor("本地配置 · JSON",m.workspaceSource,proc(edit:EditorChange) =
        bindAction(proc(v:var GalleryModel,e:Event)=
          v.workspaceSource=edit.text
          v.workspaceSelection=some(edit.selection))(Event(kind:change)),
        language=EditorLanguage.json,selection=m.workspaceSelection,key="workspace-rich",height=138)),
    WorkspacePanel(id:"guide",label:"操作说明与示例内容",content:
      core.ui(NodeKind.text,key="workspace-guide",text="拖标题到边缘或中部；打开布局操作菜单可用键盘执行。移动只改变位置，不重挂编辑器。",
        styles=style({"width":"full"}),attributes=style({"reading_role":"paragraph"})))]
  proc request(proposal:WorkspaceChange) =
    bindAction(proc(v:var GalleryModel,e:Event)=
      if v.workspaceReject:
        v.workspaceNote="已拒绝布局提案，保留原布局。"
      else:
        let current=if docked:v.dockLayout else:v.gridLayout
        if current!=proposal.base:return
        if docked:v.dockLayout=proposal.layout
        else:v.gridLayout=proposal.layout
        v.workspaceNote="已接受一次完整布局提案。")(Event(kind:change))
  let board=if docked:dock("同窗口停靠工作区",panels,layout,request,key="workspace-board",height=365)
    else:gridLayout("网格工作区",panels,layout,request,key="workspace-board",height=365)
  result= @[core.ui((if mobile:NodeKind.column else:NodeKind.row),key="workspace-settings",styles=style({"gap":"12","width":"full"}),children= @[
    standard.switch("拒绝布局",m.workspaceReject,key="workspace-reject",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.workspaceReject=e.checked)),
    standard.switch("锁定记录",m.workspaceLocked,key="workspace-lock",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.workspaceLocked=e.checked)),
    standard.button("内存往返",bindAction(proc(v:var GalleryModel,e:Event)=
      var schema:seq[PanelSpec]
      for p in panels:
        schema.add(PanelSpec(id:p.id,locked:p.locked,
          minWidth:(if p.minWidth==0:140 else:p.minWidth),
          minHeight:(if p.minHeight==0:100 else:p.minHeight)))
      let roundtrip=decodeWorkspace(encodeWorkspace(layout),schema)
      if docked:v.dockLayout=roundtrip
      else:v.gridLayout=roundtrip
      v.workspaceNote="布局已原样往返，未读写文件。"),key="workspace-roundtrip")]),
    board,standard.fieldDescription((if m.workspaceNote=="":
      (if docked:"拖动标题到边缘/中央，或用键盘调整分隔。"
       else:"拖标题移动；拖每面板右侧按钮调整行/列跨度。碰撞拒绝。") else:m.workspaceNote),key="workspace-result")]
