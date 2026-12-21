## Local-only HTTP serving for a built Leaf Web page.
## This is a development server, not a production application server.
import std/[os, strutils, options, asyncdispatch, asynchttpserver, httpcore, uri]
import ./[build, project, targets, package_files, process_io, web_open]

proc contentType(path: string): string =
  case path.splitFile.ext.toLowerAscii
  of ".html": "text/html; charset=utf-8"
  of ".js": "text/javascript; charset=utf-8"
  of ".css": "text/css; charset=utf-8"
  of ".json": "application/json; charset=utf-8"
  of ".svg": "image/svg+xml"
  of ".png": "image/png"
  of ".jpg", ".jpeg": "image/jpeg"
  of ".webp": "image/webp"
  else: "application/octet-stream"

proc requestedFile(root, requestPath: string): string =
  let decoded = decodeUrl(requestPath)
  let relative = if decoded in ["", "/"]: "index.html"
                 elif decoded.startsWith("/"): decoded[1 .. ^1]
                 else: decoded
  if relative.len == 0: return
  try:
    result = resolve(root, relative)
    if not fileExists(result): result.setLen(0)
  except CatchableError:
    # resolve rejects traversal, symlinks and paths outside the build root.
    result.setLen(0)

proc serveWeb*(project: Project, port: int, noOpen: bool): int =
  let page = build(project, selection = some(resolveBuild(project.backend, "web")))
  let root = page.parentDir
  let server = newAsyncHttpServer()
  server.listen(Port(port))
  beginInterruptHandling()
  defer:
    server.close()
    endInterruptHandling()
  let address = "http://127.0.0.1:" & $server.getPort.uint16 & "/"
  stdout.writeLine(address)
  stdout.flushFile()

  proc handle(request: Request) {.async.} =
    if request.reqMethod notin {HttpGet, HttpHead}:
      await request.respond(Http405, "Method Not Allowed",
        newHttpHeaders({"Allow": "GET, HEAD", "Content-Type": "text/plain; charset=utf-8"}))
      return
    let file = requestedFile(root, request.url.path)
    if file.len == 0:
      await request.respond(Http404, "Not Found",
        newHttpHeaders({"Content-Type": "text/plain; charset=utf-8"}))
      return
    let body = readFile(file)
    let content = if request.reqMethod == HttpHead: "" else: body
    await request.respond(Http200, content,
      newHttpHeaders({"Content-Type": contentType(file),
                      "Cache-Control": "no-cache"}))

  if not noOpen:
    var browser: BrowserRequest
    try:
      browser.requestBrowser(address)
      while browser.pending:
        checkCancelled()
        let reason = browser.poll()
        if reason.len != 0:
          stderr.writeLine("leaf: could not confirm browser open: " & reason)
          stderr.flushFile()
          break
        sleep(10)
    except CatchableError as error:
      stderr.writeLine("leaf: could not open browser: " & error.msg)
      stderr.flushFile()

  proc loop() {.async.} =
    while not wasInterrupted():
      if server.shouldAcceptRequest():
        await server.acceptRequest(handle)
      else:
        await sleepAsync(100)
  try:
    waitFor loop()
  except ProcessInterruptedError:
    discard
  0
