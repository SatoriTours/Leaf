import std/[unittest, sequtils, sets, options, tables]
import leaf/[core, widgets, backend, host_protocol, host_reconcile]
proc snap(node: Node): Snapshot = Snapshot(title: "t", width: 640, height: 480, root: mount(node))
proc tree(n: int, reverse = false): Node =
  var children: seq[Node]
  for i in 0..<n:
    let index = if reverse: n-1-i else: i
    children.add(text($index,key = $index))
  column(children,key = "root")
suite "typed host reconciliation":
  test "same identity retains handle and removed property resets":
    let r = newHostReconciler(7)
    let first = r.planSnapshot(snap(text("a",key="value",styles=style({"color":"#ffffff"}))),1,hostCompatible)
    r.accept(first)
    let second = r.planSnapshot(snap(text("b",key="value")),2,hostCompatible)
    let updates = second.batch.ops.filterIt(it.kind == HostOpKind.update)
    check updates.len == 1
    check updates[0].handle == first.batch.ops.filterIt(it.kind == HostOpKind.create)[0].handle
    check updates[0].props.normalized.decoration.color.isNone
    r.accept(second)
  test "ancestor replacement rebuilds descendants":
    let r = newHostReconciler(1)
    let first = r.planSnapshot(snap(column(@[input("v",key="field")],key="panel")),1,hostCompatible)
    r.accept(first)
    let second = r.planSnapshot(snap(row(@[input("v",key="field")],key="panel")),2,hostCompatible)
    check second.batch.ops.countIt(it.kind == HostOpKind.create) == 2
    check second.batch.ops.countIt(it.kind == HostOpKind.remove) == 2
  test "discard and foreign candidates cannot publish":
    let r = newHostReconciler(1)
    let other = newHostReconciler(1)
    let candidate = r.planSnapshot(snap(text("a")),1,hostCompatible)
    expect UiError: other.accept(candidate)
    r.discard(candidate)
    expect UiError: r.accept(candidate)
    let fresh = r.planSnapshot(snap(text("a")),1,hostCompatible)
    check fresh.batch.ops[0].handle != candidate.batch.ops[0].handle
    r.accept(fresh)
    expect UiError: r.accept(fresh)
  test "5000 reversed keys use one final order and retain all handles":
    let r = newHostReconciler(1)
    let first = r.planSnapshot(snap(tree(5000)),1,hostCompatible)
    r.accept(first)
    let candidate = r.planSnapshot(snap(tree(5000,true)),2,hostCompatible)
    check candidate.batch.ops.countIt(it.kind == HostOpKind.setChildren) == 1
    check candidate.batch.ops.countIt(it.kind in {HostOpKind.create,HostOpKind.remove}) == 0
    let before = first.batch.ops.filterIt(it.kind == HostOpKind.setChildren and it.children.len==5000)[0].children.toHashSet
    let after = candidate.batch.ops.filterIt(it.kind == HostOpKind.setChildren)[0].children.toHashSet
    check before == after
  test "delta visits only affected hosts and advances even without operations":
    for size in [100,5000]:
      let r = newHostReconciler(1)
      let first = r.planSnapshot(snap(tree(size)),1,hostCompatible)
      r.accept(first)
      let create = first.batch.ops.filterIt(it.kind == HostOpKind.create and it.nodeKind == NodeKind.text)[0]
      let next = r.planDelta(HostChanges(upserts: @[HostRecord(handle:create.handle,parent:create.parent,
        nodeId:create.nodeId,kind:create.nodeKind,props:normalizeHostProps(text("changed"),hostCompatible))]),2)
      check next.batch.ops.len == 1
      check next.stats.visitedHosts <= 4
      r.validate(next)
      r.publish(next)
      let empty = r.planDelta(HostChanges(),3)
      check empty.batch.ops.len == 0
      r.accept(empty)
      check r.revision == 3
  test "malformed delta leaves accepted records intact":
    let r = newHostReconciler(1)
    let first = r.planSnapshot(snap(tree(2)),1,hostCompatible)
    r.accept(first)
    let parent=first.batch.ops.filterIt(it.kind == HostOpKind.create and it.parent == NoHandle)[0].handle
    expect UiError:
      discard r.planDelta(HostChanges(children: @[HostChildren(parent:parent,children: @[NodeHandle(999)])]),2)
    check r.revision == 1

  test "duplicate node ids across new and updated hosts fail":
    let r = newHostReconciler(31)
    let first = r.planSnapshot(snap(column(@[text("a",key="a")],key="root")),1,hostCompatible)
    r.accept(first)
    let parent = first.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==NoHandle)[0].handle
    let child = first.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==parent)[0].handle
    expect UiError:
      discard r.planDelta(HostChanges(upserts: @[
        HostRecord(handle:NodeHandle(9001),parent:parent,nodeId:"dup",kind:NodeKind.text,
          props:normalizeHostProps(text("one"),hostCompatible)),
        HostRecord(handle:NodeHandle(9002),parent:parent,nodeId:"dup",kind:NodeKind.text,
          props:normalizeHostProps(text("two"),hostCompatible))]),2)
    expect UiError:
      discard r.planDelta(HostChanges(upserts: @[
        HostRecord(handle:NodeHandle(9003),parent:parent,nodeId:first.batch.ops.filterIt(it.handle==child)[0].nodeId,
          kind:NodeKind.text,props:normalizeHostProps(text("taken"),hostCompatible))]),2)
    check r.revision==1
  test "accepted child boundary cannot dangle when parent or root changes":
    let r = newHostReconciler(32)
    let first = r.planSnapshot(snap(column(@[text("a",key="a"),text("b",key="b")],key="root")),1,hostCompatible)
    r.accept(first)
    let parent = first.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==NoHandle)[0].handle
    let children = r.children(parent)
    let boundaries = r.planDelta(HostChanges(boundaries: @[
      HostBoundary(id:10,root:parent,parent:0),
      HostBoundary(id:20,root:children[1],parent:10)]),2)
    r.accept(boundaries)
    expect UiError:
      discard r.planDelta(HostChanges(boundaries: @[
        HostBoundary(id:10,root:NoHandle,parent:0)]),3)
    expect UiError:
      discard r.planDelta(HostChanges(removals: @[children[1]],
        children: @[HostChildren(parent:parent,children: @[children[0]])]),3)
    check r.revision==2

  test "duplicate host edits rejected for unchanged and mixed records":
    let r=newHostReconciler(33)
    let first=r.planSnapshot(snap(text("a",key="value")),1,hostCompatible)
    r.accept(first)
    let create=first.batch.ops.filterIt(it.kind==HostOpKind.create)[0]
    let unchanged=HostRecord(handle:create.handle,parent:create.parent,nodeId:create.nodeId,
      kind:create.nodeKind,props:create.props)
    expect UiError:
      discard r.planDelta(HostChanges(upserts: @[unchanged,unchanged]),2)
    check r.revision==1
    let changed=HostRecord(handle:create.handle,parent:create.parent,nodeId:create.nodeId,
      kind:create.nodeKind,props:normalizeHostProps(text("b"),hostCompatible))
    expect UiError:
      discard r.planDelta(HostChanges(upserts: @[unchanged,changed]),2)
    check r.revision==1
    check r.record(create.handle).get.props.text=="a"
    let valid=r.planDelta(HostChanges(upserts: @[changed]),2)
    r.accept(valid)
    check r.revision==2
    check r.record(create.handle).get.props.text=="b"
  test "wide final orders keep linear membership and reject invalid children":
    let r=newHostReconciler(34)
    let first=r.planSnapshot(snap(tree(300)),1,hostCompatible)
    r.accept(first)
    let root=first.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==NoHandle)[0]
    let children=first.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==root.handle)
    check children.len==300
    var records:seq[HostRecord]
    for i,op in children:
      records.add(HostRecord(handle:op.handle,parent:op.parent,nodeId:op.nodeId,kind:op.nodeKind,
        props:normalizeHostProps(text("v" & $i),hostCompatible)))
    var reversed:seq[NodeHandle]
    for i in countdown(children.len-1,0): reversed.add(children[i].handle)
    let wide=r.planDelta(HostChanges(upserts:records,
      children: @[HostChildren(parent:root.handle,children:reversed)]),2)
    check wide.batch.ops.countIt(it.kind==HostOpKind.update)==children.len
    check wide.batch.ops.countIt(it.kind==HostOpKind.setChildren)==1
    r.accept(wide)
    check r.revision==2
    let child=children[0].handle
    expect UiError:
      discard r.planDelta(HostChanges(children: @[HostChildren(parent:root.handle,
        children: @[child,child])]),3)
    check r.revision==2
    let r2=newHostReconciler(35)
    let nested=column(@[column(@[text("x",key="x")],key="a"),column(@[],key="b")],key="root")
    let base=r2.planSnapshot(snap(nested),1,hostCompatible)
    r2.accept(base)
    let top=base.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==NoHandle)[0]
    let cols=base.batch.ops.filterIt(it.kind==HostOpKind.create and it.parent==top.handle)
    let textNode=base.batch.ops.filterIt(it.kind==HostOpKind.create and it.nodeKind==NodeKind.text)[0]
    expect UiError:
      discard r2.planDelta(HostChanges(children: @[HostChildren(parent:cols[1].handle,
        children: @[textNode.handle])]),2)
    check r2.revision==1

  test "typed root depth matches legal legacy depth64":
    var node=text("leaf")
    for i in 0..<64:node=column(@[node])
    let r=newHostReconciler(22)
    let accepted=r.planSnapshot(snap(node),1,hostCompatible)
    r.accept(accepted)
    check r.revision==1
