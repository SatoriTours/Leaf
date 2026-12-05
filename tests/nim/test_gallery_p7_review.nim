import std/[options,strutils,unittest]
import leaf/[core,styles]
import leaf/ui/[gallery_messages,gallery_questionnaire]

proc find(n:Node,key:string):Node =
  if n.key==key:return n
  for kid in n.children:
    let result=kid.find(key)
    if result!=nil:return result

proc fire(n:Node,key:string,event=Event(kind:click)) =
  let button=n.find(key)
  require button!=nil
  if button.handler(event.kind)!=nil:button.handler(event.kind)(event)

suite "P7 public review regressions":
  test "refused history request can be retried on the same ready content, not duplicated per view":
    let gate=newMessageHistoryGate()
    let content=[MessageEntry(id:"m",author:"我",timestamp:"10:24",body:"正文")]
    var fired:seq[MessageHistoryRequest]
    var state=MessageHistory()
    let ask:HistoryRequest=proc(r:MessageHistoryRequest)=fired.add(r)
    proc view():Node =
      messageScroller("历史",content,0,0,nil,nil,state,gate,ask)
    let first=view()
    first.fire("history")
    first.fire("history")
    check fired.len==1
    let waiting=view()
    check waiting.find("history").disabled
    waiting.fire("history")
    check fired.len==1
    check gate.settleHistory(state,fired[0],false)
    check state.state==MessageHistoryState.ready and state.generation==1
    let later=view()
    check not later.find("history").disabled
    first.fire("history") # A retained old handler cannot be rearmed.
    later.fire("history",Event(kind:click,historyGeneration:some(0'u64))) # queued old Win32 click
    check fired.len==1
    later.fire("history",Event(kind:click,historyGeneration:some(1'u64)))
    require fired.len==2
    check fired[0].generation<fired[1].generation
    check gate.settleHistory(state,fired[1],true)
    let loading=view()
    check loading.find("history").disabled
    loading.fire("history")
    check fired.len==2
    check not gate.acceptsHistory(state,fired[0].generation)
    check gate.acceptsHistory(state,fired[1].generation)
    state.state=MessageHistoryState.failed
    let failed=view()
    failed.fire("history");failed.fire("history")
    require fired.len==3
    check gate.settleHistory(state,fired[2],true)
    check not gate.acceptsHistory(state,fired[1].generation)
    gate.closeHistoryGate()
    check not gate.acceptsHistory(state,fired[2].generation)
    failed.fire("history")
    check fired.len==3 and view().find("history").disabled

  test "history uses the final uint64 receipt without overflow, then really disables":
    let content=[MessageEntry(id:"m",author:"我",timestamp:"10:24",body:"正文")]
    let gate=newMessageHistoryGate()
    var accepted=MessageHistory(generation:high(uint64)-1)
    var receipt:MessageHistoryRequest
    proc view():Node =
      messageScroller("历史",content,0,0,nil,nil,accepted,gate,
        proc(request:MessageHistoryRequest)=receipt=request)
    view().fire("history")
    check receipt.generation==high(uint64) and gate.settleHistory(accepted,receipt,false)
    let exhausted=view()
    check exhausted.find("history").disabled
    exhausted.fire("history")
    check receipt.generation==high(uint64)

  test "questionnaire without a receiver exposes real read-only EDIT, not a fake editable field":
    let q=Question(id:"text",label:"文本")
    let node=questionnaire("查看",[q],QuestionnaireState(answers: @[
      QuestionAnswer(id:"text",kind:QuestionKind.text,text:"草稿")]),1,newQuestionnaireGate(),nil,
      canCancel=true,canReset=true)
    check normalizeProps(node.find("answer")).standardUi.get.readOnly
    check not node.find("answer").disabled
    for key in ["advance-question","cancel-question","reset-question"]:
      check node.find(key).disabled

  test "read-only browse skips validation, preserves draft and issue, and cannot spend the submit token":
    let qs=[
      Question(id:"first",label:"问题一",required:true),
      Question(id:"single",label:"单选",kind:QuestionKind.choice,options: @[
        QuestionOption(id:"a",label:"甲"),QuestionOption(id:"b",label:"乙")]),
      Question(id:"multi",label:"多选",kind:QuestionKind.checks,options: @[
        QuestionOption(id:"x",label:"甲"),QuestionOption(id:"y",label:"乙")]),
      Question(id:"last",label:"最后一个问题")]
    let gate=newQuestionnaireGate()
    let issue=QuestionIssue(id:"first",message:"仍未填写")
    var state=QuestionnaireState(issue:issue,answers: @[
      QuestionAnswer(id:"single",kind:QuestionKind.choice,choice:"a"),
      QuestionAnswer(id:"multi",kind:QuestionKind.checks,checks: @["x"]),
      QuestionAnswer(id:"last",kind:QuestionKind.text,text:"末页中文草稿")])
    var calls:seq[QuestionAction]
    let onRequest:QuestionnaireRequest=proc(req:QuestionChange)=
      calls.add(req.action)
      state=req.state
    proc view(disabled=false,readOnly=false):Node =
      questionnaire("只读回归",qs,state,1,gate,onRequest,canCancel=true,canReset=true,
        disabled=disabled,readOnly=readOnly)
    let readonlyFirst=view(readOnly=true)
    check normalizeProps(readonlyFirst.find("answer")).standardUi.get.readOnly
    check not readonlyFirst.find("answer").disabled
    check readonlyFirst.find("prompt").text.endsWith("（只读）")
    readonlyFirst.fire("answer",Event(kind:submit,value:"不能覆盖"))
    readonlyFirst.fire("reset-question");readonlyFirst.fire("cancel-question")
    check calls.len==0
    readonlyFirst.fire("advance-question")
    check state.page==1 and state.issue==issue and calls== @[QuestionAction.navigate]
    let readonlyRadio=view(readOnly=true)
    check readonlyRadio.find("option-a").disabled and readonlyRadio.find("option-b").disabled
    check normalizeProps(readonlyRadio.find("option-a")).control.checked.get
    readonlyRadio.fire("option-b",Event(kind:change,checked:true))
    check calls.len==1
    readonlyRadio.fire("advance-question")
    let readonlyChecks=view(readOnly=true)
    check readonlyChecks.find("option-x").disabled
    check normalizeProps(readonlyChecks.find("option-x")).control.checked.get
    readonlyChecks.fire("option-y",Event(kind:change,checked:true))
    check calls.len==2
    readonlyChecks.fire("advance-question")
    let readonlyLast=view(readOnly=true)
    check readonlyLast.find("answer").text=="末页中文草稿" and readonlyLast.find("advance-question").disabled
    readonlyLast.fire("answer",Event(kind:change,composition:compositionEnd,value:"不可提交"))
    readonlyLast.fire("answer",Event(kind:submit,value:"不可提交"))
    readonlyLast.fire("advance-question")
    check calls.len==3 and state.issue==issue
    let locked=view(disabled=true,readOnly=true)
    for key in ["answer","previous-question","advance-question","cancel-question","reset-question"]:
      check locked.find(key).disabled
    for key in ["previous-question","advance-question","cancel-question","reset-question"]:locked.fire(key)
    locked.fire("answer",Event(kind:submit,value:"不可提交"))
    check calls.len==3 and state.page==3
    state.answers.add(QuestionAnswer(id:"first",kind:QuestionKind.text,text:"已经填写"))
    let writable=view()
    check not normalizeProps(writable.find("answer")).standardUi.get.readOnly
    writable.fire("advance-question")
    require calls.len==4 and calls[^1]==QuestionAction.submit
    check state.answers[^1].text=="末页中文草稿"

  test "near-tail decision depends on focus inside the viewport, not elsewhere":
    let before=[MessageBox(id:"a",y:0,height:100),MessageBox(id:"b",y:100,height:180)]
    let append=[MessageBox(id:"prefix",y:0,height:30),MessageBox(id:"a",y:30,height:120),
      MessageBox(id:"b",y:150,height:180),MessageBox(id:"c",y:330,height:80)]
    # False covers no focus or external EDIT; the Win32 source tests actual HWNDs.
    check placeMessages(before,append,190,190,320,[],false,false).offset==320
    check placeMessages(before,append,190,190,320,[],true,false).offset==240
    let reading=placeMessages(before,append,44,190,320,[],false,false)
    check reading.offset==74 and reading.unread== @["c"]
    check placeMessages(before,append,44,190,320,[],true,true).offset==320
