import std/[unittest, strutils]
import leaf/[core, component_description, managed_runtime, backend, backend_session]
import leaf/components
import leaf/headless as harness
import leaf/backends/headless as recording
import leaf/ui/gallery

proc app(node: Node): Application =
  componentApplication(host(node), "Vector button")

suite "managed headless vector button validation":
  test "check accepts a standard button with a known icon":
    check runHeadless(app(gallery.button("Add", icon=ButtonIcon.plus)), @["--check"]) == 0

  test "check rejects an unknown icon and an icon on an input":
    for node in [ui(NodeKind.button, text="Add", attributes=style({"ui_role":"button", "button_icon":"bad-icon"})),
                 ui(NodeKind.input, attributes=style({"button_icon":"plus"}))]:
      check runHeadless(app(node), @["--check"]) == 1

  test "attaching a backend without vector button support still fails":
    let runtime = newRuntime(app(gallery.button("Add", icon=ButtonIcon.plus)))
    defer: runtime.closeRuntime()
    let backend = newRecordingBackend(fullCapabilities())
    try:
      discard attachBackend(runtime, backend.backend, HostContext(sessionId:1, mountGeneration:1,
        contentWidth:640, contentHeight:480, scale:1))
      check false
    except UiError as e:
      check "required standard button vector" in e.msg
    check backend.creates == 0
