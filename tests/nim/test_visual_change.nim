import std/[unittest, options]
import leaf/[core, styles, backend, ui_contract]
import leaf/visual_change

proc entity(kind=NodeKind.tag):MountedEntity =
  result=MountedEntity(handle:NodeHandle(2),parent:NodeHandle(1),nodeId:"node",
    kind:kind,index:3)

proc spinner(angle:int):MountedEntity =
  result=entity()
  result.props.standardUi=some(StandardUiProps(role:UiRole.spinner,angleDegrees:some(angle)))
  result.props.control.label=some("loading")

proc skeleton(opacity:int):MountedEntity =
  result=entity()
  result.props.standardUi=some(StandardUiProps(role:UiRole.skeleton,opacityPermille:some(opacity)))

suite "shared pure visual change":
  test "spinner angle only":
    let old=spinner(10)
    var next=old
    next.props.standardUi.get.angleDegrees=some(50)
    check pureVisualChange(old,next)
    check not pureVisualChange(old,old)
    next.props.control.label=some("changed")
    check not pureVisualChange(old,next)
    var roleOnly=old
    roleOnly.props.standardUi.get.role=UiRole.galleryIndeterminateProgress
    check not pureVisualChange(old,roleOnly)
    var rail=old
    rail.props.standardUi.get.role=UiRole.galleryIndeterminateProgress
    var railNext=rail
    railNext.props.standardUi.get.angleDegrees=some(90)
    check pureVisualChange(rail,railNext)
    var moved=railNext
    moved.index=4
    check not pureVisualChange(rail,moved)
    var labeled=railNext
    labeled.props.accessibility.label=some("other")
    check not pureVisualChange(rail,labeled)
    var painted=railNext
    painted.props.decoration.background=some(Rgba(a:255))
    check not pureVisualChange(rail,painted)
    var resized=railNext
    resized.props.layout.width=some(Dimension(kind:dkFixed,value:32))
    check not pureVisualChange(rail,resized)
    var sidecar=railNext
    sidecar.surfaceBoundary=true
    check not pureVisualChange(rail,sidecar)

  test "skeleton opacity only":
    let old=skeleton(1000)
    var next=old
    next.props.standardUi.get.opacityPermille=some(500)
    check pureVisualChange(old,next)
    check not pureVisualChange(old,old)
    var wrongField=old
    wrongField.props.standardUi.get.angleDegrees=some(30)
    check not pureVisualChange(old,wrongField)
    var otherRole=old
    otherRole.props.standardUi.get.role=UiRole.spinner
    otherRole.props.standardUi.get.opacityPermille=some(700)
    check not pureVisualChange(old,otherRole)

  test "non-animated and absent standard ui remain conservative":
    let old=entity()
    var next=old
    next.props.control.label=some("changed")
    check not pureVisualChange(old,next)
    var progress=old
    progress.props.standardUi=some(StandardUiProps(role:UiRole.progress,angleDegrees:some(10)))
    var progressNext=progress
    progressNext.props.standardUi.get.angleDegrees=some(20)
    check not pureVisualChange(progress,progressNext)
