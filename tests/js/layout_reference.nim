import std/[tables,json,os]
import leaf/[core,styles,backend,native_layout]
import fixtures/layout_preferred_app
let cases=parseFile(paramStr(1))
for snap in cases:
  let width=snap["w"].getFloat
  var nodes:Table[NodeHandle,MountedEntity]
  proc index(n:core.Node,p:NodeHandle,i:int) =
    let h=NodeHandle(nodes.len+1)
    nodes[h]=MountedEntity(handle:h,parent:p,index:i,kind:n.kind,props:normalizeProps(n))
    for j,c in n.children:index(c,h,j)
  index(scene(snap["short"].getBool),NoHandle,0)
  proc measure(e:MountedEntity,area:DipSize):DipSize =
    let key=if e.kind==NodeKind.button:"button" else:"text"
    for sample in snap["measures"][key]:
      if abs(sample[0].getFloat-area.width)<1e-9:
        return DipSize(width:sample[1].getFloat,height:sample[2].getFloat)
    raise newException(ValueError,"missing browser intrinsic sample: " & key & " width=" & $area.width)
  let boxes=layoutTree(nodes,DipSize(width:width,height:160),measure)
  doAssert boxes.len==snap["boxes"].len
  for j,b in boxes:
    let expected=[b.rect.x,b.rect.y,b.rect.width,b.rect.height]
    for axis,v in expected:
      doAssert abs(v-snap["boxes"][j][axis].getFloat)<=1/32, "box " & $j & " reference=" & $expected
  echo "host ",width," short=",snap["short"]," row ",boxes[1].rect," second x=",boxes[3].rect.x,"; all five rects match"
