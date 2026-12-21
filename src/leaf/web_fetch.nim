## Small browser Fetch API wrapper for Web application code.
when not defined(js):
  {.error: "leaf/web_fetch requires the Nim JavaScript backend.".}

import std/[asyncjs, jsfetch]

type
  WebResponse* = object
    status*: int
    ok*: bool
    url*: string
    body*: string
    error*: string

proc fetchText*(url: string): Future[WebResponse] {.async.} =
  ## Fetch a resource and return its text body. HTTP error statuses remain in
  ## the response so callers can decide whether to show a retry or error state.
  let response = await jsfetch.fetch(url.cstring)
  let body = await response.text()
  result = WebResponse(
    status: int(response.status),
    ok: response.ok,
    url: $response.url,
    body: $body
  )

proc fetchTextWithCallback(url: string,
                           done: proc(response: WebResponse)) {.async.} =
  var response: WebResponse
  try:
    response = await fetchText(url)
  except CatchableError as error:
    response.error = error.msg
  done(response)

proc fetchText*(url: string, done: proc(response: WebResponse)) =
  ## Callback form for simple pages. Network errors arrive as response.error;
  ## HTTP errors keep their status and arrive with ok == false.
  discard fetchTextWithCallback(url, done)
