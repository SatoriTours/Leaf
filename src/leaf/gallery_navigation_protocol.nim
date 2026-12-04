import std/[math,sets]
import ./gallery_action_protocol

const
  MaxGalleryChoices* = 32
  SplitGripDip* = 12.0
  ToolbarMinButtonDip* = 72.0
  ToolbarButtonHeightDip* = 34.0
  ToolbarViewportDip* = 126.0
  ToolbarGapDip* = 6.0

type
  NavigationChoice* = object
    id*,label*,group*:string
    disabled*:bool
  StepChoice* = object
    id*,label*:string
    disabled*,complete*:bool
  SplitSpec* = object
    ratio*,minimum*,maximum*,leftMin*,rightMin*:int
  SplitSizes* = tuple[left,grip,right:float64]
  ToolbarPlan* = object
    columns*:int
    cellWidth*,height*:float64

func choiceIndex*(items:openArray[NavigationChoice],id:string):int =
  for i,item in items:
    if item.id==id:return i
  -1

func choiceReason*(items:openArray[NavigationChoice],selected:string,allowEmpty=false):string =
  if items.len notin 1..MaxGalleryChoices:return "navigation requires 1..32 items"
  var ids:HashSet[string]
  for item in items:
    if not boundedName(item.id,128) or not boundedName(item.label,512) or item.group.len>128 or '\0' in item.group:
      return "invalid navigation item"
    if item.id in ids:return "duplicate navigation identity"
    ids.incl(item.id)
  if selected.len==0 and allowEmpty:return ""
  let index=choiceIndex(items,selected)
  if index<0 or items[index].disabled:return "selected navigation item must exist and be enabled"

func moveChoice*(items:openArray[NavigationChoice],current,direction:int):int =
  if items.len==0 or direction==0:return -1
  let step=if direction<0: -1 else:1
  var index=if current in 0..<items.len:current else:(if step>0: -1 else:items.len)
  for i in 0..<items.len:
    index=(index+step+items.len) mod items.len
    if not items[index].disabled:return index
  -1

func mayVisit*(items:openArray[StepChoice],current,target:int,jump=false):bool =
  if current notin 0..<items.len or target notin 0..<items.len or
      current==target or items[target].disabled:return false
  if target<current:return true
  if not jump and target!=current+1:return false
  # Caller may have restored a current step past an unfinished prerequisite.
  # A later forward request must never increase that gap. Disabled is not done.
  for i in 0..<target:
    if not items[i].complete:return false
  true

func planToolbar*(count:int,width:float64):ToolbarPlan =
  if count notin 1..MaxGalleryChoices or width<0 or
      classify(width) in {fcNan,fcInf,fcNegInf}:return
  # Cap before float -> int; use a single full-width cell below the normal
  # minimum, instead of dividing an already narrow row among actions.
  let columns=if width>=float64(count)*(ToolbarMinButtonDip+ToolbarGapDip)-ToolbarGapDip:count
    else:max(1,int((width+ToolbarGapDip)/(ToolbarMinButtonDip+ToolbarGapDip)))
  let rows=(count+columns-1) div columns
  ToolbarPlan(columns:columns,cellWidth:(width-float64(columns-1)*ToolbarGapDip)/float64(columns),
    height:float64(rows)*ToolbarButtonHeightDip+float64(rows-1)*ToolbarGapDip)

func validSplit*(spec:SplitSpec):bool =
  spec.minimum in 1..998 and spec.maximum in (spec.minimum+1)..999 and
    spec.ratio in spec.minimum..spec.maximum and spec.leftMin in 0..4096 and spec.rightMin in 0..4096

func planSplit*(spec:SplitSpec,width:float64):SplitSizes =
  if not validSplit(spec) or classify(width) in {fcNan,fcInf,fcNegInf} or width<=0:return
  let grip=min(SplitGripDip,width)
  let available=width-grip
  let sum=spec.leftMin+spec.rightMin
  let left=if available<float64(sum):
      available*float64(spec.leftMin)/float64(sum)
    else:clamp(available*float64(spec.ratio)/1000.0,float64(spec.leftMin),available-float64(spec.rightMin))
  (left,grip,available-left)
