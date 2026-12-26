# 安装与使用 Leaf

[文档首页](README.md) · [源码开发](development.md)

**本页区分已发布的 Windows x64 SDK 和本地验证的 Linux x86_64 开发快照。** 原生 SDK 包含 CLI、Leaf 源码、Nim 2.2.6 编译器和标准库；Windows 安装器下载并校验 MinGW。不包含渲染桥接库，也不需要 Rust。

> **已核实的 Windows 原生 beta：** `beta.df53b244383b`，对应提交 `df53b244383bc79abd3d8a035d4ac29636602444`。[SDK 发布工作流](https://github.com/SatoriTours/Leaf/actions/runs/44879999177)已成功；2026-11-21 又按本页命令在非提权 Windows 11 x64、96 DPI 测试机上做了现场复核：全新 `-Prefix`／`-BinDir`、`-NoPath`、进程 PATH 不含任何既有 Nim/MinGW/Leaf，生成的 `leaf.cmd` 可 `--version`，`doctor` 报出的 Nim 2.2.6、MinGW gcc 与 `src` 全部位于本次安装目录，并用它构建、启动书架与 Notes 两个示例；Notes 主窗另做了产物绑定：同一 EXE 哈希、启动后新 PID 与主窗 HWND 的归属 PID 一致，且该 HWND 在截图时就是前景窗口。安装器要求 `schema: 2`、`backend: native`，拒绝旧 SDK；完整平台、资源与现场矩阵仍未完成。
>
> [滚动 beta 页面](https://github.com/SatoriTours/Leaf/releases/tag/beta)仍留有之前的 Linux/macOS 包；它们不是本轮原生 SDK，不适用于当前 GUI。当前请只选择 `leaf-sdk-windows-x86_64.zip` 及其同名 `.sha256`。beta 会滚动更新，安装时同时核对包内 `sdk.json` 的版本、提交与目标，不能只看 Release 标题。

> **当前使用限制：** 旧 beta `8b683ca` 生成的应用在外部输入框持焦、搜索结果恢复后点击列表按钮时可能卡死；相关三处 Win32 修复此候选已包含（自 `df53b24` 起的滚动 beta），上段现场复核用的就是这个包。列表裁剪等历史验收见[Windows 验收](windows-acceptance.md)，交付门状态见[开发进度](progress.md)。

> **最新候选尚未通过交付门：** 后续生成应用的搜索布局修复已取得三主题交互观察，但本地系统主题测试 EXE 被 Defender 检测拦截。经用户授权，已通过官方工具恢复单个隔离样本并补齐 hash；检测原因仍未澄清，用户已提供官方提交编号，等待微软判定，尚未独立读取门户结果。该检测针对的是更早快照生成的 EXE，不是本页这个包；它既不能证明本包通过了安全门，也不能据此认定所有 SDK 产物有同样检测。滚动 beta 已发布并可安装；**正式版尚未发布**，正式版仍需另行关闭 Defender 旧样本判定、cold USER／GDI 预算，以及非 96 DPI／混屏／真实 IME／辅助技术矩阵。详情见开发进度。

## Windows 源码运行

准备 Nim 2.2.6+ 与 MinGW（含 windres），在仓库根目录：

```powershell
nim c -d:release --out:target/nim/leaf.exe src/leaf_cli.nim
if ($LASTEXITCODE -ne 0) { throw 'CLI build failed' }
$leaf = (Resolve-Path .\target\nim\leaf.exe).Path
$report = & $leaf doctor --json | ConvertFrom-Json
if (-not $report.host_available) { throw "Check the toolchain. $($report.host_error)" }
& $leaf init my-app
if ($LASTEXITCODE -eq 0) {
    Set-Location -LiteralPath my-app -ErrorAction Stop
    & $leaf dev
}
```

打开窗口后，改动 `src/app.nim` 并保存即可[重新编译和替换窗口](development.md#windows-开发监听)。只启动一次用 `& $leaf run`。本节使用当前源码，已发布的 beta 请用下一节的安装流程。

`doctor` 退出 0 表示报告生成成功。若 `host_available` 为 `false`，按 `host_error` 排查。运行 `& $leaf doctor --json` 可查看完整报告。

| 报告字段 | 检查与修复 |
| --- | --- |
| `nim`、`library` | 核对 Nim 和 Leaf 源码目录。可用 `NIM` 和 `LEAF_LIBRARY` 覆盖，后者指向包含 `leaf.nim` 的目录。相对路径按运行 CLI 时的目录解析。 |
| `cc`、`windres` | 核对 GCC 和资源编译器路径。将包含两者的 MinGW-w64 `bin` 目录加入 `PATH`。优先在 GCC 旁查找 `windres.exe`，再查 `PATH`。 |
| `tools` | 查看各工具的版本输出，缺失时为 `null`。Windows 应用即使使用 `--headless` 也要嵌入清单，GCC 和 windres 的 `--version` 均需成功。 |

预检不编译应用。项目的 Nim 配置可能另选 GCC，请同时核对实际构建日志。

若构建时报 `MinGW cannot represent these linker paths`，请将项目或输出目录改到当前 Windows ANSI 代码页能表示的路径（如 `C:\work\my-app`）后重新构建。

## 安装 Windows beta

在 PowerShell 5.1 或 7 执行：

```powershell
& ([scriptblock]::Create((Invoke-RestMethod 'https://raw.githubusercontent.com/SatoriTours/Leaf/main/install.ps1'))) -Channel beta
```

只有对应正式版本已存在时才使用 `-Channel release` 或 `-Version vX.Y.Z`；上述命令安装 Windows beta，使用前请核对本页已知限制和包内提交。默认 SDK 位于 `%LOCALAPPDATA%\Leaf\versions`，入口为 `%LOCALAPPDATA%\Leaf\bin\leaf.cmd`。支持 `-Prefix`、`-BinDir`、`-NoPath`、`-DownloadBase`。

安装器经 HTTPS 下载并核对同一 Release 的 SHA256，再核对原生 SDK 元数据。仓库内的安装器还会在切换入口前检查应用清单，并直接运行新 SDK 的 Nim、GCC 和 windres 版本命令。上述检查失败会保留旧入口。校验和检测损坏，来源信任仍依赖 GitHub 仓库与 HTTPS。

安装成功后，可复制安装器打印的 PowerShell 命令检查环境、创建 `my-app` 并启动窗口。示例直接引用本次安装的 `leaf.cmd`，使用 `-NoPath` 也适用。请选择可写且不存在同名项目的目录。

依赖：Windows x64、PowerShell 5.1+、可写的用户目录，以及到 `raw.githubusercontent.com`、GitHub Release 下载地址和 `nim-lang.org` 的 HTTPS。SDK 自带 Nim 2.2.6 与标准库，安装器另行下载并校验 MinGW-w64 与独立的 `7zr.exe`；公开安装不要求预装 Nim、MinGW、7-Zip 或 Rust。`-NoPath` 不改用户 PATH，入口是 `-BinDir`（默认 `<Prefix>\bin`）下的 `leaf.cmd`，它直接调用本次安装的 `versions\<channel>-<id>\bin\leaf.exe`。

## 离线安装 Linux x86_64 开发 SDK（本地快照）

使用本地生成、来源可信的 `leaf-sdk-linux-x86_64.tar.gz`、同名 `.sha256` 和与之匹配的 `install.sh`。这是**开发 SDK**：包含 Leaf CLI、Leaf 库、Nim 2.2.6 及标准库。最终用户只运行应用时请看[应用打包](packaging.md)，不必安装 SDK。不要用 GitHub 上历史的 Linux beta 包代替本次快照。

以下示例把文件放在私有临时目录，执行真实安装器但不改系统 PATH。假定当前目录包含上述三个文件：

```sh
base=$(mktemp -d)
mirror="$base/mirror"
mkdir -p "$mirror/releases/download/beta"
cp leaf-sdk-linux-x86_64.tar.gz leaf-sdk-linux-x86_64.tar.gz.sha256 "$mirror/releases/download/beta/"
sh ./install.sh --channel beta --download-base "file://$mirror" \
  --prefix "$base/SDK with spaces" --bin-dir "$base/commands" --no-path
"$base/commands/leaf" --version
"$base/commands/leaf" doctor --target linux --json
```

`file://` 使用绝对路径；若镜像路径含空格，写为 `%20`。Linux 安装器依赖 curl、tar、GNU timeout 和 sha256sum（或 shasum）。先校验 sidecar 和 SDK 元数据，再检查暂存 CLI 与随包 Nim 的执行权限，用限时模式调用 CLI 及随包 Nim 的版本命令。编译器必须报告与 SDK 一致的 Nim 2.2.6 / Linux amd64；这些检查失败时不切换已有入口。它们验证内容一致性和本机可运行性，不验证发布者身份，也不将不可信的镜像变为可信来源。这里的 `--channel beta` 仅选择本地镜像目录及已有安装协议，`local.<输入清单散列前缀>` 表示未发布快照，`sdk.json.commit` 只是基线提交，实际输入还须对照冻结清单。

Linux 原生 GUI 构建和 `leaf doctor --target linux` 共用版本门：需要系统 C 编译器、pkg-config，以及 **GTK 4.14 或更高的 GTK 4 开发文件**（可运行 `pkg-config --exists 'gtk4 >= 4.14'` 检查）。这是 Ubuntu 24.04 x86_64 参考环境的支持下限，不要求精确的 4.14.5；旧的 4.x 即使有 gtk4.pc 也不满足要求。`leaf --headless` 和 `leaf --check` 不需要 GTK。使用 SQLite 的应用需要系统 SQLite。运行窗体需要兼容的 glibc、GTK 4.14 或更高的 GTK 4 运行库和图形会话。检查 `doctor` 的 `host_available`、`host_error`，并确认 `nim` 和 `library` 在刚安装的 SDK 目录中；不必预装 Nim 或设置 `NIM`、`LEAF_LIBRARY`。进入具有 `leaf.json` 的书架项目，运行：

```sh
"$base/commands/leaf" build --target linux
"$base/commands/leaf" run --target linux
```

此链路在 Ubuntu 24.04.5 x86_64、GTK 4.14.5、X11 的本地快照上验证；未实跑最低补丁 4.14.0 或更高小版本。没有发布 Linux SDK，也不涵盖 Wayland、其他发行版或最终版本验收。

## 创建完整应用

```sh
leaf --version
leaf doctor --json
mkdir my-app
cd my-app
leaf g scaffold
leaf g scaffold Note title:string archived:bool
leaf db migrate --dry-run
leaf --check
leaf run
```

默认数据库位于用户数据目录，`LEAF_DATABASE_PATH` 可覆盖。初始化、迁移和 `--check` 可能创建或修改数据库，请用测试路径验证。

## 平台范围

| 平台 | 当前范围 |
| --- | --- |
| Windows x64 | 系统原生控件、源码构建、ZIP 打包；SDK 发布链以该平台为目标 |
| Linux x86_64 | 当前工作树可生成开发 SDK；上文验证本地安装及 GTK 书架，不代表已发布或全部组件通过 |
| macOS | 本次未验证 SDK 安装与运行 |
| Android | 保留原生 Views、现有构建入口；需现成 SDK/NDK/JDK/离线 Gradle |
| iOS | 后置 |

## 维护者发布

推送 `main` 后，既有工作流构建并验证 Windows SDK，再更新滚动 beta；版本为 `beta.<SHA 前 12 位>`。显式推送 `vX.Y.Z` 才创建正式版本。发布保持原有校验、渠道隔离和旧正式版本保护。工作流未成功不算已交付，不能用旧产物充当本次成功。
