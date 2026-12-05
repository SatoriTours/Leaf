import std/[options,strutils,tables,unittest]
import leaf/[core,styles,backend,native_layout]
import leaf/ui/gallery_navigation

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for child in n.children:
    let item=find(child,key)
    if item!=nil:return item

proc entities(n:Node):Table[NodeHandle,MountedEntity] =
  var output:Table[NodeHandle,MountedEntity]
  proc walk(node:Node,parent:NodeHandle,index:int) =
    let handle=NodeHandle(output.len+1)
    output[handle]=MountedEntity(handle:handle,parent:parent,index:index,kind:node.kind,
      nodeId:node.key,props:normalizeProps(node))
    for i,child in node.children:walk(child,handle,i)
  walk(n,NoHandle,0)
  output

proc openRequest(n:Node,key:string) =
  let target=n.find(key)
  if target.handler(click)!=nil:target.handler(click)(Event(kind:click))

suite "P5 review contracts":
  test "public Stepper refuses unfinished prerequisites even when invoked directly":
    let pane=core.ui(NodeKind.text,text="表单草稿")
    var requests:seq[string]
    let choose:NavigationRequest=proc(id:string)=requests.add(id)
    var steps= @[StepChoice(id:"a",label:"第一步"),StepChoice(id:"b",label:"第二步"),
      StepChoice(id:"c",label:"第三步")]
    let blocked=stepper("流程",steps,"a",pane,choose,allowJump=true)
    check blocked.find("step-c").disabled
    blocked.openRequest("step-c");blocked.openRequest("step-next")
    check requests.len==0
    steps[0].complete=true;steps[1].complete=true
    let sequential=stepper("流程",steps,"a",pane,choose)
    check sequential.find("step-c").disabled
    sequential.openRequest("step-c");sequential.openRequest("step-next")
    check requests== @["b"]
    let jumping=stepper("流程",steps,"a",pane,choose,allowJump=true)
    check not jumping.find("step-c").disabled
    jumping.openRequest("step-c")
    check requests== @["b","c"]
    steps[1].disabled=true
    let disabledMiddle=stepper("流程",steps,"a",pane,choose,allowJump=true)
    check disabledMiddle.find("step-next").disabled
    disabledMiddle.openRequest("step-next")
    check requests== @["b","c"]
    steps[1].complete=false # disabled never substitutes for complete
    let missing=stepper("流程",steps,"a",pane,choose,allowJump=true)
    check missing.find("step-c").disabled
    missing.openRequest("step-c")
    check requests== @["b","c"]
    steps[1].disabled=false;steps[1].complete=true
    steps[0].complete=false
    let priorHole=stepper("流程",steps,"b",pane,choose,allowJump=true)
    check priorHole.find("step-next").disabled
    priorHole.openRequest("step-next")
    check requests== @["b","c"]
    priorHole.openRequest("step-prev")
    check requests== @["b","c","a"]
    let last=stepper("流程",steps,"c",pane,choose)
    check last.find("step-next").disabled
    check not last.find("step-prev").disabled
    let invalid=steps
    expect UiError:discard stepper("流程",invalid,"missing",pane,choose)

  test "public toolbar retains all actions and lays them out with nonoverlapping hit boxes":
    var tools:seq[ToolAction]
    for i in 0..<12:
      tools.add(ToolAction(id: "tool-" & $i,label:"特别长的中文预览编辑工具快捷操作 " & $i,
        toggle:i==7,pressed:i==7,disabled:i==4))
    var chosen:seq[(string,bool)]
    let toolbar=gallery_navigation.toolbar("操作",tools,proc(id:string,on:bool)=chosen.add((id,on)),key="toolbox")
    let all=entities(toolbar)
    var body=NoHandle
    for handle,entity in all:
      if entity.props.standardUi.isSome and entity.props.standardUi.get.role==UiRole.galleryToolbar:
        body=handle
    require body!=NoHandle
    let measure:MeasureProc=proc(e:MountedEntity,available:DipSize):DipSize=DipSize(width:360,height:34)
    for width in [54.0,180.0,680.0]:
      var scope=initLayoutScope(all,measure)
      let extent=scope.measureSubtree(body,DipSize(width:width,height:10000))
      let frame=DipRect(width:width,height:extent.height)
      let boxes=scope.layoutSubtree(body,frame,frame)
      var prior:DipRect
      var count=0
      for box in boxes:
        if not all[box.handle].nodeId.startsWith("tool-"):continue
        check box.rect.width>=min(width,72.0)
        check box.rect.height>=34
        check box.rect.x+box.rect.width<=width+0.0001
        check box.rect.y+box.rect.height<=extent.height
        if count>0:
          if box.rect.y==prior.y:check box.rect.x>=prior.x+prior.width
          else:check box.rect.y>=prior.y+prior.height
        prior=box.rect
        inc count
      check count==tools.len
      if width==54:
        check extent.height>=12.0*34
        check prior.x==0 and prior.y>0
    for width in [54.0,180.0,1200.0]:
      let visible=layoutTree(all,DipSize(width:width,height:90),measure)[0].rect
      check visible.height<=90
      if width==1200:check visible.height==34
      else:check visible.height==90
    toolbar.find("tool-7").handler(change)(Event(kind:change,checked:false))
    toolbar.openRequest("tool-4")
    toolbar.openRequest("tool-11")
    check chosen== @[("tool-7",false),("tool-11",false)]
