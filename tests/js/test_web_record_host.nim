## Run only in test_web_records.py's fresh private browser profile.
import std/[dom, options, strutils]
import leaf
import leaf/components
import leaf/web

template refused(body: untyped): string =
  var message = ""
  try: body
  except UiError as e: message = e.msg
  doAssert message.len > 0
  message

var records: HostResources
proc application(r: HostResources): Application =
  records = r
  componentApplication(host(text("records")), "records")

let mount = mountWebProject(application)
let key = "中\0:\"🙂"
doAssert records.readRecord(key).isNone
records.writeRecord(key, "旧\0值")
let value = repeat("🙂", 16384)
let longKey = repeat("🙂", 32)
records.writeRecord(longKey, value)
doAssert records.readRecord(longKey).get == value
discard refused: records.writeRecord(longKey & "x", "")
discard refused: records.writeRecord("", "")
discard refused: records.writeRecord(key, value & "x")
for bad in ["\xff", "\xe0\x80\x80", "\xed\xa0\x80", "\xf4\x90\x80\x80"]:
  discard refused: records.writeRecord(key, bad)
  discard refused: discard records.readRecord(bad)
doAssert records.readRecord(key).get == "旧\0值"
let readOnly = readOnlyResources(proc(name:string, limit:int):string = "")
discard refused: discard readOnly.readRecord(key)
discard refused: readOnly.writeRecord(key, "")

# Only this test page simulates a policy denial. Don't change browser settings.
{.emit: """const descriptor = Object.getOwnPropertyDescriptor(window,'localStorage');
Object.defineProperty(window,'localStorage',{configurable:true,get(){
throw new DOMException('storage access denied','SecurityError')}});""".}
let deniedRead = refused: discard records.readRecord(key)
doAssert "refused record read" in deniedRead
let deniedWrite = refused: records.writeRecord(key, "new")
doAssert "refused record write" in deniedWrite
{.emit: "Object.defineProperty(window,'localStorage',descriptor);".}
doAssert records.readRecord(key).get == "旧\0值"

# Fill real browser storage with bounded writes in this disposable profile.
# Once a new full-sized entry fails, consume the last partial entry's space so
# replacing our small old value with a full-sized one will also fail.
var hitQuota = false
for n in 0..<128:
  try: records.writeRecord("fill:" & $n, value)
  except UiError as e:
    doAssert "refused record write" in e.msg
    hitQuota = true
    break
doAssert hitQuota
try: records.writeRecord("tail", repeat("x", 1024))
except UiError: discard
let full = refused: records.writeRecord(key, value)
doAssert "refused record write" in full
doAssert records.readRecord(key).get == "旧\0值"

let stale = records
mount.close()
discard refused: stale.writeRecord(key, "new")
discard refused: discard stale.readRecord(key)
let reopened = mountWebProject(application)
doAssert records.readRecord(key).get == "旧\0值"
reopened.close()
document.getElementById("result").textContent = "PASS record limits, denied, real quota, close"
