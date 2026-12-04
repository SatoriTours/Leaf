## Request the system opener without owning or stopping the resulting browser.
import std/[strutils, uri]
when defined(posix):
  import std/[os, monotimes, times, posix]
elif defined(windows):
  import std/winlean
import ./core

type BrowserRequest* = object
  when defined(posix):
    pid: Pid
    deadline: MonoTime
    expired: bool

proc fileUrl(path: string): string =
  proc escaped(value: string): string =
    encodeUrl(value, usePlus = false).replace("%2F", "/")
  when defined(windows):
    let value = path.replace('\\', '/')
    if value.startsWith("//"):
      return "file:" & escaped(value)
    return "file:///" & value[0..1] & escaped(value[2..^1])
  else:
    "file://" & escaped(path)

when defined(posix):
  const Opener = when defined(macosx): "/usr/bin/open" else: "xdg-open"

  proc requestBrowser*(r: var BrowserRequest, page: string) =
    let exe = if Opener[0] == '/': Opener else: findExe(Opener)
    if exe.len == 0: fail("system opener " & Opener & " was not found")
    template checked(operation: untyped) =
      let code = operation
      if code != 0: raiseOSError(OSErrorCode(code), Opener)
    var actions: Tposix_spawn_file_actions
    checked posix_spawn_file_actions_init(actions)
    defer: discard posix_spawn_file_actions_destroy(actions)
    # xdg-open may stay alive with the browser. It must not hold our terminal
    # pipes open or be in the process group receiving the terminal's Ctrl+C.
    for fd in 0.cint .. 2.cint:
      checked posix_spawn_file_actions_addopen(actions, fd, "/dev/null",
        if fd == 0: O_RDONLY else: O_WRONLY, Mode(0))
    var attr: Tposix_spawnattr
    checked posix_spawnattr_init(attr)
    defer: discard posix_spawnattr_destroy(attr)
    checked posix_spawnattr_setpgroup(attr, Pid(0))
    checked posix_spawnattr_setflags(attr, POSIX_SPAWN_SETPGROUP)
    let argv = allocCStringArray([exe, fileUrl(page)])
    defer: deallocCStringArray(argv)
    var environment: seq[string]
    for key, value in envPairs(): environment.add(key & "=" & value)
    let envp = allocCStringArray(environment)
    defer: deallocCStringArray(envp)
    var pid: Pid
    checked posix_spawn(pid, exe.cstring, actions, attr, argv, envp)
    r.pid = pid
    r.deadline = getMonoTime() + initDuration(seconds = 3)

  proc pending*(r: BrowserRequest): bool = r.pid != Pid(0) and not r.expired

  proc poll*(r: var BrowserRequest): string =
    # Continue reaping in watch after a request times out; never kill an opener
    # that may have become the user's new browser process.
    if r.pid == Pid(0): return
    var status: cint
    let waited = waitpid(r.pid, status, WNOHANG)
    if waited < 0 and errno == EINTR: return
    if waited != 0:
      r.pid = Pid(0)
      if r.expired: return
      if waited < 0: return "cannot read " & Opener & " exit status"
      if not WIFEXITED(status): return Opener & " was interrupted"
      if WEXITSTATUS(status) != 0: return Opener & " exited with status " & $WEXITSTATUS(status)
    elif r.pending and getMonoTime() >= r.deadline:
      r.expired = true
      return Opener & " did not confirm the request within 3 seconds"

elif defined(windows):
  proc shellExecute(window: Handle, verb, file, parameters, directory: WideCString,
                    show: int32): Handle {.stdcall, dynlib: "shell32.dll", importc: "ShellExecuteW".}

  proc requestBrowser*(r: var BrowserRequest, page: string) =
    let status = shellExecute(0, newWideCString("open"), newWideCString(fileUrl(page)),
      nil, nil, SW_SHOWNORMAL)
    if status <= 32: fail("Windows ShellExecuteW returned " & $status)

  proc pending*(r: BrowserRequest): bool = false
  proc poll*(r: var BrowserRequest): string = ""
