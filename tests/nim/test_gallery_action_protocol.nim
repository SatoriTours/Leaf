import std/[options,unittest]
import leaf/gallery_action_protocol

suite "Gallery action boundaries":
  test "sheet docks to the owner client intersected with work area":
    check rightDock((100,80,400,300),(0,0,450,260),320)==(130,80,320,180)
    check rightDock((100,80,150,300),(0,0,450,260),320)==(100,80,150,180)
    check rightDock((700,80,150,300),(0,0,450,260),320)==(0,0,0,0)
  test "filter preserves ID and disabled entries, but dispatch cannot invoke them":
    let a=ActionItem(id:"add",label:"插入 Add",group:"记录")
    let b=ActionItem(id:"clear",label:"清空",group:"记录",disabled:true)
    check matchingActions([a,b]," ADD ")== @[a]
    check matchingActions([b,a],"记")== @[b,a]
    check actionAt([b,a],"add")==some(a)
    check actionAt([b],"add").isNone and actionAt([b,a],"clear").isNone
    check actionReason([a,a]).len>0
  test "toast timeout is bounded and generation cannot be zero":
    check validToast(ToastItem(id:"note",text:"已保存",generation:1,milliseconds:2000))
    check validToast(ToastItem(id:"note",text:"已保存",generation:2))
    check not validToast(ToastItem(id:"note",text:"无代次"))
    check not validToast(ToastItem(id:"note",text:"超时过大",generation:2,milliseconds:60001))
