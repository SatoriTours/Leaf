## Feed the production Simulator build inputs to the offline compile-plan test.
## This does not supply an SDK or invoke an Apple tool.
import std/[json, os]
import leaf/[ios_build, project]
let app = readProject(paramStr(1))
let work = paramStr(2)
stageIosContents(app, work / "contents")
echo $(%iosNimArgs(app, paramStr(3), paramStr(4), paramStr(5),
                   work / "ios-cache", work / "LeafApplication"))
