import leaf
import leaf/app_resources
when not (defined(android) or defined(js)): import leaf/project

component ProjectDemo:
  prop message: string
  state:
    pct = 0.0
    clicks = 0
  view:
    column:
      padding: 24
      gap: 12
      width: "full"
      text "Leaf Progress & Separator":
        styles: {"font_size": "24"}
      text "Pct: " & $pct & " (" & $clicks & ")":
        key: "status"
      text message:
        key: "message"
      progress pct, key = "main-progress", styles = style({"width": "240"})
      separator key = "default-sep"
      separator key = "sized-sep", styles = style({"width": "180", "height": "6"})
      row:
        gap: 8
        button "Zero", key = "btn-zero":
          pct = 0.0
          clicks += 1
        button "Fraction", key = "btn-frac":
          pct = 37.5
          clicks += 1
        button "Full", key = "btn-full":
          pct = 100.0
          clicks += 1
        button "Over", key = "btn-over":
          pct = 150.0
          clicks += 1
        button "Under", key = "btn-under":
          pct = -25.0
          clicks += 1

proc projectDemoApp*(resources: HostResources = nil): Application =
  let message = if resources != nil: resources.readAsset("message.txt")
    else:
      when defined(android) or defined(js): raise newException(UiError, "this application host requires HostResources")
      else: readFile(asset("message.txt"))
  app(ProjectDemo, (message: message), title = "Leaf Progress & Separator Demo")
