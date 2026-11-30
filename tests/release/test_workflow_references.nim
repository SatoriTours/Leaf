import std/[os, strutils, algorithm, unittest]

let root = currentSourcePath().parentDir.parentDir.parentDir

proc referencedTestFiles(content: string): seq[string] =
  for line in content.splitLines:
    var rest = line
    while true:
      let marker = rest.find("tests/nim/test_")
      if marker < 0: break
      rest = rest[marker .. ^1]
      var finish = 0
      while finish < rest.len and
          (rest[finish].isAlphaNumeric or rest[finish] in {'_', '.', '/'}):
        inc finish
      if finish > 0:
        let candidate = rest[0 ..< finish]
        if candidate.endsWith(".nim") and '*' notin candidate: result.add(candidate)
      rest = rest[min(finish + 1, rest.len) .. ^1]

proc allowlistedTests(content: string): seq[string] =
  for line in content.splitLines:
    var rest = line
    while true:
      let marker = rest.find("\"test_")
      if marker < 0: break
      rest = rest[marker + 1 .. ^1]
      let finish = rest.find('\"')
      if finish < 0: break
      let candidate = rest[0 ..< finish]
      if candidate.endsWith(".nim") and '*' notin candidate: result.add(candidate)
      rest = rest[min(finish + 1, rest.len) .. ^1]

suite "workflow test references":
  test "release workflow and model-only allowlist point at existing Nim tests":
    for relative in referencedTestFiles(readFile(root / ".github/workflows/release.yml")):
      check fileExists(root / relative)
    for name in allowlistedTests(readFile(root / "scripts/test.nim")):
      check fileExists(root / "tests/nim" / name)

let workflowDir = root / ".github/workflows"

proc indentOf(line: string): int =
  for ch in line:
    if ch == ' ': inc result
    else: break

proc topBlock(content, key: string): seq[string] =
  ## Lines of one top-level mapping key, including the key line itself.
  var inside = false
  for raw in content.splitLines:
    if raw.len > 0 and indentOf(raw) == 0:
      inside = raw.startsWith(key & ":")
      if inside: result.add(raw)
      continue
    if inside: result.add(raw)

proc childBlock(lines: seq[string], key: string, indent: int): seq[string] =
  ## Lines of a mapping key nested at `indent` spaces inside `lines`.
  var inside = false
  for raw in lines:
    if raw.len > 0 and indentOf(raw) == indent and raw.strip.startsWith(key & ":"):
      inside = true
      result.add(raw)
      continue
    if inside:
      if raw.len > 0 and indentOf(raw) <= indent:
        inside = false
        continue
      result.add(raw)

proc jobNames(jobsLines: seq[string]): seq[string] =
  for raw in jobsLines:
    if raw.len > 0 and indentOf(raw) == 2:
      let line = raw.strip
      if line.endsWith(":"): result.add(line[0 ..< ^1])

proc needsOf(jobLines: seq[string]): seq[string] =
  ## Direct `needs:` entries of one job, in flow or block style. Only keys at
  ## the job level are read, so step keys cannot be mistaken for dependencies.
  var inBlock = false
  for raw in jobLines:
    let line = raw.strip
    let indent = indentOf(raw)
    if indent == 4 and line.startsWith("needs:"):
      let rest = line["needs:".len .. ^1].strip
      if rest.startsWith("["):
        for part in rest.strip(chars = {'[', ']'}).split(','):
          let name = part.strip
          if name.len > 0: result.add(name)
        inBlock = false
      elif rest.len > 0:
        result.add(rest.strip(chars = {'\"', '\''}))
        inBlock = false
      else:
        inBlock = true
      continue
    if inBlock:
      if indent == 6 and line.startsWith("- "): result.add(line[2 .. ^1].strip)
      elif line.len > 0 and indent <= 4: inBlock = false

proc sortedNames(names: seq[string]): seq[string] =
  result = names
  result.sort()

proc hasLine(lines: seq[string], expected: string): bool =
  for raw in lines:
    if raw.strip == expected: return true

proc anyLine(lines: seq[string], predicate: proc(line: string): bool): bool =
  for raw in lines:
    if predicate(raw.strip): return true

proc jobCondition(jobLines: seq[string]): string =
  ## Direct job-level `if` value without the outer wrapped expression. Only
  ## the job key is read; a folded or block scalar yields "" and fails the
  ## assertion loudly instead of weakening the gate silently.
  for raw in jobLines:
    let line = raw.strip
    if indentOf(raw) != 4 or not line.startsWith("if:"): continue
    var value = line["if:".len .. ^1].strip
    if value.startsWith("${{") and value.endsWith("}}"):
      value = value[3 .. ^3].strip
    return value

proc collapsed(value: string): string =
  ## Whitespace-normalised form, so the assertion compares operators, grouping
  ## and channel branches instead of the file's line wrapping.
  var pendingSpace = false
  for ch in value:
    if ch in {' ', '\t', '\r', '\n'}:
      pendingSpace = result.len > 0
      continue
    if pendingSpace: result.add(' ')
    pendingSpace = false
    result.add(ch)

const expectedPublishCondition = "!cancelled() && " &
  "needs.metadata.result == 'success' && needs.build.result == 'success' && " &
  "(needs.metadata.outputs.channel == 'beta' || " &
  "(needs.metadata.outputs.channel == 'release' && " &
  "needs.verify-ci.result == 'success' && " &
  "needs.verify-database.result == 'success' && " &
  "needs.verify-model.result == 'success'))"

suite "release automation gates":
  test "the three automation workflows expose workflow_call and keep their triggers":
    for name in ["ci", "database", "model"]:
      let onBlock = topBlock(readFile(workflowDir / (name & ".yml")), "on")
      check onBlock.len > 0
      check hasLine(onBlock, "workflow_call:")
      for trigger in ["push:", "pull_request:", "workflow_dispatch:"]:
        check hasLine(onBlock, trigger)

  test "official releases call all three workflows from the same commit":
    let jobs = topBlock(readFile(workflowDir / "release.yml"), "jobs")
    for name in ["ci", "database", "model"]:
      let gate = childBlock(jobs, "verify-" & name, 2)
      check gate.len > 0
      # Relative path: GitHub loads the called workflow from the caller commit,
      # so the gates run the same SHA as the SDK build.
      check hasLine(gate, "uses: ./.github/workflows/" & name & ".yml")
      check sortedNames(needsOf(gate)) == @["metadata"]
      check collapsed(jobCondition(gate)) == "needs.metadata.outputs.channel == 'release'"
      # No inputs or secrets are passed through; the called workflow keeps its
      # own declared permissions.
      check not anyLine(gate, proc(line: string): bool =
        line.startsWith("with:") or line.startsWith("secrets:"))

  test "beta keeps its original path without an extra runnable job":
    let jobs = topBlock(readFile(workflowDir / "release.yml"), "jobs")
    var runners: seq[string]
    for name in jobNames(jobs):
      var runnable = false
      for raw in childBlock(jobs, name, 2):
        if indentOf(raw) == 4 and raw.strip.startsWith("runs-on:"):
          runnable = true
      if runnable: runners.add(name)
    # Only the pre-existing metadata/build/publish jobs consume a runner; the
    # channel gates are reusable-workflow calls that beta skips.
    check sortedNames(runners) == @["build", "metadata", "publish"]

  test "publish requires the original path plus every per-gate result":
    let jobs = topBlock(readFile(workflowDir / "release.yml"), "jobs")
    let publish = childBlock(jobs, "publish", 2)
    check publish.len > 0
    check sortedNames(needsOf(publish)) == @["build", "metadata", "verify-ci",
      "verify-database", "verify-model"]
    check not anyLine(publish, proc(line: string): bool =
      "continue-on-error" in line)
    # Full condition comparison after whitespace collapse: connectors, grouping
    # and channel branches stay in scope, so replacing any `&&` in the official
    # branch with `||` fails here. It compares against the repository's agreed
    # single-line `if` format on purpose.
    check collapsed(jobCondition(publish)) == collapsed(expectedPublishCondition)

  test "workflow permissions stay unchanged":
    let release = readFile(workflowDir / "release.yml")
    check hasLine(topBlock(release, "permissions"), "contents: read")
    let publish = childBlock(topBlock(release, "jobs"), "publish", 2)
    check hasLine(publish, "contents: write")
