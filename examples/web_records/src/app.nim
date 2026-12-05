## Copy into a leaf init project's src/app.nim. The host owns persistence.
import std/options
import leaf
import leaf/app_resources

const noteKey = "笔记:\"🙂\""

component Notebook:
  prop resources: HostResources
  prop initial: string
  state:
    draft = ""
    status = initial
  view:
    column:
      padding: 24
      gap: 12
      text "Notebook"
      textField draft, key = "draft", placeholder = "写一条笔记"
      button "Save", key = "save":
        try:
          resources.writeRecord(noteKey, draft)
          status = "Saved: " & draft
        except UiError as e:
          status = "Error: " & e.msg
      text status:
        key: "status"

proc projectDemoApp*(resources: HostResources = nil): Application =
  var initial: string
  try:
    let stored = resources.readRecord(noteKey)
    initial = if stored.isSome: "Saved: " & stored.get else: "No record"
  except UiError as e:
    initial = "Error: " & e.msg
  app(Notebook, (resources: resources, initial: initial), title = "Notebook")
