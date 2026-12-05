import std/[options, unittest]
import leaf/structured_input_protocol

suite "structured exact numbers":
  let r=DecimalRange(minimum: -20,maximum:100,step:1,digits:1)
  test "drafts distinguish empty, in-progress and valid values":
    check validRange(r)
    check parseNumberDraft(r,"").kind==NumberDraftKind.empty
    for draft in ["-","+.","3."]:
      check parseNumberDraft(r,draft).kind==NumberDraftKind.partial
    check parseNumberDraft(r,"-0.2")==NumberDraft(kind:NumberDraftKind.value,units: -2)
    check parseNumberDraft(r,".9").units==9
    for draft in ["NaN","Inf","1e0","0.23","1,2","10.1","-2.1"," 1 "]:
      check parseNumberDraft(r,draft).kind==NumberDraftKind.invalid
  test "invalid bounds and step are refused and lattice never drifts":
    check not validRange(DecimalRange(minimum:10,maximum:0,step:1))
    check not validRange(DecimalRange(minimum:0,maximum:8,step:3))
    check not validRange(DecimalRange(minimum:0,maximum:9,step:0))
    check not validRange(DecimalRange(minimum:0,maximum:9,step:1,digits:7))
    let eighth=DecimalRange(minimum:0,maximum:1000,step:125,digits:3)
    check parseNumberDraft(eighth,"0.2").kind==NumberDraftKind.invalid
    var current=0
    for i in 1..8:
      current=moveNumber(eighth,some(current),1)
      check current==i*125
    check moveNumber(eighth,some(current),1)==1000
    check moveNumber(eighth,none(int),1)==0
    check moveNumber(eighth,none(int),-1)==1000
    check formatNumber(eighth,125)=="0.125"
    check formatNumber(r,-2)=="-0.2"
