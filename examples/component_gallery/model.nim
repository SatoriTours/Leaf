import std/[unicode,options]
from leaf/core import CheckState
import leaf/[temporal_protocol,format_input_protocol,gallery_action_protocol,gallery_data_protocol,gallery_message_protocol,gallery_question_protocol,gallery_document_protocol,gallery_chart_protocol,gallery_workspace_protocol,gallery_speech_protocol]

type GalleryModel* = object
  category*, demo*, draft*, saved*, error*: string
  dark*, acceptChecks*, notifications*: bool
  check*: CheckState
  clicks*, closeRequests*: int
  reset*: uint64
  editor*, radio*: string
  acceptP2*, pressed*, alertError*, loading*, indeterminate*, attachmentPresent*, protectAttachment*: bool
  percent*: int
  quantityDraft*, selectedWorkspace*, searchDraft*, city*, dateDraft*, clockDraft*, otp*, colorDraft*, otpError*:string
  quantity*, clock*:Option[int]
  pickedDate*:Option[CivilDate]
  shownDay*:CivilDate
  scale*, stars*, completed*:int
  workspaceOpen*, searchOpen*, dateOpen*, showAllCities*:bool
  p3ReadOnly*, p3Disabled*:bool
  color*:Rgba8
  p3Reset*:uint64
  dialogOpen*, popoverOpen*, sheetOpen*, holdP4*, marked*, grid*, recent*, sheetRecent*:bool
  sheetDraft*, sheetName*, commandDraft*, lastAction*:string
  actionCount*, checkRecords*:int
  toastSerial*:uint64
  toasts*:array[MaxGalleryToasts,ToastItem]
  toastCount*:int
  openedRule*, activeTab*, sidePage*, activeTool*, settingPage*, stepId*:string
  navDraft*, density*, savedDensity*, stepDraft*, navError*:string
  disclosureOpen*, lineNumbers*, sidebarOpen*, gridTool*, connected*:bool
  navNotify*, savedNotify*, stepComplete*, rejectNav*:bool
  splitRatio*:int
  dataReject*,dataFilter*,virtualLast*:bool
  listId*,treeId*,virtualId*,dataStatus*:string
  listMode*,standalonePage*,tablePage*:int
  standaloneJump*,tableJump*:string
  tableSort*:SortOrder
  tableSelected*:seq[string]
  treeNodes*:seq[TreeEntry]
  treeSerial*,virtualSerial*:uint64
  messages*:seq[MessageEntry]
  messageSerial*,tailSerial*:uint64
  unread*:int
  history*:MessageHistory
  refuseHistory*:bool
  composer*:string
  questions*:QuestionnaireState
  submitted*:seq[QuestionAnswer]
  submitToken*,questionSerial*:uint64
  questionReject*,questionReadOnly*,questionDisabled*:bool
  questionnaireNotice*:string
  documentBody*,documentQuery*,documentLink*,documentNote*:string
  documentSelection*:Option[TextRange]
  documentFolds*:seq[int]
  documentReset*:uint64
  markdown*,documentReadOnly*,documentReject*,ignoreSearchCase*,unchangedDiff*:bool
  chartKind*:ChartKind
  showChartData*:bool
  speechEnabled*,speechReject*:bool
  speechPin*:Option[SpeechPin]
  speechAccepted*,speechPartial*:string
  speechPhase*:SpeechPhase
  speechConfidence*:Option[SpeechConfidence]
  dockLayout*,gridLayout*:WorkspaceLayout
  workspaceDraft*,workspaceSource*,workspaceNote*:string
  workspaceSelection*:Option[TextRange]
  workspaceReject*,workspaceLocked*:bool
  carouselId*,carouselDraft*:string
  carouselPlaying*,carouselLoop*,carouselReject*,carouselDisabled*:bool

proc snapshotGallery*(m:GalleryModel):GalleryModel =
  result=m
  result.tableSelected= @[]
  for id in m.tableSelected:result.tableSelected.add(id)
  result.treeNodes= @[]
  for entry in m.treeNodes:result.treeNodes.add(entry)
  result.messages= @[]
  for row in m.messages:result.messages.add(row)
  result.questions.answers= @[]
  for a in m.questions.answers:result.questions.answers.add(a)
  result.submitted= @[]
  for a in m.submitted:result.submitted.add(a)
  result.documentFolds= @[]
  for key in m.documentFolds:result.documentFolds.add(key)

const InitialDocument* = """{
  "name": "组件主题",
  "accent": "#245DE7",
  "layout": {
    "radius": 6,
    "columns": [1, 2, 3],
    "enabled": true
  }
}
"""

proc initialModel*(): GalleryModel =
  GalleryModel(category:"基础",demo:"button",check:CheckState.mixed,
    dockLayout:WorkspaceLayout(dock: @[
      DockNode(kind:DockKind.horizontal,first:1,second:2,ratio:530),
      DockNode(tabs: @["notes","guide"],active:"notes"),
      DockNode(tabs: @["source"],active:"source")]),
    gridLayout:WorkspaceLayout(kind:WorkspaceKind.grid,rows:2,cols:3,gap:8,cells: @[
      GridSlot(id:"notes",rowSpan:1,colSpan:1),
      GridSlot(id:"source",col:1,rowSpan:2,colSpan:1),
      GridSlot(id:"guide",row:1,col:2,rowSpan:1,colSpan:1)]),
    workspaceDraft:"可继续编辑的本地草稿",workspaceSource:"{\n  \"panel\": \"独立内容\"\n}\n",
    documentBody:InitialDocument,documentQuery:"radius",markdown:true,carouselId:"overview",
    radio:"normal",editor:"设计评审：请检查标题、说明与长中文换行。\n可选中一段文字并撤销。",
    acceptP2:true,loading:true,percent:68,attachmentPresent:true,
    quantityDraft:"3",quantity:some(3),scale:65,stars:3,
    dateDraft:"2026-11-22",pickedDate:some(CivilDate(year:2026,month:11,day:22)),
    shownDay:CivilDate(year:2026,month:11,day:22),clockDraft:"09:30",clock:some(34200),
    sheetName:"草稿工作区",sheetDraft:"草稿工作区",recent:true,sheetRecent:true,
    openedRule:"sizes",activeTab:"overview",sidePage:"overview",activeTool:"select",settingPage:"appearance",
    stepId:"template",sidebarOpen:true,connected:true,density:"标准",savedDensity:"标准",navNotify:true,savedNotify:true,
    splitRatio:420,tableSelected: @["theme"],treeId:"root",submitToken:1,questionSerial:1,
    messages: @[
      MessageEntry(id:"initial-1",author:"系统记录",timestamp:"09:00",body:"项目已创建"),
      MessageEntry(id:"initial-2",author:"系统记录",timestamp:"09:04",body:"载入主题配置"),
      MessageEntry(id:"initial-3",author:"林知远",timestamp:"09:12",
        body:"导入三份设计资产。请查看狭窄窗口时的中文换行。\n这些消息由本地模型提供。"),
      MessageEntry(id:"initial-4",author:"我",timestamp:"09:18",body:"浅色和深色稿都准备好了。",
        direction:MessageDirection.outgoing,status:MessageStatus.sent),
      MessageEntry(id:"initial-5",author:"林知远",timestamp:"09:21",body:"已复核输入、选区和清单。")],
    treeNodes: @[TreeEntry(id:"root",label:"leaf-preview",load:TreeLoad.loaded,expanded:true),
      TreeEntry(id:"tokens",parent:"root",label:"tokens",load:TreeLoad.loaded,expanded:true),
      TreeEntry(id:"colors",parent:"tokens",label:"colors.json"),
      TreeEntry(id:"readme",parent:"root",label:"README.md"),
      TreeEntry(id:"examples",parent:"root",label:"examples",load:TreeLoad.unloaded),
      TreeEntry(id:"private",parent:"root",label:"受保护目录",disabled:true)],
    otp:"27",colorDraft:"#245DE7FF",color:Rgba8(r:0x24,g:0x5d,b:0xe7,a:255))

proc selectDemo*(m: GalleryModel, id: string): GalleryModel =
  result=m
  result.demo=id
  if id!=m.demo:
    result.workspaceOpen=false
    result.searchOpen=false
    result.dateOpen=false
    result.p3ReadOnly=false
    result.p3Disabled=false
    result.dialogOpen=false
    result.popoverOpen=false
    result.sheetOpen=false
    result.toasts=default(array[MaxGalleryToasts,ToastItem])
    result.toastCount=0
    result.navError=""
    if m.demo=="carousel":result.carouselPlaying=false
    if (m.demo=="speech" and id!="speech") or (m.demo!="speech" and id=="speech"):
      result.speechPhase=SpeechPhase.unauthorized
      result.speechPartial=""
    if m.demo=="message-scroller":
      result.history.state=MessageHistoryState.ready
      result.unread=0

proc removeToast*(m:var GalleryModel,index:int) =
  if index<0 or index>=m.toastCount:return
  for i in index..<m.toastCount-1:m.toasts[i]=m.toasts[i+1]
  dec m.toastCount
  m.toasts[m.toastCount]=ToastItem()

proc requestCheck*(m: GalleryModel, requested: CheckState): GalleryModel =
  result=m
  if result.acceptChecks: result.check=requested

proc requestRadio*(m: GalleryModel, value: string): GalleryModel =
  result=m
  if m.acceptP2 and value in ["normal","compact"]:result.radio=value

proc requestToggle*(m: GalleryModel, value: bool): GalleryModel =
  result=m
  if m.acceptP2:result.pressed=value

proc requestAttachment*(m: GalleryModel, present: bool): GalleryModel =
  result=m
  if present or not m.protectAttachment:result.attachmentPresent=present

proc editDraft*(m: GalleryModel, value: string): GalleryModel =
  result=m
  result.draft=value

proc submitDraft*(m: GalleryModel): GalleryModel =
  result=m
  if m.draft.len==0 or unicode.isSpace(m.draft):
    result.error="名称不能为空。"
  else:
    result.saved=m.draft
    result.error=""

proc cancelDraft*(m: GalleryModel): GalleryModel =
  result=m
  result.draft=m.saved
  result.error=""
  inc result.reset
