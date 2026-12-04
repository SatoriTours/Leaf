## Linux GTK offline Speech page. Host paths/endpoint/source stay in the
## launcher environment; this UI carries only the typed role and actions.
import std/options
import leaf
import leaf/ui as standard
import leaf/gallery_speech_protocol
import leaf/speech/offline_host
import ./model

proc offlineSpeechCapability*(): tuple[available:bool, locale:SpeechLocale] =
  offlineSpeechSummary()

proc offlineSpeechPage*(m:GalleryModel, receive:proc(notice:SpeechNotice) {.closure.}): Node =
  let cap=offlineSpeechCapability()
  proc deliver(event:Event) =
    if event.kind==change and event.speechNotice.isSome:
      receive(event.speechNotice.get)
  var buttons:seq[Node]
  for (action,caption) in [(SpeechAction.allow,"允许本地识别"),
                           (SpeechAction.revoke,"撤回许可"),
                           (SpeechAction.start,"开始识别"),
                           (SpeechAction.stop,"停止并接收最终结果"),
                           (SpeechAction.cancel,"取消本次识别"),
                           (SpeechAction.cleanup,"清理设备")]:
    buttons.add(core.ui(NodeKind.button,key="offline-speech-" & $action,
      text=caption,disabled=not cap.available,
      attributes=style({"ui_role":"button","ui_offline_speech_action": $action,
        "ui_variant":"outline"})))
  let status =
    if not cap.available:"不可用：宿主未提供完整的本地离线语音配置。"
    elif m.speechPhase==SpeechPhase.listening:"正在本地识别。"
    elif m.speechPhase==SpeechPhase.starting:"正在连接本地识别。"
    elif m.speechPhase==SpeechPhase.stopped:"已停止；最终结果见下方。"
    elif m.speechPhase==SpeechPhase.cancelled:"本次识别已取消，不交付结果。"
    elif m.speechPhase==SpeechPhase.error:"本地识别错误，已清理。"
    elif m.speechPhase==SpeechPhase.ready:"已允许；按开始后才采集。"
    else:"尚未授权。"
  core.ui(NodeKind.column,key="speech-component",
    onChange=deliver,styles=style({"width":"full","gap":"8"}),attributes=style({
      "ui_role":"galleryOfflineSpeech"}),
    children= @[
      standard.cardTitle("Linux 本地离线语音",key="offline-speech-title"),
      standard.fieldDescription("Linux 本地语音 · " & cap.locale.languageTag & " · 离线文件/虚拟源路径由宿主配置，不写入界面。",key="offline-speech-engine"),
      standard.fieldDescription("允许和开始是两个动作；不保存音频；不使用云端。",key="offline-speech-privacy"),
      core.ui(NodeKind.text,key="offline-speech-status",text=status,
        styles=style({"width":"full"}),attributes=style({"ui_role":"galleryOfflineSpeechStatus"})),
      core.ui(NodeKind.row,key="offline-speech-permission",children=buttons[0..1],styles=style({"gap":"8","width":"full"})),
      core.ui(NodeKind.row,key="offline-speech-commands",children=buttons[2..4],styles=style({"gap":"8","width":"full"})),
      core.ui(NodeKind.row,key="offline-speech-cleanup",children=buttons[5..5],styles=style({"width":"full"}))])
