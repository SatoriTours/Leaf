import std/[strutils, algorithm]
import ../ui

type
  Side = enum
    incoming, outgoing
  Message = object
    id: int
    side: Side
    sender, body, time: string
  Conversation = ref object
    title, draft: string
    messages: seq[Message]
    nextId, unread, revision: int
    muted: bool
  Chat* = ref object
    threads: array[12, Conversation]
    active, offset, epoch: int
    renderAll, newestFirst: bool
    sourceSignature: tuple[active, revision: int, newest: bool]
    sourceNode: Node
    model*: State[Chat]

proc refreshChatCache(state: var Chat)

proc snapshotChat*(state: Chat): Chat =
  result = Chat(active: state.active, offset: state.offset, epoch: state.epoch,
    renderAll: state.renderAll, newestFirst: state.newestFirst,
    sourceSignature: state.sourceSignature, sourceNode: state.sourceNode)
  for i in 0..<state.threads.len:
    let source = state.threads[i]
    if source == nil: continue
    var copy = Conversation(title: source.title, draft: source.draft,
      nextId: source.nextId, unread: source.unread, revision: source.revision,
      muted: source.muted)
    for message in source.messages: copy.messages.add(message)
    result.threads[i] = copy

proc editModel(model: State[Chat], change: proc(v: var Chat)) =
  discard model.update(proc(current: Chat): Chat =
    result = current
    change(result)
    refreshChatCache(result))

proc edit*(state: Chat, change: proc(v: var Chat)) =
  editModel(state.model, change)
const
  Titles = ["产品设计组", "研发讨论", "林晓", "周然",
    "发布协调", "陈宁", "用户研究", "设计评审", "测试反馈",
    "产品灵感", "许安", "团队公告"]
const
  Bodies = ["新版界面的布局已经整理好，大家可以看看。",
    "收到，我会重点检查中文输入和滚动体验。",
    "图表数据已更新，筛选条件仍然保留。",
    "这条消息用于观察大量聊天气泡的布局与换行。",
    "任务已经完成，稍后一起验收。",
    "今天的讨论记录已同步到工作区，欢迎补充意见。"]
const
  Limit = 1000
const
  Window = 50
proc floorDiv(value, divisor: int): int =
  result = value div divisor
  if value < 0 and value mod divisor != 0:
    dec result

proc positiveMod(value, divisor: int): int =
  ((value mod divisor) + divisor) mod divisor

proc message(id, chatId: int; side: Side; body = ""): Message =
  let minutes = 540 + id
  Message(id: id, side: side, sender:
    if side == outgoing:
      "我"
    else:
      ["林晓", "陈宁", "周然"][positiveMod(id + chatId, 3)]
  , body:
    if body.len == 0:
      Bodies[positiveMod(id + chatId, 6)]
    else:
      body
  , time: "07-" & align($(15 + floorDiv(minutes, 1440)), 2, '0') & " " &
      align($positiveMod(floorDiv(minutes, 60), 24), 2, '0') &
      ":" &
      align($positiveMod(minutes, 60), 2, '0'))

proc historyMessage(id, chatId: int): Message =
  message(id, chatId, if positiveMod(id, 5) == 0:
    outgoing
  else:
    incoming)

proc newChat*(messageCount = 80; renderAll = false): Chat =
  if messageCount < 1 or messageCount > Limit:
    fail("unsupported chat size")
  result = Chat(active: 1, renderAll: renderAll, newestFirst: true)
  for i, name in Titles:
    let count = if i == 0:
      messageCount
    else:
      20
    result.threads[i] = Conversation(title: name, nextId: count + 1)
    for id in 1 .. count:
      result.threads[i].messages.add(historyMessage(id, i + 1))
  result.refreshChatCache()

proc current(state: Chat): Conversation =
  state.threads[state.active - 1]

proc selectConversationInto(state: var Chat; id: int) =
  state.active = id
  state.offset = 0
  inc state.epoch
  state.current.unread = 0

proc appendMessagesInto(state: var Chat; id, count: int; side = incoming; body = "") =
  let thread = state.threads[id - 1]
  for number in thread.nextId ..< thread.nextId + count:
    thread.messages.add(message(number, id, side, body))
  if thread.messages.len > Limit:
    thread.messages = thread.messages[thread.messages.len - Limit ..^ 1]
  thread.nextId += count
  inc thread.revision
  if id == state.active:
    thread.unread = 0
    inc state.epoch
  else:
    thread.unread += count

proc selectConversation(state: Chat; id: int) =
  state.edit(proc(v: var Chat) = selectConversationInto(v, id))

proc appendMessages(state: Chat; id, count: int; side = incoming; body = "") =
  state.edit(proc(v: var Chat) = appendMessagesInto(v, id, count, side, body))

proc broadcastInto(state: var Chat) =
  for id in 1 .. Titles.len:
    state.appendMessagesInto(id, 1)

proc sendInto(state: var Chat) =
  let value = state.current.draft.strip
  if value.len == 0:
    return
  state.appendMessagesInto(state.active, 1, outgoing, value)
  state.current.draft = ""
  state.offset = 0

proc send(state: Chat) =
  state.edit(proc(v: var Chat) = sendInto(v))

proc receiveInto(state: var Chat; count: int) =
  state.appendMessagesInto(state.active, count)
  state.offset = 0

proc receive(state: Chat; count = 1) =
  state.edit(proc(v: var Chat) = receiveInto(v, count))

proc loadHistoryInto(state: var Chat) =
  let thread = state.current
  let count = min(200, Limit - thread.messages.len)
  if count == 0:
    return
  let first = thread.messages[0].id - count
  var earlier: seq[Message]
  for id in first ..< first + count:
    earlier.add(historyMessage(id, state.active))
  thread.messages = earlier & thread.messages
  inc thread.revision
  state.offset = min(state.offset + count, thread.messages.len - Window)

proc loadHistory(state: Chat) =
  state.edit(proc(v: var Chat) = loadHistoryInto(v))

proc stressInto(state: var Chat) =
  let thread = state.current
  thread.messages.setLen(0)
  for id in 1 .. Limit:
    thread.messages.add(historyMessage(id, state.active))
  thread.nextId = Limit + 1
  inc thread.revision
  state.offset = 0
  inc state.epoch

proc stress(state: Chat) =
  state.edit(proc(v: var Chat) = stressInto(v))

proc messageView(entry: Message; chatId: int): Node =
  let outgoing = entry.side == outgoing
  view:
    line:
      key: "message_" & $chatId & "_" & $entry.id
      styles: {"min_height": "90", "justify": (if outgoing: "end" else: "start")}
      stack:
        gap: 8
        styles: {"padding": "12", "min_height": "74", "width": "390", "radius": "12", "background": (if outgoing: "#1B4146" else: Background), "border_width": "1", "border_color": Border}
        text(entry.sender & " · " & entry.time & (if outgoing: " · 已送达" else: "")):
          styles: {"font_size": "11", "color": (if outgoing: Accent else: Muted)}
        text(entry.body):
          key: "message_body_" & $chatId & "_" & $entry.id
          styles: {"font_size": "13"}

proc refreshChatCache(state: var Chat) =
  if not state.renderAll: return
  let thread = state.current
  let signature = (state.active, thread.revision, state.newestFirst)
  if state.sourceNode != nil and state.sourceSignature == signature: return
  let chatId = state.active
  var messages = thread.messages
  if state.newestFirst:
    messages.reverse()
  var keys: seq[string]
  for entry in messages:
    keys.add("message_" & $chatId & "_" & $entry.id)
  proc buildMessage(i: int): Node =
    messageView(messages[i], chatId)
  state.sourceNode = view:
    virtualList:
      key: "message_list"
      keys: keys
      builder: buildMessage
      estimatedHeight: 100
      styles: {"height": "420", "min_height": "420", "width": "full", "gap": "10"}
  state.sourceSignature = signature

type
  ConversationItemProps = object
    model: State[Chat]
    id: int
    title, draft: string
    unread: int
    active: bool
  ConversationPanelProps = object
    chat: Chat
  ThreadHeaderProps = object
    model: State[Chat]
    title: string
    loadDisabled, olderDisabled, latestDisabled: bool
  ChatComposerProps = object
    model: State[Chat]
    draft: string
    newestFirstHint: bool
  ChatDetailsTailProps = object
    model: State[Chat]
    renderAll, newestFirst, muted: bool

proc sameConversations(a, b: Chat): bool =
  if a.active != b.active: return false
  for i in 0 ..< a.threads.len:
    let x = a.threads[i]
    let y = b.threads[i]
    if (x == nil) != (y == nil): return false
    if x != nil:
      if x.title != y.title or x.unread != y.unread or x.draft != y.draft:
        return false
  true

let ChatPageHeader = memo(defineComponent[int, int]("ChatPageHeader",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    host(stack(@[title("团队即时聊天", size = 28),
      label("多会话、消息气泡、未读计数与历史数据，模拟高频消息更新。")], "", 8))
  ), proc(a, b: int): bool = true)

let ChatActionBar = memo(defineComponent[Chat, int]("ChatActionBar",
  proc(ctx: MountContext, p: Chat): int = 0,
  proc(ctx: ComponentContext, p: Chat, m: int): UiDescription =
    let bar = view:
      line:
        gap: 8
        button("模拟收到消息"):
          key: "chat_incoming"
          variant: "outline"
          onClick(e): editModel(p.model, proc(v: var Chat) = receiveInto(v, 1))
        button("注入 100 条"):
          key: "chat_batch"
          onClick(e): editModel(p.model, proc(v: var Chat) = receiveInto(v, 100))
        button("1000 条压力数据"):
          key: "chat_stress"
          variant: "outline"
          onClick(e): editModel(p.model, proc(v: var Chat) = stressInto(v))
        button("模拟群广播"):
          key: "chat_broadcast"
          variant: "ghost"
          onClick(e): editModel(p.model, proc(v: var Chat) = broadcastInto(v))
    host(bar)
  ), proc(a, b: Chat): bool = a.model == b.model)

let ConversationItem = memo(defineComponent[ConversationItemProps, int]("ChatConversationItem",
  proc(ctx: MountContext, p: ConversationItemProps): int = p.id,
  proc(ctx: ComponentContext, p: ConversationItemProps, m: int): UiDescription =
    let card = view:
      stack:
        key: "conversation_card_" & $p.id
        gap: 6
        styles: {"min_height": "70"}
        button(p.title):
          key: "conversation_" & $p.id
          variant: (if p.active: "primary" else: "ghost")
          styles: {"width": "full"}
          onClick(e): editModel(p.model, proc(v: var Chat) =
            selectConversationInto(v, p.id))
        line:
          gap: 6
          label("未读")
          text($p.unread):
            key: "unread_" & $p.id
            styles: {"font_size": "11", "color": (if p.unread > 0: Accent else: Muted)}
          text((if p.draft.len == 0: "" else: "草稿")):
            styles: {"font_size": "10", "color": "#FBBF24"}
    host(card)
  ), proc(a, b: ConversationItemProps): bool =
    a.id == b.id and a.title == b.title and a.draft == b.draft and
      a.unread == b.unread and a.active == b.active and a.model == b.model)

let ConversationPanel = memo(defineComponent[ConversationPanelProps, int]("ChatConversationPanel",
  proc(ctx: MountContext, p: ConversationPanelProps): int = 0,
  proc(ctx: ComponentContext, p: ConversationPanelProps, m: int): UiDescription =
    let state = p.chat
    var conversations: seq[UiDescription]
    for id in 1 .. Titles.len:
      let entry = state.threads[id - 1]
      conversations.add(component(ConversationItem, ConversationItemProps(
        model: state.model, id: id, title: entry.title, draft: entry.draft,
        unread: entry.unread, active: state.active == id),
        key = "conv_" & $id))
    let list = stack(conversations, "conversation_list", 12,
      style({"flex_grow": "1", "min_height": "0", "overflow": "scroll"}))
    card(@[host(title("会话 / " & $Titles.len, size = 16)), host(separator()), list],
      "conversations", style({"width": "166", "min_width": "166",
        "height": "660", "padding": "12", "gap": "12"}))
  ), proc(a, b: ConversationPanelProps): bool =
    sameConversations(a.chat, b.chat) and a.chat.model == b.chat.model)

let ThreadHeader = memo(defineComponent[ThreadHeaderProps, int]("ChatThreadHeader",
  proc(ctx: MountContext, p: ThreadHeaderProps): int = 0,
  proc(ctx: ComponentContext, p: ThreadHeaderProps, m: int): UiDescription =
    let header = view:
      stack:
        styles: {"gap": "16"}
        line:
          gap: 8
          title(p.title):
            key: "chat_title"
            size: 17
          tag("本地模拟"):
            variant: "info"
        line:
          gap: 8
          button("加载 200 条历史"):
            key: "chat_load"
            variant: "ghost"
            disabled: p.loadDisabled
            onClick(e): editModel(p.model, proc(v: var Chat) = loadHistoryInto(v))
          button("更早消息"):
            key: "chat_older"
            variant: "ghost"
            disabled: p.olderDisabled
            onClick(e): editModel(p.model, proc(v: var Chat) =
              v.offset = min(v.offset + Window, v.current.messages.len - Window))
          button("最新"):
            key: "chat_latest"
            variant: "outline"
            disabled: p.latestDisabled
            onClick(e): editModel(p.model, proc(v: var Chat) =
              (v.offset = 0; inc v.epoch))
        separator()
    host(header)
  ), proc(a, b: ThreadHeaderProps): bool =
    a.title == b.title and a.loadDisabled == b.loadDisabled and
      a.olderDisabled == b.olderDisabled and a.latestDisabled == b.latestDisabled and
      a.model == b.model)

let ChatComposer = memo(defineComponent[ChatComposerProps, int]("ChatComposer",
  proc(ctx: MountContext, p: ChatComposerProps): int = 0,
  proc(ctx: ComponentContext, p: ChatComposerProps, m: int): UiDescription =
    let editor = input(p.draft,
      proc(e: Event) = editModel(p.model, proc(v: var Chat) = v.current.draft = e.value),
      key = "chat_draft", placeholder = "输入消息，Enter 发送", styles = grow(),
      onSubmit = proc(e: Event) = editModel(p.model, proc(v: var Chat) = sendInto(v)))
    let send = button("发送",
      proc(e: Event) = editModel(p.model, proc(v: var Chat) = sendInto(v)),
      key = "chat_send", disabled = p.draft.strip.len == 0)
    let hint = if p.newestFirstHint:
      "最新消息置顶，方便观察注入结果。"
    else:
      "按时间正序显示，可滚动查看。"
    host(stack(@[line(@[editor, send], "", 8), label(hint)], "", 16))
  ), proc(a, b: ChatComposerProps): bool =
    a.draft == b.draft and a.newestFirstHint == b.newestFirstHint and a.model == b.model)

let ChatDetailsHead = memo(defineComponent[int, int]("ChatDetailsHead",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    host(stack(@[title("会话信息", size = 16), label("历史消息总数")], "", 18))
  ), proc(a, b: int): bool = true)

let ChatDetailsRangeLabel = memo(defineComponent[int, int]("ChatDetailsRangeLabel",
  proc(ctx: MountContext, p: int): int = p,
  proc(ctx: ComponentContext, p: int, m: int): UiDescription =
    host(label("当前数据范围"))
  ), proc(a, b: int): bool = true)

let ChatDetailsTail = memo(defineComponent[ChatDetailsTailProps, int]("ChatDetailsTail",
  proc(ctx: MountContext, p: ChatDetailsTailProps): int = 0,
  proc(ctx: ComponentContext, p: ChatDetailsTailProps, m: int): UiDescription =
    let tail = view:
      stack:
        gap: 18
        separator()
        switch("完整数据 / 虚拟列表", p.renderAll):
          key: "chat_full"
          onChange(e): editModel(p.model, proc(v: var Chat) =
            (v.renderAll = e.checked; v.offset = 0))
        checkbox("最新在上", p.newestFirst):
          key: "chat_newest"
          onChange(e): editModel(p.model, proc(v: var Chat) =
            (v.newestFirst = e.checked; inc v.epoch))
        switch("免打扰", p.muted):
          key: "chat_mute"
          onChange(e): editModel(p.model, proc(v: var Chat) = v.current.muted = e.checked)
        separator()
        label("分页模式构建 50 条气泡；完整数据模式仅按视口构建，长消息保持实际高度。")
        label("每个会话最多保留 1000 条消息，草稿独立保存。")
    host(tail)
  ), proc(a, b: ChatDetailsTailProps): bool =
    a.renderAll == b.renderAll and a.newestFirst == b.newestFirst and
      a.muted == b.muted and a.model == b.model)

proc render*(state: Chat): UiDescription =
  let thread = state.current
  let start = max(thread.messages.len - state.offset - Window, 0)
  var shownCount = 0
  var rows: UiDescription
  if state.renderAll:
    shownCount = thread.messages.len
    if state.sourceNode == nil:
      fail("chat source is missing")
    let viewport = view:
      stack:
        key: "message_viewport_" & $state.active & "_" & $state.epoch
        styles: {"height": "420", "min_height": "420"}
        state.sourceNode
    rows = host(viewport)
  else:
    var shown = thread.messages[start ..< min(start + Window, thread.messages.len)]
    if state.newestFirst:
      shown.reverse()
    shownCount = shown.len
    var visible: seq[Node]
    for entry in shown:
      visible.add(messageView(entry, state.active))
    let list = view:
      stack:
        key: "message_list"
        gap: 10
        styles: {"height": "420", "min_height": "420", "overflow": "scroll"}
        children: visible
    rows = host(list)
  let threadChildren: seq[UiDescription] = @[
    component(ThreadHeader, ThreadHeaderProps(model: state.model,
      title: thread.title, loadDisabled: thread.messages.len >= Limit,
      olderDisabled: state.renderAll or start == 0,
      latestDisabled: state.offset == 0), key = "thread_header"),
    rows,
    host(separator()),
    component(ChatComposer, ChatComposerProps(model: state.model,
      draft: thread.draft, newestFirstHint: state.newestFirst), key = "composer")
  ]
  let threadCard = card(threadChildren, "chat_thread_" & $state.active,
    merged(grow(), style({"height": "660", "padding": "16", "gap": "12"})))
  let detailsChildren: seq[UiDescription] = @[
    component(ChatDetailsHead, 0, key = "details_head"),
    host(title($thread.messages.len, "chat_total", 32)),
    component(ChatDetailsRangeLabel, 0, key = "details_range_label"),
    host(title($shownCount, "chat_rendered", 24)),
    component(ChatDetailsTail, ChatDetailsTailProps(model: state.model,
      renderAll: state.renderAll, newestFirst: state.newestFirst,
      muted: thread.muted), key = "details_tail")
  ]
  let detailsCard = card(detailsChildren, "chat_details",
    style({"width": "176", "min_width": "176", "gap": "18", "padding": "16"}))
  let contentRow = line(@[
    component(ConversationPanel, ConversationPanelProps(chat: state), key = "conversations"),
    threadCard,
    detailsCard
  ], "", 12, style({"min_height": "660"}))
  let content: seq[UiDescription] = @[
    component(ChatPageHeader, 0, key = "header"),
    component(ChatActionBar, state, key = "actions"),
    contentRow,
    host(label("消息与未读状态均为本地模拟；加载历史或切换顺序可以观察不同位置的更新。"))
  ]
  hostShell(column(@[], "", merged(style({"width": "full", "gap": "12"}),
    style({"padding": "32", "height": "full", "min_height": "0",
      "overflow": "scroll", "color": Ink}))), @[
    hostShell(column(@[], "page_content", merged(style({"width": "full", "gap": "24"}),
      style({"min_height": "870"}))), content)])
