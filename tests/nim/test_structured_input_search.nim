import std/unittest
import leaf/select_protocol

suite "editable select filtering and request identity":
  let choices= @[SelectOption(key:"h",label:"杭州 Hangzhou"),SelectOption(key:"s",label:"上海"),
    SelectOption(key:"b",label:"北京 Beijing",disabled:true)]
  test "ordinary select still refuses an all-disabled list":
    let empty=SelectProps(options: @[choices[^1]],placeholder:"Select")
    check invalidSelectReason(empty).len>0
    check not openRequestAllowed(empty)

  test "editable empty result and disabled option can open but cannot commit":
    let filtered=editableOptions(choices,"北京")
    check filtered.len==1 and filtered[0].disabled
    let noMatch=editableOptions(choices,"zzz")
    check noMatch.len==1 and noMatch[0].disabled
    let empty=SelectProps(options:noMatch,placeholder:"Search",editable:true)
    check invalidSelectReason(empty)==""
    check openRequestAllowed(empty)
    check candidateValue(empty,0)==""

  test "filtering is Unicode-aware and stable across reorder":
    check editableOptions(choices,"  HANG  ")[0].key=="h"
    check editableOptions(choices,"州")[0].key=="h"
    check editableOptions(choices,"上海")[0].key=="s"
    check editableOptions(@[choices[1],choices[0]],"杭")[0].key=="h"

  test "long editable lists preserve stable keys and remain capped by the existing popup viewport":
    var many:seq[SelectOption]
    for i in 1..MaxSelectOptions:
      many.add(SelectOption(key: $i,label:"候选 " & $i,disabled:i==2))
    let filtered=editableOptions(many,"候选")
    let props=SelectProps(editable:true,options:filtered)
    check invalidSelectReason(props)==""
    check candidateValue(props,props.stepCandidate(0,1))=="3"
    let placement=planSelectPlacement(10,10,240,34,32,filtered.len,0,0,800,600)
    check placement.rows==8
    check placement.scrollRange==MaxSelectOptions-8
