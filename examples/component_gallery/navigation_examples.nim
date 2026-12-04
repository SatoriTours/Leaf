## P5 Gallery models use public components; no implicit storage or routing.
import std/[strutils]
import leaf
import leaf/ui as ui
import leaf/ui/[gallery,gallery_navigation]
import ./[model,structured_examples]

const Pages=[
  NavigationChoice(id:"overview",label:"概览"),
  NavigationChoice(id:"changes",label:"改动"),
  NavigationChoice(id:"scope",label:"说明",disabled:true)]
const Routes=[
  NavigationChoice(id:"overview",label:"概览",group:"工作区"),
  NavigationChoice(id:"components",label:"组件",group:"工作区"),
  NavigationChoice(id:"settings",label:"设置",group:"管理")]

proc p5Example*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  proc info(value:string):Node=ui.fieldDescription(value)
  proc preview(title:string,content:seq[Node]):Node =
    if mobile:gallery.groupBox(title,content)
    else:ui.card(@[ui.cardTitle(title)] & content)
  proc action(caption,key:string,update:proc(v:var GalleryModel,e:Event)):Node =
    gallery.button(caption,bindAction(update),key)
  proc choose(update:proc(v:var GalleryModel,e:Event)):NavigationRequest =
    let request=bindAction(update)
    result=proc(id:string)=request(Event(kind:change,value:id))
  let reject=ui.switch("拒绝切换请求",m.rejectNav,key="p5-reject",
    onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.rejectNav=e.checked))
  case id
  of "accordion":
    let request=choose(proc(v:var GalleryModel,e:Event)=
      if not v.rejectNav:v.openedRule=e.value)
    result= @[reject,accordion([
      TabPage(item:NavigationChoice(id:"sizes",label:"尺寸规则"),panel:info("默认控件高 34 DIP。")),
      TabPage(item:NavigationChoice(id:"colors",label:"颜色规则"),panel:info("强调色用于主要动作与选择。")),
      TabPage(item:NavigationChoice(id:"layout",label:"布局规则"),panel:info("使用稳定的间距令牌。"))],
      m.openedRule,request,key="p5-accordion")]
  of "collapsible":
    result= @[reject,collapsible("高级选项",m.disclosureOpen,
      ui.checkbox("预览时显示行号",m.lineNumbers,key="line-numbers",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.lineNumbers=e.checked)),
      bindAction(proc(v:var GalleryModel,e:Event)=
        if not v.rejectNav:v.disclosureOpen=e.open),key="p5-collapsible")]
  of "tabs":
    let draft=ui.field(@[ui.label("当前版本草稿"),gallery.input(m.navDraft,
      bindAction(proc(v:var GalleryModel,e:Event)=v.navDraft=e.value),key="tab-draft")])
    result= @[reject,tabs("项目说明",[
      TabPage(item:Pages[0],panel:draft),
      TabPage(item:Pages[1],panel:info("本轮增添窗口布局和键盘导航。")),
      TabPage(item:Pages[2],panel:info("此页禁用。"))],m.activeTab,
      choose(proc(v:var GalleryModel,e:Event)=
        if not v.rejectNav:v.activeTab=e.value),key="p5-tabs")]
  of "sidebar":
    let panel=if m.sidebarOpen:
      sidebar("工作区栏目",Routes,m.sidePage,choose(proc(v:var GalleryModel,e:Event)=v.sidePage=e.value),
        key="p5-sidebar")
      else:info("侧栏已折叠")
    let summary=info(case m.sidePage
      of "components":"当前栏目：组件；可浏览控件实例。"
      of "settings":"当前栏目：设置；调整预览偏好。"
      else:"当前栏目：概览；查看项目摘要。")
    let workspace=preview("设计工作区",@[summary])
    result= @[action("切换侧边栏","toggle-sidebar",proc(v:var GalleryModel,e:Event)=v.sidebarOpen=not v.sidebarOpen),
      core.ui(NodeKind.row,children= @[panel,workspace],
        styles=style({"width":"full","gap":"10","align":"stretch"}))]
  of "toolbar":
    let store=bindAction(proc(v:var GalleryModel,e:Event)=
      case e.value
      of "restore":v.activeTool="select";v.gridTool=false
      of "grid":v.gridTool=e.checked
      else:
        if e.checked:v.activeTool=e.value)
    result= @[toolbar("预览工具",[
      ToolAction(id:"select",label:"选择工具",toggle:true,pressed:m.activeTool=="select"),
      ToolAction(id:"pan",label:"平移工具",toggle:true,pressed:m.activeTool=="pan"),
      ToolAction(id:"grid",label:"辅助网格",toggle:true,pressed:m.gridTool),
      ToolAction(id:"restore",label:"恢复",icon:ButtonIcon.restore)],
      proc(id:string,pressed:bool)=store(Event(kind:change,value:id,checked:pressed)),key="p5-toolbar"),
      preview("主题预览",@[info((if m.activeTool=="pan":"平移模式" else:"选择模式") &
        (if m.gridTool:" · 网格开启" else:" · 网格关闭"))])]
  of "status-bar":
    result= @[preview("theme.css",@[]),
      statusBar("编辑器状态",(if m.connected:"已连接" else:"已离线"),"main","UTF-8",key="p5-status"),
      action("切换连接状态","status-change",proc(v:var GalleryModel,e:Event)=v.connected=not v.connected)]
  of "scrollable":
    var rows:seq[Node]
    for i,name in ["添加边框令牌","合并主题定义","补充键盘焦点","校准表单间距",
        "更新头像尺寸","修订表格样式","测试窄屏布局","完成浏览器预览"]:
      rows.add(info($(i+1) & " · " & name))
    result= @[scrollable("滚动浏览更新记录",rows,152,key="p5-scroll"),
      info("使用滚轮或方向键滚动。")]
  of "resizable":
    let save=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.rejectNav:v.splitRatio=parseInt(e.value))
    result= @[reject,resizable("两栏分隔线",preview("导航",@[info("概览与组件")]),
      preview("工作区",@[info("布局预览、内容和说明")]),
      SplitSpec(ratio:m.splitRatio,minimum:250,maximum:750,leftMin:100,rightMin:120),
      proc(value:int)=save(Event(kind:change,value: $value)),key="p5-split"),
      info("导航 " & $(m.splitRatio div 10) & "% · 可拖动；方向键和 Esc 可操作")]
  of "settings":
    let appearance=ui.field(@[ui.label("列表密度（标准或紧凑）"),
      gallery.input(m.density,bindAction(proc(v:var GalleryModel,e:Event)=v.density=e.value),key="density-edit")])
    let notes=ui.switch("变更提醒",m.navNotify,key="notify-setting",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.navNotify=e.checked))
    result= @[settings("预览设置",[
      TabPage(item:NavigationChoice(id:"appearance",label:"外观"),panel:appearance),
      TabPage(item:NavigationChoice(id:"notification",label:"通知"),panel:notes)],
      m.settingPage,choose(proc(v:var GalleryModel,e:Event)=v.settingPage=e.value),
      bindAction(proc(v:var GalleryModel,e:Event)=
        if v.density notin ["标准","紧凑"]:v.navError="密度只能是「标准」或「紧凑」。"
        else:
          v.savedDensity=v.density;v.savedNotify=v.navNotify;v.navError=""),
      bindAction(proc(v:var GalleryModel,e:Event)=
        v.density=v.savedDensity;v.navNotify=v.savedNotify;v.navError=""),
      bindAction(proc(v:var GalleryModel,e:Event)=
        v.density="标准";v.navNotify=true;v.navError=""),key="p5-settings",error=m.navError),
      info("已应用内存状态：" & m.savedDensity & (if m.savedNotify:" · 已开启提醒" else:" · 已关闭提醒"))]
  of "stepper":
    let panel=case m.stepId
      of "template":ui.checkbox("使用主题模板",m.stepComplete,key="template-ready",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.stepComplete=e.checked))
      of "fields":ui.field(@[ui.label("模板名称"),gallery.input(m.stepDraft,
        bindAction(proc(v:var GalleryModel,e:Event)=v.stepDraft=e.value),key="step-draft")])
      else:info("完成创建（仅保留内存草稿）：" & m.stepDraft)
    result= @[stepper("项目创建",[
      StepChoice(id:"template",label:"选择模板",complete:m.stepComplete),
      StepChoice(id:"fields",label:"配置字段",complete:m.stepDraft.strip.len>0),
      StepChoice(id:"done",label:"完成创建")],m.stepId,panel,
      choose(proc(v:var GalleryModel,e:Event)=v.stepId=e.value),key="p5-step",
      error=(if m.stepId=="fields" and m.stepDraft.strip.len==0:"请先填写模板名称。" else:""))]
  else:discard
