## Host-owned read-only assets, optional text records and private paths. Pass this service to
## application code explicitly; an Activity, cwd or process-global root is never
## the owner. Calls may allocate and perform I/O, outside UI publish/accept.
import std/[options, unicode]
import ./[core, portable_paths]
when not defined(js):
  import std/os
  import ./[project, ui_thread]
  import ./vendor/checksums/sha2

type
  AssetReader* = proc(relative: string, maxBytes: int): string {.closure.}
  RecordReader* = proc(key: string): Option[string] {.closure.}
  RecordWriter* = proc(key, value: string) {.closure.}
  HostResources* = ref object
    reader: AssetReader
    recordReader: RecordReader
    recordWriter: RecordWriter
    when not defined(js):
      dataRoot, cacheRoot: string
      thread: ThreadIdProc
      owner: uint64
    closed: bool

const MaxResourcePathBytes* = 4096

when not defined(js):
  proc systemThread(): uint64 {.raises: [].} =
    when compileOption("threads"): uint64(getThreadId())
    else: 1'u64

proc requireOwner(host: HostResources) =
  if host == nil: fail("resource host is nil")
  when not defined(js):
    if host.thread() != host.owner: fail("resources require their owning thread")

proc requireOpen(host: HostResources) =
  host.requireOwner()
  if host.closed: fail("resource host is closed")

proc resourceRelativePath*(value: string): string =
  if value.len > MaxResourcePathBytes: fail("resource path exceeds 4096 bytes")
  portableRelative(value)

proc readOnlyResources*(reader: AssetReader): HostResources =
  if reader == nil: fail("resource host requires an asset reader")
  result = HostResources(reader: reader)
  when not defined(js):
    result.thread = systemThread
    result.owner = systemThread()

const
  MaxRecordKeyBytes* = 128
  MaxRecordValueBytes* = 64 * 1024

proc textRecordResources*(assets: AssetReader, read: RecordReader,
                          write: RecordWriter): HostResources =
  if read == nil or write == nil: fail("record host requires both read and write")
  result = readOnlyResources(assets)
  result.recordReader = read
  result.recordWriter = write

proc checkText(value: string, limit: int) =
  if value.len > limit: fail("record exceeds byte limit")
  if validateUtf8(value) != -1: fail("record is not UTF-8")
  # Nim's structural validator also accepts surrogates and overlong sequences.
  for i, c in value:
    if c >= '\xf5' or
        (c == '\xe0' and value[i+1] < '\xa0') or
        (c == '\xed' and value[i+1] >= '\xa0') or
        (c == '\xf0' and value[i+1] < '\x90') or
        (c == '\xf4' and value[i+1] >= '\x90'):
      fail("record is not UTF-8")

proc requireRecord(host: HostResources, key: string) =
  host.requireOpen()
  if host.recordReader == nil: fail("resource host does not provide text records")
  if key.len == 0: fail("record key is empty")
  checkText(key, MaxRecordKeyBytes)

proc readRecord*(host: HostResources, key: string): Option[string] =
  host.requireRecord(key)
  result = host.recordReader(key)
  if result.isSome: checkText(result.get, MaxRecordValueBytes)

proc writeRecord*(host: HostResources, key, value: string) =
  host.requireRecord(key)
  checkText(value, MaxRecordValueBytes)
  host.recordWriter(key, value)

when not defined(js):
  proc directoryRoot(value: string): string =
    if value.len == 0 or '\0' in value or validateUtf8(value) != -1 or
        not value.isAbsolute or not dirExists(value):
      fail("resource roots must be existing absolute directories")
    realPath(value)

  proc guardedPath(root, relative: string): string =
    discard resourceRelativePath(relative)
    result = root / relative
    var existing = result
    while not fileExists(existing) and not dirExists(existing) and not symlinkExists(existing):
      let parent = existing.parentDir
      if parent == existing: fail("resource path has no existing parent")
      existing = parent
    # Inspect the nearest existing prefix even for a not-yet-created database or
    # extraction path. resolve(mustExist=false) alone would skip this check.
    let canonical = realPath(existing)
    if not within(root, canonical): fail("resource symlink escapes root")
    if existing == result: result = canonical

  proc newHostResources*(reader: AssetReader, dataDirectory, cacheDirectory: string,
      currentThread: ThreadIdProc = systemThread): HostResources =
    if reader == nil or currentThread == nil: fail("resource host requires a reader and thread source")
    let dataRoot = directoryRoot(dataDirectory)
    let cacheRoot = directoryRoot(cacheDirectory)
    HostResources(reader: reader, dataRoot: dataRoot, cacheRoot: cacheRoot,
      thread: currentThread, owner: currentThread())

proc close*(host: HostResources) =
  host.requireOwner()
  host.closed = true
  host.recordReader = nil
  host.recordWriter = nil
  host.reader = nil # Captured platform contexts may now be released by the Host.

proc readAsset*(host: HostResources, relative: string,
    maxBytes: int = MaxStringBytes): string =
  host.requireOpen()
  discard resourceRelativePath(relative)
  if maxBytes < 0 or maxBytes > MaxStringBytes: fail("invalid resource byte budget")
  result = host.reader(relative, maxBytes)
  if result.len > maxBytes: fail("resource exceeds byte budget")

proc dataPath*(host: HostResources, relative: string): string =
  host.requireOpen()
  when not defined(js):
    if host.dataRoot.len != 0: return guardedPath(host.dataRoot, relative)
  fail("resource host does not provide private data paths")

when not defined(js):
  proc readBoundedFileInternal*(path: string, maxBytes: int): string =
    if not fileExists(path): fail("resource file is missing")
    let input = open(path, fmRead)
    defer: input.close()
    let length = input.getFileSize()
    if length < 0 or length > int64(maxBytes): fail("resource exceeds byte budget")
    result = newString(int(length))
    if length > 0 and input.readBuffer(addr result[0], int(length)) != int(length):
      fail("resource file changed while reading")
    var extra: char
    if input.readBuffer(addr extra, 1) != 0: fail("resource file changed while reading")

  proc directoryResources*(assetDirectory, dataDirectory, cacheDirectory: string): HostResources =
    let source = directoryRoot(assetDirectory)
    newHostResources(proc(relative: string, maxBytes: int): string =
      readBoundedFileInternal(guardedPath(source, relative), maxBytes),
      dataDirectory, cacheDirectory)

proc asset*(host: HostResources, relative: string,
    maxBytes: int = MaxStringBytes): string =
  ## Explicit extraction for APIs that require a path. Content-addressed files
  ## are never overwritten. This UI-thread cache does not coordinate writers in
  ## other processes and has no automatic eviction policy.
  host.requireOpen()
  when defined(js):
    fail("resource host does not provide file extraction")
  else:
    if host.cacheRoot.len == 0: fail("resource host does not provide file extraction")
    let content = host.readAsset(relative, maxBytes)
    var hasher = initSha_256()
    hasher.update(content)
    let name = ".leaf-assets/" & $hasher.digest() & "/" & relative
    # Internal prefix extends the validated caller path; avoid imposing the
    # caller's 4096-byte limit on the added cache prefix.
    if name.len > MaxResourcePathBytes: fail("extracted resource path exceeds 4096 bytes")
    result = guardedPath(host.cacheRoot, name)
    if fileExists(result):
      if readBoundedFileInternal(result, maxBytes) != content: fail("extracted resource content differs")
      return
    createDir(result.parentDir)
    result = guardedPath(host.cacheRoot, name)
    writeFile(result, content)
    setFilePermissions(result, {fpUserRead})
