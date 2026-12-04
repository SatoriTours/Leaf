## Portable relative names, validated identically at build and read time.
import std/[strutils, unicode]
import ./core

proc portableRelative*(path: string): string =
  if path.len == 0 or validateUtf8(path) != -1:
    fail("expected portable relative path: " & path)
  for part in path.split('/'):
    if part.len == 0 or part in [".", ".."] or part.endsWith('.') or part.endsWith(' '):
      fail("expected portable relative path: " & path)
    for c in part:
      if ord(c) < 32 or ord(c) == 127 or c in {'\\', ':', '*', '?', '"', '<', '>', '|'}:
        fail("filename is not portable: " & path)
    for rune in part.runes:
      if int(rune) in 127..159: fail("filename contains a control character: " & path)
    let stem = part.split('.')[0].toUpperAscii()
    if stem in ["CON", "PRN", "AUX", "NUL", "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9"]:
      fail("filename is reserved: " & path)
  path
