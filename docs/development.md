# 从源码开发 Leaf

[文档首页](README.md) · [架构](architecture.md) · [验证范围](verification.md)

## 需要哪些工具

| 工作 | 环境 |
| --- | --- |
| 共享 Runtime、CLI、headless 与数据库测试 | Nim 2.2.6+、C 编译器 |
| Windows 原生窗口与打包 | Windows x64、Nim、MinGW（含 windres） |
| Linux x86_64 原生窗口与打包 | Nim、GCC、pkg-config、GTK 4.14 或更高的 GTK 4 开发文件；运行端见[打包要求](packaging.md) |
| Android 原生 Views 与 debug APK | Nim 和[现成 SDK/NDK/JDK/离线 Gradle](nim-api.md#android-入口)；构建不需设备，安装/运行另需获准使用的 adb 设备 |

不需要 Rust、Cargo、Vulkan 或其他渲染工具包。不要为了源码构建安装已删除的桥接依赖。

Windows CI 和 SDK 使用 Nim 官方文档提供的 MinGW 发行包（见 `scripts/prepare_windows_sdk.ps1`），本轮验收以该编译链为准。其他 GCC 版本不能沿用该通过结论：首轮 Model CI 的系统 GCC 将 Nim 2.2.6 生成的 Win32 opaque-handle 闭包指针类型不匹配升级为编译错误；切换到与 SDK 一致的已校验发行包不代表修复了该代码生成兼容性问题。

## 构建与运行

在仓库根目录：

```sh
nim c -d:release --out:target/nim/leaf src/leaf_cli.nim
```

在 Windows 请把上面命令的输出写为 `--out:target/nim/leaf.exe`。下文的 `leaf` 表示这个 CLI 的绝对路径或当前终端已配置的命令。要验证三端入口，先打开[同源书架](../examples/bookshelf/README.md)，按目标从示例目录执行对应命令。下面是 **Windows x64** 应用项目中的常用命令（点击示例要求组件 key 为 `add`）：

```sh
leaf doctor --json
leaf run
leaf --check
leaf --headless --click add
leaf pack --target windows
```

`leaf doctor --json`（Android 加 `--target android`）退出 0 只表示已生成报告。原生目标除平台工具链外，还要求 `nim --version` 成功且首行报告 Nim 2.2.6 或更高版本，并能找到 Leaf 源码。若 `host_available` 为 `false`，按 `host_error` 排查；`NIM` 指定编译器，`LEAF_LIBRARY` 指向包含 `leaf.nim` 的源码目录。安装 SDK 时默认使用随包编译器和源码。

`--backend native` 可省略；其他后端被拒绝。Linux 原生 GUI 走 GTK；没有 GTK 时仍可用 `leaf --check` 或 `leaf --headless` 跑共享逻辑，不代表窗口通过。书架以外的三端应用入口见 [Notes 的 main.nim](../examples/native_notes/main.nim)，组件范围见[逐项台账](ui/component-gallery/README.md)；macOS 的最小 AppKit 范围和待验证项目见[原生验收](native-macos-validation.md)。

## 桌面无窗口调试

在 Windows、Linux 或 macOS 本机执行，默认选择当前系统；可加 `--target windows`、`--target linux` 或 `--target macos` 明确本机目标，不支持桌面交叉编译。

- `leaf doctor --headless --json` 可在项目外运行。它报告 `desktop_backend: "headless"`，跳过图形环境检查；可用不代表已编译成功或能打开窗口。
- `leaf build --headless` 只编译，默认写入 `target/nim/app-headless`（Windows 加 `.exe`），不覆盖窗口版 `app`。也可用 `--output PATH` 指定输出。直接运行该程序时传 `--check` 或 `--headless`。
- `leaf run --check` 编译并检查，不打印最终树；`leaf run --headless` 按顺序执行事件并输出 JSON。显式使用 `run` 时，`--check` 和 `--headless` 不能同时指定。两者都可加事件和 `--stats`，也可省略 `run` 使用原快捷方式（此时不带目标选项）。不指定这两个模式时，桌面 `leaf run` 仍启动窗口。

`run` 支持[诊断选项](#诊断)，相对输出路径按执行命令时所在目录解析。事件参数按位置读取，例如 `--change search --target` 会把 `--target` 当成搜索文本。参见[书架调试示例](../examples/bookshelf/README.md#不打开窗口调试搜索)。

<a name="windows-开发监听"></a>

## 桌面开发监听

在 Windows x64 或 Linux x86_64 GTK 4.14+ 上，进入应用目录或子目录，运行 `leaf dev`。终端会显示构建轮次和从开始构建到窗口就绪的耗时。编辑 Nim 源码、配置或 `assets/` 资源并保存，CLI 会合并连续保存并自动重建。

即使最近的 `leaf.json` 内容有误，或第一次编译、启动失败，`leaf dev` 也会报告错误并等待下一次保存。找不到项目或诊断参数无效时会直接退出。如果需要首次失败就以非零状态退出，使用 `leaf --watch`。

两种命令都在新窗口可见、初始控件树已挂载且通过就绪检查后才关闭旧进程。后续编译错误、启动失败或就绪超时会保留旧窗口。**替换进程会重置内存状态**，要保留的数据请先保存到文件或数据库。关闭当前窗口或按 Ctrl+C 会结束监听并清理本轮构建和窗口进程。Linux 的监听编译缓存保留到本次会话结束，供保存后的构建复用。

两种命令都支持诊断选项，例如 `leaf dev --log-file watch.jsonl --dump-tree tree.json`。树快照只从已接管的窗口发布，输出文件不要放进 `assets/`。使用 `--trace` 时会隐藏文字进度。`--trace` 和 `--log-file` 的 `watch` 阶段 `ready` 事件都用 `details.elapsed_ms` 记录从构建开始到窗口就绪的毫秒数。

## Web 开发监听（离线）

从项目目录或子目录运行 `leaf --watch --target web [--no-open]`。监听只跟踪当前项目的 `leaf.json` 和声明的构建输入；通常不跟踪 `target/`、`dist/` 等生成目录。连续保存会合并；编译期间被新修改取代的候选不会发布。每轮构建限时 60 秒，失败后继续等待下一次改动，即使第一轮就失败也是如此。

每次成功仅在终端输出新的独立 `index.html` 路径，旁边有对应的 `app.js`。默认只为首次成功请求系统打开，后续请手动打开终端给出的新路径。旧页面不会自动刷新；Ctrl+C 退出监听并清理正在构建的候选，不关闭浏览器或删除已发布的页面。不启动 HTTP 服务或后台监听进程。

## 测试入口

```sh
# 共享运行时、工具链和发布脚本
nim c -r --out:target/nim/test_runner scripts/test.nim
# Model / 数据库专项
nim c -r scripts/test.nim --model-only
nim c -r scripts/test.nim --database-only
# 真实 Windows host（只能在 Windows 执行）
nim c -r --out:target/nim/test_win32 scripts/test_win32.nim
# 在获准使用的空闲 Windows x64 交互桌面，使用匹配源码的 CLI、Nim/MinGW、64 位 Python 3
# 与系统 Windows PowerShell/CIM。运行总预算 10 分钟，失败清理另限 20 秒。
# 测试会记录 leaf dev 从保存源码到读到新窗口就绪事件的耗时，含文件扫描、去抖和日志采样。
python tests/windows/watch_cli.py target/nim/leaf.exe
# Linux GTK 实窗，使用现成 CLI、Nim、Xvfb、xdotool 和 libX11
xvfb-run -a python3 tests/nim/test_linux_watch_cli.py target/nim/leaf /path/to/nim
# Linux：使用已构建的 CLI、Nim、Node 和带沙箱的 Chromium；不启动本地服务器或打开桌面
python3 tests/js/test_web_run_watch.py target/nim/leaf /path/to/nim
python3 tests/js/test_web_records.py target/nim/leaf /path/to/nim
```

测试应保留实际命令、退出码、输入快照与原始日志。Windows runner 在非 Windows 返回 NotRun/退出 2，不能当通过。截图、物理输入、IME、混合 DPI 和辅助技术仍需实际环境核查。

## 诊断

应用支持 `--trace`、`--log-file FILE`、`--dump-tree FILE`。诊断不得覆盖源码、配置或成为 watch 资源循环；完整快照会产生显式成本。headless 检查不初始化窗口，但应用初始化仍可能写数据库。

Windows CLI 产物嵌入 Common Controls v6 / PerMonitorV2 manifest。直接 `nim c` 不自动得到同一资源；窗口启动会检查现有 DPI 上下文。逻辑尺寸是 DIP，不在业务代码重复乘比例。既有宿主 DPI 模式和全局系统设置不得为了测试擅自修改。

## 性能：先说清测了什么

```sh
nim c -d:release --out:target/nim/leaf-performance scripts/performance.nim
target/nim/leaf-performance --suite runtime --output artifacts/performance
```

运行时工作负载保留原始样本、校验与构建身份。这个通用入口的 `--suite native/all` 仍因对应原生 producer 未实现而明确失败，不再运行旧绘制基准；不表示所有原生性能采集均未实现。

**专用 Canvas 原生采集已实现**：`benchmarks/canvas_native.nim` 与 `scripts/canvas_performance.ps1` 使用真实 Windows、显式软件渲染和独立进程，产出 JSON／CSV。构建 define、正式 5s／30s／三重复方法、运行命令及原始基线见 [Canvas 性能说明](../benchmarks/CANVAS_PERFORMANCE.md)。该入口与上述通用 `--suite` 不互相替代；CPU 操作耗时不是 GPU 时间或显示 FPS。

`benchmarks/components.nim` 仅测 managed Runtime 与 Host 批次准备；无原生 apply/layout/frame 数据。Nim 分配次数、存活堆、RSS 与 CPU 时间是不同指标，不能互相替代，也不能由 headless 微基准推断窗口 FPS。

## SDK 与资源

`scripts/package_sdk.nim` 组装原生 schema 2 SDK，不接受渲染库参数；`scripts/verify_sdk_install.nim` 验证安装和重定位。搬迁验证应清除编译器/源码覆盖，核对 doctor 指向随包工具，再检查生成应用、CRUD、迁移和后台任务。

Linux x86_64 可在本机用同一份源码构建 CLI 和 SDK 工具。将 `NIM_ROOT` 指向完整的 Nim 2.2.6 目录，将 `INPUT_ID` 设为记录下来的输入清单散列前缀，将 `COMMIT` 设为基线提交。使用新临时输出目录，保留包、校验文件和同版 `install.sh`，再按[离线安装](installation.md#离线安装-linux-x86_64-开发-sdk本地快照)验证。

```sh
work=$(mktemp -d)
"$NIM_ROOT/bin/nim" c -d:release --nimcache:"$work/cli-cache" --out:"$work/leaf" src/leaf_cli.nim
"$NIM_ROOT/bin/nim" c -d:release --nimcache:"$work/sdk-cache" --out:"$work/package_sdk" scripts/package_sdk.nim
"$work/package_sdk" --nim-root "$NIM_ROOT" --cli "$work/leaf" --output "$work/sdk" \
  --target linux-x86_64 --channel beta --version "local.$INPUT_ID" --commit "$COMMIT"
cp install.sh "$work/sdk/"
```

Windows 应用默认使用系统 `winsqlite3.dll`；Android 使用固定的应用内引擎。连接只在创建线程使用；worker 自建连接。UI 与数据库不是联合事务。

发布、安装和打包细节：[SDK 安装](installation.md) · [应用打包](packaging.md)。
