## Standalone UI core; deliberately no managed driver, workers, files or DOM.
when not defined(js): {.error: "compile with nim js".}
import std/json
import leaf/[core, diagnostics, component_state]

template rejects(errorType: typedesc, body: untyped) =
  block:
    var rejected = false
    try: body
    except errorType: rejected = true
    doAssert rejected

let diagnosticsOff = newDiagnostics()
doAssert not diagnosticsOff.recordsEnabled and not diagnosticsOff.trace and diagnosticsOff.dumpFile == ""
diagnosticsOff.record("mount", "ok")
diagnosticsOff.forwardRecord(%*{"status":"ok"})
let add = ui(button, key="add", text="Add")
let tree = mount(ui(column, key="page", children = @[add]))
let snapshot = Snapshot(title:"Core", width:320, height:200, root:tree)
let accepted = snapshot.toJson()
diagnosticsOff.snapshot(accepted)
doAssert tree.children[0].id == "k:4:page/k:3:add"
let reordered = mount(ui(column, key="page", children = @[ui(text,key="label"), add]))
doAssert reordered.children[1].id == tree.children[0].id
doAssert accepted["root"]["children"][0]["text"].getStr == "Add"
rejects(UiError): discard ui(text, children = @[add])
doAssert snapshot.toJson() == accepted # immutable description, not a Runtime commit
rejects(ValueError): discard newDiagnostics(logFile="ui.log")
rejects(ValueError): discard newDiagnostics(dumpFile="tree.json")
rejects(ValueError): discard newDiagnostics(trace=true)
rejects(ValueError): validateOutputs("","","",watching=true)
rejects(ValueError): atomicWrite("tree.json","{}")
diagnosticsOff.close()
# The production Application needs a managed driver; do not substitute a
# driver or invoke a node's handler manually to simulate Runtime.dispatch.
rejects(UiError): discard newRuntime(Application())

# Exercise the shared state transaction itself, not a synthetic render loop.
let owner = 9007199254740992'u64
let store = newStateStore(1)
let count = store.allocateState(owner, 3)
let peer = store.allocateState(owner+1, 7)
discard count.queueUpdate(proc(v:int):int = v+1)
discard peer.queueUpdate(proc(v:int):int = v*2)
let candidate = store.beginAttempt()
doAssert candidate.dirtyOwners == @[owner,owner+1]
doAssert candidate.readCandidate(count) == 4 and count.readAccepted() == 3
store.accept(candidate)
discard count.queueUpdate(proc(v:int):int = v+10)
discard peer.queueUpdate(proc(v:int):int = raise newException(UiError,"rejected"))
rejects(UiError): discard store.beginAttempt()
doAssert count.readAccepted() == 4 and peer.readAccepted() == 14
let retry = store.beginAttempt()
doAssert retry.dirtyOwners.len == 0
store.accept(retry)
echo "PASS core mount/key/JSON, diagnostics, distinct uint64 owners and rejected StateStore batch"
