## Linux GTK build and runtime requirements share the same version floor.
import std/dynlib

const
  GtkMajor = 4
  GtkMinor = 14
  GtkRequirement* = "gtk4 >= " & $GtkMajor & "." & $GtkMinor
  GtkRuntime = "GTK " & $GtkMajor & "." & $GtkMinor & " or newer GTK 4 runtime libraries (libgtk-4.so.1 and its dependencies)"

proc gtkRuntimeError*(): string =
  let library = loadLib("libgtk-4.so.1")
  if library == nil: return "cannot load " & GtkRuntime
  defer: unloadLib(library)
  type CheckVersion = proc(major, minor, micro: cuint): cstring {.cdecl.}
  let check = cast[CheckVersion](library.symAddr("gtk_check_version"))
  if check == nil: return "cannot check version of " & GtkRuntime
  let error = check(GtkMajor, GtkMinor, 0)
  if error != nil: return GtkRuntime & " required: " & $error
