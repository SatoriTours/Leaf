import std/[options,unittest]
import leaf/[core,styles,host_protocol,native_theme,backend]
import leaf/backends/win32/capabilities
import leaf/ui/[structured_input,temporal_input]

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    result=find(child,key)
    if result!=nil:return

suite "P3 review contracts":
  test "single-date month buttons and keyboard cannot send an out-of-range request":
    let day=parseDate("2024-02-29").get
    var requests:seq[CivilDate]
    let limits=DateLimits(minimum:some(day),maximum:some(day))
    let n=calendar("期限",day,some(day),limits,onNavigate=proc(day:CivilDate)=requests.add(day))
    for key in ["prev-month","next-month"]:
      let button=n.find(key)
      check button.disabled
      if button.handler(click)!=nil:button.handler(click)(Event(kind:click))
    n.find("day-29").handler(click)(Event(kind:click,structuredKey:some(StructuredKey.pageDown)))
    check requests.len==0

  test "adjacent month is exact and disabled targets never leak across its boundary":
    proc d(text:string):CivilDate=parseDate(text).get
    let jan=d("2000-01-31")
    let limits=DateLimits(minimum:some(d("2000-01-30")),maximum:some(d("2000-02-29")),
      disabled: @[d("2000-02-29")])
    check limits.calendarTarget(jan,StructuredKey.pageDown)==some(d("2000-02-28"))
    check DateLimits().calendarTarget(d("1900-01-31"),StructuredKey.pageDown)==some(d("1900-02-28"))
    check DateLimits().calendarTarget(d("2100-01-31"),StructuredKey.pageDown)==some(d("2100-02-28"))
    check limits.calendarTarget(d("2000-02-28"),StructuredKey.right).isNone
    check limits.calendarTarget(d("2000-01-30"),StructuredKey.left).isNone
    check DateLimits().calendarTarget(d("0001-01-01"),StructuredKey.pageUp).isNone
    check DateLimits().calendarTarget(d("9999-12-31"),StructuredKey.pageDown).isNone
    var blocked:seq[CivilDate]
    for i in 1..29:blocked.add(CivilDate(year:2000,month:2,day:i))
    check DateLimits(disabled:blocked).calendarTarget(jan,StructuredKey.pageDown).isNone
    var requests:seq[CivilDate]
    let picker=datePicker("日期","2000-01-31",jan,some(jan),true,limits,
      onNavigate=proc(day:CivilDate)=requests.add(day))
    check picker.find("prev-month").disabled
    let next=picker.find("next-month")
    check not next.disabled
    next.handler(click)(Event(kind:click))
    picker.find("day-31").handler(click)(Event(kind:click,structuredKey:some(StructuredKey.pageDown)))
    check requests== @[d("2000-02-28"),d("2000-02-28")]
    check picker.find("day-31").placeholder=="2000-01-31" # ignored request does not move accepted cursor
    check picker.find("date-edit").text=="2000-01-31"

  test "read-only TimeField keeps its EDIT enabled and rejects injected drafts/commits":
    var edits, commits:int
    let onEdit:Callback=proc(e:Event)=inc edits
    let onCommit:NumberRequest=proc(value:Option[int])=inc commits
    when compiles(timeField("时间","09:30",some(34200),onEdit,onCommit,readOnly=true)):
      let n=timeField("时间","09:30",some(34200),onEdit,onCommit,readOnly=true)
      let input=n.find("time-edit")
      check not input.disabled
      check normalizeProps(input).standardUi.get.readOnly
      input.handler(change)(Event(kind:change,value:"10:00"))
      input.handler(submit)(Event(kind:submit,value:"09:30",structuredKey:some(StructuredKey.up)))
      check edits==0 and commits==0
      let disabled=timeField("时间","09:30",some(34200),onEdit,onCommit,disabled=true).find("time-edit")
      check disabled.disabled
      check not normalizeProps(disabled).standardUi.get.readOnly

      let editable=timeField("时间","09:30",some(34200),onEdit,onCommit).find("time-edit")
      editable.handler(change)(Event(kind:change,value:"10:00"))
      editable.handler(submit)(Event(kind:submit,value:"09:30",structuredKey:some(StructuredKey.up)))
      check edits==1 and commits==1
    else:check false

  test "read-only Slider is enabled, typed and ignores injected writes":
    var requests:int
    let changeValue:Callback=proc(e:Event)=inc requests
    when compiles(slider("缩放",0,100,5,65,changeValue,readOnly=true)):
      let n=slider("缩放",0,100,5,65,changeValue,readOnly=true)
      for policy in [nativeStrict,hostCompatible]:
        let props=normalizeHostProps(n,policy).normalized
        check props.standardUi.get.readOnly
        check props.control.enabled.get(true)
        var incapable=win32Capabilities(galleryLight)
        incapable.controls.excl(cfGalleryStructuredInputs)
        expect UiError:
          discard checkTypedCapabilities("slider",n.kind,props,incapable,strict)
      n.handler(change)(Event(kind:change,value:"70"))
      check requests==0
      let disabled=slider("缩放",0,100,5,65,changeValue,disabled=true)
      check disabled.disabled
      check not normalizeProps(disabled).standardUi.get.readOnly
      for policy in [nativeStrict,hostCompatible]:
        let both=slider("缩放",-20,40,5,15,changeValue,disabled=true,readOnly=true)
        let props=normalizeHostProps(both,policy).normalized
        check props.control.enabled==some(false)
        check props.accessibility.enabled==some(false)
        check props.standardUi.get.readOnly

      slider("缩放",0,100,5,65,changeValue).handler(change)(Event(kind:change,value:"70"))
      check requests==1
    else:check false

  test "Rating uses clean option names before and after selection":
    var requested=""
    let n=rating("满意程度",3,proc(e:Event)=requested=e.value)
    check n.text=="满意程度"
    for i in 1..5:
      let star=n.find("star-" & $i)
      check star.text == $i & " 星"
      check normalizeHostProps(star,hostCompatible).normalized.accessibility.label==some($i & " 星")
      let props=normalizeProps(star)
      check props.control.checked==some(i==3)
      check props.standardUi.get.ratingMark==(if i<=3:RatingMark.filled else:RatingMark.outline)
      check props.layout.width.get.value==34
    n.find("star-4").handler(change)(Event(kind:change,checked:true))
    check requested=="4"
    check normalizeProps(n.find("star-3")).control.checked==some(true)
    check normalizeProps(n.find("star-4")).standardUi.get.ratingMark==RatingMark.outline
    let readonly=rating("只读评分",3,readOnly=true)
    check readonly.find("star-3").disabled
    check normalizeProps(readonly.find("star-3")).standardUi.get.ratingMark==RatingMark.filled
