import std/[options,unittest]
import leaf
import leaf/[backend,host_protocol,styles]
import leaf/backends/win32/capabilities
import leaf/ui/gallery_speech
import ../../examples/component_gallery/[main,model,catalog]

const pin=SpeechPin(locale:SpeechLocale.zhCN,engineClsid:"{11111111-2222-3333-4444-555555555555}")
proc verify(n:MountedNode) =
  let normalized=normalizeHostProps(n.node,nativeStrict)
  discard checkTypedCapabilities(n.id,n.node.kind,normalized.normalized,win32Capabilities(galleryLight),strict)
  for child in n.children:verify(child)

proc demo(configured:bool):Runtime =
  var m=initialModel().selectDemo("speech")
  for item in componentCatalog:
    if item.id=="speech":m.category=item.category
  if configured:
    m.speechEnabled=true
    m.speechPin=some(pin)
  newRuntime(galleryApplication(m))

suite "P8d public Speech controls":
  test "default Gallery has typed native receipt but no mic commands or preloaded transcript":
    let r=demo(false)
    defer:r.closeRuntime()
    r.find("gallery-root").verify()
    check not normalizeProps(r.find("speech-component").node).standardUi.get.speech.get.enabled
    for a in SpeechAction:check r.find("speech-" & $a).node.disabled
    check r.find("speech-accepted").node.text==""
    let n=speech("本地转写",SpeechConfig())
    expect UiError:discard checkTypedCapabilities("speech",n.kind,normalizeProps(n),
      win32Capabilities(systemTheme),strict)

  test "caller can accept or reject typed final receipt without changing permissions":
    let r=demo(true)
    defer:r.closeRuntime()
    r.find("gallery-root").verify()
    check not r.find("speech-allow").node.disabled
    check r.find("speech-start").node.disabled
    let example=SpeechNotice(locale:SpeechLocale.zhCN,state:SpeechState(phase:SpeechPhase.listening,generation:9),
      result:some(SpeechFact(kind:SpeechFactKind.final,text:"协议测试数据",confidence:some(SpeechConfidence.normal))))
    discard r.dispatch("speech-reject",Event(kind:change,checked:true))
    discard r.dispatch("speech-component",Event(kind:change,speechNotice:some(example)))
    check r.find("speech-accepted").node.text==""
    discard r.dispatch("speech-reject",Event(kind:change,checked:false))
    discard r.dispatch("speech-component",Event(kind:change,speechNotice:some(example)))
    check r.find("speech-accepted").node.text=="协议测试数据"
    check r.find("speech-start").node.disabled # Only Win32 owns a live permission grant.
    expect UiError:discard speech("无效",SpeechConfig(enabled:true,
      pin:some(SpeechPin(locale:SpeechLocale.enUS,engineClsid:"unverified-name"))))
