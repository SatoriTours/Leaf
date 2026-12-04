## Calendar and time values; Gregorian, independent of machine locale.
import std/[options, strutils]
import ./structured_input_protocol

type
  CivilDate* = object
    year*,month*,day*:int
  DateLimits* = object
    minimum*,maximum*:Option[CivilDate]
    disabled*:seq[CivilDate]

func leap*(y:int):bool = y mod 4==0 and (y mod 100!=0 or y mod 400==0)
func daysInMonth*(year,month:int):int =
  case month
  of 4,6,9,11: 30
  of 2: (if leap(year):29 else:28)
  of 1,3,5,7,8,10,12:31
  else:0

func valid*(d:CivilDate):bool =
  d.year in 1..9999 and d.day in 1..daysInMonth(d.year,d.month)

func cmpDate*(a,b:CivilDate):int =
  result=cmp(a.year,b.year)
  if result==0:result=cmp(a.month,b.month)
  if result==0:result=cmp(a.day,b.day)

func legal*(limits:DateLimits):bool =
  if limits.disabled.len>4096:return false
  for date in [limits.minimum,limits.maximum]:
    if date.isSome and not date.get.valid:return false
  if limits.minimum.isSome and limits.maximum.isSome and cmpDate(limits.minimum.get,limits.maximum.get)>0:return false
  for d in limits.disabled:
    if not d.valid:return false
  true

func allows*(limits:DateLimits,d:CivilDate):bool =
  d.valid and (limits.minimum.isNone or cmpDate(d,limits.minimum.get)>=0) and
    (limits.maximum.isNone or cmpDate(d,limits.maximum.get)<=0) and d notin limits.disabled

func readDigits(s:string,offset,length:int):int =
  for i in offset..<offset+length:
    if s[i] notin {'0'..'9'}:return -1
    result=result*10+ord(s[i])-ord('0')

func parseDate*(s:string):Option[CivilDate] =
  if s.len!=10 or s[4]!='-' or s[7]!='-':return
  let d=CivilDate(year:s.readDigits(0,4),month:s.readDigits(5,2),day:s.readDigits(8,2))
  if d.valid:some(d) else:none(CivilDate)

func padded(number,width:int):string =
  let s= $number
  repeat('0',max(0,width-s.len)) & s

func formatDate*(d:CivilDate):string =
  if not d.valid:return ""
  padded(d.year,4) & "-" & padded(d.month,2) & "-" & padded(d.day,2)

func beforeYear(year:int):int =
  let y=year-1
  365*y+y div 4-y div 100+y div 400

func ordinal(d:CivilDate):int =
  result=beforeYear(d.year)+d.day-1
  for m in 1..<d.month:result+=daysInMonth(d.year,m)

func addDays*(d:CivilDate,delta:int):CivilDate =
  if not d.valid:return d
  let maxDay=beforeYear(10000)-1
  let n=clamp(d.ordinal+clamp(delta,-maxDay,maxDay),0,maxDay)
  var low=1
  var high=9999
  while low<high:
    let mid=(low+high+1) div 2
    if beforeYear(mid)<=n:low=mid else:high=mid-1
  var day=n-beforeYear(low)+1
  var m=1
  while day>daysInMonth(low,m):
    day-=daysInMonth(low,m)
    inc m
  CivilDate(year:low,month:m,day:day)

func moveMonth*(d:CivilDate,delta:int):CivilDate =
  if not d.valid:return d
  let n=clamp((d.year-1)*12+d.month-1+clamp(delta,-119987,119987),0,119987)
  let year=n div 12+1
  let month=n mod 12+1
  CivilDate(year:year,month:month,day:min(d.day,daysInMonth(year,month)))

func weekday*(d:CivilDate):int =
  ## Monday = 0. The first proleptic Gregorian day was a Monday.
  if not d.valid:return -1
  d.ordinal mod 7

func navigableDay*(limits:DateLimits,candidate:CivilDate,direction:int):Option[CivilDate] =
  if not candidate.valid:return
  var day=candidate
  if limits.minimum.isSome and cmpDate(day,limits.minimum.get)<0:day=limits.minimum.get
  if limits.maximum.isSome and cmpDate(day,limits.maximum.get)>0:day=limits.maximum.get
  let step=if direction<0: -1 else:1
  for _ in 0..limits.disabled.len:
    if limits.allows(day):return some(day)
    let next=day.addDays(step)
    if next==day:return
    if limits.minimum.isSome and cmpDate(next,limits.minimum.get)<0:return
    if limits.maximum.isSome and cmpDate(next,limits.maximum.get)>0:return
    day=next

func calendarTarget*(limits:DateLimits,day:CivilDate,key:StructuredKey):Option[CivilDate] =
  ## Month requests stay in the adjacent month. Within that month use the
  ## closest allowed date to the same/clamped day, breaking ties in travel order.
  if not day.valid:return
  if key in {StructuredKey.pageUp,StructuredKey.pageDown}:
    let direction=if key==StructuredKey.pageUp: -1 else:1
    let target=day.moveMonth(direction)
    if target.year==day.year and target.month==day.month:return
    let count=daysInMonth(target.year,target.month)
    for distance in 0..<count:
      for offset in [distance*direction,-distance*direction]:
        let n=target.day+offset
        if n in 1..count:
          let candidate=CivilDate(year:target.year,month:target.month,day:n)
          if limits.allows(candidate):return some(candidate)
    return
  let direction=case key
    of StructuredKey.left,StructuredKey.up,StructuredKey.first: -1
    of StructuredKey.right,StructuredKey.down,StructuredKey.last:1
    else:return
  let offset=case key
    of StructuredKey.up,StructuredKey.down:7*direction
    of StructuredKey.first: -day.weekday
    of StructuredKey.last:6-day.weekday
    else:direction
  let candidate=day.addDays(offset)
  let target=limits.navigableDay(candidate,
    (if key in {StructuredKey.first,StructuredKey.last}: -direction else:direction))
  if target.isNone or cmpDate(target.get,day)*direction<=0:return
  if key in {StructuredKey.first,StructuredKey.last} and cmpDate(target.get,candidate)*direction>0:return
  target

func parseClock*(s:string,seconds=false):Option[int] =
  if s.len!=(if seconds:8 else:5) or s[2]!=':' or (seconds and s[5]!=':'):return
  let hours=s.readDigits(0,2)
  let mins=s.readDigits(3,2)
  let secs=if seconds:s.readDigits(6,2) else:0
  if hours in 0..23 and mins in 0..59 and secs in 0..59:
    some(hours*3600+mins*60+secs)
  else:none(int)

func formatClock*(value:int,seconds=false):string =
  if value notin 0..86399 or (not seconds and value mod 60!=0):return ""
  result=padded(value div 3600,2) & ":" & padded(value div 60 mod 60,2)
  if seconds:result.add(":" & padded(value mod 60,2))
