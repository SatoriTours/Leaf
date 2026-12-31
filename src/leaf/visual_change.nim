## Shared, strict classification of purely visual native changes.
## Only the animated scalar of a spinner/rail or skeleton is allowed to differ.
## Geometry, identity, interaction, accessibility and all other props remain
## identical; platform backends keep their own additional layout policies.
import std/options
import ./[backend, styles]

proc pureVisualChange*(old,next:MountedEntity):bool=
  ## Calls from ordinary layout paths must first reject non-animated roles with
  ## scalar reads only; never compare Canvas/List/overlay payloads for them.
  if old.props.standardUi.isNone or next.props.standardUi.isNone:return false
  let oldUi=old.props.standardUi.get
  let newUi=next.props.standardUi.get
  if oldUi.role!=newUi.role:return false
  var oldProps=old.props
  case oldUi.role
  of UiRole.spinner,UiRole.galleryIndeterminateProgress:
    if oldUi.angleDegrees.isNone or newUi.angleDegrees.isNone or
        oldUi.angleDegrees.get==newUi.angleDegrees.get:return false
    oldProps.standardUi.get.angleDegrees=newUi.angleDegrees
  of UiRole.skeleton:
    if oldUi.opacityPermille.isNone or newUi.opacityPermille.isNone or
        oldUi.opacityPermille.get==newUi.opacityPermille.get:return false
    oldProps.standardUi.get.opacityPermille=newUi.opacityPermille
  else:
    return false
  if old.handle!=next.handle or old.kind!=next.kind or old.parent!=next.parent or
      old.index!=next.index or old.nodeId!=next.nodeId or
      old.surfaceBoundary!=next.surfaceBoundary or
      old.requestedPageFill!=next.requestedPageFill or
      old.workspaceHides.len!=0 or next.workspaceHides.len!=0:
    return false
  if old.navigation.isSome or next.navigation.isSome or
      old.canvas.isSome or next.canvas.isSome or
      old.list.isSome or next.list.isSome or old.row.isSome or next.row.isSome or
      old.overlay.isSome or next.overlay.isSome or old.select.isSome or next.select.isSome or
      old.popover.isSome or next.popover.isSome:
    return false
  oldProps==next.props
