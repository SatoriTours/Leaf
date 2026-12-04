## The existing view property/control-flow syntax with explicit component children.
import std/macros
import ./[core, view_ast, component_description]
template appendDescription(children:var seq[UiDescription],content:untyped)=
  when typeof(content) is void:content
  else:children.add(toDescription(content))
template appendNodeChild(children:var seq[Node],content:untyped)=
  when typeof(content) is void:content
  else:children.add(content)
proc isComponentBlock(node: NimNode): bool =
  node.kind in {nnkCall, nnkCommand} and node.len >= 2 and
    node[^1].kind == nnkStmtList and not node[0].eqIdent("canvas")

proc expandNodeChild(node:NimNode):NimNode=
  if node.kind notin {nnkCall,nnkCommand} or node.len<2 or node[^1].kind!=nnkStmtList:
    return node
  if node[0].eqIdent("canvas"): return node
  let call=newCall(node[0])
  call.copyLineInfo(node)
  for i in 1..<node.len-1:call.add(node[i])
  let container=node[0].kind==nnkIdent and (node[0].eqIdent("column") or node[0].eqIdent("row"))
  var content=newStmtList()
  var explicitChildren=false
  var explicitStyles=hasStylesArg(call)
  var layoutStyles=newTree(nnkTableConstr)
  var seenLayout:seq[string]
  for statement in node[^1]:
    if statement.kind==nnkCommentStmt:continue
    if property(statement):
      if statement[0].eqIdent("styles"):explicitStyles=true
      if container and statement.len==2 and isContainerLayoutProperty(statement[0]):
        let propName=canonicalLayoutPropName(statement[0])
        if propName in seenLayout:error("duplicate property: " & propName,statement)
        seenLayout.add(propName)
        layoutStyles.add(layoutStyleEntry(statement))
        continue
      var arg=argument(statement)
      if statement.len==2 and isSlotProperty(statement[0]) and isComponentBlock(arg[1]):
        arg[1]=expandNodeChild(arg[1])
      for existing in call:
        if existing.kind==nnkExprEqExpr and existing[0].eqIdent(arg[0]):
          error("duplicate property: " & arg[0].strVal,statement)
      call.add(arg)
      if statement[0].eqIdent("children"):explicitChildren=true
    else:content.add(statement)
  if layoutStyles.len>0:
    if explicitStyles:
      error("use layout properties or styles, not both on the same node",node)
    call.add(newTree(nnkExprEqExpr,ident"styles",newCall(bindSym"style",layoutStyles)))
  if explicitChildren and content.len>0:error("use either children: or nested components",node)
  if content.len==0 and (not container or explicitChildren): return call
  let children=genSym(nskVar,"nodes")
  let body=newStmtList()
  body.add quote do:
    var `children`:seq[Node]= @[]
  body.add(collectChildren(content,children,bindSym"appendNodeChild",expandNodeChild))
  call.add(newTree(nnkExprEqExpr,ident"children",children))
  body.add(call)
  newBlockStmt(body)
proc expandDescription(node:NimNode):NimNode=
  if node.kind notin {nnkCall,nnkCommand} or node.len<2 or node[^1].kind!=nnkStmtList:
    return newCall(bindSym"toDescription",node)
  if node[0].eqIdent("canvas"):
    return newCall(bindSym"toDescription",node)
  let descBase=newCall(node[0])
  descBase.copyLineInfo(node)
  let nodeBase=newCall(node[0])
  nodeBase.copyLineInfo(node)
  for i in 1..<node.len-1:
    descBase.add(node[i])
    nodeBase.add(node[i])
  let container=node[0].kind==nnkIdent and (node[0].eqIdent("column") or node[0].eqIdent("row"))
  var content=newStmtList()
  var explicitChildren=false
  var hasBlockProp=false
  var explicitStyles=hasStylesArg(descBase)
  var layoutStyles=newTree(nnkTableConstr)
  var seenLayout:seq[string]
  for statement in node[^1]:
    if statement.kind==nnkCommentStmt:continue
    if property(statement):
      if statement[0].eqIdent("styles"):explicitStyles=true
      if container and statement.len==2 and isContainerLayoutProperty(statement[0]):
        let propName=canonicalLayoutPropName(statement[0])
        if propName in seenLayout:error("duplicate property: " & propName,statement)
        seenLayout.add(propName)
        layoutStyles.add(layoutStyleEntry(statement))
        continue
      let rawArg=argument(statement)
      var descArg=rawArg.copyNimTree()
      var nodeArg=rawArg.copyNimTree()
      if statement.len==2 and isSlotProperty(statement[0]) and isComponentBlock(rawArg[1]):
        hasBlockProp=true
        descArg[1]=expandDescription(rawArg[1])
        nodeArg[1]=expandNodeChild(rawArg[1])
      for existing in descBase:
        if existing.kind==nnkExprEqExpr and existing[0].eqIdent(descArg[0]):
          error("duplicate property: " & descArg[0].strVal,statement)
      descBase.add(descArg)
      nodeBase.add(nodeArg)
      if statement[0].eqIdent("children"):explicitChildren=true
    else:content.add(statement)
  if layoutStyles.len>0:
    if explicitStyles:
      error("use layout properties or styles, not both on the same node",node)
    let stylesArg=newTree(nnkExprEqExpr,ident"styles",newCall(bindSym"style",layoutStyles))
    descBase.add(stylesArg)
    nodeBase.add(stylesArg.copyNimTree())
  if explicitChildren and content.len>0:error("use either children: or nested components",node)
  if content.len==0 and (not container or explicitChildren):
    if not hasBlockProp:
      return newCall(bindSym"toDescription",descBase)
    let descExpr = newCall(bindSym"toDescription", descBase)
    let nodeExpr = newCall(bindSym"toDescription", nodeBase)
    return quote do:
      when compiles(`descExpr`):
        `descExpr`
      else:
        `nodeExpr`
  if container:
    let children=genSym(nskVar,"descriptions")
    let body=newStmtList()
    body.add quote do:
      var `children`:seq[UiDescription]= @[]
    body.add(collectChildren(content,children,bindSym"appendDescription",expandDescription))
    descBase.add(newTree(nnkExprEqExpr,ident"children",newTree(nnkPrefix,ident"@",newTree(nnkBracket))))
    body.add(newCall(bindSym"hostShell",descBase,children))
    return newBlockStmt(body)
  let probeCall = descBase.copyNimTree()
  let probeArg = genSym(nskVar, "probeDescs")
  probeCall.add(newTree(nnkExprEqExpr, ident"children", probeArg))
  let descCall = descBase.copyNimTree()
  let descChildren = genSym(nskVar, "descriptions")
  let descBody = newStmtList()
  descBody.add quote do:
    var `descChildren`: seq[UiDescription] = @[]
  descBody.add(collectChildren(content, descChildren, bindSym"appendDescription", expandDescription))
  descCall.add(newTree(nnkExprEqExpr, ident"children", descChildren))
  descBody.add(newCall(bindSym"toDescription", descCall))
  let descBlock = newBlockStmt(descBody)
  let nodeCall = nodeBase.copyNimTree()
  let nodeChildren = genSym(nskVar, "nodes")
  let nodeBody = newStmtList()
  nodeBody.add quote do:
    var `nodeChildren`: seq[Node] = @[]
  nodeBody.add(collectChildren(content, nodeChildren, bindSym"appendNodeChild", expandNodeChild))
  nodeCall.add(newTree(nnkExprEqExpr, ident"children", nodeChildren))
  nodeBody.add(newCall(bindSym"toDescription", nodeCall))
  let nodeBlock = newBlockStmt(nodeBody)
  result = quote do:
    when compiles((block:
      var `probeArg`: seq[UiDescription] = @[]
      discard toDescription(`probeCall`))):
      `descBlock`
    else:
      `nodeBlock`
macro componentView*(body:untyped):untyped=
  body.expectKind(nnkStmtList)
  var roots:seq[NimNode]
  for node in body:
    if node.kind!=nnkCommentStmt:roots.add(node)
  if roots.len!=1:error("componentView needs exactly one root component",body)
  if property(roots[0]):error("componentView needs a component, not a property",roots[0])
  expandDescription(roots[0])
