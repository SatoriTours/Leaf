import std/unittest
{.compile: "canvas_bridge_algorithms.c".}
proc wrapperBytes(): uint64 {.importc: "leaf_test_rounded_wrapper_bytes", cdecl.}
proc mixItem(index: uint32, hash: uint64): uint64 {.importc: "leaf_test_mix_item", cdecl.}
proc fullHash(hashes: ptr uint64, count: int32): uint64 {.importc: "leaf_test_full_hash", cdecl.}
proc replaceAt(full: uint64, hashes: ptr uint64, count, index: int32,
    newHash: uint64): uint64 {.importc: "leaf_test_replace_at", cdecl.}
proc ownedSum(header, storage, wrappers: uint64): uint64 {.importc: "leaf_test_owned_sum", cdecl.}
proc derivedExtra(shell, changes, overrides, items, wrapper: uint64): uint64 {.importc: "leaf_test_derived_extra", cdecl.}
proc fullPreflight(frameBytes, sceneBytes, pathSegmentCount, nativeSegmentBytes,
    cacheBytes: uint64, cacheEnabled: int32): uint64 {.importc: "leaf_test_full_preflight_bytes", cdecl.}
proc preflightFits(required, remaining: uint64): int32 {.importc: "leaf_test_preflight_fits", cdecl.}
proc derivedFits(frameBytes, derivedBytes, remaining: uint64): int32 {.importc: "leaf_test_derived_preflight_fits", cdecl.}

suite "Win32 Canvas bridge portable accounting and hashing":
  test "ordered full hash replacement matches a fresh full frame":
    var hashes = [11'u64, 22'u64, 33'u64, 44'u64]
    let original = fullHash(addr hashes[0], int32(hashes.len))
    check original == mixItem(0, 11) + mixItem(1, 22) + mixItem(2, 33) + mixItem(3, 44)
    check mixItem(0, 22) != mixItem(1, 22)
    check replaceAt(original, addr hashes[0], int32(hashes.len), 1, 22) == original
    let changed = replaceAt(original, addr hashes[0], int32(hashes.len), 1, 99)
    var next = [11'u64, 99'u64, 33'u64, 44'u64]
    check changed == fullHash(addr next[0], int32(next.len))
    var swapped = [11'u64, 33'u64, 22'u64, 44'u64]
    check fullHash(addr swapped[0], int32(swapped.len)) != original
    check fullHash(addr swapped[0], int32(swapped.len)) !=
      fullHash(addr hashes[0], int32(hashes.len))

  test "rounded wrapper bytes and budget sums are included exactly once":
    let wrapper = wrapperBytes()
    check wrapper > 0
    check ownedSum(100, 200, wrapper) == 300 + wrapper
    check ownedSum(100, 200, 0) == 300
    check derivedExtra(40, 3, 10, 12, wrapper) == 40 + 3 * (22 + wrapper)

  test "full preflight matches baseline boundary including cache flag":
    let frame = 1_000'u64
    let scene = 2_000'u64
    let segments = 3'u64
    let segmentBytes = 28'u64
    let cache = 4_000'u64
    let withoutCache = fullPreflight(frame, scene, segments, segmentBytes, cache, 0)
    check withoutCache == frame + scene + segments * segmentBytes
    let withCache = fullPreflight(frame, scene, segments, segmentBytes, cache, 1)
    check withCache == withoutCache + cache
    check preflightFits(withCache, withCache) == 1
    check preflightFits(withCache + 1, withCache) == 0
    check preflightFits(withoutCache, withCache) == 1
    let overflow = fullPreflight(high(uint64), 1, 0, 0, 0, 0)
    check overflow == high(uint64)
    check preflightFits(overflow, high(uint64) - 1) == 0

  test "derived fit falls back to full preflight at exact byte boundary":
    let frame = 1_000'u64
    let derived = 5_000'u64
    check derivedFits(frame, derived, 6_000) == 1
    check derivedFits(frame, derived, 5_999) == 0
    check derivedFits(frame, high(uint64), 6_000) == 0
    let full = fullPreflight(frame, 2_000, 3, 28, 4_000, 1)
    check derivedFits(frame, 7_000, full) == 0
    check preflightFits(full, full) == 1
    check preflightFits(full + 1, full) == 0
    check preflightFits(full, full - 1) == 0
