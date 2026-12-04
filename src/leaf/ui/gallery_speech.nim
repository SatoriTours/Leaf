## Native Desktop SAPI component. Caller must pin an independently verified
## local engine; users separately allow and start a single bounded session.
import std/[options,json,jsonutils,strutils]
import ../[core,styles,gallery_speech_protocol,gallery_message_protocol]
import ../ui as standard
export gallery_speech_protocol

type SpeechReceiver* = proc(notice:SpeechNotice) {.closure.}

proc speech*(label:string,config:SpeechConfig,receive:SpeechReceiver=nil,
             key="speech"):Node =
  if key=="" or not readable(label,144) or not config.validSpeechConfig:
    fail("invalid Speech label or desktop engine pin")
  proc deliver(event:Event) =
    if receive==nil or event.kind!=change or event.speechNotice.isNone:return
    let notice=event.speechNotice.get
    if notice.state.generation==0:return
    if not config.enabled or config.pin.isNone:
      if notice.result.isNone and notice.state.phase==SpeechPhase.unavailable:receive(notice)
      return
    if notice.locale!=config.pin.get.locale:return
    if notice.result.isSome and (notice.result.get.kind notin {SpeechFactKind.partial,SpeechFactKind.final} or
        not notice.result.get.validSpeechFact):return
    receive(notice)
  let hasPin=config.enabled and config.pin.isSome
  let hint=if hasPin:
    "本地 Desktop SAPI · " & config.pin.get.locale.languageTag & " · " &
      config.pin.get.locale.desktopToken.split('\\')[^1] & " · 系统默认麦克风"
  else:"不可用：未启用或未配置经部署审核的本地 Desktop SAPI 引擎。"
  var buttons:seq[Node]
  for (action,caption) in [(SpeechAction.allow,"允许麦克风"),(SpeechAction.revoke,"撤回许可"),
                           (SpeechAction.start,"开始识别"),(SpeechAction.stop,"停止并接收最终结果"),
                           (SpeechAction.cancel,"取消本次识别"),(SpeechAction.cleanup,"重试关闭设备")]:
    buttons.add(core.ui(NodeKind.button,key="speech-" & $action,text=caption,
      disabled=not hasPin or action!=SpeechAction.allow,
      attributes=style({"ui_role":"button","ui_speech_action": $action,"ui_variant":"outline"})))
  core.ui(NodeKind.column,key=key,text=label,onChange=deliver,
    styles=style({"width":"full","gap":"8"}),attributes=style({
      "ui_role":"gallerySpeech","ui_speech": $config.toJson()}),
    children= @[
      standard.fieldDescription(label & " · " & hint,key="speech-engine"),
      standard.fieldDescription("仅为这次本地转写使用麦克风；不保存音频。先允许，再按开始。应用许可不等于 Windows 隐私权限。",key="speech-privacy"),
      core.ui(NodeKind.text,key="speech-status",text=(if hasPin:"尚未授权" else:"不可用"),
        styles=style({"width":"full"}),attributes=style({"ui_role":"gallerySpeechStatus"})),
      core.ui(NodeKind.row,key="speech-permission",children=buttons[0..1],styles=style({"gap":"8","width":"full"})),
      core.ui(NodeKind.row,key="speech-commands",children=buttons[2..4],styles=style({"gap":"8","width":"full"})),
      core.ui(NodeKind.row,key="speech-cleanup-row",children=buttons[5..5],styles=style({"width":"full"}))])
