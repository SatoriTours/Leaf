import std/unittest
import leaf/[gallery_message_protocol,gallery_question_protocol]

suite "P7 measured chat and questionnaire contracts":
  test "append follows from the old tail; long history before a reader preserves the real offset":
    let old=[MessageBox(id:"a",y:0,height:42),MessageBox(id:"b",y:42,height:120),
      MessageBox(id:"c",y:162,height:50)]
    let rows=[MessageBox(id:"h",y:0,height:225),MessageBox(id:"a",y:225,height:42),
      MessageBox(id:"b",y:267,height:120),MessageBox(id:"c",y:387,height:50),
      MessageBox(id:"d",y:437,height:100)]
    let reading=placeMessages(old,rows,66,135,460,[],false,false)
    check reading.offset==291
    check reading.unread== @["d"]
    let tail=placeMessages(old,rows,134,135,460,[],false,false)
    check tail.offset==460 and tail.unread.len==0
    let protected=placeMessages(old,rows,134,135,460,[],true,false)
    check protected.offset==359 and protected.unread== @["d"]

  test "Unicode-only whitespace cannot satisfy a required answer":
    let q=Question(id:"name",label:"称呼",kind:QuestionKind.text,required:true)
    check answerError(q,QuestionAnswer(id:"name",kind:QuestionKind.text,text:"　\t")).len>0
    check answerError(q,QuestionAnswer(id:"name",kind:QuestionKind.text,text:"林知远"))==""

  test "resize and deletion preserve stable anchors; explicit tail and empty clear unread":
    let old=[MessageBox(id:"a",y:0,height:50),MessageBox(id:"b",y:58,height:90),
      MessageBox(id:"c",y:156,height:260),MessageBox(id:"d",y:424,height:70)]
    let narrower=[MessageBox(id:"a",y:0,height:100),MessageBox(id:"b",y:108,height:150),
      MessageBox(id:"c",y:266,height:300),MessageBox(id:"d",y:574,height:70)]
    check placeMessages(old,narrower,80,300,450,[],false,false).offset==130
    let deleted=[MessageBox(id:"a",y:0,height:100),MessageBox(id:"c",y:108,height:300),
      MessageBox(id:"d",y:416,height:70)]
    check placeMessages(old,deleted,80,300,300,[],false,false).offset==108
    let atGap=placeMessages(old,narrower,55,300,450,[],false,false)
    check atGap.offset==105
    let replacement=[MessageBox(id:"x",y:0,height:800)]
    let replace=placeMessages(old,replacement,80,300,600,[],false,false)
    check replace.offset==0 and replace.unread.len==0
    check placeMessages([],replacement,0,0,600,[],false,false).offset==600
    check placeMessages([],replacement,0,0,600,[],true,false).offset==0
    check placeMessages(narrower,deleted,130,450,300,["b","d"],true,true).offset==300
    check placeMessages(old,[],80,300,0,["d"],false,false)==MessagePosition()

  test "failed history can rearm with a new generation and old results cannot match":
    let gate=newMessageHistoryGate()
    var current=MessageHistory()
    let refused=gate.beginHistory(current,"old")
    check refused.generation==1 and gate.awaitingHistoryDecision(current)
    check gate.beginHistory(current,"old").generation==0
    check gate.settleHistory(current,refused,false)
    check current.state==MessageHistoryState.ready and gate.canRequestHistory(current)
    let accepted=gate.beginHistory(current,"old")
    check accepted.generation==2 and not gate.settleHistory(current,refused,true)
    check gate.settleHistory(current,accepted,true)
    check gate.acceptsHistory(current,2) and not gate.acceptsHistory(current,1)
    check not gate.canRequestHistory(current)
    current.state=MessageHistoryState.failed
    let retry=gate.beginHistory(current,"old")
    check retry.generation==3 and gate.settleHistory(current,retry,true)
    check not gate.acceptsHistory(current,2)
    gate.closeHistoryGate()
    check not gate.acceptsHistory(current,3)

  test "schema and typed answers reject duplicate, disabled, malformed and overlarge inputs":
    let nonnegative=Question(id:"n",label:"时长",kind:QuestionKind.text,format:QuestionFormat.unsignedInteger,maxChars:19)
    check nonnegative.answerError(QuestionAnswer(id:"n",kind:QuestionKind.text,text:"12"))==""
    for raw in ["１２","-1","1 2","9223372036854775808"]:
      check nonnegative.answerError(QuestionAnswer(id:"n",kind:QuestionKind.text,text:raw))!=""
    let q=Question(id:"choice",label:"紧凑",kind:QuestionKind.choice,required:true,options: @[
      QuestionOption(id:"ok",label:"是"),QuestionOption(id:"off",label:"不可用",disabled:true)])
    validateQuestions([nonnegative,q])
    expect ValueError:validateQuestions([q,q])
    var malformed=q
    malformed.options.add(q.options[0])
    expect ValueError:validateQuestions([malformed])
    for choice in ["","off","unknown"]:
      check q.answerError(QuestionAnswer(id:"choice",kind:QuestionKind.choice,choice:choice))!=""
    var tooMany:seq[Question]
    for i in 0..MaxQuestions:tooMany.add(Question(id: $i,label:"问题"))
    expect ValueError:validateQuestions(tooMany)
    expect ValueError:validateState([q],QuestionnaireState(answers: @[q.emptyAnswer,q.emptyAnswer]))
