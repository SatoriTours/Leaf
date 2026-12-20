## xvfb-run -a ./test_bookshelf_gtk (compile with -d:leafGtk4)
import leaf
import leaf/components
import ../../examples/bookshelf/main
{.passC: staticExec("pkg-config --cflags gtk4").}
{.passL: staticExec("pkg-config --libs gtk4").}
{.compile: "bookshelf_driver.c".}
proc startDriver() {.cdecl, importc: "bookshelf_start_driver".}
proc driverStage(): cint {.cdecl, importc: "bookshelf_driver_stage".}
startDriver()
doAssert run(bookshelfApp(), @[]) == 0
doAssert driverStage() == 4

proc startRejection() {.cdecl, importc: "bookshelf_start_rejection".}
proc editRefused(): cint {.cdecl, importc: "bookshelf_edit_refused".}
let controlled = defineComponent[int,int]("controlled",
  proc(ctx: MountContext,p: int): int = p,
  proc(ctx: ComponentContext,p,m: int): UiDescription =
    host(input("accepted", onChange=proc(e: Event) = discard)))
startRejection()
doAssert run(componentApplication(component(controlled,0), "Controlled", 320, 200), @[]) == 0
doAssert editRefused() == 1
