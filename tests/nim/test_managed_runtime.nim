import std/[unittest,options,os,osproc,strutils]
import leaf/[core,widgets,components]
var counter:State[int]
var renders=0
let Counter=defineComponent[int,State[int]]("Counter",
  proc(ctx:MountContext,props:int):State[int]=
    result=ctx.state(0);counter=result,
  proc(ctx:ComponentContext,props:int,model:State[int]):UiDescription=
    inc renders
    let n=ctx.value(model)
    componentView:
      column:
        text($n,key="value")
        button("+",key="increment",onClick=proc(e:Event)=
          for i in 0..<3:model.update(proc(n:int):int=n+1)))
suite "managed local updates":
  test "one component and bounded hosts independent of static siblings":
    for count in [100,1000,5000]:
      var children = @[component(Counter,0,key="counter")]
      for i in 0..<count:children.add(host(text("static",key="s" & $i)))
      let rt=newRuntime(componentApplication(hostShell(column(@[]),children),"managed"))
      let before=rt.updateStats()
      discard rt.dispatch("increment",Event(kind:click))
      let after=rt.updateStats()
      check counter.read()==3
      check after.componentRenders-before.componentRenders==1
      check after.normalizedHosts-before.normalizedHosts<=3
      check after.snapshotExports==before.snapshotExports
      check after.ops-before.ops==1
      check rt.acceptedRevision==2
      check rt.snapshot.root.children[0].children[0].node.text=="3"
  test "headless queues and batch flush once":
    let rt=newRuntime(componentApplication(component(Counter,0),"batch"))
    counter.set(5)
    check counter.read()==0
    check rt.flush()
    check counter.read()==5
    let before=rt.acceptedRevision
    rt.batch(proc()=
      counter.update(proc(n:int):int=n+1)
      counter.update(proc(n:int):int=n+1))
    check rt.acceptedRevision==before+1
    check counter.read()==7
var rowStates:seq[State[int]]
var childRenders=0
var childState:State[int]
var parentState:State[int]
var removeChild=false
var callbackVersion=0
var observedVersion= -1
let Child=defineComponent[int,State[int]]("ManagedChild",
  proc(ctx:MountContext,p:int):State[int]=
    result=ctx.state(p);childState=result;rowStates.add(result),
  proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription=
    inc childRenders
    let version=callbackVersion
    discard ctx.value(s)
    host(button("same",key="child-button",onClick=proc(e:Event)=observedVersion=version)))
let Parent=defineComponent[int,State[int]]("ManagedParent",
  proc(ctx:MountContext,p:int):State[int]=
    result=ctx.state(0);parentState=result,
  proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription=
    discard ctx.value(s)
    if removeChild:host(text("removed"))
    else:component(Child,0,key="child"))
var order = @[1,2]
let Rows=defineComponent[int,int]("ManagedRows",
  proc(ctx:MountContext,p:int):int=p,
  proc(ctx:ComponentContext,p,m:int):UiDescription=
    var kids:seq[UiDescription]
    for i in order:kids.add(component(Child,i,key= $i))
    hostShell(column(@[]),kids))
suite "component identity and dirty descendants":
  test "key reorder retains State; changed key remounts":
    order= @[1,2];rowStates.setLen(0)
    let rt=newRuntime(componentApplication(component(Rows,0),"keys"))
    let first=rowStates[0]
    first.set(42);discard rt.flush()
    order= @[2,1];discard rt.refresh()
    check rowStates.len==2
    check first.read()==42
    order= @[2,3];discard rt.refresh()
    check rowStates.len==3
    check first.set(9)==StateWriteResult.disposed
  test "parent and child render once; removed dirty child never renders":
    removeChild=false;childRenders=0
    let rt=newRuntime(componentApplication(component(Parent,0),"parent"))
    parentState.set(1);childState.set(2)
    let before=childRenders
    discard rt.flush()
    check childRenders==before+1
    removeChild=true;parentState.set(2);childState.set(3)
    let count=childRenders
    discard rt.flush()
    check childRenders==count
    check childState.set(1)==StateWriteResult.disposed
  test "memo skip still updates dirty descendant and callback-only ops are empty":
    removeChild=false;callbackVersion=0
    let MemoParent=memo(Parent,proc(a,b:int):bool=true)
    let rt=newRuntime(componentApplication(component(MemoParent,0),"memo"))
    let before=rt.updateStats()
    callbackVersion=4;childState.set(1)
    discard rt.flush()
    let after=rt.updateStats()
    check after.componentRenders-before.componentRenders==1
    check after.ops==before.ops
    check rt.acceptedRevision==2
    discard rt.dispatch("child-button",Event(kind:click))
    check observedVersion==4
  test "controllable UI tasks flush at completion and root invalidation queues":
    let rt=newRuntime(componentApplication(component(Counter,0),"tasks"))
    var scheduled:seq[proc() {.closure.}]
    scheduled.add(proc()=rt.uiTask(proc()=
      counter.set(8)
      check counter.read()==0
      check rt.acceptedRevision==1))
    check counter.read()==0
    scheduled[0]()
    check counter.read()==8
    rt.invalidateRoot()
    check rt.acceptedRevision==2
    discard rt.flush()
    check rt.acceptedRevision==3
let BudgetLeaf=defineComponent[int,int]("BudgetLeaf",
  proc(ctx:MountContext,p:int):int=p,
  proc(ctx:ComponentContext,p,m:int):UiDescription=host(text($p,key="shared")))
suite "separate component and host budgets":
  test "5000 components with 5000 host leaves fit independent limits":
    var children:seq[UiDescription]
    for i in 0..<5000:children.add(component(BudgetLeaf,i,key= $i))
    let rt=newRuntime(componentApplication(hostShell(column(@[]),children),"budget"))
    check rt.stats.mountedNodes==5001
    expect UiError:discard rt.find("shared")
    check rt.snapshot.root.children.len==5000

suite "runtime State execution isolation":
  test "foreign State cannot escape init render updater event or commit rejection":
    var foreign,local:State[int]
    var phase=""
    let B=defineComponent[int,State[int]]("IsolationB",
      proc(ctx:MountContext,p:int):State[int]=
        result=ctx.state(0);foreign=result,
      proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription=host(text($ctx.value(s))))
    let b=newRuntime(componentApplication(component(B,0),"B"))
    let A=defineComponent[int,State[int]]("IsolationA",
      proc(ctx:MountContext,p:int):State[int]=
        if phase=="init":foreign.set(99)
        result=ctx.state(0);local=result,
      proc(ctx:ComponentContext,p:int,s:State[int]):UiDescription=
        if phase=="render":foreign.set(99)
        let count=ctx.value(s)
        let click=proc(e:Event)=
          if phase=="event":foreign.set(99)
          elif phase=="nested":b.uiTask(proc()=foreign.set(99))
          else:s.update(proc(value:int):int=
            if phase=="updater":foreign.set(99)
            value+1)
        host(button($count,key="go",onClick=click)))
    for forbidden in ["init","render"]:
      phase=forbidden
      expect UiError:discard newRuntime(componentApplication(component(A,0),"A"))
      discard b.flush()
      check foreign.read()==0
    phase=""
    let a=newRuntime(componentApplication(component(A,0),"A"))
    a.setCommitter(proc(accepted,candidate:Runtime)=
      if phase=="commit":foreign.set(99))
    for forbidden in ["render","updater","event","nested","commit"]:
      phase=forbidden
      expect UiError:discard a.dispatch("go",Event(kind:click))
      discard b.flush()
      check foreign.read()==0
      check local.read()==0
    phase=""
    b.uiTask(proc()=foreign.set(4))
    a.uiTask(proc()=local.set(5))
    check foreign.read()==4
    check local.read()==5

suite "component editor identity":
  test "type replacement changes descendant identity even with the same key":
    var switched:State[bool]
    let First=defineComponent[int,int]("EditorFirst",proc(ctx:MountContext,p:int):int=p,
      proc(ctx:ComponentContext,p,m:int):UiDescription=host(input("first",key="field")))
    let Second=defineComponent[int,int]("EditorSecond",proc(ctx:MountContext,p:int):int=p,
      proc(ctx:ComponentContext,p,m:int):UiDescription=host(input("second",key="field")))
    let Parent=defineComponent[int,State[bool]]("EditorParent",
      proc(ctx:MountContext,p:int):State[bool]=
        result=ctx.state(false);switched=result,
      proc(ctx:ComponentContext,p:int,s:State[bool]):UiDescription=
        let child=if ctx.value(s):component(Second,0,key="same") else:component(First,0,key="same")
        hostShell(column(@[]),@[child,host(button("swap",key="swap",onClick=proc(e:Event)=s.set(true)))]))
    let rt=newRuntime(componentApplication(component(Parent,0),"identity"))
    let old=rt.find("field").id
    discard rt.dispatch("swap",Event(kind:click))
    check rt.find("field").id!=old

suite "managed host reuse semantics":
  test "static hosts update and callback closures stay current":
    var reuseCount:State[int]
    var reuseEnabled:State[bool]
    let ReuseHosts=defineComponent[int,int]("ReuseHosts",
      proc(ctx:MountContext,p:int):int=
        reuseCount=ctx.state(0)
        reuseEnabled=ctx.state(true)
        result=p,
      proc(ctx:ComponentContext,p:int,m:int):UiDescription=
        let n=ctx.value(reuseCount)
        let on=ctx.value(reuseEnabled)
        let action:Callback =
          if on:
            proc(e:Event)=reuseCount.set(n+1)
          else:
            nil
        componentView:
          column:
            text("static",key="static")
            text($n,key="value")
            button("act",key="action",onClick=action)
            button("toggle",key="toggle",onClick=proc(e:Event)=reuseEnabled.set(not on)))
    let rt=newRuntime(componentApplication(component(ReuseHosts,0),"reuse"))
    discard rt.dispatch("action",Event(kind:click))
    discard rt.dispatch("action",Event(kind:click))
    check rt.find("value").node.text=="2"
    check rt.find("static").node.text=="static"
    discard rt.dispatch("toggle",Event(kind:click))
    expect UiError: discard rt.dispatch("action",Event(kind:click))
    discard rt.dispatch("toggle",Event(kind:click))
    discard rt.dispatch("action",Event(kind:click))
    check rt.find("value").node.text=="3"
    check rt.find("static").node.text=="static"

suite "production application surface":
  test "raw render Application is rejected in a production build":
      let root = getTempDir() / ("leaf-raw-render-" & $getCurrentProcessId())
      createDir(root)
      defer: removeDir(root)
      let entry = root / "main.nim"
      writeFile(entry, """import leaf
let app = Application(title: "raw", width: 320, height: 200,
  render: proc(): Node = text("raw"))
discard app
""")
      let source = currentSourcePath().parentDir.parentDir.parentDir / "src"
      let nim = if getEnv("NIM").len > 0: getEnv("NIM") else: findExe("nim")
      check nim.len > 0
      let command = quoteShell(nim) & " c --skipParentCfg:on --skipUserCfg:on --hints:off --path:" &
        quoteShell(source) & " --out:" & quoteShell(root / "raw") & " " & quoteShell(entry)
      let result = execCmdEx(command, options = {poUsePath, poStdErrToStdOut})
      check result.exitCode != 0
      check ("render" in result.output) or ("componentApplication" in result.output)
