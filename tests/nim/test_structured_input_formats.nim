import std/[options, unittest]
import leaf/format_input_protocol

suite "structured code and color":
  test "OTP accepts complete paste with leading zeros but no truncation or non-ASCII digit":
    for valid in ["","00","001234"]:check validOtp(valid,6)
    for invalid in ["0012345","０１２３４５"," 001234","123-45","1\n23"]:check not validOtp(invalid,6)
    for size in [0,13]:check not validOtp("",size)
    check completedOtp("0","001234",6)
    check not completedOtp("001234","001234",6)
    check not completedOtp("001234","00123",6)
  test "transparent preview keeps the checker and opaque preview keeps the channel":
    check overChecker(64,0,232)==232
    check overChecker(64,255,232)==64
    check overChecker(0,128,200)==100

  test "sRGB HEX keeps all channels; invalid length/hex/locale cannot coerce":
    check parseRgba("#2480c880")==some(Rgba8(r:0x24,g:0x80,b:0xc8,a:0x80))
    check parseRgba("#245DE7").get.a==255
    check formatRgba(Rgba8(r:60,g:3,b:190,a:0))=="#3C03BE00"
    for value in ["#123","121212","#12X345"," #0e5599","#123456780","#-1f4ac"]:
      check parseRgba(value).isNone
