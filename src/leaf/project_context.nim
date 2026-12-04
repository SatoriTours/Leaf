## Resolve the Leaf project that owns a directory by walking its ancestors.
## This protocol is independent of databases and migrations: it only consults
## the nearest `leaf.json` and never scans subdirectories for a project.
import std/[options, os]
import ./core
import ./project

proc configPresent(directory: string): bool =
  ## A manifest is present whenever the name exists at all. Directories and
  ## broken symlinks still occupy `leaf.json`, so they must be validated (and
  ## rejected) rather than silently skipped in favour of an ancestor project.
  let config = directory / "leaf.json"
  fileExists(config) or dirExists(config) or symlinkExists(config)

proc loadProject(directory: string): Project =
  ## The nearest manifest is authoritative: any problem with it fails here and
  ## never falls back to an ancestor project.
  try:
    readProject(directory)
  except UiError:
    raise
  except CatchableError as error:
    raise newException(UiError,
      "invalid project configuration " & (directory / "leaf.json") & ": " & error.msg)

proc findProjectDirectory(start: string): Option[string] =
  ## Discovery is separate from validation so watch can recover a broken manifest.
  var directory = normalizedPath(absolutePath(start))
  if not dirExists(directory): directory = directory.parentDir
  while true:
    if configPresent(directory): return some(directory)
    let parent = directory.parentDir
    if parent == directory: break
    directory = parent
  none(string)

proc findCurrentProject*(start = getCurrentDir()): Option[Project] =
  let directory = findProjectDirectory(start)
  if directory.isSome: some(loadProject(directory.get())) else: none(Project)

proc requireProjectDirectory*(start = getCurrentDir()): string =
  let directory = findProjectDirectory(start)
  if directory.isSome: return directory.get()
  fail("no Leaf project found for " & absolutePath(start) &
    "; cd into a project directory containing leaf.json")

proc requireCurrentProject*(start = getCurrentDir()): Project =
  loadProject(requireProjectDirectory(start))
