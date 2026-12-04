import std/[unittest, options, os, strutils, tables, tempfiles]
import leaf/[core, styles, host_protocol]
import leaf/ui as standard
import leaf/gallery_speech_protocol
import leaf/speech/offline_host
import ../../examples/component_gallery/[model, offline_speech_examples]

proc walk(n:Node):seq[Node] =
  result.add(n)
  for c in n.children: result.add(walk(c))

proc emptyModel(): GalleryModel =
  GalleryModel(speechPhase: SpeechPhase.ready)

suite "Linux offline Speech entry":
  test "typed role, actions and status are accepted":
    let page=offlineSpeechPage(emptyModel(), proc(notice:SpeechNotice)=discard)
    check page.attributes.getOrDefault("ui_role")=="galleryOfflineSpeech"
    let props=normalizeHostProps(page,nativeStrict).normalized
    check props.standardUi.isSome
    check props.standardUi.get.role==UiRole.galleryOfflineSpeech
    var actions: seq[SpeechAction]
    var status=false
    for child in walk(page):
      if child.attributes.getOrDefault("ui_role")=="galleryOfflineSpeechStatus": status=true
      if child.attributes.hasKey("ui_offline_speech_action"):
        let p=normalizeHostProps(child,nativeStrict).normalized
        check p.standardUi.get.offlineSpeechAction.isSome
        actions.add(p.standardUi.get.offlineSpeechAction.get)
    check status
    check actions== @[SpeechAction.allow,SpeechAction.revoke,SpeechAction.start,
      SpeechAction.stop,SpeechAction.cancel,SpeechAction.cleanup]

  test "host configuration is optional and rejects incomplete values":
    let names=["LEAF_OFFLINE_SPEECH_LIBRARY","LEAF_OFFLINE_SPEECH_MODEL",
      "LEAF_OFFLINE_SPEECH_SERVER","LEAF_OFFLINE_SPEECH_SOURCE",
      "LEAF_OFFLINE_SPEECH_LOCALE"]
    var old: seq[string]
    for n in names: old.add(getEnv(n))
    for n in names: putEnv(n,"")
    check offlineSpeechSummary().available==false
    putEnv("LEAF_OFFLINE_SPEECH_LOCALE","zh-CN")
    check offlineSpeechSummary().available==false
    for i,n in names: putEnv(n,old[i])

  test "listening status is derived only from a listening phase":
    let d=createTempDir("leaf-offline-", "")
    createDir(d / "model")
    writeFile(d / "libvosk.so", "x")
    putEnv("LEAF_OFFLINE_SPEECH_LIBRARY", d / "libvosk.so")
    putEnv("LEAF_OFFLINE_SPEECH_MODEL", d / "model")
    putEnv("LEAF_OFFLINE_SPEECH_SERVER", "unix:/tmp/leaf-offline.sock")
    putEnv("LEAF_OFFLINE_SPEECH_SOURCE", "leaf-test-source")
    putEnv("LEAF_OFFLINE_SPEECH_LOCALE", "zh-CN")
    putEnv("LEAF_OFFLINE_SPEECH_APPROVED", "1")
    let ready=offlineSpeechPage(emptyModel(), proc(notice:SpeechNotice)=discard)
    var readyText=""
    let listening=offlineSpeechPage(GalleryModel(speechPhase:SpeechPhase.listening),
      proc(notice:SpeechNotice)=discard)
    var listeningText=""
    for c in walk(ready):
      if c.attributes.getOrDefault("ui_role")=="galleryOfflineSpeechStatus": readyText=c.text
    for c in walk(listening):
      if c.attributes.getOrDefault("ui_role")=="galleryOfflineSpeechStatus": listeningText=c.text
    check readyText.contains("已允许")
    check listeningText.contains("正在本地识别")
