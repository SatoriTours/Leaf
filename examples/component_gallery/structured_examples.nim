## Stateful P3 examples. Component parsing, requests and native controls live in Leaf.
import std/[options,strutils]
import leaf
import leaf/ui as standard
import leaf/ui/[gallery,structured_input,temporal_input,format_input]
import ./model

type GalleryAction* = proc(change:proc(m:var GalleryModel,e:Event)):Callback {.closure.}

const QuantityRange=DecimalRange(minimum:0,maximum:10,step:1)
const Cities = [
  SelectOption(key:"hz",label:"杭州"),SelectOption(key:"sh",label:"上海"),
  SelectOption(key:"bj",label:"北京",disabled:true),SelectOption(key:"gz",label:"广州"),
  SelectOption(key:"sz",label:"深圳"),SelectOption(key:"cd",label:"成都"),
  SelectOption(key:"nj",label:"南京"),SelectOption(key:"cq",label:"重庆"),
  SelectOption(key:"xa",label:"西安"),SelectOption(key:"wh",label:"武汉")]

proc numberChange(bindAction:GalleryAction,update:proc(v:var GalleryModel,n:Option[int])):NumberRequest =
  let callback=bindAction(proc(v:var GalleryModel,e:Event) =
    if v.acceptP2:update(v,if e.value.len==0:none(int) else:some(parseInt(e.value))))
  result=proc(n:Option[int])=callback(Event(kind:change,value:(if n.isSome: $n.get else:"")))

proc p3Example*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  let accepts=m.acceptP2
  let acceptance=standard.switch("接受变更请求",m.acceptP2,key="p3-accept",
    onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.acceptP2=e.checked))
  proc info(s:string):Node=standard.fieldDescription(s)
  proc modes():Node =
    core.ui(NodeKind.row,children= @[
      standard.switch("只读",m.p3ReadOnly,key="p3-read-only",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.p3ReadOnly=e.checked)),
      standard.switch("禁用",m.p3Disabled,key="p3-disabled",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.p3Disabled=e.checked))],
      styles=style({"gap":"10","width":"full"}))
  case id
  of "number-input":
    let request=numberChange(bindAction,proc(v:var GalleryModel,n:Option[int]) =
      v.quantity=n
      v.quantityDraft=if n.isSome:QuantityRange.formatNumber(n.get) else:"")
    result= @[numberInput("副本数量",m.quantityDraft,QuantityRange,m.quantity,
      bindAction(proc(v:var GalleryModel,e:Event)=v.quantityDraft=e.value),request,key="p3-number"),
      info("范围 0–10；Enter 提交，↑／↓ 调节。"),acceptance]
  of "slider":
    result= @[info("缩放比例：" & $m.scale & "%"),slider("缩放比例",0,100,5,m.scale,
      bindAction(proc(v:var GalleryModel,e:Event)=
        if v.acceptP2:v.scale=parseInt(e.value)),key="p3-slider",
      disabled=m.p3Disabled,readOnly=m.p3ReadOnly),
      modes(),gallery.button("模型设置 80%",bindAction(proc(v:var GalleryModel,e:Event)=v.scale=80),
        key="p3-set-slider"),acceptance]
  of "rating":
    result= @[rating("使用体验评分",m.stars,bindAction(proc(v:var GalleryModel,e:Event)=
      if v.acceptP2:v.stars=parseInt(e.value)),key="p3-rating",
      disabled=m.p3Disabled,readOnly=m.p3ReadOnly),
      info($m.stars & " / 5 星"),modes(),acceptance]
  of "select":
    result= @[standard.select(standard.selectTrigger("请选择工作区",key="workspace-trigger"),
      standard.selectContent(@[standard.selectItem("design","设计"),
        standard.selectItem("dev","开发"),standard.selectItem("review","验收"),
        standard.selectItem("archive","归档（禁用）",true)]),
      value=m.selectedWorkspace,open=m.workspaceOpen,key="p3-select",label="工作区",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=
        if v.acceptP2:
          v.selectedWorkspace=e.value
          if mobile:v.workspaceOpen=false),
      onOpenChange=bindAction(proc(v:var GalleryModel,e:Event)=v.workspaceOpen=e.open)),
      info(if m.selectedWorkspace.len==0:"尚未选择工作区" else:"当前工作区：" & m.selectedWorkspace),acceptance]
  of "combobox":
    let query=bindAction(proc(v:var GalleryModel,e:Event)=
      v.searchDraft=e.value;v.searchOpen=true;v.showAllCities=false)
    let commit=bindAction(proc(v:var GalleryModel,e:Event)=
      if v.acceptP2:
        v.city=e.value
        v.searchDraft=""
        for city in Cities:
          if city.key==v.city:v.searchDraft=city.label
        v.searchOpen=false
        if mobile:inc v.p3Reset)
    result= @[combobox("常用办公地",m.searchDraft,m.city,Cities,m.searchOpen,query,commit,
      bindAction(proc(v:var GalleryModel,e:Event)=
        v.searchOpen=e.open;v.showAllCities=e.open),key="p3-combo",
      placeholder="搜索城市，如「杭」",showAll=m.showAllCities,resetToken=(if mobile:m.p3Reset else:0)),
      info(if m.city.len==0:"尚未选择城市" else:"当前办公地：" & m.city),acceptance]
  of "calendar","date-picker":
    let nav=bindAction(proc(v:var GalleryModel,e:Event)=v.shownDay=parseDate(e.value).get)
    let changeDate=bindAction(proc(v:var GalleryModel,e:Event)=
      if v.acceptP2:
        v.pickedDate=parseDate(e.value);v.dateDraft=e.value
        if v.pickedDate.isSome:v.shownDay=v.pickedDate.get
        if mobile and id=="date-picker":v.dateOpen=false)
    let navigate:DateCursorRequest=proc(day:CivilDate)=nav(Event(kind:change,value:formatDate(day)))
    let choose:DateRequest=proc(day:Option[CivilDate])=
      changeDate(Event(kind:change,value:(if day.isSome:formatDate(day.get) else:"")))
    let limits=DateLimits(disabled: @[CivilDate(year:2026,month:11,day:23)])
    let setOpen=bindAction(proc(v:var GalleryModel,e:Event)=v.dateOpen=e.open)
    var component:Node
    if id=="calendar":
      component=calendar("日历",m.shownDay,m.pickedDate,limits,navigate,choose,key="p3-calendar")
    else:
      component=datePicker("截止日期",m.dateDraft,m.shownDay,m.pickedDate,m.dateOpen,limits,
        bindAction(proc(v:var GalleryModel,e:Event)=v.dateDraft=e.value),choose,navigate,
        (if mobile:nil else:setOpen),key="p3-date")
      if mobile:
        # The shared picker keeps parsing, dates and the public PopoverProps.
        # For the phone example, close on accepted selection in the same model
        # turn. Bind native outside/back/trigger requests only to the Popover.
        var fields=component.children
        let popup=fields[2]
        fields[2]=core.ui(popup.kind,key=popup.key,text=popup.text,children=popup.children,
          styles=popup.styles,attributes=popup.attributes,popover=popup.popoverProps,onOpenChange=setOpen)
        component=standard.field(fields,key=component.key)
    result= @[component,info(if m.pickedDate.isSome:"选中日期：" & formatDate(m.pickedDate.get) else:"未选日期"),acceptance]
  of "time-field":
    let store=numberChange(bindAction,proc(v:var GalleryModel,n:Option[int])=
      v.clock=n
      v.clockDraft=if n.isSome:formatClock(n.get) else:"")
    proc preset(value:string):Node =
      gallery.button(value,proc(e:Event)=store(parseClock(value)),key=value,
        disabled=m.p3Disabled or m.p3ReadOnly)
    result= @[timeField("提醒时间",m.clockDraft,m.clock,
      bindAction(proc(v:var GalleryModel,e:Event)=v.clockDraft=e.value),store,key="p3-time",step=15,
      disabled=m.p3Disabled,readOnly=m.p3ReadOnly),modes(),
      core.ui(NodeKind.row,children= @[preset("09:00"),preset("14:30"),preset("18:00")],
        styles=style({"gap":"5","width":"full"})),acceptance]
  of "otp-input":
    let store=bindAction(proc(v:var GalleryModel,e:Event) =
      v.otp=e.value
      v.otpError="")
    let invalid=bindAction(proc(v:var GalleryModel,e:Event)=v.otpError=e.value)
    let complete=bindAction(proc(v:var GalleryModel,e:Event)=inc v.completed)
    result= @[otpInput("六位验证码",m.otp,onChange=proc(value:string):bool =
        if not accepts:return false
        store(Event(kind:change,value:value))
        true,
      onComplete=proc(value:string)=complete(Event(kind:change,value:value)),key="p3-otp",
      error=m.otpError,onInvalid=proc(reason:string)=invalid(Event(kind:change,value:reason))),
      info(if m.otp.len==6:"已填满 6 位（未验证）· 完整输入通知 " & $m.completed
        else:"仅允许 ASCII 数字。"),acceptance]
  of "color-picker":
    let commit=bindAction(proc(v:var GalleryModel,e:Event)=
      if v.acceptP2:v.color=parseRgba(e.value).get)
    var color=colorPicker("强调色",m.colorDraft,m.color,
      bindAction(proc(v:var GalleryModel,e:Event)=v.colorDraft=e.value),
      proc(value:Rgba8)=commit(Event(kind:change,value:formatRgba(value))),
      bindAction(proc(v:var GalleryModel,e:Event)=v.colorDraft=formatRgba(v.color)),key="p3-color",
      disabled=mobile and m.p3Disabled)
    if mobile:
      # Only the Android projection needs a stable actions path across error
      # insertion. Preserve the frozen desktop component's tree and identity.
      var fields=color.children
      let actions=fields[^1]
      fields[^1]=core.ui(actions.kind,key="color-actions",children=actions.children,styles=actions.styles)
      color=standard.field(fields,key=color.key)
    result= @[color,info("已应用：" & formatRgba(m.color)),acceptance]
    if mobile:
      result.add(standard.switch("禁用颜色编辑",m.p3Disabled,key="p3-disabled",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.p3Disabled=e.checked)))
  else:discard
