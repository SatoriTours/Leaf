## Pure selection and one-in-flight queue rules; no timers/native resources here.
import ./gallery_message_protocol

const
  MaxCarouselSlides* = 32
  MinCarouselInterval* = 500
  MaxCarouselInterval* = 60_000

type
  CarouselInfo* = object
    ids*:seq[string]
    active*:string
    playing*,loop*,disabled*:bool
    interval*:int
  CarouselAction* {.pure.} = enum previous,next,first,last,choose,start,pause,tick
  CarouselIntent* = object
    action*:CarouselAction
    fromId*,target*:string
  CarouselClaim* {.pure.} = enum refused, held, supersedesAuto
  CarouselButton* = object
    action*:CarouselAction
    target*:string
  CarouselGate* = object
    held*:bool
    automatic*:bool
    sequence*:uint64

func effectiveSlide*(ids:openArray[string],active:string):string =
  if ids.len>0:
    if active in ids:active else:ids[0]
  else:""

func validateCarousel*(info:CarouselInfo) =
  if info.ids.len>MaxCarouselSlides or info.active!=effectiveSlide(info.ids,info.active) or
      info.interval notin MinCarouselInterval..MaxCarouselInterval:
    raise newException(ValueError,"invalid carousel selection or interval")
  for i,id in info.ids:
    if not readable(id,128) or id in info.ids[0..<i]:
      raise newException(ValueError,"invalid or duplicate carousel key")

func targetIndex(info:CarouselInfo,delta:int):int =
  let i=info.ids.find(info.active)
  if i<0 or info.ids.len<=1:return -1
  let next=i+delta
  if next in 0..<info.ids.len:return next
  if info.loop:(next+info.ids.len) mod info.ids.len else: -1

func carouselIntent*(info:CarouselInfo,action:CarouselAction,target=""):CarouselIntent =
  let i=info.ids.find(info.active)
  if info.disabled or i<0:return
  var resolved= -1
  case action
  of CarouselAction.previous:resolved=targetIndex(info,-1)
  of CarouselAction.next:resolved=targetIndex(info,1)
  of CarouselAction.tick:
    if info.playing:resolved=targetIndex(info,1)
  of CarouselAction.first:resolved=0
  of CarouselAction.last:resolved=info.ids.high
  of CarouselAction.choose:resolved=info.ids.find(target)
  of CarouselAction.start:
    if not info.playing and targetIndex(info,1)>=0:return CarouselIntent(action:action,fromId:info.active)
    return
  of CarouselAction.pause:
    if info.playing:return CarouselIntent(action:action,fromId:info.active)
    return
  if resolved>=0 and resolved!=i:
    CarouselIntent(action:action,fromId:info.active,target:info.ids[resolved])
  else:CarouselIntent()

func canPlayCarousel*(info:CarouselInfo,interactive,focused,hovered,activeOwner:bool):bool =
  interactive and not focused and not hovered and activeOwner and
    carouselIntent(info,CarouselAction.tick).fromId!=""

proc claim*(gate:var CarouselGate,automatic:bool):CarouselClaim =
  if gate.held and (automatic or not gate.automatic):return CarouselClaim.refused
  result=if gate.held:CarouselClaim.supersedesAuto else:CarouselClaim.held
  gate=CarouselGate(held:true,automatic:automatic)

proc record*(gate:var CarouselGate,sequence:uint64) =
  if sequence==0:gate=CarouselGate()
  else:gate.sequence=sequence

proc settle*(gate:var CarouselGate,sequence:uint64) =
  if gate.held and gate.sequence==sequence:gate=CarouselGate()

func carouselDeadline*(now:uint64,interval:int):uint64 =
  let delay=uint64(max(0,interval))
  if now>high(uint64)-delay:high(uint64) else:now+delay

proc stopCarouselAlarm*(retire:bool,stop,retireHost:proc() {.closure,raises:[CatchableError].},
                        revoke:proc() {.closure,raises:[].}) =
  ## Retire only the alarm's independent host. Native calls, including BOOL
  ## failures, report by exception; the lease owns confirmation, not this policy.
  try:
    stop()
  except CatchableError as primary:
    revoke()
    try:
      retireHost()
    except CatchableError as cleanup:
      primary.msg.add("; carousel cleanup: " & cleanup.msg)
    raise primary
  if retire:
    try:
      retireHost()
    except CatchableError as cleanup:
      revoke()
      raise cleanup
