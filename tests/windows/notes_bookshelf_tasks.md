# Windows x64：Notes 和书架用户任务回归

唯一测试入口是 [test_win32_notes_transition.nim](test_win32_notes_transition.nim)，用正式应用工厂、Win32 宿主、真实子窗口消息和临时 SQLite 文件，不运行旧 C# 客户端。[现有 runner](../../scripts/test_win32.nim) 会自动发现此文件，无需再登记。**本次只运行这一项**，不要为运行它启动全套 runner 或资源门 #44。

**现场前提**：已获准使用的、确认空闲的 Windows x64 交互桌面（参考 Windows 11、96 DPI），非提权；已有 Nim 2.2.6、匹配的 x64 MinGW GCC/windres、系统 SQLite 和本次测试快照。遵守现场守卫；没有这些条件就记“未执行”，不要改显示设置、切换会话或抢占桌面。下面只在该桌面的 PowerShell 中执行。源码、工具及临时目录应为所选 GCC 可处理的路径。关闭程序由测试自己完成；不是实际鼠标、键盘、IME 或视觉验收。

从**仓库根目录**编译独立测试 EXE。使用项目配置和 runner 使用的同一份 Common Controls v6 / PerMonitorV2 manifest；只向新临时目录写构建产物。用已有限时的现场命令执行器运行本段（编译限 5 分钟，超时即停止，不循环重试）。

```powershell
$root = (Resolve-Path .).Path
$dir = New-Item -ItemType Directory -Path (Join-Path $env:TEMP ("leaf-notes-task-" + [guid]::NewGuid()))
$nim = (Get-Command nim.exe -ErrorAction Stop).Source
$gcc = (Get-Command gcc.exe -ErrorAction Stop).Source
$windres = Join-Path (Split-Path $gcc) 'windres.exe'
if (!(Test-Path $windres)) { throw '需要与 GCC 匹配的 windres' }
Push-Location $dir.FullName
try {
  Copy-Item "$root/src/leaf/resources/windows/leaf_app.manifest" .
  '1 24 "leaf_app.manifest"' | Set-Content -Encoding Ascii leaf_app.rc
  & $windres -J rc -O coff -i leaf_app.rc -o leaf_app_manifest.o
  if ($LASTEXITCODE -ne 0) { throw 'manifest 编译失败' }
  & $nim c --cc:gcc --gcc.exe:gcc --gcc.linkerexe:gcc --threads:on -d:leafProtocolProbes --passC:-D_WIN32_WINNT=0x0A00 --passC:-DWINVER=0x0A00 --passL:leaf_app_manifest.o "--nimcache:$($dir.FullName)/cache" "--out:$($dir.FullName)/task.exe" "$root/tests/windows/test_win32_notes_transition.nim"
  if ($LASTEXITCODE -ne 0) { throw '测试 EXE 未生成' }
  Get-FileHash -Algorithm SHA256 ./task.exe
  $p = Start-Process ./task.exe -PassThru -NoNewWindow -RedirectStandardOutput ./stdout.log -RedirectStandardError ./stderr.log
  $null = $p.Handle
  if (!$p.WaitForExit(60000)) { $p.Kill(); throw '60 秒超时，本次不通过' }
  Get-Content ./stdout.log, ./stderr.log
  if ($p.ExitCode -ne 0) { throw "任务失败：$($p.ExitCode)" }
} finally { Pop-Location }
```

**判据**：保留本次源码和 EXE 的 SHA256、两份日志及退出码；须自然退出 0，且同次输出依次含以下三条。缺任何一条、出现超时或窗口未关闭都不是通过。

- `NOTES.TRANSITION.PASS`：从启动宽度到 720/600 DIP 的实际阅读/编辑窗体转换未改库。
- `NOTES.TASK.PASS`：本进程的 EDIT 输入中文标题与多段正文，点“阅读”仍能回到同一草稿；正式记录未变，独立只读连接的 `PRAGMA data_version` 在保存前也不得变化。点“取消”即显示原阅读内容，再编辑可见完整原文；只有点击“保存”后 SQLite 才出现新内容。关闭窗口和数据库，重开同一个文件，再用新窗口的阅读控件及标题、正文 EDIT 核对。
- `BOOKSHELF.TASK.PASS`：同源书架原生列表每行的标题、作者及行序先对应全部四本，搜索“设计”后仅前两本，清空后恢复四本；关闭的是测试自己的窗口。

测试不会寻找其他进程的窗体、发送系统级输入或调用 SetForegroundWindow；只观察运行测试的线程及根窗口下的 HWND。它不核 Windows 冷态 USER/GDI 资源阈值，不能变更 #44 的原失败结论。非 Windows 的 C 代码生成、共享 Runtime/SQLite 测试均不能替代本入口的现场结果。
