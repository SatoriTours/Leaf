## No renderer or test driver: dispatch to the accepted component binding.
import std/json
from ../../examples/counter import counterApp
import leaf/[core, managed_runtime, host_reconcile, backend]

let rt = newRuntime(counterApp())
doAssert rt.managed and rt.find("count").node.text == "0"
let id = rt.find("add").id
let handle = rt.managedReconciler.handleFor(id)
doAssert handle != NoHandle
let initial = rt.acceptedRevision
doAssert not rt.dispatch("reset", Event(kind:click))
doAssert rt.acceptedRevision == initial and rt.managedReconciler.revision == initial

proc clickExpect(key, text:string) =
  let rev = rt.acceptedRevision
  doAssert rt.dispatch(key, Event(kind:click))
  doAssert rt.acceptedRevision == rev+1 and rt.managedReconciler.revision == rev+1
  doAssert rt.find("count").node.text == text
  doAssert rt.find("add").id == id and rt.managedReconciler.handleFor(id) == handle

clickExpect("add","1")
clickExpect("add","2")
clickExpect("reset","0")
let accepted = rt.snapshot.toJson()
let oldBinding = rt.find("add").node
let rev = rt.acceptedRevision
var refuse = false
rt.setValidator(proc(s:Snapshot) =
  if refuse:
    doAssert s.root.children[1].node.text == "1"
    raise newException(UiError,"refuse test candidate"))
refuse = true
var rejected = false
try: discard rt.dispatch("add",Event(kind:click))
except UiError as e: rejected = e.msg == "refuse test candidate"
doAssert rejected and rt.acceptedRevision == rev and rt.snapshot.toJson() == accepted
doAssert rt.find("add").node == oldBinding and rt.managedReconciler.revision == rev
doAssert rt.find("add").id == id and rt.managedReconciler.handleFor(id) == handle
refuse = false
clickExpect("add","1") # same binding, rejected increment was not replayed
rt.closeRuntime()
echo "PASS managed counter 0->1->2->0; rejected Add retained snapshot/revision/handle; retry 1"
