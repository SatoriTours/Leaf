import leaf
import leaf/app_resources
when not (defined(android) or defined(js)): import leaf/project

component ProjectDemo:
  prop message: string
  state:
    count = 0
    agreed = false
    notices = true
  view:
    column:
      padding: 24
      gap: 12
      text "Leaf Project":
        styles: {"font_size": "26"}
      text "Count: " & $count:
        key: "count"
      text message:
        key: "message"
      checkbox "同意 <b>条款</b>", agreed, key = "agree":
        onChange(e):
          agreed = e.checked
          count += 1
      switch "通知", notices, key = "notices":
        onChange(e):
          notices = e.checked
          count += 1
      checkbox "锁定", true, key = "locked", disabled = true
      button "Add", key = "add":
        count += 1

proc projectDemoApp*(resources: HostResources = nil): Application =
  let message = if resources != nil: resources.readAsset("message.txt")
    else:
      when defined(android) or defined(js): raise newException(UiError, "this application host requires HostResources")
      else: readFile(asset("message.txt"))
  app(ProjectDemo, (message: message), title = "Leaf Project Demo")
