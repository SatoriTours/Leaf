## P4 stateful native action examples. All effects are explicit model updates.
import std/[unicode,strutils]
import leaf
import leaf/popover_protocol
import leaf/ui as ui
import leaf/ui/[gallery,gallery_actions]
import ./[model,structured_examples]

proc p4Example*(id:string,m:GalleryModel,bindAction:GalleryAction,mobile=false):seq[Node] =
  proc label(text:string):Node=ui.fieldDescription(text)
  proc action(text,key:string,fn:proc(v:var GalleryModel,e:Event)):Node =
    gallery.button(text,bindAction(fn),key)
  let hold=ui.switch("拒绝关闭请求",m.holdP4,key="p4-hold",
    onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.holdP4=e.checked))
  case id
  of "dialog":
    let close=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.holdP4:v.dialogOpen=false)
    result= @[hold,action("打开确认对话框","open-dialog",
      proc(v:var GalleryModel,e:Event)=v.dialogOpen=true),
      label(if m.marked:"样例草稿已标记为归档" else:"未执行归档"),
      ui.dialog("归档这份草稿？",m.dialogOpen,content= @[label("只修改示例，不修改文件。")],
        footer= @[gallery.button("取消",close,key="dialog-cancel"),
          action("确认归档","dialog-confirm",proc(v:var GalleryModel,e:Event)=
            v.marked=true;v.dialogOpen=false)],onDismiss=close,key="p4-dialog",closable=mobile,width=340)]
  of "popover":
    let accept=bindAction(proc(v:var GalleryModel,e:Event)=
      if e.open or not v.holdP4:v.popoverOpen=e.open)
    result= @[hold,ui.popover(ui.popoverTrigger("视图选项",key="view-options"),
      ui.popoverContent(@[ui.cardTitle("视图选项"),ui.checkbox("显示辅助网格",m.grid,key="grid-check",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.grid=e.checked)),
        ui.popoverClose("完成",key="popover-done")]),open=m.popoverOpen,onOpenChange=accept,
      side=(if mobile:PopoverSide.right else:PopoverSide.bottom),
      align=(if mobile:PopoverAlign.alignEnd else:PopoverAlign.alignStart),
      key="p4-popover",name="视图选项",width=250),
      label(if m.grid:"已开启辅助网格" else:"未开启辅助网格")]
  of "tooltip":
    result= @[tooltip("预览说明","对比当前主题下的展示效果",key="p4-tip"),
      label("悬停图标或用 Tab 聚焦，Esc 隐藏。")]
  of "menu","dropdown-button":
    let target=bindAction(proc(v:var GalleryModel,e:Event)=
      v.lastAction=e.value;inc v.actionCount)
    let request:ActionRequest=proc(id:string)=target(Event(kind:click,value:id))
    let control=if id=="menu":
      menu("草稿操作",[
        ActionItem(id:"pin",label:"固定到侧栏"),ActionItem(id:"copy",label:"生成本地标题副本"),
        ActionItem(id:"read",label:"标记已读"),ActionItem(id:"locked",label:"远端操作",disabled:true)],
        request,key="p4-menu")
      else:dropdownButton("保存草稿","更多保存选项",bindAction(proc(v:var GalleryModel,e:Event)=
        v.lastAction="save";inc v.actionCount),[
        ActionItem(id:"save",label:"保存草稿"),ActionItem(id:"copy",label:"保存副本"),
        ActionItem(id:"export",label:"记录导出意图")],request,key="p4-dropdown")
    result= @[control,ui.fieldDescription("最近操作：" & m.lastAction & " · " & $m.actionCount & " 次（本地）",
      key="p4-menu-status")]
  of "command":
    let run=bindAction(proc(v:var GalleryModel,e:Event)=
      case e.value
      of "light":v.dark=false
      of "dark":v.dark=true
      of "add":inc v.checkRecords
      of "clear":v.checkRecords=0
      else:discard
      v.lastAction=e.value)
    result= @[command("查找本地命令",m.commandDraft,[
      ActionItem(id:"light",label:"切换至浅色",group:"主题"),
      ActionItem(id:"dark",label:"切换至深色",group:"主题"),
      ActionItem(id:"add",label:"插入检查记录",group:"检查记录"),
      ActionItem(id:"clear",label:"清空检查记录",group:"检查记录",disabled:m.checkRecords==0)],
      bindAction(proc(v:var GalleryModel,e:Event)=v.commandDraft=e.value),
      proc(id:string)=run(Event(kind:click,value:id)),key="p4-command",
      viewportHeight=(if mobile:112.0 else:160.0)),
      label("最近命令：" & m.lastAction & "；检查记录 " & $m.checkRecords & " 条")]
  of "notification":
    let close=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.holdP4:
        let token=e.value.split(':',1)
        for i in 0..<v.toastCount:
          if v.toasts[i].id==token[0] and $v.toasts[i].generation==token[1]:
            v.removeToast(i);break)
    result= @[hold,action("显示通知","p4-notify",proc(v:var GalleryModel,e:Event)=
      inc v.toastSerial
      if v.toastCount==MaxGalleryToasts:v.removeToast(0)
      v.toasts[v.toastCount]=ToastItem(id:"note-" & $v.toastSerial,text:"主题预览已准备 " & $v.toastSerial,
        generation:v.toastSerial,milliseconds:6000)
      inc v.toastCount),
      action("继续操作","p4-continue",proc(v:var GalleryModel,e:Event)=inc v.actionCount),
      label("已操作 " & $m.actionCount & " 次"),
      notifications(m.toasts.toOpenArray(0,m.toastCount-1),"p4-notify",proc(id:string,g:uint64,reason:ToastDismissal)=
        close(Event(kind:click,value:id & ":" & $g)),key="p4-notifications")]
  of "sheet":
    let close=bindAction(proc(v:var GalleryModel,e:Event)=
      if not v.holdP4:v.sheetOpen=false)
    result= @[hold,action("打开右侧抽屉","open-sheet",proc(v:var GalleryModel,e:Event)=
      v.sheetOpen=true;v.sheetDraft=v.sheetName;v.sheetRecent=v.recent),
      label("已应用：" & m.sheetName & (if m.recent:" · 显示最近文件" else:" · 隐藏最近文件")),
      ui.sheet("工作区设置",m.sheetOpen,content= @[
        ui.field(@[ui.label("工作区名称"),gallery.input(m.sheetDraft,
          bindAction(proc(v:var GalleryModel,e:Event)=v.sheetDraft=e.value),key="sheet-name")]),
        ui.checkbox("显示最近的文件",m.sheetRecent,key="sheet-recent",
          onChange=bindAction(proc(v:var GalleryModel,e:Event)=v.sheetRecent=e.checked))],
        footer= @[gallery.button("取消",close,key="sheet-cancel"),
          action("应用","sheet-apply",proc(v:var GalleryModel,e:Event)=
            if v.sheetDraft.len>0 and not unicode.isSpace(v.sheetDraft):
              v.sheetName=v.sheetDraft;v.recent=v.sheetRecent;v.sheetOpen=false)],
        onDismiss=close,key="p4-sheet")]
  else:discard
