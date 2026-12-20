## Compile with nim js. Run with an empty #leaf-root and a #leaf-assets data element.
import std/[dom,base64]
import leaf
import leaf/components
import leaf/web
let data = document.getElementById("leaf-assets")
let root = document.getElementById("leaf-root")
let valid = encode("message.txt") & "\t" & encode("原始内容") & "\n"
var called = 0
var captured: HostResources
proc factory(r:HostResources):Application =
  inc called
  captured = r
  componentApplication(host(text(r.readAsset("message.txt"))),"Host")
template refuses(body:untyped) =
  block:
    var refused = false
    try: body
    except UiError: refused = true
    doAssert refused
data.textContent = cstring(valid & valid)
refuses: discard mountWebProject(factory)
doAssert called == 0 and root.childNodes.len == 0
data.textContent = ""
refuses: discard mountWebProject(factory)
doAssert called == 1 and root.childNodes.len == 0
var failedOwnerClosed = false
try: discard captured.readAsset("missing")
except UiError as e: failedOwnerClosed = e.msg == "resource host is closed"
doAssert failedOwnerClosed
data.textContent = cstring(valid)
let active = mountWebProject(factory)
doAssert called == 2 and $root.textContent == "原始内容"
doAssert captured.readAsset("message.txt") == "原始内容"
active.close()
doAssert root.childNodes.len == 0
var closed = false
try: discard captured.readAsset("message.txt")
except UiError as e: closed = e.msg == "resource host is closed"
doAssert closed
document.getElementById("result").textContent = "PASS invalid before factory; missing before mount; close revoked resources"
