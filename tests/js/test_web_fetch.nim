import std/[asyncjs, dom]
import leaf/web_fetch

proc main() {.async.} =
  let response = await fetchText("data:text/plain,leaf-fetch")
  let output = document.getElementById("result")
  if output == nil:
    return
  output.textContent = cstring(if response.ok and response.body == "leaf-fetch":
    "ok:" & $response.status
  else:
    "failed")

discard main()
