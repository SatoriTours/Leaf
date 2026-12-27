import std/strutils
import leaf
import ./model

proc updated(m: FormModel, f: proc(v: FormModel): FormModel): FormModel = f(m)

proc modeLabel(mode: EditMode): string =
  case mode
  of echoValue: "即时回写"
  of rejectValue: "拒绝更改"
  of trimValue: "去除首尾空格"

const formTheme = when defined(leafSystemTheme): systemTheme
                  elif defined(leafDarkTheme): shadcnDark
                  else: shadcnLight
const actionHeight = if formTheme.isShadcn: "36" else: "32"
let compactAction = style({"width": "104", "height": actionHeight})
let auxiliaryAction = style({"height": actionHeight})

let NativeForms = defineComponent[int, State[FormModel]]("ExampleNativeForms",
  proc(ctx: MountContext, p: int): State[FormModel] =
    ctx.state(FormModel(name: "林夏", notifications: true)),
  proc(ctx: ComponentContext, p: int, model: State[FormModel]): UiDescription =
    let m = ctx.value(model)
    let body = column(@[
      column(@[
        text("个人设置", key="title", variant="primary",
          styles=style({"font_size":(if formTheme.isShadcn: "24" else: "22"), "weight":"semibold"})),
        text("管理显示名称和通知偏好。更改仅在当前窗口保留。", key="description", variant="secondary")],
        key="heading", styles=style({"width":"full", "gap":"4"})),
      column(@[
        text("显示名称", key="mode", styles=style({"weight":"medium"})),
        input(m.name, key="name", placeholder="输入中文、日文或 emoji", resetToken=m.reset,
          variant=(if m.nameInvalid: "danger" else: "default"),
          styles=style({"width": "full", "height": "36"}),
          onChange=(proc(e: Event) =
            if m.conflictMode and e.composition in {compositionStart, compositionUpdate, compositionResult}:
              discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
                result = x; result.name = "组合期间的模型冲突值"))
            elif m.mode == echoValue:
              discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
                result = x; result.name = e.value))
            elif m.mode == trimValue:
              discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
                result = x; result.name = e.value.strip()))),
          onSubmit=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = v.saveForm()))),
        text((if m.nameInvalid: "显示名称不能为空，请输入后重试。" else: "支持中文和 emoji。按 Enter 保存。"),
          key="nameHint", variant=(if m.nameInvalid: "danger" else: "secondary"),
          styles=style({"width":"full", "height":"24"}))],
        key="field", styles=style({"width":"full", "gap":"6"})),
      column(@[
        switch("接收通知", m.notifications, key="notifications", styles=style({"height":"36"}),
          onChange=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
            result = x; result.notifications = e.checked)))),
        switch("模拟输入法冲突", m.conflictMode, key="conflict", styles=style({"height":"36"}),
          onChange=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
            result = x; result.conflictMode = e.checked))))],
        key="options", styles=style({"width":"full", "gap":"2"})),
      row(@[
        button("保存", key="save", styles=compactAction,
          icon=(if formTheme.isShadcn: ButtonIcon.save else: ButtonIcon.none),
          onClick=(proc(e: Event) =
            discard model.update(proc(v: FormModel): FormModel = v.saveForm()))),
        button("重置", key="reset", styles=compactAction, variant="secondary",
          icon=(if formTheme.isShadcn: ButtonIcon.refresh else: ButtonIcon.none),
          onClick=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
          result = x; result.name = "林夏"; result.attempted = false; inc result.reset)))),
        button("切换输入模式", key="nextMode", styles=auxiliaryAction, variant="ghost", onClick=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
          result = x; result.mode = (if x.mode == trimValue: echoValue else: succ(x.mode))))))],
        key="actions", styles=style({"gap": "8"})),
      column(@[
        text("已提交 " & $m.count & " 次 · " &
          (if m.nameInvalid: "尚未保存，请补全名称"
           elif not m.formDirty: "当前状态已记录"
           elif m.hasSaved: "更改尚未保存" else: "尚未提交"), key="count",
            variant=(if m.nameInvalid: "danger" else: "default")),
        text("输入模式 · " & m.mode.modeLabel & "    当前值 · " & m.name, key="model", variant="secondary", singleLine=true, styles=style({"width":"full"})),
        progress(float64(m.count mod 101), key="progress", styles=style({"width":"full", "height":"8"}))],
        key="feedback", styles=style({"width":"full", "gap":"6"})),
      separator(styles=style({"width":"full", "height":"1"})),
      column(@[
        text("异常处理测试", key="candidate", variant="secondary", styles=style({"width": (if m.invalidCandidate: "-1" else: "auto")})),
        row(@[
          button("模拟校验失败", key="failCandidate", styles=auxiliaryAction, variant="secondary", onClick=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
            result = x; result.invalidCandidate = true; result.name = "失败候选后的重置值"; inc result.reset)))),
          button("恢复表单", key="recoverCandidate", styles=auxiliaryAction, variant="secondary", onClick=(proc(e: Event) = discard model.update(proc(v: FormModel): FormModel = updated(v, proc(x: FormModel): FormModel =
            result = x; result.invalidCandidate = false))))],
          key="failureActions", styles=style({"gap": "8"}))],
        key="diagnostics", styles=style({"width":"full", "gap":"8"}))],
      key="form", styles=(if formTheme.isShadcn:
        style({"padding": "32", "gap": "22", "width": "full"})
        else: style({"padding": "24", "gap": "18", "width": "full"})))
    host(body))

let application = app(component(NativeForms, 0), title = "Leaf Native Forms", width = 640, height = 720)
  .withNativeTheme(formTheme)
quit run(application)
