## Test-only cold control for the approved cold-resource guard.
##
## This module owns two things the guard must share with the Leaf cases:
##   * `sampleResources`, the single USER/GDI sampling primitive. It clears
##     LastError, reads immediately and rejects `0` with a non-zero error while
##     keeping a legitimate `0/0` (a process may really own zero GDI objects).
##   * the pure Win32 fresh-process control. It runs TWO complete
##     register/create/show/destroy/unregister cycles; the second cycle must not
##     grow over the first, otherwise the whole control is rejected. Only the
##     first cycle's delta is ever used as the platform's cold cost.
##
## The child writes exactly one fixed-format record into a task-owned file and
## is collected with a bounded wait; the parent never blocks on a pipe, so a
## wedged child cannot hang the test. Any timeout terminates and reaps it.
when not defined(windows):
  {.error: "cold platform control requires Windows".}

import std/[os, osproc, random, strutils, tempfiles]

when defined(vcc):
  {.passL: "user32.lib".}
else:
  {.passL: "-luser32".}

type
  WinHandle = pointer
  WinWindowTag {.importc: "struct HWND__", header: "<windows.h>", incompleteStruct.} = object
  WinWindow = ptr WinWindowTag
  WinInstance = pointer
  WinIcon = pointer
  WinCursor = pointer
  WinBrush = pointer
  WinMenu = pointer
  WinAtom = uint16
  WideName = pointer
  WinBool = int32
  WinUint = uint32
  WinDword = uint32
  WinWparam = uint
  WinLparam = int
  WinLresult = int
  WinProc = proc(hwnd: WinWindow, message: WinUint, wparam: WinWparam,
                 lparam: WinLparam): WinLresult {.stdcall.}

  WinClass {.importc: "WNDCLASSEXW", header: "<windows.h>", bycopy.} = object
    cbSize: WinUint
    style: WinUint
    lpfnWndProc: WinProc
    cbClsExtra: int32
    cbWndExtra: int32
    hInstance: WinInstance
    hIcon: WinIcon
    hCursor: WinCursor
    hbrBackground: WinBrush
    lpszMenuName: WideName
    lpszClassName: WideName
    hIconSm: WinIcon

{.push importc, header: "<windows.h>".}
proc GetGuiResources(process: WinHandle, flags: WinDword): WinDword {.stdcall.}
proc GetCurrentProcess(): WinHandle {.stdcall.}
proc GetLastError(): WinDword {.stdcall.}
proc SetLastError(code: WinDword) {.stdcall.}
proc GetModuleHandleW(name: WideName): WinInstance {.stdcall.}
proc RegisterClassExW(windowClass: ptr WinClass): WinAtom {.stdcall.}
proc UnregisterClassW(name: WideName, instance: WinInstance): WinBool {.stdcall.}
proc CreateWindowExW(exStyle: WinDword, className: WideName, windowName: WideName,
    style: WinDword, x, y, width, height: int32, parent: WinWindow, menu: WinMenu,
    instance: WinInstance, param: pointer): WinWindow {.stdcall.}
proc DestroyWindow(window: WinWindow): WinBool {.stdcall.}
proc IsWindow(window: WinWindow): WinBool {.stdcall.}
proc ShowWindow(window: WinWindow, command: int32): WinBool {.stdcall.}
proc IsWindowVisible(window: WinWindow): WinBool {.stdcall.}
proc DefWindowProcW(window: WinWindow, message: WinUint, wparam: WinWparam,
    lparam: WinLparam): WinLresult {.stdcall.}
{.pop.}

const
  GrUserObjects = 1'u32
  GrGdiObjects = 0'u32
  CsHredraw = 2'u32
  CsVredraw = 1'u32
  WsOverlappedWindow = 0x00CF0000'u32
  SwShow = 5'i32
  ControlArgument* = "--bare-platform-control"
  ControlTimeoutMs* = 30_000   ## bound for the whole child execution
  ControlPollMs = 25
  ControlReapMs = 5_000        ## bound for reaping after terminate
  MaxRecordBytes* = 4_096      ## no larger control record is ever read

type
  ResourceSample* = object
    ## One USER/GDI reading. `ok` is false only for a real API failure.
    user*: int
    gdi*: int
    ok*: bool
    reason*: string

  ControlCycle = object
    beforeUser, beforeGdi, afterUser, afterGdi: int
    lifecycleOk: bool
    failure: string

  ColdPlatformMeasurement* = object
    ok*: bool
    reason*: string
    userDelta*: int
    gdiDelta*: int
    beforeUser*: int
    beforeGdi*: int
    afterUser*: int
    afterGdi*: int
    secondAfterUser*: int
    secondAfterGdi*: int
    settled*: bool

proc sampleResources*(): ResourceSample =
  ## The single sampling primitive for the control child and both Leaf cases.
  ## A zero count is accepted only when GetLastError stays 0, so a failed call
  ## can never masquerade as a legitimate empty process.
  SetLastError(0)
  let userValue = GetGuiResources(GetCurrentProcess(), GrUserObjects)
  let userError = GetLastError()
  SetLastError(0)
  let gdiValue = GetGuiResources(GetCurrentProcess(), GrGdiObjects)
  let gdiError = GetLastError()
  result.user = int(userValue)
  result.gdi = int(gdiValue)
  if userValue == 0 and userError != 0:
    result.user = -1
    result.reason = "GetGuiResources(USER) returned 0 with error " & $userError
  if gdiValue == 0 and gdiError != 0:
    result.gdi = -1
    if result.reason.len > 0: result.reason.add("; ")
    result.reason.add("GetGuiResources(GDI) returned 0 with error " & $gdiError)
  result.ok = result.reason.len == 0

proc windowProc(window: WinWindow, message: WinUint, wparam: WinWparam,
                lparam: WinLparam): WinLresult {.stdcall.} =
  DefWindowProcW(window, message, wparam, lparam)

proc runCycle(name: WideName, instance: WinInstance): ControlCycle =
  ## One complete register/create/show/destroy/unregister cycle.
  let before = sampleResources()
  result.beforeUser = before.user
  result.beforeGdi = before.gdi
  result.afterUser = -1 # Not sampled until the lifecycle completes.
  result.afterGdi = -1
  if not before.ok:
    result.failure = "before: " & before.reason
    return
  var windowClass = WinClass(cbSize: WinUint(sizeof(WinClass)),
    style: CsHredraw or CsVredraw, lpfnWndProc: windowProc,
    hInstance: instance, hbrBackground: cast[WinBrush](6),
    lpszClassName: name)
  if RegisterClassExW(addr windowClass) == 0:
    result.failure = "RegisterClassExW error=" & $GetLastError()
    return
  var registered = true
  var window: WinWindow = nil
  defer:
    # Idempotent cleanup: a failed show still destroys the window it owns.
    if window != nil and IsWindow(window) != 0: discard DestroyWindow(window)
    if registered: discard UnregisterClassW(name, instance)
  window = CreateWindowExW(0, name, name, WsOverlappedWindow, 0, 0, 480, 320,
    nil, nil, instance, nil)
  if window == nil:
    result.failure = "CreateWindowExW error=" & $GetLastError()
    return
  discard ShowWindow(window, SwShow)
  if IsWindowVisible(window) == 0:
    result.failure = "IsWindowVisible=false after ShowWindow"
    return
  if DestroyWindow(window) == 0:
    result.failure = "DestroyWindow error=" & $GetLastError()
    return
  window = nil
  if UnregisterClassW(name, instance) == 0:
    result.failure = "UnregisterClassW error=" & $GetLastError()
    return
  registered = false
  let after = sampleResources()
  result.afterUser = after.user
  result.afterGdi = after.gdi
  if not after.ok:
    result.failure = "after: " & after.reason
    return
  result.lifecycleOk = true

proc failureRecord(reason: string, cycles: varargs[ControlCycle]): string =
  # Format only on the exit path, never between resource samples.
  proc count(value: int): string =
    if value < 0: "unknown" else: $value
  result = "cold_platform_control complete=false reason=" & reason
  for i, cycle in cycles:
    let prefix = " c" & $(i + 1) & "_"
    result.add(prefix & "before_user=" & count(cycle.beforeUser) &
      prefix & "before_gdi=" & count(cycle.beforeGdi) &
      prefix & "after_user=" & count(cycle.afterUser) &
      prefix & "after_gdi=" & count(cycle.afterGdi))
    if cycle.failure.len > 0: result.add(prefix & "failed=" & cycle.failure)

proc runControl(resultPath: string): int =
  ## Child entry: two independent full Win32 cycles in one fresh process.
  var record = "cold_platform_control complete=false reason=unknown"
  defer:
    try: writeFile(resultPath, record)
    except CatchableError: discard
  let instance = GetModuleHandleW(nil)
  if instance == nil:
    record = failureRecord("GetModuleHandleW error=" & $GetLastError())
    return 1
  var name = newWideCString("LeafColdPlatformControl")
  let namePointer = cast[WideName](addr name[0])
  let first = runCycle(namePointer, instance)
  if not first.lifecycleOk:
    record = failureRecord("first cycle incomplete", first)
    return 1
  let second = runCycle(namePointer, instance)
  if not second.lifecycleOk:
    record = failureRecord("second cycle incomplete", first, second)
    return 1
  if second.beforeUser != first.afterUser or second.beforeGdi != first.afterGdi:
    record = failureRecord("cycle boundary mismatch boundary=1->2", first, second)
    return 1
  # Two cycles are the contract. Only when the second cycle grew do two more
  # full open/close cycles observe whether the platform settles; the first
  # cycle's delta stays the only budget source.
  if second.afterUser > first.afterUser or second.afterGdi > first.afterGdi:
    let third = runCycle(namePointer, instance)
    if not third.lifecycleOk:
      record = failureRecord("third cycle incomplete", first, second, third)
      return 1
    if third.beforeUser != second.afterUser or third.beforeGdi != second.afterGdi:
      record = failureRecord("third cycle boundary mismatch boundary=2->3", first, second, third)
      return 1
    let fourth = runCycle(namePointer, instance)
    if not fourth.lifecycleOk:
      record = failureRecord("fourth cycle incomplete", first, second, third, fourth)
      return 1
    if fourth.beforeUser != third.afterUser or fourth.beforeGdi != third.afterGdi:
      record = failureRecord("fourth cycle boundary mismatch boundary=3->4", first, second, third, fourth)
      return 1
    if third.afterUser != second.afterUser or third.afterGdi != second.afterGdi or
        fourth.afterUser != second.afterUser or fourth.afterGdi != second.afterGdi:
      record = failureRecord("platform did not settle", first, second, third, fourth)
      return 1
    record = "cold_platform_control complete=true settled=true" &
      " c1_before_user=" & $first.beforeUser & " c1_before_gdi=" & $first.beforeGdi &
      " c1_after_user=" & $first.afterUser & " c1_after_gdi=" & $first.afterGdi &
      " c2_after_user=" & $second.afterUser & " c2_after_gdi=" & $second.afterGdi &
      " c3_after_user=" & $third.afterUser & " c3_after_gdi=" & $third.afterGdi &
      " c4_after_user=" & $fourth.afterUser & " c4_after_gdi=" & $fourth.afterGdi &
      " lifecycle=1 lifecycle2=1 lifecycle3=1 lifecycle4=1"
    return 0
  record = "cold_platform_control complete=true settled=false" &
    " c1_before_user=" & $first.beforeUser & " c1_before_gdi=" & $first.beforeGdi &
    " c1_after_user=" & $first.afterUser & " c1_after_gdi=" & $first.afterGdi &
    " c2_after_user=" & $second.afterUser & " c2_after_gdi=" & $second.afterGdi &
    " lifecycle=1 lifecycle2=1"
  return 0

const
  MaxFieldValue = 0xFFFF_FFFF'u64   ## GetGuiResources answers a DWORD
  RequiredFields = ["complete", "lifecycle", "lifecycle2",
    "c1_before_user", "c1_before_gdi", "c1_after_user", "c1_after_gdi",
    "c2_after_user", "c2_after_gdi"]

type
  FieldPair* = tuple[key, value: string]

proc collectFields(line: string, fields: var seq[FieldPair]): bool =
  ## One key=value token per position, after the leading marker.
  let tokens = line.splitWhitespace
  if tokens.len < 2 or tokens[0] != "cold_platform_control": return
  for index in 1 ..< tokens.len:
    let token = tokens[index]
    let separator = token.find('=')
    if separator <= 0 or separator == token.high: return   # no key, or empty value
    fields.add((token[0 ..< separator], token[separator + 1 .. ^1]))
  true

proc uniqueValue(fields: seq[FieldPair], key: string, found: var int): string =
  ## Empty result means missing, duplicated or empty; callers reject all three.
  for item in fields:
    if item.key == key:
      inc found
      result = item.value

proc parseDword(raw: string, value: var int): bool =
  ## Strict, overflow-free DWORD parse: digits only, bounded accumulation,
  ## range checked before any conversion. A legitimate 0 stays valid.
  if raw.len == 0 or raw.len > 10: return false
  var total: uint64 = 0
  for ch in raw:
    if ch notin {'0'..'9'}: return false
    let digit = uint64(ord(ch) - ord('0'))
    if total > (MaxFieldValue - digit) div 10: return false
    total = total * 10 + digit
  if total > MaxFieldValue: return false
  value = int(total)
  true

const
  SettlementFields = ["c3_after_user", "c3_after_gdi", "c4_after_user",
    "c4_after_gdi", "lifecycle3", "lifecycle4"]

proc parseControl(record: string): ColdPlatformMeasurement =
  ## Accepts exactly one record of the emitted protocol.
  ##
  ## Two shapes exist and both keep the budget at the first cycle:
  ##   * settled=false: cycles 1..2, second after must not exceed the first;
  ##   * settled=true: cycles 1..4 after the second grew; cycles 2, 3 and 4 must
  ##     report identical after counts for both resources, so the platform has
  ##     settled. Later cycles never widen the allowance.
  ## Every required field must appear exactly once, values must be digits inside
  ## the DWORD range, unknown fields are rejected and lifecycle flags must be 1.
  let line = record.strip
  if not line.startsWith("cold_platform_control "):
    result.reason = "control record missing"
    return
  var fields: seq[FieldPair]
  if not collectFields(line, fields):
    result.reason = "control record malformed: " & line
    return
  var completeCount = 0
  if uniqueValue(fields, "complete", completeCount) != "true" or completeCount != 1:
    result.reason = "control incomplete: " & line
    return
  var settledCount = 0
  let settled = uniqueValue(fields, "settled", settledCount)
  if settled notin ["true", "false"] or settledCount != 1:
    result.reason = "control settled flag missing or invalid: " & line
    return
  let isSettled = settled == "true"
  var required = @["complete", "settled", "lifecycle", "lifecycle2",
    "c1_before_user", "c1_before_gdi", "c1_after_user", "c1_after_gdi",
    "c2_after_user", "c2_after_gdi"]
  if isSettled:
    for key in SettlementFields: required.add(key)
  for key in required:
    var found = 0
    discard uniqueValue(fields, key, found)
    if found != 1:
      result.reason = "control field " & key & " appears " & $found & " times"
      return
  for item in fields:
    if item.key notin required:
      result.reason = "control record has unexpected field: " & item.key
      return
  var lifecycleCheck = 0
  if uniqueValue(fields, "lifecycle", lifecycleCheck) != "1" or
      uniqueValue(fields, "lifecycle2", lifecycleCheck) != "1":
    result.reason = "control lifecycle record invalid: " & line
    return
  if isSettled and (uniqueValue(fields, "lifecycle3", lifecycleCheck) != "1" or
      uniqueValue(fields, "lifecycle4", lifecycleCheck) != "1"):
    result.reason = "control settled lifecycle record invalid: " & line
    return
  var numberCheck = 0
  var beforeUser, beforeGdi, afterUser, afterGdi, secondUser, secondGdi: int
  if not parseDword(uniqueValue(fields, "c1_before_user", numberCheck), beforeUser) or
      not parseDword(uniqueValue(fields, "c1_before_gdi", numberCheck), beforeGdi) or
      not parseDword(uniqueValue(fields, "c1_after_user", numberCheck), afterUser) or
      not parseDword(uniqueValue(fields, "c1_after_gdi", numberCheck), afterGdi) or
      not parseDword(uniqueValue(fields, "c2_after_user", numberCheck), secondUser) or
      not parseDword(uniqueValue(fields, "c2_after_gdi", numberCheck), secondGdi):
    result.reason = "control record field value invalid: " & line
    return
  if isSettled:
    var thirdUser, thirdGdi, fourthUser, fourthGdi: int
    if not parseDword(uniqueValue(fields, "c3_after_user", numberCheck), thirdUser) or
        not parseDword(uniqueValue(fields, "c3_after_gdi", numberCheck), thirdGdi) or
        not parseDword(uniqueValue(fields, "c4_after_user", numberCheck), fourthUser) or
        not parseDword(uniqueValue(fields, "c4_after_gdi", numberCheck), fourthGdi):
      result.reason = "control settled field value invalid: " & line
      return
    if secondUser <= afterUser and secondGdi <= afterGdi:
      result.reason = "control claims settlement without a grown second cycle: " & line
      return
    if thirdUser != secondUser or thirdGdi != secondGdi or
        fourthUser != secondUser or fourthGdi != secondGdi:
      result.reason = "platform did not settle between cycles: " & line
      return
  elif secondUser > afterUser or secondGdi > afterGdi:
    result.reason = "platform control grew between cycles: " & line
    return
  result.beforeUser = beforeUser
  result.beforeGdi = beforeGdi
  result.afterUser = afterUser
  result.afterGdi = afterGdi
  result.secondAfterUser = secondUser
  result.secondAfterGdi = secondGdi
  result.settled = isSettled
  # Budget is always the first cycle's own delta.
  result.userDelta = afterUser - beforeUser
  result.gdiDelta = afterGdi - beforeGdi
  if result.userDelta < 0 or result.gdiDelta < 0:
    result.reason = "control decreased its own counts: " & line
    return
  result.ok = true

proc parserSelfCheck*(): string =
  ## Pure-text protocol checks: no Win32 call and no window, so it cannot
  ## disturb the cold baseline. Empty result means every case behaved.
  const twoCycle = "cold_platform_control complete=true settled=false " &
    "lifecycle=1 lifecycle2=1 c1_before_user=1 c1_before_gdi=0 " &
    "c1_after_user=4 c1_after_gdi=9 c2_after_user=4 c2_after_gdi=9"
  const settled = "cold_platform_control complete=true settled=true " &
    "lifecycle=1 lifecycle2=1 lifecycle3=1 lifecycle4=1 " &
    "c1_before_user=1 c1_before_gdi=0 c1_after_user=4 c1_after_gdi=9 " &
    "c2_after_user=5 c2_after_gdi=10 c3_after_user=5 c3_after_gdi=10 " &
    "c4_after_user=5 c4_after_gdi=10"
  let plain = parseControl(twoCycle)
  if not plain.ok: return "valid two-cycle record rejected"
  if plain.userDelta != 3 or plain.gdiDelta != 9: return "two-cycle budget wrong"
  if plain.settled: return "two-cycle record reported settlement"
  let observed = parseControl(settled)
  if not observed.ok: return "settled record rejected: " & observed.reason
  if not observed.settled: return "settled record not flagged"
  # The allowance must stay the first cycle's own delta, never the settled level.
  if observed.userDelta != 3 or observed.gdiDelta != 9:
    return "settled record widened the budget"
  if parseControl(settled.replace("c3_after_user=5", "c3_after_user=6")).ok:
    return "unsettled third cycle accepted"
  if parseControl(settled.replace("c4_after_gdi=10", "c4_after_gdi=11")).ok:
    return "unsettled fourth cycle accepted"
  if parseControl(settled.replace(" c4_after_gdi=10", "")).ok:
    return "missing settled field accepted"
  if parseControl(settled.replace("lifecycle3=1", "lifecycle3=0")).ok:
    return "failed third lifecycle accepted"
  if parseControl(settled.replace("c2_after_user=5", "c2_after_user=4")).ok:
    return "settlement claimed without growth accepted"
  if parseControl(twoCycle.replace("c2_after_user=4", "c2_after_user=5")).ok:
    return "non-settled growth accepted"
  if parseControl(twoCycle.replace("c1_before_gdi=0", "c1_before_gdi=")).ok:
    return "empty value accepted"
  if parseControl(twoCycle & " c1_after_user=4").ok: return "duplicate field accepted"
  if parseControl(twoCycle.replace("c1_after_user=4",
      "c1_after_user=4294967296")).ok: return "over-DWORD value accepted"
  if parseControl(twoCycle.replace("c1_after_user=4",
      "c1_after_user=99999999999999999999")).ok: return "overflowing digits accepted"
  if parseControl(twoCycle.replace(" c2_after_gdi=9", "")).ok:
    return "missing field accepted"
  if parseControl(twoCycle.replace("c1_after_user=4", "c1_after_user=-4")).ok:
    return "negative value accepted"
  if parseControl(twoCycle & " extra=1").ok: return "unexpected field accepted"
  ""

proc claimRecordPath(): tuple[path: string, ok: bool, reason: string] =
  ## Claims an exclusive, randomly named record file with std/tempfiles.
  ## Creation is exclusive, so ownership is proven by the syscall: a file that
  ## already exists is never adopted and never deleted.
  randomize()
  try:
    let (file, path) = createTempFile("leaf-cold-control-", ".txt")
    file.close()   # keep the name, hand the write to the child
    result = (path, true, "")
  except CatchableError as error:
    result = ("", false, "cannot claim a control record file: " & error.msg)

proc measureColdPlatformControl*(): ColdPlatformMeasurement =
  ## Runs this binary in a fresh process with a bounded wait. Results travel
  ## through an exclusively claimed record file (never a pipe), a timeout is
  ## terminated and reaped, and an unreadable exit status fails closed.
  let executable = getAppFilename()
  if executable.len == 0:
    result.reason = "cannot resolve the current executable"
    return
  let claimed = claimRecordPath()
  if not claimed.ok:
    result.reason = claimed.reason
    return
  let recordPath = claimed.path
  defer:
    if fileExists(recordPath): removeFile(recordPath)
  var process: Process
  try:
    process = startProcess(executable, args = @[ControlArgument, recordPath],
      options = {})
  except CatchableError as error:
    result.reason = "control process failed to start: " & error.msg
    return
  var exited = false
  var waited = 0
  var code = 0
  var codeKnown = false
  var statusError = ""
  try:
    while waited < ControlTimeoutMs:
      if not running(process):
        exited = true
        break
      sleep(ControlPollMs)
      waited += ControlPollMs
    if not exited:
      terminate(process)
      var reap = 0
      while reap < ControlReapMs:
        if not running(process):
          exited = true
          break
        sleep(ControlPollMs)
        reap += ControlPollMs
      if not exited:
        result.reason = "control process survived terminate; handle left for the OS"
        return
      result.reason = "control process exceeded " & $ControlTimeoutMs &
        " ms and was terminated after " & $waited & " ms"
  except CatchableError as error:
    result.reason = "control process wait failed: " & error.msg
  finally:
    # The exit status is read only while the child is known to be gone, and an
    # unreadable status is a failure: a complete record never overrides it.
    if exited:
      try:
        code = waitForExit(process)
        codeKnown = true
      except CatchableError as error:
        statusError = "control exit status unreadable: " & error.msg
    try: close(process)
    except CatchableError: discard
  if result.reason.len > 0: return
  if not codeKnown:
    result.reason = if statusError.len > 0: statusError
      else: "control exit status unknown"
    return
  if code != 0:
    var detail = ""
    if fileExists(recordPath):
      let size = getFileSize(recordPath)
      if size > 0 and size <= MaxRecordBytes:
        detail = " record=[" & readFile(recordPath).strip & "]"
    result.reason = "control process exited " & $code & detail
    return
  if not fileExists(recordPath):
    result.reason = "control process wrote no record"
    return
  let size = getFileSize(recordPath)
  if size <= 0 or size > MaxRecordBytes:
    result.reason = "control record size " & $size & " outside 1.." & $MaxRecordBytes
    return
  let contents = readFile(recordPath)
  var matches = 0
  for line in contents.splitLines:
    if line.strip.startsWith("cold_platform_control "): inc matches
  if matches != 1:
    result.reason = "control record count " & $matches & " (expected exactly 1)"
    return
  result = parseControl(contents)

block:
  ## Dispatch happens during module initialisation, before unittest and before
  ## any Leaf module initialisation in the importing test file.
  if paramCount() >= 2 and paramStr(1) == ControlArgument:
    quit(runControl(paramStr(2)))
