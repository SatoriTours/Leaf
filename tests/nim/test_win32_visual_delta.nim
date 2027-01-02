import std/[options, tables, unittest]
import leaf/[core, styles, backend]
import leaf/backends/win32/layout_state

suite "Win32 visual preflight":
  setup:
    var current, candidate: Table[NodeHandle, MountedEntity]
    var batch = UpdateBatch(isDelta: true, revision: 2)
    for i, role in [UiRole.spinner, UiRole.galleryIndeterminateProgress, UiRole.skeleton]:
      let handle = NodeHandle(i + 2)
      var node = MountedEntity(handle: handle, kind: NodeKind.tag, parent: NodeHandle(1),
        nodeId: $role, index: i)
      node.props.standardUi = some(StandardUiProps(role: role))
      if role == UiRole.skeleton:
        node.props.standardUi.get.opacityPermille = some(1000)
        current[handle] = node
        node.props.standardUi.get.opacityPermille = some(500)
      else:
        node.props.control.label = some("Loading")
        node.props.standardUi.get.angleDegrees = some(0)
        current[handle] = node
        node.props.standardUi.get.angleDegrees = some(90)
      candidate[handle] = node
      batch.ops.add(node.toUpdateOp(opUpdate))

  test "several independent animations skip preflight and layout together":
    check batch.visualOnlyDelta(current, candidate)
    for handle, node in candidate:
      check not layoutAffected(current[handle], node)

  test "order, structure, replay and duplicate writes require normal preparation":
    for kind in [opCreate, opMove, opRemove]:
      batch.ops[^1].kind = kind
      check not batch.visualOnlyDelta(current, candidate)
    batch.ops[^1].kind = opUpdate
    batch.isDelta = false
    check not batch.visualOnlyDelta(current, candidate)
    batch.isDelta = true
    batch.finalOrders.add(HostChildOrder(parent: NodeHandle(1)))
    check not batch.visualOnlyDelta(current, candidate)
    batch.finalOrders.setLen(0)
    batch.ops.add(batch.ops[0])
    check not batch.visualOnlyDelta(current, candidate)

  test "an identity mismatch or a single non-visual edit disqualifies the batch":
    let h = batch.ops[^1].handle
    inc batch.ops[^1].index
    check not batch.visualOnlyDelta(current, candidate)
    candidate[h].props.accessibility.label = some("changed")
    batch.ops[^1] = candidate[h].toUpdateOp(opUpdate)
    check not batch.visualOnlyDelta(current, candidate)
    check layoutAffected(current[h], candidate[h])
    candidate[h] = current[h]
    batch.ops[^1] = current[h].toUpdateOp(opUpdate)
    check not batch.visualOnlyDelta(current, candidate)
