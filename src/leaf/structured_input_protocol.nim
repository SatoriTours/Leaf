## Shared exact-decimal and slider range decisions.
import std/options

type
  DecimalRange* = object
    minimum*, maximum*, step*: int
    digits*: int
  NumberDraftKind* {.pure.} = enum invalid, empty, partial, value
  NumberDraft* = object
    kind*: NumberDraftKind
    units*: int

const
  StructuredUnitLimit* = 1_000_000_000
  DecimalScales = [1,10,100,1000,10000,100000,1000000]

type StructuredKey* {.pure.} = enum enter, up, down, first, last, escape, left, right,
  pageUp, pageDown
type StructuredKeys* {.pure.} = enum none, number, time, calendar, otp, search, command

proc validRange*(r:DecimalRange):bool =
  r.minimum>= -StructuredUnitLimit and r.maximum<=StructuredUnitLimit and
    r.minimum<r.maximum and r.step>0 and r.step<=r.maximum-r.minimum and
    (r.maximum-r.minimum) mod r.step==0 and r.digits in 0..6

proc acceptsNumber*(r:DecimalRange,units:int):bool =
  r.validRange and units in r.minimum..r.maximum and (units-r.minimum) mod r.step==0

proc rangePosition*(r:DecimalRange,units:int):int =
  ## Nearest lattice point, with ties going toward the maximum.
  if not r.validRange:return 0
  let offset=int64(clamp(units,r.minimum,r.maximum))-r.minimum
  r.minimum+int((offset+int64(r.step) div 2) div r.step)*r.step

proc parseNumberDraft*(r:DecimalRange,text:string):NumberDraft =
  if not r.validRange or text.len>24:return
  if text.len==0:return NumberDraft(kind:NumberDraftKind.empty)
  var negative, decimal:bool
  var magnitude:int64
  var fraction, count:int
  for i,c in text:
    if i==0 and c in {'-','+'}:negative=c=='-'
    elif c=='.' and not decimal and r.digits>0:decimal=true
    elif c in {'0'..'9'}:
      if decimal:
        inc fraction
        if fraction>r.digits:return
      inc count
      magnitude=magnitude*10+ord(c)-ord('0')
      if magnitude>StructuredUnitLimit:return
    else:return
  if count==0 or (decimal and fraction==0):return NumberDraft(kind:NumberDraftKind.partial)
  let units=magnitude*DecimalScales[r.digits-fraction]*(if negative: -1 else:1)
  if units < -StructuredUnitLimit or units>StructuredUnitLimit:return
  if r.acceptsNumber(int(units)):NumberDraft(kind:NumberDraftKind.value,units:int(units))
  else:NumberDraft()

proc moveNumber*(r:DecimalRange,value:Option[int],direction:int):int =
  if not r.validRange:return 0
  if value.isNone or not r.acceptsNumber(value.get):
    return if direction<0:r.maximum else:r.minimum
  int(clamp(int64(value.get)+int64(r.step)*clamp(direction,-1,1),int64(r.minimum),int64(r.maximum)))

proc formatNumber*(r:DecimalRange,value:int):string =
  if r.digits notin 0..6 or value < -StructuredUnitLimit or value>StructuredUnitLimit:return ""
  let s=DecimalScales[r.digits]
  let magnitude=abs(value)
  result=(if value<0:"-" else:"") & $(magnitude div s)
  if r.digits!=0:
    let fraction = $(s + magnitude mod s)
    result.add("." & fraction[1..^1])
