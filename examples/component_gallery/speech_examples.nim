## No default engine pin or microphone permission. Only an explicitly
## configured native application can present a usable Start control.
import std/options
import leaf/core
import leaf/ui as standard
import leaf/ui/gallery_speech
import ./[model,structured_examples]

const linuxOfflineSpeech = defined(linux) and not defined(android) and defined(leafOfflineSpeechOptIn)
when linuxOfflineSpeech:
  import ./offline_speech_examples

proc p8dSapiExample(m:GalleryModel,bindAction:GalleryAction):seq[Node] =
  let options=SpeechConfig(enabled:m.speechEnabled,pin:m.speechPin)
  proc receive(notice:SpeechNotice) =
    bindAction(proc(v:var GalleryModel,e:Event)=
      if notice.result.isSome:
        let fact=notice.result.get
        if fact.kind==SpeechFactKind.partial and not v.speechReject:
          v.speechPartial=fact.text
        elif fact.kind==SpeechFactKind.final:
          v.speechPartial=""
          if not v.speechReject:
            v.speechAccepted=fact.text
            v.speechConfidence=fact.confidence
      elif notice.state.phase!=SpeechPhase.listening:
        v.speechPartial="")(Event(kind:change))
  let certainty=if m.speechConfidence.isNone:"引擎未提供可信度"
    else:
      case m.speechConfidence.get
      of SpeechConfidence.low:"引擎可信度：低"
      of SpeechConfidence.normal:"引擎可信度：普通"
      of SpeechConfidence.high:"引擎可信度：高"
  @[speech("本地语音转写",options,receive,key="speech-component"),
    standard.switch("拒绝转写写入草稿",m.speechReject,key="speech-reject",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=
        v.speechReject=e.checked
        if e.checked:v.speechPartial="")),
    standard.fieldDescription((if m.speechPartial=="":
      "无临时转写。没有音量测量或模拟结果。" else:"临时转写：" & m.speechPartial),key="speech-partial"),
    standard.textarea(m.speechAccepted,key="speech-accepted",height=78,
      placeholder="仅接受真实识别结果；可继续编辑",
      onChange=bindAction(proc(v:var GalleryModel,e:Event)=
        if e.value.len<=SpeechTextBytes:
          v.speechAccepted=e.value
          v.speechConfidence=none(SpeechConfidence))),
    standard.fieldDescription(certainty,key="speech-confidence")]

proc p8dExample*(m:GalleryModel,bindAction:GalleryAction):seq[Node] =
  when linuxOfflineSpeech:
    proc receive(notice:SpeechNotice) =
      when defined(leafOfflineSpeechTrace):
        try:
          let f=open("/run/leaf/app-trace.log", fmAppend)
          f.writeLine("RECEIVE phase=" & $notice.state.phase & " gen=" &
            $notice.state.generation & " hasResult=" & $notice.result.isSome)
          if notice.result.isSome:
            f.writeLine("FACT kind=" & $notice.result.get.kind & " gen=" &
              $notice.state.generation & " len=" & $notice.result.get.text.len &
              " text=" & notice.result.get.text)
          f.close()
        except CatchableError: discard
      bindAction(proc(v:var GalleryModel,e:Event)=
        v.speechPhase=notice.state.phase
        if notice.result.isSome:
          let fact=notice.result.get
          if fact.kind==SpeechFactKind.partial:
            if not v.speechReject: v.speechPartial=fact.text
          elif fact.kind==SpeechFactKind.final:
            v.speechPartial=""
            if not v.speechReject:
              v.speechAccepted=fact.text
              v.speechConfidence=fact.confidence
        elif notice.state.phase notin {SpeechPhase.listening,SpeechPhase.starting}:
          v.speechPartial="")(Event(kind:change))
    let certainty=if m.speechConfidence.isNone:"引擎未提供可信度"
      else:
        case m.speechConfidence.get
        of SpeechConfidence.low:"引擎可信度：低"
        of SpeechConfidence.normal:"引擎可信度：普通"
        of SpeechConfidence.high:"引擎可信度：高"
    @[offlineSpeechPage(m,receive),
      standard.switch("拒绝转写写入草稿",m.speechReject,key="speech-reject",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=
          v.speechReject=e.checked
          if e.checked:v.speechPartial="")),
      standard.fieldDescription((if m.speechPartial=="":
        "无临时转写。没有音量测量或模拟结果。" else:"临时转写：" & m.speechPartial),key="speech-partial"),
      standard.textarea(m.speechAccepted,key="speech-accepted",height=78,
        placeholder="仅接受真实识别结果；可继续编辑",
        onChange=bindAction(proc(v:var GalleryModel,e:Event)=
          if e.value.len<=SpeechTextBytes:
            v.speechAccepted=e.value
            v.speechConfidence=none(SpeechConfidence))),
      standard.fieldDescription(certainty,key="speech-confidence")]
  else:
    p8dSapiExample(m,bindAction)
