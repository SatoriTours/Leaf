## Host/launcher-provided Linux offline speech configuration.
## Paths, endpoint, source and locale are read only from the process
## environment; they are never placed in UI nodes, wire data or logs.
import std/[options, os, strutils]
import ../gallery_speech_protocol

type
  OfflineSpeechConfig* = object
    libraryPath*, modelPath*, server*, sourceName*: string
    locale*: SpeechLocale
    trusted*: bool

proc offlineSpeechConfig*(): Option[OfflineSpeechConfig] =
  let lib=getEnv("LEAF_OFFLINE_SPEECH_LIBRARY")
  let model=getEnv("LEAF_OFFLINE_SPEECH_MODEL")
  let server=getEnv("LEAF_OFFLINE_SPEECH_SERVER")
  let source=getEnv("LEAF_OFFLINE_SPEECH_SOURCE")
  let locale=getEnv("LEAF_OFFLINE_SPEECH_LOCALE")
  let approved=getEnv("LEAF_OFFLINE_SPEECH_APPROVED")
  if lib.len==0 or model.len==0 or server.len==0 or source.len==0 or locale.len==0 or approved!="1":
    return none(OfflineSpeechConfig)
  if '\0' in lib or '\0' in model or '\0' in server or '\0' in source or
      '\n' in lib or '\n' in model or '\n' in server or '\n' in source:
    return none(OfflineSpeechConfig)
  if not isAbsolute(lib) or not isAbsolute(model) or not dirExists(model) or
      not fileExists(lib):
    return none(OfflineSpeechConfig)
  if not server.startsWith("unix:/") or server.len<8 or server[5] != '/':
    return none(OfflineSpeechConfig)
  var loc: SpeechLocale
  case locale
  of "en-US", "en_US": loc=SpeechLocale.enUS
  of "zh-CN", "zh_CN": loc=SpeechLocale.zhCN
  else: return none(OfflineSpeechConfig)
  some(OfflineSpeechConfig(libraryPath:lib, modelPath:model, server:server,
    sourceName:source, locale:loc, trusted:true))

proc offlineSpeechSummary*(): tuple[available:bool, locale:SpeechLocale] =
  let cfg=offlineSpeechConfig()
  if cfg.isSome: (true,cfg.get.locale) else: (false,SpeechLocale.zhCN)
