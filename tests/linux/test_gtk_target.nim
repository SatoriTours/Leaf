## Run inside the local Linux x86_64 GTK development image, no display needed.
import std/[json, options, os, strutils]
import leaf/[targets, doctor]
let gui = some(resolveBuild(backendNative, target="linux"))
doAssert doctorReport(gui)["host_available"].getBool
putEnv("PKG_CONFIG_LIBDIR","/nonexistent/leaf-test")
delEnv("PKG_CONFIG_PATH")
let missing = doctorReport(gui)
doAssert not missing["host_available"].getBool
doAssert "GTK4" in missing["host_error"].getStr
resolveBuild(backendNative, target="linux", headlessOnly=true).validateHost()
