## Message data and decisions over actual DIP row boxes; owns no viewport.
import std/[sets,tables,unicode]

const
  MaxMessages* = 256
  MaxMessageBytes* = 256*1024
  NearMessageTailDip* = 24.0

type
  MessageDirection* {.pure.} = enum incoming, outgoing
  MessageStatus* {.pure.} = enum received, pending, sent, failed
  MarkerState* {.pure.} = enum done, current, upcoming, failed
  MessageEntry* = object
    id*, author*, timestamp*, body*:string
    direction*:MessageDirection
    status*:MessageStatus
  MessageHistoryState* {.pure.} = enum ready, loading, failed, exhausted
  MessageHistory* = object
    state*:MessageHistoryState
    generation*:uint64 ## Monotonic, not reused across lives of the owner.
  MessageHistoryRequest* = object
    beforeId*:string
    generation*:uint64
  MessageHistoryGate* = ref object
    issued:MessageHistoryRequest
    closed:bool
  MessageBox* = object
    id*:string
    y*,height*:float64
  MessagePosition* = object
    offset*:float64
    unread*:seq[string]

func readable*(value:string,maxBytes:int,empty=false):bool =
  value.len<=maxBytes and '\0' notin value and validateUtf8(value)== -1 and
    (empty or (value.len>0 and not unicode.isSpace(value)))

func validateMessage*(m:MessageEntry) =
  if not readable(m.id,128) or not readable(m.author,256) or
      not readable(m.timestamp,96) or not readable(m.body,8192,true):
    raise newException(ValueError,"invalid message ID, author, timestamp or body")

func validateMessages*(messages:openArray[MessageEntry]) =
  if messages.len>MaxMessages:raise newException(ValueError,"message window exceeds 256 entries")
  var ids:HashSet[string]
  var size=0
  for m in messages:
    validateMessage(m)
    if m.id in ids:raise newException(ValueError,"duplicate message id")
    ids.incl(m.id)
    size+=m.id.len+m.author.len+m.timestamp.len+m.body.len
    if size>MaxMessageBytes:raise newException(ValueError,"message window exceeds 256 KiB")

proc newMessageHistoryGate*():MessageHistoryGate = MessageHistoryGate()

func awaitingHistoryDecision*(gate:MessageHistoryGate,current:MessageHistory):bool =
  gate!=nil and not gate.closed and current.generation<gate.issued.generation

func canRequestHistory*(gate:MessageHistoryGate,current:MessageHistory):bool =
  gate!=nil and not gate.closed and not gate.awaitingHistoryDecision(current) and
    current.generation<high(uint64) and current.state in {MessageHistoryState.ready,MessageHistoryState.failed}

proc beginHistory*(gate:MessageHistoryGate,current:MessageHistory,beforeId:string):MessageHistoryRequest =
  if not gate.canRequestHistory(current):return
  result=MessageHistoryRequest(beforeId:beforeId,generation:current.generation+1)
  gate.issued=result

proc settleHistory*(gate:MessageHistoryGate,current:var MessageHistory,
    receipt:MessageHistoryRequest,accept:bool):bool =
  ## Publish this updated model even on refusal. A ready/failed refusal keeps
  ## its content and status, but acknowledges the consumed generation.
  if not gate.awaitingHistoryDecision(current) or receipt!=gate.issued or
      current.state notin {MessageHistoryState.ready,MessageHistoryState.failed} or
      receipt.generation!=current.generation+1:return false
  current.generation=receipt.generation
  if accept:current.state=MessageHistoryState.loading
  true

func acceptsHistory*(gate:MessageHistoryGate,current:MessageHistory,generation:uint64):bool =
  gate!=nil and not gate.closed and generation!=0 and gate.issued.generation==generation and
    current.state==MessageHistoryState.loading and current.generation==generation

proc closeHistoryGate*(gate:MessageHistoryGate) =
  if gate!=nil:gate.closed=true

func nearMessageTail*(offset,range:float64):bool =
  range-offset<=NearMessageTailDip

proc placeMessages*(oldRows,newRows:openArray[MessageBox],oldOffset,oldRange,newRange:float64,
    unread:openArray[string],protectFocus,jump:bool):MessagePosition =
  if newRows.len==0:return
  if not jump and oldRange==newRange and oldRows==newRows:
    result.offset=oldOffset
    if not nearMessageTail(oldOffset,oldRange):result.unread= @unread
    return
  var newIndex:Table[string,int]
  var oldIds:HashSet[string]
  var afterLastSurvivor=0
  for i,row in newRows:newIndex[row.id]=i
  var index= -1
  for i,row in oldRows:
    oldIds.incl(row.id)
    if index<0 and row.y+row.height>oldOffset:index=i
    if row.id in newIndex:afterLastSurvivor=max(afterLastSurvivor,newIndex[row.id]+1)
  if jump or (not protectFocus and nearMessageTail(oldOffset,oldRange)):
    return MessagePosition(offset:newRange)
  if oldRows.len>0 and index<0:index=oldRows.high
  var target= -1
  var delta=0.0
  if index>=0:
    let prior=oldRows[index]
    if prior.id in newIndex:
      target=newIndex[prior.id]
      delta=oldOffset-prior.y
    else:
      # Prefer a following surviving row, then the closest preceding row.
      for i in index+1..<oldRows.len:
        if oldRows[i].id in newIndex:target=newIndex[oldRows[i].id];break
      if target<0 and index>0:
        for i in countdown(index-1,0):
          if oldRows[i].id in newIndex:target=newIndex[oldRows[i].id];break
  if target>=0:
    let row=newRows[target]
    result.offset=clamp(row.y+min(delta,max(0.0,row.height-0.01)),0.0,newRange)
  if nearMessageTail(result.offset,newRange):return
  let previous=toHashSet(unread)
  for i,row in newRows:
    # No survivors means a replacement/initial hydration, not an inferred append.
    if row.id in previous or (afterLastSurvivor>0 and i>=afterLastSurvivor and row.id notin oldIds):
      result.unread.add(row.id)
