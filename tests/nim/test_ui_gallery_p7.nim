import std/[math,options,strutils,tables,unicode,unittest]
import leaf
import leaf/[backend,host_protocol,native_layout,styles]
import leaf/backends/win32/capabilities
import leaf/ui/[gallery_messages,gallery_questionnaire]
import ../../examples/component_gallery/[main,model,catalog,message_examples]

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let item=child.find(key)
    if item!=nil:return item

proc fire(n:Node,key:string,e=Event(kind:click)) =
  let node=n.find(key)
  require node!=nil
  let callback=node.handler(e.kind)
  if callback!=nil:callback(e)

proc fire(r:Runtime,key:string,e=Event(kind:click)) =
  discard r.dispatch(key,e)

proc verify(node:MountedNode,theme:NativeTheme) =
  let p=normalizeHostProps(node.node,nativeStrict)
  discard checkTypedCapabilities(node.id,node.node.kind,p.normalized,win32Capabilities(theme),strict,
    overlay=p.overlay,select=p.select,popover=p.popover)
  for c in node.children:c.verify(theme)

proc demo(id:string):Runtime =
  var m=initialModel().selectDemo(id)
  for item in componentCatalog:
    if item.id==id:m.category=item.category
  newRuntime(galleryApplication(m))

proc geometry(n:Node,width:float64):Table[string,DipRect] =
  var entities:Table[NodeHandle,MountedEntity]
  proc walk(n:Node,parent:NodeHandle,index:int) =
    let id=NodeHandle(entities.len+1)
    entities[id]=MountedEntity(handle:id,parent:parent,index:index,kind:n.kind,props:normalizeProps(n),nodeId:n.key)
    for i,kid in n.children:walk(kid,id,i)
  walk(n,NoHandle,0)
  let measure:MeasureProc=proc(ent:MountedEntity,size:DipSize):DipSize =
    let len=unicode.runeLen(ent.props.accessibility.label.get(""))
    let line=if ent.props.control.readingRole==ReadingRole.messageCaption:16.0 else:18.0
    DipSize(width:size.width,height:max(1.0,ceil(float64(len)/max(1.0,size.width/9)))*line)
  var scope=initLayoutScope(entities,measure)
  let pref=scope.measureSubtree(NodeHandle(1),DipSize(width:width,height:1000))
  let box=DipRect(width:width,height:pref.height)
  for item in scope.layoutSubtree(NodeHandle(1),box,box):
    result[entities[item.handle].nodeId]=item.rect

suite "P7 public and managed gallery behavior":
  test "all five routes pass typed capabilities in both Gallery modes":
    for id in ["bubble","marker","message","message-scroller","questionnaire"]:
      let r=demo(id)
      try:
        r.find("gallery-root").verify(galleryLight)
        r.fire("window-theme")
        r.find("gallery-root").verify(galleryDark)
      finally:r.closeRuntime()

  test "message alignment and wrapped caption/body use real named text nodes":
    var data=MessageEntry(id:"m",author:"林知远",timestamp:"10:24",
      body:"很长的中文：状态与时间在窗体缩窄时仍呈现。\nplain-long-token-01234567890")
    let incoming=message(data)
    check incoming.find("caption").text.contains("林知远 · 10:24 · 已接收")
    let wide=incoming.geometry(420)
    let compact=incoming.geometry(100)
    check wide["surface"].x==0 and wide["m"].height>=40
    check compact["m"].height>wide["m"].height
    check compact["caption"].y+compact["caption"].height<=compact["body"].y
    data.direction=MessageDirection.outgoing
    data.status=MessageStatus.failed
    let outgoing=message(data)
    check outgoing.find("caption").text.contains("发出 · 林知远 · 10:24 · 发送失败")
    let right=outgoing.geometry(100)
    check right["surface"].x>0 and right["surface"].x+right["surface"].width<=100
    check bubble("　").find("body").text=="（空消息）"
    check bubble("<img src='example'>").find("body").text=="<img src='example'>"
    check marker("校对",MarkerState.current).find("label").text=="校对 · 当前"

  test "message viewport publishes one typed state and history callbacks are gated":
    let rows=[MessageEntry(id:"m",author:"我",timestamp:"10:24",body:"消息")]
    var requests:seq[MessageHistoryRequest]
    var counts:seq[int]
    let history=newMessageHistoryGate()
    let ask:HistoryRequest=proc(r:MessageHistoryRequest)=requests.add(r)
    let count:UnreadChanged=proc(n:int)=counts.add(n)
    proc view(state:MessageHistory,n=0):Node =
      messageScroller("历史",rows,n,0,nil,count,state,history,ask)
    let initial=view(MessageHistory())
    initial.fire("history");initial.fire("history")
    check requests== @[MessageHistoryRequest(beforeId:"m",generation:1)]
    let pending=view(MessageHistory(state:MessageHistoryState.loading,generation:1))
    pending.fire("history")
    let failed=view(MessageHistory(state:MessageHistoryState.failed,generation:1),2)
    failed.fire("history");failed.fire("history")
    check requests[^1].generation==2 and requests.len==2
    check failed.find("tail").text.contains("2 条新消息")
    initial.fire("viewport",Event(kind:change,value:"99"))
    initial.fire("viewport",Event(kind:change,unreadMessages:some(2)))
    check counts== @[2]
    expect ValueError:discard messageScroller("错误",@[rows[0],rows[0]],0,0,nil,nil)

  test "gallery history results only apply to the current attempt; callback uses stable viewport":
    let r=demo("message-scroller")
    defer:r.closeRuntime()
    let viewport=r.find("viewport").id
    r.fire("p7-history-refuse",Event(kind:change,checked:true))
    r.fire("history",Event(kind:click,historyGeneration:some(0'u64)))
    r.fire("history",Event(kind:click,historyGeneration:some(0'u64)))
    check normalizeProps(r.find("history").node).standardUi.get.historyGeneration==some(1'u64)
    check not r.find("history").node.disabled
    r.fire("p7-history-ok") # Refusal did not create a loading attempt or new rows.
    expect UiError:discard r.find("old-1-1")
    r.fire("p7-history-refuse",Event(kind:change,checked:false))
    r.fire("history",Event(kind:click,historyGeneration:some(1'u64)))
    check r.find("history").node.disabled
    r.fire("p7-history-error")
    check r.find("history").node.text.contains("重试")
    r.fire("history")
    r.fire("p7-batch")
    r.fire("p7-history-ok")
    check r.find("old-3-1").node.key=="old-3-1"
    check r.find("new-3").node.key=="new-3" and r.find("viewport").id==viewport
    r.fire("viewport",Event(kind:change,unreadMessages:some(3)))
    check r.find("tail").node.text.contains("3 条新消息")
    r.fire("tail")
    check normalizeProps(r.find("viewport").node).standardUi.get.messageTail==some(1'u64)

  test "independent questionnaire preserves all drafts, blocks holes and gates accepted or rejected snapshots":
    let schema=[
      Question(id:"who",label:"名称",kind:QuestionKind.text,required:true),
      Question(id:"how",label:"上手情况",kind:QuestionKind.choice,required:true,
        options: @[QuestionOption(id:"yes",label:"容易"),QuestionOption(id:"disabled",label:"禁用",disabled:true)]),
      Question(id:"age",label:"分钟",kind:QuestionKind.text,
        format:QuestionFormat.unsignedInteger,required:true)]
    var state:QuestionnaireState
    var requests:seq[QuestionChange]
    var token=1'u64
    var allow=false
    let gate=newQuestionnaireGate()
    let onRequest:QuestionnaireRequest=proc(change:QuestionChange)=
      requests.add(change)
      if change.action notin {QuestionAction.cancel,QuestionAction.reset} and
          (change.action!=QuestionAction.submit or allow):state=change.state
    proc view():Node =
      questionnaire("自定义问卷",schema,state,token,gate,onRequest,canCancel=true,canReset=true)
    view().fire("answer",Event(kind:change,composition:compositionUpdate,value:"尚未确认"))
    check requests.len==0
    view().fire("answer",Event(kind:submit,value:"　\t"))
    check state.page==0 and state.issue.id=="who" and state.answers[0].text=="　\t"
    view().fire("answer",Event(kind:change,value:"林"))
    view().fire("advance-question")
    check state.page==1
    view().fire("option-disabled",Event(kind:change,checked:true))
    view().fire("advance-question")
    check state.issue.id=="how"
    view().fire("option-yes",Event(kind:change,checked:true))
    view().fire("advance-question")
    check state.page==2
    view().fire("answer",Event(kind:change,value:"10"))
    view().fire("previous-question")
    view().fire("previous-question")
    view().fire("answer",Event(kind:change,value:""))
    state.page=2 # A caller-restored late page still cannot skip prerequisite validation.
    view().fire("advance-question")
    check state.page==0 and state.issue.id=="who"
    check answerFor(state.answers,schema[2]).text=="10"
    view().fire("answer",Event(kind:submit,value:"林知远"))
    view().fire("advance-question")
    check state.page==2
    let ready=view()
    let before=requests.len
    ready.fire("answer",Event(kind:submit,value:"10"))
    ready.fire("advance-question")
    view().fire("advance-question")
    check requests.len==before+1 and requests[^1].attempt==1
    check requests[^1].state.answers.len==3 and requests[^1].state.answers[0].text=="林知远"
    check state.answers[0].text=="林知远" # Refusing doesn't erase a draft or reset a page.
    ready.fire("reset-question")
    check requests[^1].action==QuestionAction.reset and state.page==2
    ready.fire("cancel-question")
    check requests[^1].action==QuestionAction.cancel and state.answers.len==3
    inc token
    allow=true
    view().fire("advance-question")
    check requests[^1].attempt==2 and answerFor(state.answers,schema[1]).choice=="yes"

  test "gallery questionnaire uses actual option controls and delivers four typed answers":
    let r=demo("questionnaire")
    defer:r.closeRuntime()
    r.fire("advance-question")
    check r.find("error").node.text.contains("必填")
    r.fire("answer",Event(kind:submit,value:"林"))
    r.fire("option-easy",Event(kind:change,checked:true))
    r.fire("advance-question")
    r.fire("option-input",Event(kind:change,checked:true))
    r.fire("advance-question")
    r.fire("answer",Event(kind:change,value:"12"))
    r.fire("p7-refuse",Event(kind:change,checked:true))
    r.fire("answer",Event(kind:submit,value:"12"))
    check r.find("p7-question-result").node.text.contains("拒绝")
    check r.find("answer").node.text=="12"
    r.fire("p7-refuse",Event(kind:change,checked:false))
    r.fire("p7-rearm")
    r.fire("advance-question")
    check r.find("p7-question-result").node.text.contains("4 个有稳定 ID 的答案")
