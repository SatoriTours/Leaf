import std/strutils
import leaf
import leaf/app_resources
when not (defined(android) or defined(js)): import leaf/project

proc editorLayout(mode:int):Styles =
  case mode
  of 1: style({"width":"160","height":"32","max_width":"1"})
  of 2: style({"width":"160","height":"32","min_width":"48","max_width":"100"})
  else: style({"width":"160","height":"32"})

component ProjectDemo:
  prop message:string
  state:
    mode=0
    draft="Leaf"
    accept=false
    count=0
  view:
    column:
      styles: {"width":"full","height":"full","padding":"12","gap":"6","max_width":"400"}
      text "布局约束"
      text message
      row:
        styles: {"width":"full","height":"32"}
        input draft:
          key: "editor"
          styles: editorLayout(mode)
          onChange(e):
            draft=e.value
            if draft.endsWith("!"): mode=1
            elif draft.endsWith("?"): mode=2
        button "切换", key="cycle":
          mode=(mode+1) mod 3
          count+=1
      checkbox "同意 <条款>", accept, key="agree":
        onChange(e):accept=e.checked
      text "Count: " & $count
      text "编辑：" & draft
      text "Wrap one two three four five six seven eight nine ten eleven twelve":
        styles: {"width":"full","max_width":"230"}
      row:
        styles: {"width":"full","height":"24"}
        text "甲":
          styles: {"width":"full","min_width":"20"}
        text "乙":
          styles: {"width":"full"}

      progress float(count) * 18.75, key = "progress"
      row:
        styles: {"width":"full","height":"36","gap":"4","align":(if mode == 1: "stretch" else: "start")}
        separator key = "hairline"
        separator key = "sized", styles = style({"width":"24","height":"6"})

proc projectDemoApp*(resources:HostResources=nil):Application =
  let message=if resources!=nil:resources.readAsset("message.txt")
    else:
      when defined(js) or defined(android):raise newException(UiError,"host resources required")
      else:readFile(asset("message.txt"))
  app(ProjectDemo,(message:message),title="Layout",width=420,height=420)
