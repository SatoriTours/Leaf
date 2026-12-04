## Pure bounds and stable identities for the Gallery action components.
import std/[options,strutils,unicode,sets]

const
  MaxGalleryActions* = 64
  MaxGalleryToasts* = 6
  MaxToastMs* = 60_000

type
  ActionItem* = object
    id*,label*,group*:string
    disabled*:bool
  ActionRect* = tuple[x,y,width,height:int]
  ToastDismissal* {.pure.} = enum manual, timeout
  ToastItem* = object
    id*,text*:string
    generation*:uint64
    milliseconds*:int
  ToastTimer* = object
    generation*:uint64
    milliseconds*:int
    fallback*:string
  ToastCloseGate* = object
    generation, pendingSequence:uint64
    claimed, expired:bool
  MenuReceipt* = object
    trigger*,owner*,cookie*:uint
    binding*,revision*:uint64
    usable*:bool

func boundedName*(value:string,maximum:int):bool =
  value.len in 1..maximum and not unicode.isSpace(value) and '\0' notin value

func actionReason*(items:openArray[ActionItem]):string =
  if items.len>MaxGalleryActions:return "too many actions"
  var ids:HashSet[string]
  for item in items:
    if not boundedName(item.id,128) or not boundedName(item.label,256) or item.group.len>128 or '\0' in item.group:
      return "invalid action id, text or group"
    if item.id in ids:return "duplicate action id"
    ids.incl(item.id)

func matchingActions*(items:openArray[ActionItem],query:string):seq[ActionItem] =
  if query.len>4096:return
  let needle=unicode.toLower(strutils.strip(query))
  for item in items:
    if needle.len==0 or needle in unicode.toLower(item.label) or needle in unicode.toLower(item.group):
      result.add(item)

func actionAt*(items:openArray[ActionItem],id:string):Option[ActionItem] =
  for item in items:
    if item.id==id and not item.disabled:return some(item)

func rightDock*(owner,work:ActionRect,width:int):ActionRect =
  ## Callers supply desktop pixel rectangles converted from RECT with widened
  ## subtraction; use int64 for endpoint arithmetic.
  if min(min(owner.width,owner.height),min(work.width,work.height))<=0 or width<=0:return
  let left=max(owner.x,work.x)
  let top=max(owner.y,work.y)
  let right=min(int64(owner.x)+owner.width,int64(work.x)+work.width)
  let bottom=min(int64(owner.y)+owner.height,int64(work.y)+work.height)
  if right<=left or bottom<=top:return
  let size=min(int64(width),right-left)
  (int(right-size),top,int(size),int(bottom-top))

proc resetToast*(gate:var ToastCloseGate,generation:uint64) =
  if gate.generation!=generation:gate=ToastCloseGate(generation:generation)

func claimToast*(gate:var ToastCloseGate,generation:uint64,reason:ToastDismissal):bool =
  if generation==0 or gate.generation!=generation or gate.claimed or
      (reason==ToastDismissal.timeout and gate.expired):return false
  gate.claimed=true
  gate.expired=true # both entrances retire this generation's timer
  true

proc queueToast*(gate:var ToastCloseGate,sequence:uint64) =
  if sequence==0:gate.claimed=false
  gate.pendingSequence=sequence

proc settleToast*(gate:var ToastCloseGate,sequence:uint64) =
  if sequence!=0 and gate.pendingSequence==sequence:gate.queueToast(0)

func canCommitMenu*(before,after:MenuReceipt,shown,current:openArray[ActionItem],id:string):bool =
  before.usable and after.usable and before==after and shown==current and actionAt(current,id).isSome

func validToast*(item:ToastItem):bool =
  boundedName(item.id,128) and boundedName(item.text,2048) and item.generation>0 and
    (item.milliseconds==0 or item.milliseconds in 250..MaxToastMs)
