## Window-root composition and keyed, stateful P1/P2 examples.
import std/options
import leaf
import leaf/ui as standard
import leaf/ui/[gallery, avatar, icons, gallery_image]

const previewBitmap* = staticRead("preview.bmp")
const previewPng = staticRead("preview.png")
import ./[catalog, model, structured_examples,action_examples,navigation_examples,data_examples,message_examples,document_examples,visual_examples,workspace_examples,speech_examples]
import leaf/[gallery_message_protocol,gallery_question_protocol,component_description]
export structured_examples.GalleryAction

proc galleryView*(m: GalleryModel, bindAction: GalleryAction, questionGate:QuestionnaireGate=nil,
    historyGate:MessageHistoryGate=nil,mobile=false, directory:Callback=nil, fromCatalog=false): Node =
  let mode = if m.dark: UiColorMode.dark else: UiColorMode.light
  var entries:seq[CatalogItem]
  if mobile and not fromCatalog:
    for id in p1Ids:
      for item in componentCatalog:
        if item.id==id:entries.add(item)
  else:entries=itemsIn(m.category)
  var index=0
  for i,item in entries:
    if item.id==m.demo: index=i
  let item=entries[index]
  proc row(nodes: seq[Node]): Node =
    core.ui(NodeKind.row,children=nodes,styles=style({"gap":"8","align":"center","width":"full"}))
  proc stack(nodes: seq[Node], key=""): Node =
    core.ui(NodeKind.column,children=nodes,key=key,styles=style({"gap":"10","width":"full"}))
  proc text(value: string, key=""): Node =
    standard.fieldDescription(value,key)
  proc btn(caption,key:string, action: Callback = nil, disabled=false,
      variant=UiVariant.outline): Node =
    gallery.button(caption,action,key,variant=variant,disabled=disabled)
  proc modeChange(): Callback =
    bindAction(proc(v: var GalleryModel,e: Event)=v.dark=not v.dark)
  proc openItem(id: string): Callback =
    bindAction(proc(v: var GalleryModel,e: Event)=v=v.selectDemo(id))
  proc openCategory(category: string): Callback =
    let first=itemsIn(category)[0].id
    bindAction(proc(v: var GalleryModel,e: Event) =
      if v.category!=category:
        v.category=category
        v=v.selectDemo(first))
  var navigation:seq[Node]
  for category in categories:
    navigation.add(btn(category,"nav-"&category,openCategory(category),
      variant=(if category==m.category: UiVariant.secondary else: UiVariant.outline)))
  let nextItem=entries[min(index+1,entries.high)].id
  let prevItem=entries[max(index-1,0)].id
  var quick:seq[Node]
  for entry in entries:
    if entry.id in p1Ids:
      quick.add(gallery.button(entry.zh,openItem(entry.id),key="p1-"&entry.id,
        size=UiSize.sm,variant=(if entry.id==item.id:UiVariant.secondary else:UiVariant.outline)))
  for entry in entries:
    if entry.id in p2Ids:
      quick.add(gallery.button("首个 P2",openItem(entry.id),key="p2-first",size=UiSize.sm,
        variant=UiVariant.outline))
      break
  for entry in entries:
    if entry.id in p3Ids:
      quick.add(gallery.button("首个 P3",openItem(entry.id),key="p3-first",size=UiSize.sm))
      break
  let accept=standard.switch("接受变更请求",m.acceptP2,key="p2-accept",
    onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.acceptP2=e.checked))
  let animate=btn((if m.loading:"卸载动画" else:"重新加载"),"animation-toggle",
    bindAction(proc(v:var GalleryModel,e:Event)=v.loading=not v.loading))
  var example:seq[Node]
  case item.id
  of "root":
    example = @[text("窗口根：gallery-root · 同一 Leaf Runtime 与原生宿主"),
      text(if m.dark: "根表面应用画廊深色" else: "根表面应用画廊浅色"),
      btn("切换根表面","root-theme",modeChange())]
  of "theme":
    example = @[text(if m.dark: "当前画廊主题：深色" else: "当前画廊主题：浅色"),
      btn("切换当前窗口主题","theme-example",modeChange())]
  of "button":
    example = @[row(@[
      gallery.button("新建草稿", bindAction(proc(v:var GalleryModel,e:Event)=inc v.clicks),
        key="primary",icon=ButtonIcon.plus),
      btn("次要","secondary",bindAction(proc(v:var GalleryModel,e:Event)=inc v.clicks)),
      btn("删除","danger",bindAction(proc(v:var GalleryModel,e:Event)=v.clicks=0),variant=UiVariant.destructive),
      btn("不可用","disabled",disabled=true),
      gallery.button("加载中",key="loading",loading=true),
      gallery.button("关闭提示", bindAction(proc(v:var GalleryModel,e:Event)=inc v.closeRequests),
        key="icon-action",variant=UiVariant.ghost,size=UiSize.iconSm,icon=ButtonIcon.close)]),
      text("本地动作次数：" & $m.clicks & "；关闭请求：" & $m.closeRequests)]
  of "input","label","form":
    let submit=bindAction(proc(v:var GalleryModel,e:Event)=v=v.submitDraft())
    example = @[standard.field(@[
      standard.label("项目名称","draft-label"),
      gallery.input(m.draft, bindAction(proc(v:var GalleryModel,e:Event)=v=v.editDraft(e.value)),
        key="draft",placeholder="例如：北岸设计",onSubmit=(if item.id=="form": submit else:nil),
        invalid=m.error.len>0,resetToken=m.reset),
      (if m.error.len>0:standard.fieldError(m.error,"draft-help")
       else:text("输入支持中文、选区和原生撤销；切页保留模型草稿。","draft-help"))],key="draft-field")]
    if item.id=="form":
      example.add(row(@[
        btn("提交本地表单","submit",submit,variant=UiVariant.default),
        btn("取消更改","cancel",bindAction(proc(v:var GalleryModel,e:Event)=v=v.cancelDraft()))]))
      example.add(text(if m.saved.len==0:"尚无通过校验的记录。" else:"已保存到内存。"))
    elif item.id=="input":
      example.add(standard.field(@[standard.label("只读示例"),
        gallery.input("受策略限制",key="disabled-edit",disabled=true)]))
    else:
      example.add(text("项目名称标签与原生输入框关联。"))
  of "checkbox":
    example = @[
      standard.checkbox("半选可切换：当前 " & $m.check,m.check,key="tristate",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=
          if e.checkState.isSome:v=v.requestCheck(e.checkState.get))),
      standard.switch("接受三态变更",m.acceptChecks,key="accept-check",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.acceptChecks=e.checked)),
      standard.checkbox("布尔已选",true,key="boolean"),
      standard.checkbox("禁止修改",false,key="disabled-check",disabled=true)]
  of "switch":
    example = @[standard.switch("显示通知",m.notifications,key="notifications",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.notifications=e.checked)),
      standard.switch("策略限制",false,key="disabled-switch",disabled=true),
      text(if m.notifications:"通知设置：开启（本地模型）" else:"通知设置：关闭")]
  of "avatar":
    example = @[row(@[avatar.avatar("林","avatar-ln"),avatar.avatar("王小安","avatar-wxa"),
      avatar.avatar("Lin Yi","avatar-ly"),avatar.avatar("","avatar-default"),
      avatarImage("山间头像",previewPng,"avatar-image"),avatarImage("图片失败","损坏","avatar-failure")]),
      text("本地透明 PNG 圆形裁切；坏图回退到姓名缩写，无网络。")]
  of "icon":
    example = @[row(@[icons.icon(ButtonIcon.plus,"新建","icon-plus"),
      icons.icon(ButtonIcon.star,"收藏","icon-star"),icons.icon(ButtonIcon.notebook,"笔记","icon-book"),
      icons.icon(ButtonIcon.close,"关闭","icon-close"),icons.icon(ButtonIcon.person,"用户","icon-person")]),
      text("16 DIP 矢量基准，与按钮矢量共享路径。")]
  of "textarea":
    example= @[standard.field(@[standard.label("评审备注"),
      standard.textarea(m.editor,key="p2-editor",height=104,placeholder="支持多行中文",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.editor=e.value)),
      text(if mobile:"原生多行编辑；切页保留模型内容。" else:"真实 EDIT：多行、选区和 Undo；切页保留模型内容。")]),
      standard.textarea("禁用示例",key="p2-editor-disabled",disabled=true)]
  of "radio":
    example= @[standard.radioGroup(@[
      standard.radioGroupItem("normal","标准","radio-normal"),
      standard.radioGroupItem("compact","紧凑","radio-compact"),
      standard.radioGroupItem("locked","策略限制","radio-locked",disabled=true)],
      value=m.radio,label="显示密度",key="p2-radio",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v=v.requestRadio(e.value))),
      accept,text(if m.radio=="compact":"已接受：紧凑" else:"已接受：标准")]
  of "toggle":
    example= @[row(@[gallery.toggle("固定到侧栏",m.pressed,
      bindAction(proc(v:var GalleryModel,e:Event)=v=v.requestToggle(e.checked)),key="p2-toggle"),
      gallery.toggle("不可用",false,key="p2-toggle-disabled",disabled=true)]),accept]
  of "badge":
    example= @[row(@[icons.icon(ButtonIcon.notebook,"收件箱"),text("未读"),
      standard.badge("8"),standard.badge("99+",variant=UiVariant.secondary)]),
      text("Badge 概括计数；不承载分类语义。")]
  of "tag":
    example= @[row(@[gallery.tag("设计"),gallery.tag("文档"),gallery.tag("工作区")]),
      text("Tag 标明类别，与未读数角标独立。")]
  of "kbd":
    example= @[row(@[text("应用快捷键说明"),standard.kbdGroup(@[standard.kbd("Ctrl"),standard.kbd("K")])]),
      row(@[text("关闭对话框"),standard.kbd("Esc")])]
  of "alert":
    example= @[standard.alert(@[
      standard.alertTitle(if m.alertError:"保存失败" else:"保存成功"),
      standard.alertDescription(if m.alertError:"请检查本地权限；草稿保留。" else:"已接受当前更改。")],
      key="p2-alert",variant=(if m.alertError:UiVariant.destructive else:UiVariant.default)),
      btn("切换提示内容","p2-alert-toggle",bindAction(proc(v:var GalleryModel,e:Event)=v.alertError=not v.alertError))]
  of "group-box":
    example= @[gallery.groupBox("预览偏好",@[
      standard.checkbox("显示组件边界",m.notifications,onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.notifications=e.checked)),
      standard.checkbox("策略限制",false,disabled=true)],key="p2-group")]
  of "description-list":
    example= @[gallery.descriptionList([
      ("文件","组件设计与本地演示资源说明"),("更新记录","这是一段较长的中文说明，用于核对窄窗口换行后是否能完整阅读。"),
      ("来源",(if mobile:"本地项目 / Android 原生画廊" else:"本地项目 / Windows 原生画廊"))],key="p2-description")]
  of "progress":
    example= @[(if m.indeterminate:stack(@[],key="animation-slot") else:standard.progress(m.percent,key="p2-progress")),
      text(if m.indeterminate:"不提供确定百分比" else:("导入进度 " & $m.percent & "%")),
      row(@[btn("推进","p2-progress-step",bindAction(proc(v:var GalleryModel,e:Event)=v.percent=min(100,v.percent+16)),
        disabled=m.indeterminate or m.percent==100),
      btn("重置","p2-progress-reset",bindAction(proc(v:var GalleryModel,e:Event)=v.percent=0), disabled=m.indeterminate),
      btn("切换进度模式","p2-progress-mode",bindAction(proc(v:var GalleryModel,e:Event)=v.indeterminate=not v.indeterminate))])]
  of "skeleton","spinner":
    example= @[(if m.loading:stack(@[],key="animation-slot") else:text("本地内容已显示。")),animate]
    if m.loading and item.id=="spinner":example.add(text("等待本地任务 · 不确定进度"))
  of "image":
    example= @[row(@[gallery_image.image(previewPng,"山景 · 包含",key="p2-contain",width=205,height=120),
      gallery_image.image(previewPng,"山景 · 裁切",key="p2-cover",fit=ImageFit.cover,width=170,height=120)]),
      text(if mobile:"同一张本地透明 PNG：上图完整包含，下图居中裁切。" else:"同一张本地透明 PNG：左侧完整包含，右侧居中裁切。"),
      gallery_image.image("bad","坏图回退",key="p2-fallback",width=160,height=34)]
  of "attachment":
    example= @[gallery.attachment("preview.bmp","本地 BMP · " & $previewBitmap.len & " 字节",m.attachmentPresent,
      bindAction(proc(v:var GalleryModel,e:Event)=v=v.requestAttachment(false)),
      bindAction(proc(v:var GalleryModel,e:Event)=v=v.requestAttachment(true)),key="p2-attachment"),
      standard.switch("保护附件（拒绝删除请求）",m.protectAttachment,key="p2-protect",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.protectAttachment=e.checked)),
      text("仅移除或恢复本地条目，不删除文件，不上传或下载。")]
  of "number-input","slider","rating","select","combobox","calendar","date-picker","time-field","otp-input","color-picker":
    example=p3Example(item.id,m,bindAction,mobile)
  of "dialog","popover","tooltip","menu","dropdown-button","notification","sheet","command":
    example=p4Example(item.id,m,bindAction,mobile)
  of "accordion","collapsible","tabs","sidebar","toolbar","status-bar","scrollable","resizable","settings","stepper":
    example=p5Example(item.id,m,bindAction,mobile)
  of "list","pagination","data-table","tree","virtual-list":
    example=p6Example(item.id,m,bindAction,mobile)
  of "bubble","marker","message","message-scroller","questionnaire":
    example=p7Example(item.id,m,bindAction,
      (if questionGate==nil:newQuestionnaireGate() else:questionGate),
      (if historyGate==nil:newMessageHistoryGate() else:historyGate),mobile)
  of "text-view","editor","diff":
    example=p8aExample(item.id,m,bindAction,mobile)
  of "chart","carousel":
    example=p8bExample(item.id,m,bindAction,mobile)
  of "dock","grid-layout":
    example=p8cExample(item.id,m,bindAction,mobile)
  of "speech":
    example=p8dExample(m,bindAction)
  else:
    example = @[text("计划中 · 尚未实现此原生组件。")]
  if mobile:
    # Keep the same keyed controls and callbacks; wrap the wider desktop button strip.
    if item.id=="button":
      let buttons=example[0].children
      let status=example[1]
      example = @[]
      for start in countup(0,buttons.high,2):
        example.add(row(buttons[start..<min(start+2,buttons.len)]))
      example.add(status)
    if item.id=="image":example[0]=stack(example[0].children)
    let pages=if fromCatalog:row(@[btn("返回分类","directory-back",directory),
      btn((if m.dark:"浅色" else:"深色"),"window-theme",modeChange())]) else:row(@[btn("上一项","previous",openItem(prevItem),disabled=index==0),
      btn("下一项","next",openItem(nextItem),disabled=index==entries.high),
      btn((if m.dark:"浅色" else:"深色"),"window-theme",modeChange())])
    var header= @[standard.cardTitle("Leaf · 原生组件画廊")]
    if not fromCatalog:header.add(btn("组件目录 · 全部 70 项","directory",directory))
    return core.ui(NodeKind.column,key="gallery-content",
      children=header & @[pages,
        text($(index+1) & " / " & $entries.len & " · " & item.zh & "  " & item.name),
        stack(example,item.id)],styles=style({"width":"full","padding":"12","gap":"8"}))
  var content = @[
    standard.cardTitle("Leaf · 原生组件画廊"),
    row(@[text("P1–P8d · 70 项原生样例"),btn((if m.dark:"切换浅色" else:"切换深色"),"window-theme",modeChange())]),
    row(navigation)]
  # Keep natural-width shortcuts inside narrow clients without remounting on resize.
  for start in countup(0,quick.high,4):
    content.add(row(quick[start..<min(start+4,quick.len)]))
  content.add(row(@[btn("上一项","previous",openItem(prevItem),disabled=index==0),
    btn("下一项","next",openItem(nextItem),disabled=index==entries.high),
    text($(index+1) & " / " & $entries.len & " · " & m.category)]))
  content.add(standard.card(@[standard.cardTitle(item.zh & "  " & item.name),stack(example,item.id)],
    key="example-card"))
  standard.theme(mode,core.ui(NodeKind.column,key="gallery-content",children=content,
    styles=style({"width":"full","padding":"16","gap":"12"})),key="gallery-root")

proc galleryDescription*(m:GalleryModel,bindAction:GalleryAction,
    questionGate:QuestionnaireGate,historyGate:MessageHistoryGate,mobile=false,directory:Callback=nil,fromCatalog=false):UiDescription =
  # Only the active example owns an animation; leave or hide it by unmounting.
  proc describe(node:Node):UiDescription =
    if node.key=="animation-slot":
      case m.demo
      of "skeleton":return standard.skeleton(230,28,key=node.key)
      of "spinner":return standard.spinner(label="等待本地任务",key=node.key)
      of "progress":return gallery.indeterminateProgress("正在处理",key=node.key)
      else:discard
    if node.kind==NodeKind.virtualList:
      if mobile and m.demo=="virtual-list" and node.key=="p6-virtual":return keyedNodeListInternal(node)
      return host(node)
    var kids:seq[UiDescription]
    for child in node.children:kids.add(describe(child))
    hostShell(node,kids)
  describe(galleryView(m,bindAction,questionGate,historyGate,mobile,directory,fromCatalog))
