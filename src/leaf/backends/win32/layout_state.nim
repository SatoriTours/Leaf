## Pure Win32 invalidation policy, shared by commit classification and tests.
## Lists keep their transactional geometry path; containers are not opaque leaves.
import std/[options, tables]
import ../../[core, styles, backend, visual_change]

proc revisionOnly*(batch: UpdateBatch): bool =
  ## A full batch and a child order both carry work even without property edits.
  batch.isDelta and batch.ops.len == 0 and batch.finalOrders.len == 0

proc visualOnlyDelta*(batch: UpdateBatch, current, candidate: Table[NodeHandle, MountedEntity]): bool =
  # The delta candidate contains one entry per touched handle. Reject repeated
  # writes even if the last update masks an earlier non-visual change.
  if not batch.isDelta or batch.finalOrders.len != 0 or batch.ops.len == 0 or
      candidate.len != batch.ops.len: return false
  for op in batch.ops:
    if op.kind != opUpdate or op.nodeKind != NodeKind.tag: return false
    let old = current.getOrDefault(op.handle)
    if old.handle != op.handle or old.kind != op.nodeKind or old.nodeId != op.nodeId or
        old.parent != op.parent or old.index != op.index or
        not pureVisualChange(old, candidate.getOrDefault(op.handle)): return false
  true

proc fixedLeaf*(entity: MountedEntity): bool =
  entity.kind notin {NodeKind.column, NodeKind.row, NodeKind.navigation,
    NodeKind.virtualList} and
    entity.props.layout.width.isSome and entity.props.layout.width.get.kind == dkFixed and
    entity.props.layout.height.isSome and entity.props.layout.height.get.kind == dkFixed

proc layoutAffected*(old, next: MountedEntity): bool =
  if pureVisualChange(old, next): return false
  if old.kind != next.kind or old.parent != next.parent or old.index != next.index or
      old.props.layout != next.props.layout or old.row != next.row:
    return true
  # Preserve list frame preparation/publication, including source-only changes.
  if next.kind == NodeKind.virtualList: return true
  # Canvas frame contents are drawn during apply and have no intrinsic size.
  # A variant may switch the actual native font role. Decorations stay
  # conservative so future measurement support cannot silently skip layout.
  if old.props.standardUi != next.props.standardUi:
    # Shared pureVisualChange above owns the animated angle/opacity cases;
    # slider value remains Win32's platform-specific paint-only exception.
    var sliderValueOnly=false
    if old.props.standardUi.isSome and old.props.standardUi.get.slider.isSome and
        next.props.standardUi.isSome and next.props.standardUi.get.slider.isSome:
      var previous=old.props.standardUi.get
      previous.slider.get.value=next.props.standardUi.get.slider.get.value
      sliderValueOnly=previous==next.props.standardUi.get
    if not sliderValueOnly:return true
  var previous = old.props.decoration
  # Only font size/weight feed native measurement; ink, backgrounds, borders,
  # corner radius and opacity are repainted in place without relayout.
  previous.color = next.props.decoration.color
  previous.background = next.props.decoration.background
  previous.borderColor = next.props.decoration.borderColor
  previous.radius = next.props.decoration.radius
  previous.borderWidth = next.props.decoration.borderWidth
  previous.opacity = next.props.decoration.opacity
  if previous != next.props.decoration or
      old.props.control.variant != next.props.control.variant:
    return true
  if next.fixedLeaf: return false
  case next.kind
  of NodeKind.column, NodeKind.row, NodeKind.navigation, NodeKind.canvasHost,
      NodeKind.progress, NodeKind.spinner, NodeKind.separator:
    false
  else:
    old.props.control.label != next.props.control.label or
      old.props.accessibility.label != next.props.accessibility.label or
      old.props.control.value != next.props.control.value or
      old.props.control.placeholder != next.props.control.placeholder or
      old.props.control.checked != next.props.control.checked or
      old.props.control.enabled != next.props.control.enabled
