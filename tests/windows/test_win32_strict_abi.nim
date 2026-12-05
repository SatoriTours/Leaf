## Compile and link against actual STRICT Windows headers (not --compileOnly).
import std/[tables, hashes]
import leaf/backends/win32/api

{.passL: "-luser32".}
{.emit: """
#ifndef STRICT
#error Leaf handle ABI test requires STRICT Windows headers
#endif
""".}
static:
  doAssert sizeof(HWND) == sizeof(pointer) and alignof(HWND) == alignof(pointer)
  doAssert sizeof(HDC) == sizeof(pointer) and sizeof(HMonitor) == sizeof(pointer)
  doAssert not compiles(IsWindow(default(pointer)))
  doAssert not compiles(IsWindow(default(HDC)))
  doAssert not compiles(IsWindow(default(HMonitor)))

proc desktop(): HWND {.stdcall, importc:"GetDesktopWindow", header:"<windows.h>".}
proc enumerate(callback: WNDENUMPROC, data: LPARAM): BOOL {.stdcall, importc:"EnumWindows", header:"<windows.h>".}
proc visit(window: HWND, data: LPARAM): BOOL {.stdcall, raises:[].} =
  int32(window != nil)
proc sdkMonitor(window: HWND, flags: DWORD): HMonitor {.stdcall, importc:"MonitorFromWindow", header:"<windows.h>".}
proc sdkRelease(window: HWND, dc: HDC): int32 {.stdcall, importc:"ReleaseDC", header:"<windows.h>".}

# Different value types force separate table layouts; clear() takes the
# address of the key slot, where HWND* is not interchangeable with void**.
var raw: Table[pointer,int]
var keyed: Table[HWND,string]
let window = desktop()
keyed[window] = "borrowed"
raw[nil] = 1
doAssert window != nil and hash(window) == hash(desktop())
doAssert keyed[window] == "borrowed" and raw[nil] == 1
discard enumerate(visit,0)
doAssert sdkMonitor(window,1) != nil # MONITOR_DEFAULTTOPRIMARY
let dc = GetDC(window)
if dc != nil: discard sdkRelease(window,dc)
keyed.clear()
raw.clear()
