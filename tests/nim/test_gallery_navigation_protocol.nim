import std/unittest
import leaf/gallery_navigation_protocol

suite "Gallery navigation decisions":
  test "stable choices reject duplicates and skip disabled targets on navigation":
    let a=NavigationChoice(id:"a",label:"概览")
    let b=NavigationChoice(id:"b",label:"禁用",disabled:true)
    let c=NavigationChoice(id:"c",label:"设置")
    check choiceReason([a,b,c],"c")==""
    check choiceReason([a,a],"a").len>0
    check choiceReason([a,b],"b").len>0
    check choiceReason([a],"removed").len>0
    check moveChoice([a,b,c],0,1)==2
    check moveChoice([a,b,c],2,1)==0
    check moveChoice([b],-1,1)== -1
    check choiceReason([c,a],"c")=="" # reordering preserves ID
    check choiceReason([a],"",true)=="" # explicit clearing after removal
    check choiceReason([],"",true).len>0

  test "step rules apply to direct click and previous/next":
    let steps=[StepChoice(id:"a",complete:true),StepChoice(id:"b"),
      StepChoice(id:"c"),StepChoice(id:"d",disabled:true)]
    check mayVisit(steps,0,1)
    check not mayVisit(steps,0,2)
    check not mayVisit(steps,1,2)
    check mayVisit(steps,1,0)
    check not mayVisit(steps,2,3,true)

  test "split clamps the ratio and does not overlap when minimums cannot both fit":
    let spec=SplitSpec(ratio:420,minimum:250,maximum:750,leftMin:90,rightMin:110)
    check validSplit(spec)
    check planSplit(spec,412)==(168.0,12.0,232.0)
    check planSplit(spec,112)==(45.0,12.0,55.0)
    check planSplit(spec,6)==(0.0,6.0,0.0)
    check planSplit(spec,231).left>=90.0
    check not validSplit(SplitSpec(ratio:1000,minimum:750,maximum:250))
    for width in 1..600:
      let pane=planSplit(spec,float64(width))
      check pane.left>=0 and pane.right>=0 and pane.grip<=SplitGripDip
      check abs(pane.left+pane.right+pane.grip-float64(width))<0.0001
