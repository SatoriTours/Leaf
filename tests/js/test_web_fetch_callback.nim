import std/dom
import leaf/web

let output = document.getElementById("result")
fetchText("data:text/plain,leaf-callback") do (response: WebResponse):
  if output != nil:
    output.textContent = cstring(if response.ok and response.body == "leaf-callback":
      "ok:" & $response.status
    else:
      "failed")
