import leaf/gallery_speech_protocol
import std/unittest
import ../../examples/component_gallery/model

suite "Speech page reset":
  test "leaving or newly entering Speech resets phase and partial only":
    var m=initialModel()
    m.demo="speech"
    m.speechPhase=SpeechPhase.listening
    m.speechPartial="旧临时"
    m.speechAccepted="已接受草稿"
    m.speechReject=true
    let left=selectDemo(m,"button")
    check left.speechPhase==SpeechPhase.unauthorized
    check left.speechPartial==""
    check left.speechAccepted=="已接受草稿"
    check left.speechReject
    var again=left
    again.demo="button"
    again.speechPhase=SpeechPhase.ready
    again.speechPartial="旧临时2"
    let entered=selectDemo(again,"speech")
    check entered.speechPhase==SpeechPhase.unauthorized
    check entered.speechPartial==""
    check entered.speechAccepted=="已接受草稿"
    check entered.speechReject
