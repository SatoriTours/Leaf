## This consumer deliberately uses only signatures and fields available in LAV7.
import std/[unittest, options]
import leaf/[backend, core, styles]
import leaf/backends/android/backend as android
import leaf/backends/android/wire

suite "Android V7 source compatibility":
  test "size validator only inspects size, including with named arguments":
    let validate = android.checkAndroidFontSize
    var op = UpdateOp(kind: opCreate, nodeKind: NodeKind.text)
    op.props.decoration.weight = some(weightBold)
    validate(op, false) # weight alone is outside the old validator's remit
    op.props.decoration.fontSize = some(23.5)
    android.checkAndroidFontSize(op=op, negotiated=true)
    expect UiError: validate(op, false)
    op.nodeKind = NodeKind.checkbox
    expect UiError: validate(op, true)
    op.nodeKind = NodeKind.text
    op.props.decoration.fontSize = some(257.0)
    expect UiError: validate(op, true)

  test "capability factory is still a six-argument routine value":
    type CapFactory = proc(a,b,c,d,e,f:bool): BackendCapabilities
    let inferred = android.androidCapabilities
    let factory: CapFactory = inferred
    check not android.androidCapabilities().plainNativeFontSize
    let caps = factory(true,true,true,true,true,true)
    check caps.plainNativeFontSize and cfInputMultiline in caps.controls
    var props: NormalizedProps
    props.decoration.fontSize = some(23.5)
    props.decoration.weight = some(weightBold)
    let effective = effectiveProps(android.androidCapabilities(withFontSize=true),
      props, some(NodeKind.text))
    check effective.decoration.fontSize == some(23.5) and effective.decoration.weight.isNone

  test "named and first-class measurement emit the same old carrier bytes":
    type MeasureEncoder = proc(e:MountedEntity; a,b,c,d,f:bool): string
    let inferred = encodeAndroidMeasure
    let encode: MeasureEncoder = inferred
    var e = MountedEntity(handle: NodeHandle(2), kind: NodeKind.text)
    check encodeAndroidMeasure(entity=e)[0..3] == "LAV1"
    e.props.decoration.fontSize = some(23.5)
    let sample = encode(e,true,true,true,true,true)
    check encodeAndroidMeasure(entity=e,withFontSize=true) == sample
    check sample[0..3] == "LAV7"
    check sample[^16..^1] == "\0\0\0\0\0\x80\x37\x40" & "\0\0\0\0\0\0\0\0"
