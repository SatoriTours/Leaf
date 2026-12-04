## Calendar, DatePicker and TimeField: controlled, locale-independent values.
import std/[options,tables]
import ../[core,temporal_protocol]
import ../ui as standard
import ./[gallery,structured_input]

export temporal_protocol

type
  DateRequest* = proc(value:Option[CivilDate]) {.closure.}
  DateCursorRequest* = proc(value:CivilDate) {.closure.}

proc calendar*(label:string,cursor:CivilDate,value:Option[CivilDate],limits=DateLimits(),
    onNavigate:DateCursorRequest=nil,onChange:DateRequest=nil,key="",disabled=false):Node =
  checkName(label)
  if not cursor.valid or not limits.legal or (value.isSome and not limits.allows(value.get)):
    fail("Calendar requires a valid cursor, selection and limits")
  let month=CivilDate(year:cursor.year,month:cursor.month,day:1)
  let previous=limits.calendarTarget(cursor,StructuredKey.pageUp)
  let following=limits.calendarTarget(cursor,StructuredKey.pageDown)
  proc navigate(target:Option[CivilDate]):Callback =
    result=proc(e:Event)=
      if onNavigate!=nil and not disabled and target.isSome:onNavigate(target.get)
  proc choose(day:CivilDate):Callback =
    result=proc(e:Event)=
      if disabled:return
      if e.structuredKey.isSome:
        let target=limits.calendarTarget(day,e.structuredKey.get)
        if onNavigate!=nil and target.isSome:onNavigate(target.get)
      elif onChange!=nil and limits.allows(day):onChange(some(day))
  proc line(children:seq[Node],gap="3"):Node =
    core.ui(NodeKind.row,children=children,styles=style({"gap":gap,"align":"center","width":"full"}))
  var rows= @[standard.label(label),
    line(@[gallery.button("上个月",navigate(previous),key="prev-month",disabled=disabled or onNavigate==nil or previous.isNone),
      standard.fieldDescription(formatDate(month)[0..6]),
      gallery.button("下个月",navigate(following),key="next-month",disabled=disabled or onNavigate==nil or following.isNone)])]
  var week:seq[Node]
  for heading in ["一","二","三","四","五","六","日"]:
    week.add(core.ui(NodeKind.text,text=heading,styles=style({"width":"39","height":"20"})))
  rows.add(line(week))
  let start=month.weekday
  let count=daysInMonth(month.year,month.month)
  for row in 0..5:
    var days:seq[Node]
    for column in 0..6:
      let n=row*7+column-start+1
      if n notin 1..count:
        days.add(core.ui(NodeKind.column,styles=style({"width":"39","height":"34"})))
      else:
        let date=CivilDate(year:month.year,month:month.month,day:n)
        let selectable=limits.allows(date)
        let active=if date==cursor:(if selectable:"active" else:"active-blocked")
          elif selectable:"day" else:"blocked"
        let caption= $n & (if value==some(date):" ✓" elif not selectable:" ×" else:"")
        days.add(core.ui(NodeKind.button,key="day-" & $n,text=caption,disabled=disabled or not selectable,
          placeholder=formatDate(date),onClick=choose(date),
          attributes=style({"ui_role":"button","ui_variant":(if value==some(date):"secondary" else:"ghost"),
            "ui_calendar_day":active}),styles=style({"width":"39","height":"34"})))
    rows.add(line(days))
  proc clear(e:Event) =
    if onChange!=nil and not disabled:onChange(none(CivilDate))
  if onChange!=nil:
    rows.add(gallery.button("清除日期",clear,key="clear-date",disabled=disabled or value.isNone))
  core.ui(NodeKind.column,key=key,children=rows,attributes=style({"ui_role":"galleryCalendar"}),
    styles=style({"gap":"3","width":"full"}))

proc datePicker*(label,draft:string,cursor:CivilDate,value:Option[CivilDate],open:bool,
    limits=DateLimits(),onDraft:Callback=nil,onChange:DateRequest=nil,
    onNavigate:DateCursorRequest=nil,onOpenChange:Callback=nil,key="",disabled=false,
    resetToken=0'u64):Node =
  checkName(label)
  let date=parseDate(draft)
  let invalid=draft.len>0 and (date.isNone or not limits.allows(date.get))
  proc submitDate(e:Event) =
    if disabled or e.composition notin {compositionNone,compositionEnd}:return
    if e.structuredKey==some(StructuredKey.escape):
      if open and onOpenChange!=nil:onOpenChange(Event(kind:openChange,open:false))
      return
    let parsed=parseDate(e.value)
    if onChange!=nil and (e.value=="" or (parsed.isSome and limits.allows(parsed.get))):
      onChange(parsed)
  let input=structuredEdit(draft,StructuredKeys.calendar,onDraft,submitDate,key="date-edit",
    placeholder="YYYY-MM-DD",disabled=disabled,invalid=invalid,resetToken=resetToken)
  proc clicked(value:Option[CivilDate]) =
    if onChange!=nil:onChange(value)
    if onOpenChange!=nil:onOpenChange(Event(kind:openChange,open:false))
  let panel=standard.popover(standard.popoverTrigger("打开日期选择器",disabled=disabled,key="date-trigger"),
    standard.popoverContent(@[calendar(label,cursor,value,limits,onNavigate,clicked,key="date-calendar",disabled=disabled)],
      key="date-panel"),open=open and not disabled,onOpenChange=onOpenChange,key="date-picker-popup",
    name=label,width=326)
  var children= @[standard.label(label),input,panel]
  if invalid:children.add(standard.fieldError("请输入范围内的 YYYY-MM-DD 日期。"))
  standard.field(children,key=key)

proc timeField*(label,draft:string,accepted:Option[int],onDraft:Callback=nil,
    onChange:NumberRequest=nil,key="",seconds=false,step=1,disabled=false,resetToken=0'u64,readOnly=false):Node =
  ## Accepted time is seconds since midnight, never a local DateTime.
  checkName(label)
  let quantum=if seconds:1 else:60
  let last=86400-quantum
  if step notin 1..(last div quantum) or
      (accepted.isSome and formatClock(accepted.get,seconds)==""):
    fail("TimeField requires a valid accepted time and step")
  let invalid=draft.len>0 and parseClock(draft,seconds).isNone
  proc requestDraft(e:Event) =
    if not (disabled or readOnly) and onDraft!=nil:onDraft(e)
  proc commit(e:Event) =
    if disabled or readOnly or onChange==nil or e.composition notin {compositionNone,compositionEnd}:return
    let parsed=parseClock(e.value,seconds)
    case e.structuredKey.get(StructuredKey.enter)
    of StructuredKey.enter:
      if e.value=="" or parsed.isSome:onChange(parsed)
    of StructuredKey.first:onChange(some(0))
    of StructuredKey.last:onChange(some(last))
    of StructuredKey.up,StructuredKey.down:
      let before=if parsed.isSome:parsed.get else:accepted.get(0)
      let diff=step*quantum*(if e.structuredKey.get==StructuredKey.up:1 else: -1)
      onChange(some(clamp(before+diff,0,last)))
    else:discard
  let hint=if seconds:"HH:mm:ss" else:"HH:mm"
  var children= @[standard.label(label),structuredEdit(draft,StructuredKeys.time,requestDraft,commit,
    key="time-edit",placeholder=hint,disabled=disabled,invalid=invalid,resetToken=resetToken,readOnly=readOnly)]
  if invalid:children.add(standard.fieldError("请输入有效的 " & hint & " 时间。"))
  standard.field(children,key=key)
