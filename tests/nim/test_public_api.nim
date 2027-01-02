import std/unittest
import leaf

static:
  doAssert declared(materialize) and declared(itemKey)
  doAssert not declared(keyStorageBytesInternal)
  doAssert not declared(itemIndexInternal)
  doAssert not declared(stageRowsInternal)

suite "public application facade":
  test "app is the default application constructor":
    let root = componentView:
      column:
        text "Leaf"
    let application = app(root, title = "Facade", width = 320, height = 200)
    check (application.title, application.width, application.height) ==
      ("Facade", 320, 200)

  test "runtime constructor stays in the explicit advanced module":
    let root = componentView:
      text "advanced"
    check not compiles(componentApplication(root, "Facade"))
