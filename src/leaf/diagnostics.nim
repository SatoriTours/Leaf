## UI-only JS has no filesystem diagnostic sink. Keep native declarations
## (including their module/type identity) unchanged on existing platforms.
when not defined(js):
  include ./diagnostics_desktop
else:
  import std/json

  type Diagnostics* = ref object

  proc unsupported() {.noreturn.} =
    raise newException(ValueError, "file/trace diagnostics are not supported on JS")

  proc validateOutputs*(logFile, dumpFile, projectRoot: string, watching: bool) =
    if logFile.len != 0 or dumpFile.len != 0 or watching: unsupported()

  proc newDiagnostics*(trace = false, logFile = "", dumpFile = "",
                       projectRoot = "", watching = false): Diagnostics =
    validateOutputs(logFile, dumpFile, projectRoot, watching)
    if trace: unsupported()
    Diagnostics()

  proc recordsEnabled*(d: Diagnostics): bool = false
  proc trace*(d: Diagnostics): bool = false
  proc dumpFile*(d: Diagnostics): string = ""
  proc atomicWrite*(path, contents: string) = unsupported()
  proc forwardRecord*(d: Diagnostics, record: JsonNode) = discard
  proc record*(d: Diagnostics, phase, status: string, details = newJObject()) = discard
  proc snapshot*(d: Diagnostics, tree: JsonNode) = discard
  proc close*(d: Diagnostics) = discard
