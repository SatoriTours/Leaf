## A controlled native questionnaire. The caller owns every draft and decision.
import std/[sets]
import ../[core,styles,gallery_question_protocol,gallery_message_protocol]
import ../ui as standard
import ./structured_input
export gallery_question_protocol

type QuestionnaireRequest* = proc(request:QuestionChange) {.closure.}

proc replaceAnswer(state:QuestionnaireState,answer:QuestionAnswer):QuestionnaireState =
  result=state
  result.issue=QuestionIssue()
  result.answers= @[]
  var found=false
  for item in state.answers:
    if item.id==answer.id:
      result.answers.add(answer)
      found=true
    else:result.answers.add(item)
  if not found:result.answers.add(answer)

proc questionText(value,key:string,role:UiRole):Node =
  core.ui(NodeKind.text,key=key,text=value,styles=style({"width":"full"}),
    attributes=style({"reading_role":"paragraph","ui_role": $role}))

proc questionnaire*(label:string,questions:openArray[Question],accepted:QuestionnaireState,
    submitToken:uint64,gate:QuestionnaireGate,onRequest:QuestionnaireRequest,
    key="questionnaire",canCancel=false,canReset=false,disabled=false,readOnly=false):Node =
  ## Token is monotonic per mounted owner. A valid submission claims it once
  ## before invoking the callback. A caller can explicitly open a fresh token
  ## after a refusal without discarding any drafts. Token zero disables submit.
  ## Disabled blocks all actions; readOnly allows only explicit page browsing.
  ## No receiver means a read-only view of just the current page.
  validateQuestions(questions)
  validateState(questions,accepted)
  let viewing=readOnly or onRequest==nil
  let canNavigate=not disabled and onRequest!=nil
  let canWrite=canNavigate and not viewing
  if (canWrite and gate==nil) or key=="" or not readable(label,256):
    fail("a writable questionnaire needs an owner gate; all need a name and key")
  let schema= @questions
  let q=schema[accepted.page]
  let draft=answerFor(accepted.answers,q)
  let finalPage=accepted.page==schema.high
  proc emit(action:QuestionAction,state:QuestionnaireState,attempt=0'u64) =
    if (action==QuestionAction.navigate and canNavigate) or canWrite:
      onRequest(QuestionChange(action:action,state:state,attempt:attempt))
  proc advance(state:QuestionnaireState) =
    if not canNavigate:return
    if viewing:
      if not finalPage:
        var proposed=state
        inc proposed.page
        emit(QuestionAction.navigate,proposed)
      return
    let invalid=firstIssue(schema,state.answers,state.page)
    var proposed=state
    if invalid.page>=0:
      proposed.page=invalid.page
      proposed.issue=invalid.issue
      emit(QuestionAction.invalid,proposed)
    elif not finalPage:
      inc proposed.page
      proposed.issue=QuestionIssue()
      emit(QuestionAction.navigate,proposed)
    elif gate.claim(submitToken):
      proposed.issue=QuestionIssue()
      proposed.answers= @[]
      for question in schema:proposed.answers.add(answerFor(state.answers,question))
      emit(QuestionAction.submit,proposed,submitToken)
  proc textEvent(e:Event) =
    if not canWrite or e.kind notin {change,submit} or e.composition in {compositionStart,compositionUpdate,compositionResult}:return
    if not readable(e.value,MaxAnswerBytes,true) or '\n' in e.value or '\r' in e.value:
      var issue=accepted
      issue.issue=QuestionIssue(id:q.id,message:"单行答案超过输入预算或包含换行。")
      emit(QuestionAction.invalid,issue)
      return
    let next=replaceAnswer(accepted,QuestionAnswer(id:q.id,kind:QuestionKind.text,text:e.value))
    if e.kind==submit:advance(next)
    else:emit(QuestionAction.edit,next)
  let mode=if disabled:"（已禁用）" elif viewing:"（只读）" else:""
  let title=q.label & (if q.required:"（必填）" else:"") & mode
  let error=if accepted.issue.id==q.id:accepted.issue.message else:""
  var body:Node
  case q.kind
  of QuestionKind.text:
    body=standard.field(@[questionText(title,"prompt",UiRole.label),
      structuredEdit(draft.text,StructuredKeys.none,textEvent,textEvent,key="answer",
        invalid=error!="",disabled=disabled,readOnly=viewing or disabled),
      questionText(error,"error",UiRole.fieldError)],key="q-" & q.id)
  of QuestionKind.choice,QuestionKind.checks:
    var choices:seq[Node]
    proc checkOption(id:string):Callback =
      result=proc(e:Event) =
        if not canWrite or e.kind!=change or not q.enabledOption(id):return
        var set=toHashSet(draft.checks)
        if e.checked:set.incl(id)
        else:set.excl(id)
        var keys:seq[string]
        for o in q.options:
          if o.id in set:keys.add(o.id)
        emit(QuestionAction.edit,replaceAnswer(accepted,QuestionAnswer(id:q.id,
          kind:QuestionKind.checks,checks:keys)))
    for option in q.options:
      if q.kind==QuestionKind.choice:
        choices.add(standard.radioGroupItem(option.id,option.label,key="option-" & option.id,disabled=option.disabled))
      else:
        choices.add(standard.checkbox(option.label,option.id in draft.checks,checkOption(option.id),
          key="option-" & option.id,disabled=option.disabled or not canWrite))
    var content:Node
    if q.kind==QuestionKind.choice:
      proc choose(e:Event) =
        if canWrite and e.kind==change and q.enabledOption(e.value):
          emit(QuestionAction.edit,replaceAnswer(accepted,QuestionAnswer(id:q.id,
            kind:QuestionKind.choice,choice:e.value)))
      content=standard.radioGroup(choices,draft.choice,title,key="choices",disabled=not canWrite,onChange=choose)
    else:
      content=core.ui(NodeKind.column,key="choices",children=choices,styles=style({"gap":"12","width":"full"}))
    if choices.len>5:
      content=standard.scrollArea(standard.scrollAreaContent(@[content]),176,key="options-viewport")
    body=core.ui(NodeKind.column,key="q-" & q.id,
      children= @[questionText(title,"prompt",UiRole.fieldDescription),content,
        questionText(error,"error",UiRole.fieldError)],styles=style({"gap":"8","width":"full"}))
  proc prev(e:Event) =
    if not canNavigate or accepted.page<=0:return
    var next=accepted
    dec next.page
    if canWrite:next.issue=QuestionIssue()
    emit(QuestionAction.navigate,next)
  proc next(e:Event) = advance(accepted)
  var buttons= @[standard.button("上一步",prev,key="previous-question",disabled=not canNavigate or accepted.page==0),
    standard.button((if finalPage:"提交答案" else:"下一步"),next,key="advance-question",
      disabled=not canNavigate or (finalPage and (not canWrite or submitToken==0)))]
  if canCancel:
    buttons.add(standard.button("取消",proc(e:Event)=emit(QuestionAction.cancel,accepted),key="cancel-question",disabled=not canWrite))
  if canReset:
    buttons.add(standard.button("重置",proc(e:Event)=emit(QuestionAction.reset,accepted),key="reset-question",disabled=not canWrite))
  core.ui(NodeKind.column,key=key,children= @[
    questionText(label & " · 第 " & $(accepted.page+1) & " / " & $schema.len & " 题","question-title",UiRole.fieldDescription),
    body,core.ui(NodeKind.row,key="question-actions",children=buttons,styles=style({"gap":"12","width":"full"}))],
    styles=style({"gap":"12","width":"full"}),attributes=style({"ui_role":"galleryQuestionnaire"}))
