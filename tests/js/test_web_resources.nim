## The browser service supplies bytes, never OS paths.
import leaf/[app_resources,core]
var calls = 0
let host = readOnlyResources(proc(path:string,limit:int):string =
  inc calls
  if path != "子/条目": fail("asset not included")
  "中文\0")
template rejects(body: untyped) =
  block:
    var failed = false
    try: body
    except UiError: failed = true
    doAssert failed
doAssert host.readAsset("子/条目",7) == "中文\0"
rejects: discard host.readAsset("子/条目",6)
rejects: discard host.readAsset("absent")
let before = calls
for path in ["../other","/outside","a\\b","C:/test","con.txt","\xff","a//b"]:
  rejects: discard host.readAsset(path)
rejects: discard host.dataPath("db")
rejects: discard host.asset("子/条目")
doAssert calls == before
host.close()
rejects: discard host.readAsset("子/条目")
doAssert calls == before
echo "PASS read-only resources: bounded bytes, portable path, no file capabilities, closed owner"

import std/[base64,strutils]
import leaf/web_assets
proc record(name,bytes:string):string = encode(name) & "\t" & encode(bytes) & "\n"
let packed = preparedWebResources(record("子/条目","\xff\0中文") & record("zero",""))
var copy = packed.readAsset("子/条目")
copy[0] = 'z'
doAssert packed.readAsset("子/条目") == "\xff\0中文"
doAssert packed.readAsset("zero",0) == ""
rejects: discard packed.readAsset("子/条目",7)
rejects: discard packed.readAsset("missing")
packed.close()
rejects: discard packed.readAsset("zero")
for data in ["broken", "bad record\n", "aA==\t  aa\n", "aA==\tW===\n",
    record("../out",""),record("n","a") & record("n","b"),
    record("x","a".repeat(MaxStringBytes+1))]:
  rejects: discard preparedWebResources(data)
var budget: WebAssetBudget
for i in 1..7: budget.charge("a",MaxStringBytes)
rejects: budget.charge("a",MaxStringBytes)
var count:WebAssetBudget
for i in 1..MaxWebAssets: count.charge("x",0)
rejects: count.charge("extra",0)
echo "PASS prepared package: binary/empty/owned reads, missing, individual/count/total limits, malformed records and duplicates"
