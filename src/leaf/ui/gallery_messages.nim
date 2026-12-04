## Named native text and measured, bounded message windows; no sources of I/O.
import std/[math,options,tables,unicode]
import ../[core,styles,gallery_message_protocol]
import ../ui as standard
import ./[avatar,icons]
export gallery_message_protocol

type
  HistoryRequest* = proc(request:MessageHistoryRequest) {.closure.}
  UnreadChanged* = proc(count:int) {.closure.}

proc reading(value,key:string,role=ReadingRole.messageBody):Node =
  core.ui(NodeKind.text,key=key,text=value,styles=style({"width":"full"}),
    attributes=style({"reading_role": $role}))

proc shown(body:string):string =
  if body.len==0 or unicode.isSpace(body):"（空消息）" else:body

proc directional(key:string,direction:MessageDirection,inner:seq[Node],messageId=""):Node =
  let outgoing=direction==MessageDirection.outgoing
  let contents=core.ui(NodeKind.column,key="surface",children=inner,
    styles=style({"width":"0","flex_grow":"4","padding":"3","gap":"0"}),
    attributes=style({"ui_role":"galleryBubble","ui_variant":(if outgoing:"secondary" else:"default")}))
  let lane=core.ui(NodeKind.column,key="lane",styles=style({"width":"0","flex_grow":"1"}))
  let minimum=core.ui(NodeKind.column,key="minimum",styles=style({"width":"0","height":"40"}))
  let row=if outgoing: @[minimum,lane,contents] else: @[minimum,contents,lane]
  var attrs:Styles
  if messageId!="":attrs=style({"ui_role":"galleryMessage","ui_message_id":messageId})
  core.ui(NodeKind.row,key=key,styles=style({"width":"full"}),attributes=attrs,children=row)

proc bubble*(body:string,direction=MessageDirection.incoming,key="bubble"):Node =
  if not readable(body,8192,true):fail("invalid message bubble body")
  directional(key,direction,@[reading(shown(body),"body")])

func statusCaption(status:MessageStatus):string =
  case status
  of MessageStatus.received:"已接收"
  of MessageStatus.pending:"发送中"
  of MessageStatus.sent:"已发送"
  of MessageStatus.failed:"发送失败"

proc message*(item:MessageEntry):Node =
  validateMessage(item)
  let header=(if item.direction==MessageDirection.outgoing:"发出 · " else:"收到 · ") & item.author &
    " · " & item.timestamp & " · " & statusCaption(item.status)
  directional(item.id,item.direction,@[reading(header,"caption",ReadingRole.messageCaption),reading(shown(item.body),"body")],item.id)

proc marker*(label:string,state:MarkerState,key="marker"):Node =
  if not readable(label,1024):fail("invalid marker label")
  let (glyph,description)=case state
    of MarkerState.done:(ButtonIcon.star,"已完成")
    of MarkerState.current:(ButtonIcon.dot,"当前")
    of MarkerState.upcoming:(ButtonIcon.chevronRight,"待处理")
    of MarkerState.failed:(ButtonIcon.info,"失败")
  let text=core.ui(NodeKind.text,key="label",text=label & " · " & description,
    attributes=style({"reading_role":"paragraph"}),styles=style({"width":"full"}))
  core.ui(NodeKind.row,key=key,children= @[icons.icon(glyph,description,"status-icon"),text],
    styles=style({"gap":"12","width":"full"}))

proc messageScroller*(label:string,messages:openArray[MessageEntry],unread:int,
    tailSerial:uint64,onTail:Callback,onUnread:UnreadChanged,
    history=MessageHistory(),historyGate:MessageHistoryGate=nil,onHistory:HistoryRequest=nil,
    key="messages",height=224.0):Node =
  validateMessages(messages)
  if not readable(label,256) or key.len==0 or unread notin 0..MaxMessages or
      classify(height) in {fcNan,fcInf,fcNegInf} or height<96 or height>960 or
      (history.state==MessageHistoryState.loading and history.generation==0) or
      (onHistory!=nil and historyGate==nil):
    fail("invalid message viewport or history state")
  var rows:seq[Node]
  for item in messages:rows.add(message(item))
  if rows.len==0:rows.add(reading("暂无消息","message-empty"))
  let viewport=standard.scrollArea(standard.scrollAreaContent(rows,"content"),height,"viewport")
  var attrs=viewport.attributes
  attrs["ui_message_tail"]= $tailSerial
  proc unreadEvent(e:Event) =
    if e.kind==change and e.unreadMessages.isSome and e.unreadMessages.get in 0..MaxMessages and onUnread!=nil:
      onUnread(e.unreadMessages.get)
  let body=core.ui(NodeKind.column,key=viewport.key,text=label,children=viewport.children,
    styles=viewport.styles,attributes=attrs,onChange=unreadEvent)
  var controls:seq[Node]
  let beforeId=if messages.len>0:messages[0].id else:""
  if onHistory!=nil:
    let available=historyGate.canRequestHistory(history)
    let caption=if historyGate.awaitingHistoryDecision(history):"等待历史请求确认"
      elif history.state==MessageHistoryState.loading:"加载中"
      elif history.state==MessageHistoryState.exhausted:"没有更早消息"
      elif not available:"历史加载不可用"
      elif history.state==MessageHistoryState.failed:"加载失败 · 重试"
      else:"加载更早消息"
    proc load(e:Event) =
      # A second native click captured in the old batch must not inherit the
      # next ready generation after a synchronous refusal and re-render.
      if e.kind!=click or not available or
          (e.historyGeneration.isSome and e.historyGeneration.get!=history.generation):return
      let receipt=historyGate.beginHistory(history,beforeId)
      if receipt.generation!=0:onHistory(receipt)
    let button=standard.button(caption,load,key="history",disabled=not available)
    var historyAttrs=button.attributes
    historyAttrs["ui_history_generation"]= $history.generation
    controls.add(core.ui(NodeKind.button,key=button.key,text=button.text,styles=button.styles,
      attributes=historyAttrs,disabled=button.disabled,onClick=load))
  let tail=if unread==0:"返回最新消息" else: $unread & " 条新消息 · 返回最新"
  controls.add(standard.button(tail,onTail,key="tail",disabled=onTail==nil))
  core.ui(NodeKind.column,key=key,children= @[body,
    core.ui(NodeKind.row,key="operations",children=controls,styles=style({"gap":"12","width":"full"}))],
    styles=style({"gap":"12","width":"full"}))
