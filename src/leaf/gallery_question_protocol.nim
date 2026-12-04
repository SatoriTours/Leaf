## Pure questionnaire schema, accepted model and request contracts.
import std/[sets,strutils,unicode]
import ./gallery_message_protocol

const
  MaxQuestions* = 32
  MaxQuestionOptions* = 16
  MaxAnswerBytes* = 8192
  MaxQuestionBytes* = 64*1024

type
  QuestionKind* {.pure.} = enum text, choice, checks
  QuestionFormat* {.pure.} = enum plain, unsignedInteger
  QuestionOption* = object
    id*,label*:string
    disabled*:bool
  Question* = object
    id*,label*:string
    required*:bool
    kind*:QuestionKind
    format*:QuestionFormat
    maxChars*:int ## Zero = 256 Unicode scalar values (text only).
    options*:seq[QuestionOption]
  QuestionAnswer* = object
    id*:string
    case kind*:QuestionKind
    of QuestionKind.text: text*:string
    of QuestionKind.choice: choice*:string
    of QuestionKind.checks: checks*:seq[string]
  QuestionIssue* = object
    id*, message*:string
  QuestionnaireState* = object
    page*:int
    answers*:seq[QuestionAnswer]
    issue*:QuestionIssue
  QuestionAction* {.pure.} = enum edit, navigate, invalid, submit, cancel, reset
  QuestionChange* = object
    action*:QuestionAction
    state*:QuestionnaireState
    attempt*:uint64
  QuestionnaireGate* = ref object
    claimed:uint64

func limit*(q:Question):int =
  if q.maxChars==0:256 else:q.maxChars

func enabledOption*(q:Question,id:string):bool =
  for o in q.options:
    if o.id==id:return not o.disabled

func validateQuestions*(questions:openArray[Question]) =
  if questions.len notin 1..MaxQuestions:raise newException(ValueError,"invalid question count")
  var ids:HashSet[string]
  var bytes=0
  for q in questions:
    if not readable(q.id,128) or not readable(q.label,1024) or q.id in ids:
      raise newException(ValueError,"invalid or repeated question id or label")
    ids.incl(q.id)
    bytes+=q.id.len+q.label.len
    if q.kind==QuestionKind.text:
      if q.options.len!=0 or q.limit notin 1..2048:
        raise newException(ValueError,"invalid text question")
    else:
      if q.maxChars!=0 or q.format!=QuestionFormat.plain or q.options.len notin 1..MaxQuestionOptions:
        raise newException(ValueError,"invalid choice schema")
      var options:HashSet[string]
      var usable=false
      for o in q.options:
        if not readable(o.id,128) or not readable(o.label,512) or o.id in options:
          raise newException(ValueError,"invalid or repeated option")
        options.incl(o.id)
        bytes+=o.id.len+o.label.len
        if not o.disabled:usable=true
      if q.required and not usable:raise newException(ValueError,"required question has no enabled option")
  if bytes>MaxQuestionBytes:raise newException(ValueError,"question schema exceeds 64 KiB")

func emptyAnswer*(q:Question):QuestionAnswer =
  case q.kind
  of QuestionKind.text:QuestionAnswer(id:q.id,kind:QuestionKind.text)
  of QuestionKind.choice:QuestionAnswer(id:q.id,kind:QuestionKind.choice)
  of QuestionKind.checks:QuestionAnswer(id:q.id,kind:QuestionKind.checks)

func answerFor*(answers:openArray[QuestionAnswer],q:Question):QuestionAnswer =
  for a in answers:
    if a.id==q.id:return a
  emptyAnswer(q)

func answerShape(q:Question,a:QuestionAnswer):bool =
  if a.id!=q.id or a.kind!=q.kind:return false
  case q.kind
  of QuestionKind.text:
    readable(a.text,MaxAnswerBytes,true) and not a.text.contains({'\n','\r'})
  of QuestionKind.choice:
    a.choice=="" or q.enabledOption(a.choice)
  of QuestionKind.checks:
    if a.checks.len>q.options.len:return false
    var seen:HashSet[string]
    for id in a.checks:
      if id in seen or not q.enabledOption(id):return false
      seen.incl(id)
    true

func answerError*(q:Question,a:QuestionAnswer):string =
  if not answerShape(q,a):return "答案类型、选项或长度无效。"
  case q.kind
  of QuestionKind.text:
    if a.text.len==0 or unicode.isSpace(a.text):
      if q.required:return "请填写此必填问题。"
    else:
      if runeLen(a.text)>q.limit:return "答案超出字数上限。"
      if q.format==QuestionFormat.unsignedInteger:
        if a.text.len>19:return "请输入不超出 64 位范围的非负整数。"
        for c in a.text:
          if c notin {'0'..'9'}:return "请输入十进制非负整数。"
        try:discard parseBiggestInt(a.text)
        except ValueError:return "请输入不超出 64 位范围的非负整数。"
  of QuestionKind.choice:
    if q.required and a.choice=="":return "请选择一项。"
  of QuestionKind.checks:
    if q.required and a.checks.len==0:return "请至少选择一项。"

func validateState*(questions:openArray[Question],state:QuestionnaireState) =
  if state.page notin 0..<questions.len or state.answers.len>questions.len:
    raise newException(ValueError,"invalid questionnaire page or answers")
  var ids:HashSet[string]
  for a in state.answers:
    var found=false
    for q in questions:
      if q.id==a.id:
        found=q.answerShape(a)
        break
    if not found or a.id in ids:raise newException(ValueError,"invalid or repeated answer")
    ids.incl(a.id)
  if state.issue.id!="":
    var found=false
    for q in questions:
      if q.id==state.issue.id:found=true;break
    if not found or not readable(state.issue.message,1024):
      raise newException(ValueError,"question issue must name a known question")

func firstIssue*(questions:openArray[Question],answers:openArray[QuestionAnswer],through:int):
    tuple[page:int,issue:QuestionIssue] =
  for i in 0..min(through,questions.high):
    let q=questions[i]
    let error=answerError(q,answerFor(answers,q))
    if error!="":return (i,QuestionIssue(id:q.id,message:error))
  (-1,QuestionIssue())

proc newQuestionnaireGate*():QuestionnaireGate = QuestionnaireGate()

proc claim*(gate:QuestionnaireGate, token:uint64):bool =
  if gate==nil or token==0 or token<=gate.claimed:return false
  gate.claimed=token
  true
