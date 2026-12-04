## Owner-local Windows alarm. Win32 sends periodic WM_TIMER, but a consumed
## alarm is killed before enqueue; the accepted policy decides the next period.
import ../../[core,gallery_carousel_protocol]
import ./[api,calls]

type CarouselAlarm* = object
  timer*:UINT_PTR
  deadline*:uint64

var nextTimer {.threadvar.}:uint

proc monotonicMillis*():uint64 {.stdcall,dynlib:"kernel32.dll",importc:"GetTickCount64",raises:[].}

proc stop*(alarm:var CarouselAlarm,window:HWND,calls:Win32Calls,subject="carousel") =
  if alarm.timer==0:return
  if calls.killTimer(window,alarm.timer)==0:
    fail("KillTimer " & subject & " failed: Win32 error " & $lastError())
  alarm.timer=0
  alarm.deadline=0

proc start*(alarm:var CarouselAlarm,window:HWND,calls:Win32Calls,interval:int,now:uint64,subject="carousel") =
  if alarm.timer!=0:return
  if interval notin 1..MaxCarouselInterval:fail("invalid carousel native interval")
  if nextTimer>=high(uint):fail("carousel timer identities exhausted")
  inc nextTimer
  let timer=calls.setTimer(window,nextTimer,UINT(interval),nil)
  if timer==0:
    fail("SetTimer " & subject & " failed: Win32 error " & $lastError())
  alarm.timer=timer
  alarm.deadline=carouselDeadline(now,interval)
