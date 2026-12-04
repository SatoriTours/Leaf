import std/[unittest, options, strutils]
import leaf/[core, native_layout, native_measure_cache]
proc key(i: int, label="x", placeholder=""): MeasureKey =
  (NodeKind.input, label & $i, placeholder, 0'u8, float64(i), 100.0, 0'u8, 0'i32, 0'i32, false)
suite "bounded native measurement cache":
  test "stable thousand-control working set survives a second sequential pass":
    var cache: MeasureCache
    for i in 0..<1000:
      cache.put(key(i), DipSize(width: float64(i), height: 20))
    for i in 0..<1000:
      check cache.get(key(i)).isSome

  test "old entries are evicted at the bound while the newest entry stays available":
    var cache: MeasureCache
    for i in 0..<MaxMeasureEntries + 1:
      cache.put(key(i), DipSize(width: float64(i), height: 20))
      check cache.len <= MaxMeasureEntries
    check cache.get(key(0)).isNone
    check cache.get(key(MaxMeasureEntries)).get.width == float64(MaxMeasureEntries)
    cache.clear()
    check cache.len == 0
    check cache.keyBytes == 0
  test "long distinct model texts and placeholders stay within the tree byte budget":
    var cache: MeasureCache
    let large = repeat('x', MaxStringBytes - 8)
    for i in 0..<20:
      cache.put(key(i, large, large), DipSize(width: float64(i), height: 20))
      check cache.keyBytes <= MaxTreeBytes
      check cache.len <= MaxMeasureEntries
    check cache.get(key(0, large, large)).isNone
    check cache.get(key(19, large, large)).get.width == 19
  test "placeholder is part of the effective measurement identity":
    var cache: MeasureCache
    cache.put(key(1, "", "short"), DipSize(width: 100, height: 20))
    cache.put(key(1, "", "long"), DipSize(width: 200, height: 20))
    check cache.get(key(1, "", "short")).get.width == 100
    check cache.get(key(1, "", "long")).get.width == 200
  test "effective role, pixel height and weight do not alias":
    var cache: MeasureCache
    let plain = key(42)
    cache.put(plain,DipSize(width:1,height:2))
    for part in 0..2:
      var styled = plain
      case part
      of 0: styled.fontHeight = -32
      of 1: styled.fontWeight = 600
      else: styled.role = 1
      check cache.get(styled).isNone
      cache.put(styled,DipSize(height:float64(part+3)))
    check cache.get(plain).get.height == 2

  test "equal text, font and constraints do not share single and multiline EDIT metrics":
    var cache: MeasureCache
    let single = key(1)
    var multi = single
    multi.multiline = true
    cache.put(single,DipSize(height:20))
    check cache.get(multi).isNone
    cache.put(multi,DipSize(height:22))
    check cache.get(single).get.height == 20 and cache.get(multi).get.height == 22
