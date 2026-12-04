## Local, controlled OTP and RGBA form values. No OS clipboard or network APIs.
import std/[base64,options,strutils]
import ../[core,format_input_protocol]
import ../ui as standard
import ./[gallery,structured_input]

export format_input_protocol

type
  OtpRequest* = proc(value:string):bool {.closure.}
  OtpComplete* = proc(value:string) {.closure.}
  OtpInvalid* = proc(reason:string) {.closure.}
  ColorRequest* = proc(value:Rgba8) {.closure.}

proc otpInput*(label,value:string,length=6,onChange:OtpRequest=nil,onComplete:OtpComplete=nil,
    key="",error="",disabled=false,readOnly=false,onInvalid:OtpInvalid=nil):Node =
  checkName(label)
  if not validOtp(value,length):fail("OTP requires 1..12 ASCII digit slots and a fitting value")
  proc edit(e:Event) =
    if disabled or readOnly or e.composition notin {compositionNone,compositionEnd}:return
    if not validOtp(e.value,length):
      if onInvalid!=nil:onInvalid("请输入不超过 " & $length & " 位 ASCII 数字。")
      return
    if onChange!=nil and e.value!=value and onChange(e.value) and
        onComplete!=nil and completedOtp(value,e.value,length):
      onComplete(e.value)
  let field=structuredEdit(value,StructuredKeys.otp,edit,nil,
    key="otp-edit",placeholder= $length & " 位 ASCII 数字",
    disabled=disabled,invalid=error.len>0,readOnly=readOnly)
  var cells:seq[Node]
  for i in 0..<length:
    cells.add(core.ui(NodeKind.text,text=(if i<value.len: $value[i] else:"·"),
      styles=style({"width":"20","height":"20"})))
  var children= @[standard.label(label),field,
    core.ui(NodeKind.row,children=cells,styles=style({"width":"full","gap":"3"})),
    standard.fieldDescription("已输入 " & $value.len & " / " & $length & " 位")]
  if error.len>0:children.add(standard.fieldError(error))
  standard.field(children,key=key)

func checkerBitmap(color:Rgba8):string =
  ## An 8×8 opaque 24-bit BMP of the alpha-composited preview, no decoder IO.
  result=newString(54+8*8*3)
  proc put(bytes:var string,offset,value:int) =
    for i in 0..3:bytes[offset+i]=char((value shr (8*i)) and 255)
  result[0]='B';result[1]='M'
  put(result,2,result.len);put(result,10,54);put(result,14,40);put(result,18,8);put(result,22,8)
  result[26]=char(1);result[28]=char(24)
  for y in 0..7:
    for x in 0..7:
      let shade=if (x div 2+y div 2) mod 2==0:232'u8 else:152'u8
      let offset=54+(y*8+x)*3
      for i,channel in [color.b,color.g,color.r]:
        result[offset+i]=char(overChecker(channel,color.a,shade))

proc colorPicker*(label,draft:string,accepted:Rgba8,onDraft:Callback=nil,
    onAccept:ColorRequest=nil,onCancel:Callback=nil,key="",disabled=false,resetToken=0'u64):Node =
  checkName(label)
  let parsed=parseRgba(draft)
  let color=parsed.get(accepted)
  proc choose(e:Event) =
    let value=parseRgba(e.value)
    if not disabled and value.isSome and onAccept!=nil and e.composition in {compositionNone,compositionEnd}:
      onAccept(value.get)
  proc buttonAccept(e:Event) =
    choose(Event(kind:submit,value:draft))
  proc channel(name:string,index:int,value:uint8):Node =
    proc request(e:Event) =
      if disabled or onDraft==nil:return
      var units:int
      try:units=parseInt(e.value)
      except ValueError:return
      if units notin 0..255:return
      var next=color
      case index
      of 0:next.r=uint8(units)
      of 1:next.g=uint8(units)
      of 2:next.b=uint8(units)
      else:next.a=uint8(units)
      onDraft(Event(kind:change,value:formatRgba(next)))
    slider(name,0,255,1,int(value),request,key="channel-" & $index,disabled=disabled or onDraft==nil)
  let swatch=core.ui(NodeKind.text,key="rgba-preview",text="颜色预览 " & formatRgba(color),
    styles=style({"width":"80","height":"34"}),attributes=style({
      "ui_role":"galleryImage","ui_bitmap":encode(checkerBitmap(color)),"ui_image_fit":"cover"}))
  var children= @[standard.label(label),structuredEdit(draft,StructuredKeys.none,onDraft,choose,
    key="hex-edit",placeholder="#RRGGBBAA",disabled=disabled,invalid=parsed.isNone,resetToken=resetToken),swatch]
  for i,name in ["红","绿","蓝","透明度"]:
    let value=[color.r,color.g,color.b,color.a][i]
    children.add(standard.fieldDescription(name & " " & $value))
    children.add(channel(name,i,value))
  if parsed.isNone:children.add(standard.fieldError("请输入 #RRGGBB 或 #RRGGBBAA。"))
  children.add(core.ui(NodeKind.row,children= @[
    gallery.button("应用颜色",buttonAccept,key="apply-color",disabled=disabled or onAccept==nil or parsed.isNone),
    gallery.button("取消更改",onCancel,key="cancel-color",disabled=disabled or onCancel==nil)],
    styles=style({"gap":"6","width":"full"})))
  standard.field(children,key=key)
