## Not discovered by scripts/test_win32.nim. Invokes only the real Desktop
## adapter, and still does not operate an input until a person clicks Allow,
## then Start. Never print recognized text or enable it on a default test run.
when not defined(windows) or not defined(leafSpeechLiveOptIn):
  {.error:"Windows and explicit -d:leafSpeechLiveOptIn required".}

import std/[os,options]
import leaf
import leaf/ui/gallery_speech
import ../../../examples/component_gallery/[main,model,catalog]

if getEnv("LEAF_SPEECH_LIVE_PERMISSION")!="separately-authorized":
  quit("Speech native capture NotRun: separate on-site consent required",2)
let locale=case getEnv("LEAF_SPEECH_LOCALE")
  of "en-US":SpeechLocale.enUS
  of "zh-CN":SpeechLocale.zhCN
  else:quit("Speech native capture NotRun: select one audited desktop locale",2)
let pin=SpeechPin(locale:locale,engineClsid:getEnv("LEAF_SPEECH_ENGINE_CLSID"))
if not pin.validPin:
  quit("Speech native capture NotRun: deployment-verified engine CLSID required",2)
var m=initialModel().selectDemo("speech")
for item in componentCatalog:
  if item.id=="speech":m.category=item.category
m.speechEnabled=true
m.speechPin=some(pin)
quit runGallery(m)
