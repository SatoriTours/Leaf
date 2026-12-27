# 开发进度与下一步

## 桌面入口与验证（2026-12-27）

Windows x64 与 Linux x86_64 GTK4 使用同源的 Bookshelf、Notes 和 Component Gallery 项目入口。按[源码开发](development.md#构建与运行)构建，按[桌面验证入口](verification.md#双桌面验证入口)运行。macOS 的最小 AppKit 路径与验证状态见[原生验收](native-macos-validation.md)。

本轮入口新增 Linux 原生套件自动发现、Xvfb 与 Weston 模态验证，以及两个桌面目标的真实项目回归和性能采集。对应提交的 Actions、双平台性能基线和人工 IME 等现场结果待实际运行后记录。下文的时间戳、平台判断和通过项对应各历史批次。

## 当前总览（2026-11-16）

**阶段：Windows 优先的 beta 收口；测试环境改用局域网 RDP 测试机。** 代码基线 `9ce1949bfde5c2a2121d15383847806f2300103d`（`fix(ci): replace retired macos-14 runners with macos-15`）。主控实查该 SHA 五个 Actions 均为 success（共享＋Windows `43731327606`、数据库三平台 `43731327621`、Model 三平台 `43731327633`、SDK `43731327672`、SDK 快验 `43733584286`），**macOS 的 `macos-14` 阻塞已被改用 `macos-15` 消除**；但安全检测判定、cold USER／GDI resource 预算、150% DPI／IME／读屏器等现场能力仍未关闭。**CI 绿灯不等于完整 beta 通过，也未发布稳定版。**

- **环境切换（用户 2026-11-16 明确变更）**：后续 Windows 测试改用局域网 RDP 测试机（仅 LAN／保留 NLA／非管理员账户；连接信息与凭据位置保存在本地验收状态 `~/.local/state/agent-artifacts/leaf/2026-11-15-beta-closure/status.md`，不写入受版本控制的文档）。本轮按变更停止旧 Docker VM（本人启动，stop 后 `Exited (143)`，无其他使用者；磁盘与历史证据保留）。端口已验证（TCP 可连、RDP 有应答），**尚未实际登录**：会话身份、DPI、截图与真实键鼠能力均未验证，GUI 验收当前阻塞。详见[Windows 环境](windows-environment.md#当前测试环境2026-11-16-起局域网-rdp-测试机)。
- **README 改版（本轮唯一文档外交付，未提交）**：定位为**产品展示页**，验证记录、哈希与口径细节留在本页与本地 status，不在首页堆免责声明。首屏用真实窗口的原始像素裁切图（新增 `docs/screenshots/leaf-notes-{light,dark}-crop.png`，996×692，取自原图 1186×692，未缩放／未插值；网页呈现未做视觉验收，说明在 `docs/screenshots/README.md`）。代码示例为 `examples/counter.nim` 的 render 节选（保留 `text $n` 与 `disabled` 联动，省略样式行与标题文本）；该选行经脚本与源码逐行比对一致，**本机无 Nim 编译器，未在本机编译**，该文件在 CI `runtime` job 中以 `nim c -d:leafHeadlessOnly -r examples/counter.nim --headless --click add` 编译运行。性能只保留 2026-10-29 正式测量的 10k 三维度 p95 与一句口径；平台边界只写 Windows 优先 beta、Linux／macOS 未实现、Android 未做设备验收、完整门未闭合。
- **GUI 预算**：本轮未消费"前置一次 + save 一次 + reopen 一次"（环境不具备登录与图像能力即停）。历史 Notes 应用启动计数保持 **32 次**、catalog **3 次**，不清零；未新增 catalog／资源活体目标。

<a id="当前总览2026-11-15"></a>

## 2026-11-15 总览快照

**阶段：Windows 优先的 beta 收口。代码已到 `5ce24ea`，标准 UI 的 M2 首片（Dialog／Select／Popover／ScrollArea／RadioGroup）与组件目录、Notes 演示均已有实现和局部验收；完整 beta 交付门仍未满足：Model／数据库两条工作流的 `macos-14` job 未获 runner、0 step 即取消（原因未确定），安全检测判定未回，资源预算未定位，现场能力缺口仍在。未发布稳定版，也不宣称完整验收通过。**

- **代码基线（2026-11-15 实查）**：本轮开发起点的本地 HEAD 与 `origin/main` 同为 `5ce24ea3f555fead058d3f64d3effc6e992783f7`（2026-11-14T22:20:39+08:00，30 文件）。**本轮修改前**工作区 tracked／untracked 干净，本次提交范围为 5 份文档、1 份产品源码、1 份回归测试及 3 个非 CI 验收工具。应用／产品基线为 `5ce24ea`，上一已交付基线为 `8b683ca1`（2026-10-31），其间另有 `a0cc6d9`、`c10f341`。SDK 是独立滚动 beta 资产，不与产品基线混称（见下）。下方日期化记录中的"未提交／待 CI"只描述当时快照。
- **同 SHA Actions（本轮 `gh run list/view --commit` 实查，不是转述）**：
  - `43604374056` Nim 与 Windows 原生：**success**；`runtime`／`windows` 两个 job 全部 step success，日志分别为 `Passed all 206 Nim test suites`（`tests/nim` 201 套 ＋ `tests/release` 5 套）与 `Passed all 48 Windows host test suites`，无 FAILED／SKIPPED。
  - `43604373986` Leaf SDK 发布：**success**（metadata／build windows-x86_64／publish）。**发布不等于完整验收**：pre-release `beta`（名称 `Leaf beta.5ce24ea3f555`）本次只重建 `leaf-sdk-windows-x86_64.zip`（9,690,122 B，2026-11-14T14:36Z）；`leaf-sdk-linux-x86_64`、`leaf-sdk-macos-x86_64`、`leaf-sdk-macos-aarch64` 仍是 2026-10-24 的旧资产。`refs/tags/beta` → `5ce24ea`、release body 也写该 Commit，但 release 的 `target_commitish` 字段为 `148fa15f…`（不一致，仅记录，不作为身份依据）；SDK artifact `sdk-windows-x86_64`（9,563,004 B，digest `0bcb61f0…`）未过期。
  - `43604374022` Model 三平台、`43604374002` 数据库三平台：**cancelled（必需门未过）**。ubuntu／windows job success；两个 `macos-14` job **未分配 runner、0 step 即取消**：run 创建于 14:20:43Z，job 于 14:20:44Z（创建后 1 秒）结束，`runner_name`／`runner_group_name` 为空、`labels=[macos-14]`。仅凭这些字段无法区分 runner 容量、账户／macOS 分钟额度、组织策略或定向取消，**原因未确定**，本页不据此诊断。相邻提交 `a0cc6d9` 的 `43551601368`（数据库）与 `43551601419`（Model）在同一秒 03:25:57Z 出现完全相同形态（run 创建 03:25:56Z），说明不是一次性抖动；而 `8b683ca1` 上 macOS 曾 success。按"取消≠通过"，三平台必需门未满足；需仓库所有者从平台侧核查后重跑，本任务不自行 rerun／dispatch，也不把该现象归因于本改动。
- **本地与客机验证**：Linux 宿主无 Nim；后续已复用 Windows 客机完成 Notes 受影响共享回归（app 8、store 4、controls 3 项）及下述限定实窗复验。未重复旧 SHA 的全量测试；本次产品修改的全量结果须以新提交 Actions 为准。
- **本次提交范围**：Notes 导航／标签回调捕获修复、对应回归测试、三个非 CI 验收工具及五份进度文档，共 10 文件。用户已授权提交并推送；这是明确未完成的修复检查点，不是完整 beta 验收通过。未改 CI、认证或系统设置。证据与后续提交 SHA／Actions 结果保存在 `~/.local/state/agent-artifacts/leaf/2026-11-15-beta-closure/status.md`。

### 最小收口表（2026-11-15）

实现／自测／独立验收／完整回归／平台范围分开记录；"独立验收"写旧批次时表示对应源码已漂移，不能外推到 `5ce24ea`。CI 绿灯不等于完整 beta 通过。

| 范围 | 实现 | 自测 | 独立验收 | 完整回归 | 平台范围 |
| --- | --- | --- | --- | --- | --- |
| 标准 UI M1（Button／Input／Textarea／Field／Card／Boolean／展示／Progress／Kbd／Skeleton／Spinner／Status／Alert／ButtonGroup／InputGroup／运行期主题） | 已合入 `5ce24ea` | 共享 `test_ui_*` ＋ 原生 `test_win32_*` 局部套件 | 逐切片 96 DPI 受限复核通过（Alert 结论 `passed_scoped_96dpi_alert_text`） | 同 SHA CI 206／48 套 success | Windows 96 DPI；150%／高对比／IME／真实读屏器未验 |
| M2 首片（Dialog／AlertDialog、Select、Popover、ScrollArea、RadioGroup） | 已合入 `5ce24ea` | 共享＋原生＋真实入口客户端自测 | RadioGroup 12/11/75 可外推到本 SHA（哈希实查）；ScrollArea 入口 22/0 早于 radio 切片，本 SHA 只有组合树内回归 runExit 0；Popover 截图未做视觉复核 | 同一 push 的 `43604374056` success | 仅 Windows 96 DPI；均为首片，不是完整 M2 |
| 组件目录 `examples/ui_showcase` | 已合入 | 共享 `test_ui_catalog`（4 项）＋原生 `test_win32_catalog`（2 项：480×700 窄窗、换肤保 EDIT HWND／字体／选区） | 既有批次独立审查通过；入口与客户端文件未漂移，但 `src/leaf/ui.nim` 已变，旧批次不能当本 SHA 运行证据 | 同 SHA CI 覆盖上述两套 | 96 DPI；跨进程 UIA 客户端不在 CI |
| Notes 入口 `examples/native_notes` | 已合入 | 共享套件覆盖业务语义（播种一次、搜索标题与正文及 emoji、草稿跨记录、校验与关闭连接后的写失败、收藏／归档持久化、保存重开）；不覆盖 UI 焦点与提示渲染、正常退出、`integrity_check`、不可写介质 | **无当前 SHA 的独立实窗验收**；2026-11-15 实窗尝试被系统通知抢占前台阻塞 | 同 SHA CI 覆盖共享套件；实窗客户端已补但未跑通 | Windows 96 DPI |
| 生成应用／脚手架／打包／SDK 安装重定位 | 已合入 | 共享与 Windows CI 套件 | 2026-10-31／11-07 批次限定通过（旧 SHA） | 同 SHA CI success | Windows x64 |
| 资源预算（cold USER／GDI） | 未修复 | 历史探针失败与止损保留 | 无 | — | **阻断交付门** |
| 安全检测（Defender `Trojan:Win32/Bearfoos.A!ml`） | 未关闭 | 样本已恢复、提交材料齐全 | 等待微软判定；无门户读取授权 | — | **阻断交付门** |
| 三平台数据库／Model | 已实现 | ubuntu＋windows success | — | **macOS cancelled → 未完成** | 必需门未满足 |

## 入口验收清单（2026-11-15）

两条实际入口的手工验收步骤与已有自动化入口。命令按既有文档与批次记录复用，不另造测试调度系统；自动化项若同 SHA CI 已覆盖则不本地重跑。共同前提：Windows x64 非提权交互 Session 1、96 DPI、使用带 v6／PMv2 manifest 的既有构建路径、数据库与截图目录独立（不污染既有库），不改系统主题／DPI／缩放。需要实窗补验时按 [Windows 环境](windows-environment.md) 的按需启停约定使用既有 VM。

### Notes 入口 `examples/native_notes`

构建与启动（既有 README 命令）：

```powershell
nim c -d:release --out:target/nim/leaf.exe src/leaf_cli.nim
cd examples/native_notes
..\..\target\nim\leaf.exe build --output target/LeafNotes.exe
.\target\LeafNotes.exe --database .\acceptance-YYYYMMDD.sqlite3 --theme light
```

自动化入口（同 SHA CI 已执行，无需本地重跑）：`tests/nim/test_native_notes.nim`（首次播种一次、重开保留编辑、搜索标题与正文含 emoji、收藏／归档独立持久化、空标题与关闭连接后保存的失败不改坏数据）、`tests/nim/test_native_notes_app.nim`（草稿跨笔记切换、保存后重开读回、搜索空态恢复、新建可选、归档／还原、整理不偷存草稿、空标题与关闭后写失败显示错误并保留草稿）、`tests/nim/test_notes_controls.nim`（多行 CRLF 规范化与能力拒绝）。三者都在 CI `runtime` job 的 206 套内。

覆盖边界（按源码实查）：这里的"写失败"是**保存前关闭连接**后的 `DatabaseError`（`test_native_notes.nim` 末尾、`test_native_notes_app.nim` 最后一项），不是不可写介质；`examples/native_notes/store.nim` 走 `openDatabase`，`src/leaf/sqlite.nim` 以 `READWRITE|CREATE`（`0x10006`，`busy_timeout` 5000ms）打开、没有只读回退；不可写介质在打开／初始化阶段的表现依平台与 SQLite 行为而定，本轮未实测，也**不以只读介质制造保存失败**。共享套件同样不覆盖：标题获得焦点与提示渲染、应用层"已收藏"视图（只有 `nav-archive` 与 store 级 `notesFavorites`）、正常退出、`PRAGMA integrity_check`。这些属于下面手工条目的内容。

手工条目（每条记录截图、数据库快照、进程退出码）：

1. **新建**：点"＋ 新建笔记"→ 列表出现"未命名笔记"且被选中；标题区可点击或经 Tab 进入编辑并成功键入（**不承诺自动聚焦**；业务语义由共享套件覆盖，焦点行为属手工项）；首次启动仅四条示例，重开不重复播种。
2. **搜索筛选**：输入标题片段、正文片段、emoji → 结果计数与列表匹配；无匹配显示空态；清空恢复；切"已收藏"／"归档"视图正确（"已收藏"应用层视图只有手工项，套件只覆盖 `nav-archive` 与 store 级 favorites）。
3. **草稿切换**：改标题／正文未保存 → 切另一条再切回，草稿仍在且底部提示未保存；收藏／归档不保存草稿文本。
4. **校验／保存失败**：标题清空保存 → 提示"标题不能为空"且草稿保留（共享套件已覆盖文案与草稿保留）。写失败路径是**候选步骤，待下一片实测，未实跑不称已验证**：应用打开并载入一条记录后，用第二个连接对**本次新建的验收库**执行 `BEGIN IMMEDIATE`（或 `EXCLUSIVE`）并持有写锁，再在应用内保存；本实现 `busy_timeout` 为 5000ms，需预留约 5 秒，操作整体超时上限 15 秒。步骤必须在 `finally` 中 `ROLLBACK` 并关闭第二连接以释放锁，然后核对界面显示"保存失败"且草稿保留。第二个连接的事务模式与 WAL 行为须先按 `src/leaf/sqlite.nim` 与 SQLite 版本实测确认。**不得用改权限／只读属性制造失败**：本实现以 `READWRITE|CREATE` 打开、无只读回退；不可写介质在打开／初始化阶段的实际表现依平台与 SQLite 行为而定，本轮未实测。
5. **收藏归档**：收藏 → 已收藏视图可见；归档 → 笔记视图消失、归档视图可见；"移回笔记"可还原。
6. **保存重开**：保存 → 状态"所有更改已保存" → 正常退出（手工项）→ 同 `--database` 重开读回标题／正文／标志；对副本执行 `PRAGMA integrity_check`（手工项，套件未覆盖）。

范围外与缺口：真实中文 IME、150% DPI／混屏、高对比、真实读屏器、触摸、跨平台；未保存草稿不跨进程保留属设计。2026-11-15 已补 `tests/windows/notes_client.cs`（UIA/键鼠双模式，未提交）与 `tests/windows/notes_db_tool.nim`（第二连接锁与 `integrity_check`），但**本机实窗键鼠仍被启动时抢占前台的系统通知窗口阻塞**，见"2026-11-15 组件目录与 Notes 实窗切片"；因此焦点与提示渲染、正常退出、`integrity_check`、不可写介质目前仍只有手工／未完成状态，不能由共享套件绿灯代替。

### 标准组件目录 `examples/ui_showcase/catalog.nim`

该入口没有 `leaf.json`（`leaf build` 不可用），也不在 CLI 生成应用的构建路径内，必须显式带 v6／PMv2 manifest 编译。完整可复现命令如下（仓库根执行；**2026-11-15 已在既有 Windows VM 实跑：manifest exit 0、catalog exit 0**，见下文实窗切片）：

```powershell
# 1) 生成 manifest 对象：复用 src/leaf/windows_manifest.compileWindowsManifest
#    （与 leaf build 内部同一实现），不改仓库、不新增 leaf.json。
$env:Path = "C:\LeafTests\tools\mingw64\bin;C:\LeafTests\tools\leaf-sdk\toolchain\nim\bin;" + $env:Path
@'
import leaf/windows_manifest, std/os
echo compileWindowsManifest("src", "target/nim/ui-manifest", r"C:\LeafTests\tools\mingw64\bin\gcc.exe")
'@ | Set-Content -Encoding ASCII "$env:TEMP\mk-ui-manifest.nim"
nim c -r --hints:off --path:src --out:"$env:TEMP\mk-ui-manifest.exe" "$env:TEMP\mk-ui-manifest.nim"

# 2) 编译目录入口（沿用旧批次同一组开关）
nim c --hints:off --threads:on -d:leafProtocolProbes `
  --passC:-D_WIN32_WINNT=0x0A00 --passC:-DWINVER=0x0A00 `
  --passL:target/nim/ui-manifest/leaf_app_manifest.o --path:src `
  --out:target/nim/ui_catalog.exe examples/ui_showcase/catalog.nim
```

来源与约束：第 2 步与旧批次 `~/.local/state/agent-artifacts/leaf/2026-11-07-shadcn-ui-design/evidence/commands/leaf-catalog-demo-build.py` 逐字一致；第 1 步的 API 与参数顺序取自 `src/leaf/windows_manifest.nim` 的 `compileWindowsManifest(sources, cacheDirectory, gccPath)`，`sources` 必须是包含 `leaf/resources/windows/leaf_app.manifest` 的目录（本仓库为 `src`），gcc 必须是 Nim 实际使用的同一 MinGW GCC（`leaf build` 用 `gccFromBuildScript` 校验；本段沿用 SDK 固定路径，若不同需按该方式取值）。

静态核对与待验证（下一片 Windows）：`-d:leafProtocolProbes` 打开的是分布于多个 Win32 后端模块与多套宿主测试的探针接缝（例如 canvas、live_provider、select_provider 等；此处不维护模块／套件计数，避免漂移）；**入口是否必需该开关和 `--threads:on` 未实测**，旧批次为与宿主套件同一输入而保留。直接 `nim c` 不嵌入同一资源（见[源码开发](development.md)），不能与上面产物混作同一输入。

自动化入口：`tests/nim/test_ui_catalog.nim`（导航保留草稿与主题、校验拒绝并保留草稿、保存／取消内存语义、反馈／空态／动画状态、布尔偏好与组合动作跨页）、`tests/windows/test_win32_catalog.nim`（五页在 480×700 内适配、页切换 provider 计数、换肤保 EDIT HWND／字体／选区、跨页保留值）；两者都在同 SHA CI 的 206／48 套内。跨进程 UIA／真实键鼠客户端 `tests/windows/catalog_client.cs` **不在 CI**，需按批次脚本模板实窗运行（模板见 `~/.local/state/agent-artifacts/leaf/2026-11-07-shadcn-ui-design/evidence/commands/leaf-catalog-visual.ps1`，`TAGPLACEHOLDER` 替换为批次名）。

手工条目：

1. **目录导航**：五个分类（表单／组合／反馈／空态／动画）Tab／Space／点击均可切换，当前页标题正确。
2. **主题**：顶部按钮切浅深；切换后原生 EDIT 的 HWND、字体与选区保留，页面内容不跳变。
3. **原生输入**：名称、简介（多行换行）、地址前缀／后缀组合均可真实键入；受控值跨页保留。
4. **禁用／错误／焦点**：保存按钮按 dirty 禁用／启用；空名称显示"名称不能为空。"并保留草稿；焦点环与 Tab 顺序正确。
5. **键鼠**：真实鼠标点击、Space 激活按钮、Tab 进入控件；组合组计数增减与重置生效。
6. **窄窗**：480×700 下各页无裁剪、无越界控件；更矮窗口没有自动滚动，不作承诺。

范围外与缺口：150% DPI、高对比、IME、真实读屏器、触摸、跨平台；跨页不承诺保留 Undo／选区／IME 会话。

本轮总体判定：**catalog 整体未通过／未完成**（仅 496 宽组合页深色单状态限定视觉通过，其余窄页与窄窗 Tab 无证据）；**Notes 全流程阻塞**；两处根因（catalog 窄窗绘制、外部前台占用）均未确定。

### 2026-11-14 标准 UI M2 首片与提交（历史补齐）

- `a0cc6d9`（11:25）为标准 UI 组件检查点与 Notes 演示；`5ce24ea`（22:20）新增原生 ScrollArea、RadioGroup 并加固 Popover，共 30 文件。
- 各首片口径：Dialog／AlertDialog 为真实 owned 模态层；Select 为 owned 锚定下拉；Popover 为 owned 非模态浮层；ScrollArea 为 `saVertical` 有限视口；RadioGroup 为 stock `BS_RADIOBUTTON` 受控单值。均只覆盖 Windows 96 DPI 的受限状态。
- 文档事故如实保留：`docs/ui/README.md` 旧 698 行版本在工具 50KB 有界读取后被回写截断，用户明确授权后按已验合同与现存证据重建（**非原文逐字恢复**，旧 sha `58f5bb66…` 不再成立）；损坏副本与缺口记录留在外部索引。
- 切片外推范围（按哈希实查）：`m2-radio-group-result.json` 的 `files` 共 14 项，其中 13 项与当前 `5ce24ea` 字节相同（唯一差异是重建后的 `docs/ui/README.md`），因此 RadioGroup 的 96 DPI 受限验收可外推到该 SHA；`m2-scrollarea-result.json` 的 `files` 有 4 项已变（`src/leaf/ui.nim`、`ui_contract.nim`、`backends/win32/backend.nim`、`docs/ui/README.md`），其入口级 22/0 运行早于 radio 切片，**不能外推**——`5ce24ea` 上 ScrollArea 的直接证据是 radio 批次内的回归套件 runExit 0，没有入口重跑。其余切片各有自己的 96 DPI 受限复验记录，但"每个切片都有记录"不等于"都在本 SHA 上重跑过"。
- RadioGroup 在独立审查指定的三处措辞修正后收口为 `accepted-restricted-96dpi`；该结论只覆盖 96 DPI 受限范围。
- 用户口令授权提交并 push `origin/main`；随后四个 push 工作流的结果由本页 2026-11-15 总览记录。详细切片证据见 `~/.local/state/agent-artifacts/leaf/2026-11-07-shadcn-ui-design/status.md`。

### 2026-11-15 组件目录与 Notes 实窗切片（部分通过，Notes 交互阻塞）

在既有 Windows 11 VM（`leaf-a2-windows`，非提权 Session 1、Defender 实时防护开启、单 96 DPI）复用 5ce24ea 源码实跑：`git archive` 解出 997 文件，叠加本轮 2 个新增测试工具共 999 文件，与本地逐文件 SHA256 一致（0 mismatch）。新增两个测试工具（未提交）：`tests/windows/notes_client.cs`（UIA/键鼠双模式客户端）与 `tests/windows/notes_db_tool.nim`（第二连接锁 + 数据库检查）。

- **构建与身份**：manifest 生成 exit 0；`ui_catalog.exe` 6,655,230 B `1bfc5161…`、`LeafNotes.exe` 3,949,457 B（`leaf build`）`942eb331…`、`leaf.exe` 1,634,420 B `5ac5bebd…`、`notes_db_tool.exe` 430,922 B `4cd581a0…`；全部 exit 0。
- **产物 hash 冲突（保留原始）**：`notes_db_tool.exe` 首次构建为 430,922 B `7b5cac96…`（`slice-1115/build-result.json` 记录的就是这一次），随后按参数校验／输出文件修正源码并重编为 `4cd581a0…`；两者都保留，不以后者覆盖前者的记录。
- **有界诊断（2026-11-15，一次 catalog 目标）**：复用同 hash `ui_catalog.exe`，用保留原 20×25ms 判定的临时诊断副本复现同一 `groups-narrow` 失败；失败瞬间与相隔 1063ms 的第二次只读采样均为 55 个窗口（含 6 个不可见）`updateBool=false`、pending 0，前台 handle 131228 即本应用 root（**无前台争抢**）；两张自然截图字节相同 `d475f68d…`（未用 `RedrawWindow/UpdateWindow`）。该结果只证明**两个采样点**稳定，不宣称区间内无重绘；失败时刻无时间戳，收敛耗时无上界，**根因未知**。应用自然退出 `ExitCode=0`，runner 侧客户端退出码 **unknown**（未补成 1）。catalog 应用启动累计 **3 次**（2 批 + 1 诊断）。
- **manifest 资源**：用 `FindResourceEx(24,1,0)` 读回两个 GUI 产物内嵌 manifest（各 736 B 文本）：均含 `Microsoft.Windows.Common-Controls` v6 与 `PerMonitorV2`；`leaf.exe`（CLI，plain `nim c`）无 manifest，属既有构建差异，不计为缺陷。
- **组件目录（真实键鼠，两批次）**：均 Session 1、非提权、Defender 开；DPI.Window=96。已执行并通过：五页导航、深/浅切换后 EDIT HWND 与字体选区保持、真实键盘输入、Space 勾选/开关、Value 置空触发"名称不能为空。"、保存/取消、进度推进到 100% 后按钮禁用、空态创建、动画加载/卸载、组合组计数、跨页草稿保留；每批留下 **15 张截图**（浅/深/错误/反馈/空态/动画），**窄窗截图 0 张**（诊断批另留 496 宽组合页深色 1 张，限定视觉通过）。两批都在**首个窄窗截图（496 宽组合页 `groups-narrow`）**处失败：`Paint did not settle`（20×25ms 采样窗），点位固定可复现；其后的表单/反馈/空态/动画窄窗截图与 **Tab 切页均未执行**。原因未判定（隐藏/不可见子窗遗留 update region 与客户端采样启发式均未排除，最小采样建议见 status），不当作产品缺陷结论；未追加采样（catalog 累计 3 次应用启动）。
- **Notes（阻塞，已停止重试）**：历史 20 批（14 main + 6 uia）全部失败于前台／键入前置。**2026-11-15 第 5 轮**环境实测（Session 1 非提权、Defender 开、前台为任务控制台、无卡住通知窗）后，前置检查**通过**（一次自有窗激活＋一次 Unicode 输入到自身搜索框并清除）；同一应用继续主流程，已真实通过新建、标题清空后键入、正文两行＋emoji、搜索（正文／emoji／空态／恢复）、收藏切换，但在 `已收藏` 视图显示 `0 份笔记` 时停止——同库只读查询为 `id=5 favorite=1`、`favoritesVisible=3`，UI 与 DB 不一致，**未定性为产品缺陷，交主控裁决**；本轮 5 次应用启动（累计 25，计数不重置），客户端退出码经 Handle-first 模板取得 1。
- **Notes 收藏筛选已定位并最小修复（2026-11-15，headless）**：最小捕获试验证实循环内 `let target = view` 被闭包按同一位置捕获，导航全部落到 `归档`、标签全部落到 `项目`；RED 矩阵复现（nav-all/nav-favorites 均显示 归档/0 份），既有 5 个用例通过，但未覆盖其它导航／标签按钮。修复为 `navAction`/`tagAction` 回调工厂（application.nim +23/−10），GREEN：Notes app 7/7、store 4/4、controls 3/3 全 OK；这是该 headless 批次的结论；后续真实窗口限定复验见下。
- **后续真实窗口限定通过**：修复产品 `bc399c6c…`／EXE `4192e72f…` 在 Windows 96 DPI 浅色入口独立核验通过三视图、三标签、query 跨导航保留、新笔记收藏后 3 份、归档／还原、跨记录草稿与空标题拒绝。新增共享断言后 app 8/8 通过。该结论不覆盖保存成功与重开。
- **保存补验与工具问题（未通过）**：先后遇到保存后未恢复输入焦点、裸命令行参数拆分、执行端误选旧客户端；均保留原始失败，不算产品保存／emoji 缺陷证据。v2 身份预检已实测错误哈希拒绝、正确产物及含空格路径下 same-exe 自检通过；这些只是工具前置。
- **最终停点与累计**：Notes 累计 32 次应用启动，历史额外重试偏差保留。最后一批在新建前 `FOREGROUND_BLOCKED`，当时前台句柄为 0；该批 SessionId／提权状态／桌面活跃状态未记录，原因未知。保存、同库重开、深色、锁步仍未完成；VM 已停止。catalog 累计 3 次，仅 496 宽深色组合页单状态视觉限定通过，绘制等待超时根因仍未知。当前三个验收工具可编译但不在自动 CI 入口内，不能当作端到端全绿。旧基线 206/48 套不覆盖本次新产品改动；待核新 SHA 全量 Actions，现场／安全／资源门仍单列未关闭。
- **安全与资源**：Defender 实时防护始终 true；只读查询 `Get-MpThreatDetection`/`Get-MpThreat` 仍只有 10-31 的 `Trojan:Win32/Bearfoos.A!ml`（`IsActive=false`），本轮产物**无新增检测**；未启动资源追踪目标、未改 DPI/主题/ACL/认证、未安装工具。
- **范围外**：150% DPI、高对比、IME、真实读屏器、触摸未验证；本轮截图未经实现端目视（实现端无图像能力），视觉复核留给独立验收。

### 2026-11-07 Windows PowerShell 零目标回放续验

已在既有 Windows VM 的 PowerShell 5.1.26100.9444 实际执行 `replay.ps1`，直接提取并运行既有 v2 候选的 `Mi-Read`；输入逐文件 SHA256 校验通过。真实 Linux MI 日志回放覆盖自动继续、普通停点身份与标记时序，合成输入覆盖信号和未知停止保留，执行退出0。另以原读取器做负面对照，确认它会错误上报2个自动继续停点；候选对重叠停止及原生采集器错误均按预期拒绝，SIGSEGV 保留给严格前端判断。

这是 SSH Session0 的离线 PowerShell 协议回放，不是交互 Session1／Windows GDB 活体时序或产品资源回归；本轮0 C/link、0诊断目标，累计仍9次C/link／11目标。前后防护开启。首次内嵌完整脚本超过宿主命令行长度限制，未执行远端脚本；改用文件传输后通过，首次失败日志保留。脚本、输入hash及原始输出在 `target/verification/resource-followup-20261107/`，guest输入位于 `C:\LeafTests\runs\region-replay-followup-1107`。结束后确认无运行中的 Leaf 任务、GDB／GDIView／诊断目标及编译器；VM 正常关闭并核实 exited／PID0。实际单目标追踪仍等待本轮单独授权，资源门继续未关闭。

### 2026-11-07 GDB 停点事件顺序离线定位

本机 Linux GDB 17.2 的临时微型 C 程序复现了本次采集器错误：`silent` 命令列表先发裸 `*stopped`，再输出命令结果；即使列表随后自动 `continue`，也会先通知停止。去掉 `silent` 可保留 breakpoint/thread 信息，但仍必须等待列表完成，单独去掉它不足以修复。原 Windows 日志在首个裸通知即中止，因此缺少 LEAF 标记不能证明原生命令未执行。

在 `target/verification/scaffold-layout-20261107/mi-order/` 保存四组真实 Linux MI 日志、复现程序、回放检查及 `region-native-controller-v2-unrun.ps1` 候选。候选取消命令列表的 `silent`，将停止暂存至下一个提示符，期间出现 running 则取消暂存；仍保留异常信号与未知停点供原严格校验拒绝。回放旧即时入队逻辑失败，修正后的协议模型通过真实普通停止／自动继续、标记顺序及异常保留检查。`replay.ps1` 直接提取候选 Mi-Read 进行零目标回放，已准备但本机缺少 pwsh，尚未执行；不能将 Python 模型通过当作 PowerShell 或 Windows GDB 10.2 通过。

本轮没有启动 Windows VM 或新增 Windows 诊断目标；累计资源探针仍为9次 C/link、11个目标进程。原候选与失败证据未覆盖，资源预算／归属问题继续未解决。下一步先在 PowerShell 做零目标回放，再依既有授权边界决定是否运行实际 Windows 目标；不放宽120秒、6000停点或512创建调用上限。

### 2026-11-07 续接核查与剩余工作

当前 HEAD 实查为 `4359d20`；动态布局三份产品文件及新增布局测试仍在工作区，不能按 HEAD 推断已包含。续接已用仓库现存 SDK 的 Nim 2.2.6 编译并执行 `test_scaffold_layout.nim`，7 项通过、运行退出 0。首次执行因子编译器未设置 `NIM` 失败，显式指定同一编译器后通过；这是环境定位问题，不是新的产品 RED。该结果仅验证共享布局规则，不关闭 Windows 原生视觉或独立验收。

续补测试覆盖：Linux 探针此前仅采用 Windows shell 样式，任务列表仍走普通分支；增加 `task_list` 存在及类型断言后实际失败。现仅在生成测试副本选择 Windows 虚拟列表分支，未给 Linux 全局定义 Windows 平台。新增整页非空 viewport 的宽度、右边界和非零高度断言，覆盖 960→584→960；首轮宽度0失败来自夹具把虚拟列表测量为0，而实际 `Win32Backend.measureControl` 返回 available.width。夹具对齐后7项全通过，产品三份布局文件未因此追加修改。这是测试覆盖修正，不是新 Windows 产品缺陷／修复证据；独立审查会话已不在活动 agent 列表且没有取回结论，不计为独立验收。原始失败与最终日志、相关输入 SHA256 保存在 `target/verification/scaffold-layout-20261107/`。真实 HWND／滚动／系统字体仍须 Windows 验证。

按实际缺口继续推进，不重复扩充已通过局部测试的计数：

| 优先项 | 当前证据与缺口 | 完成所需证据 |
| --- | --- | --- |
| Windows 动态布局收口 | 空首页、长任务／草稿、Note 编辑器已修；共享布局7项通过；既有原生自测见下节 | 冻结最终输入后的独立功能／视觉复核，覆盖浅深及系统主题，保留真实应用正常退出与持久化结果 |
| 资源性能根因 | cold USER/GDI 预算仍失败；逐调用 MI 路线停止；原生命令列表候选仅零目标通过 | 在既有停止边界及运行授权内取得完整建窗／关窗生命周期，定位对象归属后再决定产品修复；不得直接释放未知 Region 或调宽预算 |
| 统一主题完整验收 | `native_theme.nim` 已提供共享语义色板／尺寸，原生控件及 scaffold 已接入；局部三主题通过 | 同一最终输入下的表单、列表、导航、错误／禁用／焦点状态矩阵；高对比、真实 IME 与多 DPI 现场证据单列 |
| 最终交付 | 历史在线 beta 与本地候选不同；安全检测判定未核实 | 官方检测结论、最终源码身份、对应共享／Windows CI、生成／打包／搬迁链路；不可用旧 SHA 的绿灯代替 |

现场缺少的物理输入、混合 DPI、辅助技术不能由 headless 回归补齐。现有资源追踪单目标授权已消费，后续实际目标运行不得根据旧批准自动追加。此核查没有运行 Windows 目标、修改系统设置、提交或发布，也未将任何上述未关闭项改为通过。

### 2026-11-07 独立代码审查

独立 reviewer 已只读检查当前三份布局产品增量与新增回归，以及共享 layoutTree／Win32 测量语义，未发现新增 Critical／Important／Minor 问题；主控已读取完整报告。报告存于 `target/verification/scaffold-layout-20261107/independent-code-review.md`。仅关闭本次代码审查缺口，不关闭独立功能／视觉验收：固定字符度量不模拟系统字体或clip，Linux Note仍走普通列表，多字段／极矮窗口／无空格长词等未获本片证明。Android分支静态保持原行为。官方 `scripts/test.nim` 完整共享回归已单次执行结束，退出0，runner报告180套；日志1454项OK、0项FAILED、5项SKIPPED（逐项核查均因本机缺少pwsh；Git与OpenSSL命令存在。未执行的5项为PowerShell路径别名、错误日志、Git目录布局、真实CA拒绝、Git发现优先级；不能称全部用例执行）。这不是Windows全套或新SHA CI；对应日志 `target/verification/scaffold-layout-20261107/full-shared.log`。

### 2026-11-07 原生命令列表单次实跑失败

用户在阻塞说明后明确要求继续，按此前提出的最多1目标／120秒／0编译方案运行 `region-native-live-1107`；候选hash仍为 `aad4a238…`，目标仍为 `30144d13…` 的548源归档。非提权Session1、防护前置true、无重叠任务，实际0编译／1目标PID6268，仅取得beforeHost对象0快照。首次DestroyWindow入口命令列表断点后原始MI返回裸 `*stopped`，控制器报 `Unexpected inferior stop *stopped`，未取得API返回配对、afterHost或afterClose，runner exit1。不是超时，也不证明产品根因或追踪方案性能。

目标被调试器清理中止，targetNaturalExit=false、targetExit=null；GDB／GDIView exit0不当目标成功。累计资源台账为9次C/link／11目标；本次单目标额度已用完，不追加第二次。原始证据保存在持久环境 `shared/evidence/region-native-live-1107/`；后续先离线分析MI及stderr，不能把零目标检查通过当活体追踪通过。

### 2026-11-07 原生证据独立复核结论

独立审查者逐张查看两批全部17张PNG，核对结果／脚本／stdout／stderr、三产品文件与新测试的当前／冻结／manifest身份、三EXE及四数据库；限定范围通过，未发现阻断产品缺陷。主控已读取完整报告并保存为 `target/verification/scaffold-layout-20261107/independent-native-evidence-review.md`。这是独立离线证据复核，未启动VM或亲自重跑；不将原批次exit1改写为整批通过。

本次覆盖初始空首页几何及单字段Note三主题96 DPI的编辑器、校验、长标题列表／详情、取消后跨记录编辑、保存／重开。Note Delete仅检查可见性，未执行删除；Home长草稿／长任务不在这17图内。主控另核旧 `source-manifest-note.json` 全部src与当前一致，旧 `source-manifest-final.json` 仅Note编辑器生成器不同，可按依赖范围衔接此前Home证据，不冒称单快照全场景重跑。完整主题矩阵、真实IME／高DPI／辅助技术、冷资源预算、安全检测判定及最终SHA CI继续未完成。

### 2026-11-07 Windows 三主题动态布局补验

- 当前866文件冻结输入在非提权Session 1执行布局7项、主题3项，两个测试进程退出0；真实CLI生成App与Note后分别构建浅色、深色、系统主题。首次批次 `layout-themes-1107` 因系统主题宽窗重开时固定要求标题高于28px而失败，保留runner exit1；实际标题宽624px、可用708px、高15px，完整单行显示，不是裁剪缺陷。
- `layout-system-reopen-1107` 复用同一系统EXE（SHA256 `c47ec1de484a1c25be0da84423f9a641471f879a1a136ab76cbe4cb653ac006e`），校验hash后使用原数据库副本，0编译／1目标补验。保持行边界和操作间距断言，改为比较同字体宽窄高度：15→30px；宽窄截图及正常关闭通过，runner exit0。原批次失败不回写为通过。
- 两批合计7次应用自然退出0，无强停；原三数据库 integrity_check=ok、各两条预期Note且tasks为空。17张实际截图（含原失败图与补验两图）已由实现者查看，输入、错误提示、长标题、详情及操作按钮可见；这是96 DPI开发视觉检查，不是独立验收／高DPI／真实IME或完整主题矩阵。
- VM启动首次防护false时未运行目标，只读复查true后才启动验证；补验前后及最终检查防护true，最终Leaf任务与相关应用／编译器均无残留。原始证据在持久环境 `shared/evidence/layout-themes-1107/` 和 `shared/evidence/layout-system-reopen-1107/`；本地冻结包及脚本在 `target/verification/scaffold-layout-20261107/windows/`。未追加资源追踪、提交或发布；旧安全检测结论、资源预算及完整CI仍未关闭。

### 2026-11-01 动态内容与窄窗口（自测通过，独立验收阻塞）

- 新回归实际生成应用与 Note，并调用共享布局引擎：首轮五项测试在旧两份模板上为3失败／2通过，覆盖空首页分配不足、长标题把 Delete 推出任务行及长草稿把 Add 推出表单。搜索恢复与编辑取消切换原本已通过，不冒称全部都是产品 RED。早期夹具编译、字段及超出模型长度限制的失败另存。
- 首轮修复只改 `home_list.nim`、`home_index.nim`：桌面横向任务行／表单填满可用宽度，标题及输入用现有 `width: full` 参与剩余宽度分配，不再叠加固有主轴宽度；不改共享布局算法或 Win32 后端。Android 分支保持原布局；Linux 仅共享 headless 行为，不新增 GUI 支持。
- 首轮 Linux 受影响9套96项通过（模板依赖的六套已按最终版本执行，另三套57项仅依赖未变布局模块，沿用此前结果）；Windows 非提权 Session 1 的最终新生成物布局5项、主题3项通过，复用无模板依赖的共享布局38项，组合覆盖3套46项，不称最终快照一次全跑。新测试使用确定性测量验证分配规则，不冒充系统字体或像素验收；实际原生入口另外执行如下。
- 首批原生动态流程虽退出0，但实现者逐图发现空首页输入仍缩成窄条；原几何断言只要求大于零，不能判完整视觉通过。补整页五项测试中的 empty-home 后真实失败，再给外层首页填充宽度；最终 native 脚本要求表单宽度等于 clientWidth−228、输入宽度等于表单宽度−104。原图／收据／失败保留，不回写首批为完整通过。
- 首轮最终冻结866文件重建真实 CLI、生成 App／Note并构建浅色应用，96 DPI VM 上实际鼠标／SendKeys完成初始空态、300字符草稿、600px窄窗口、含中文长标题换行、恢复宽度、搜索空态／恢复／删除后首页、Note取消编辑后切换另一条并保存、关闭重开读回。两个最终应用进程均自然退出0、无强停；七张最终实际截图由实现者查看，文字与 Add／Delete 可见，属于开发自测视觉，不是独立验收。关闭后数据库 integrity_check=ok、tasks为空、两条Note分别为 first note／saved second；产物与数据库 hash一致，防护前后均开启。
- 续补 Note 边界：空编辑器仅200px而非页面宽度的真实 RED，给 `scaffold_model_pages.nim` 的编辑器外层非 Android 分支补 `width: full`。新增编辑器宽窄／长短／必填纠错及长 Note 列表／详情／改短回归，共7项。Linux 探针显式使用生成 shell 的实际 Windows 样式，避免把 GTK 的 `min_width: 0` 当作共享 native 引擎能力；原夹具详情越界不是 Windows 产品 RED，已保留，纠正后长内容原本通过。
- 当前组合覆盖 Linux 9套98项（本轮重跑模板依赖6套41项，复用未变布局模块3套57项）；Windows 3套48项（本轮布局7、主题3，复用无模板依赖共享布局38），均为开发影响范围证据而非全仓／新快照全跑。新866文件快照构建真实 CLI／生成 App＋Note，按 README 在入口显式选择浅／深主题；两主题分别实测空编辑器、600px窄窗／356px输入、必填报错、长标题列表／详情换行、取消后跨记录编辑保存及关闭重开。10张实际截图均由开发者查看，两数据库完整／各两条预期Note、tasks为空、产物hash一致；四次应用自然退出0，无强停，防护始终开启。仅这组动态场景补了深色，不覆盖完整主题矩阵。
- 当前缺少可保持所选模型的 Codex 原生子 Agent 入口，未改走 Pi 子 Agent／Paseo跨通道。故本片**独立验收阻塞／未完成**，不是整体通过；全量测试、新 SHA CI、完整主题矩阵／系统主题、高 DPI、真实 IME／物理输入与资源门均不由本片关闭。无提交／推送／发布，微软检测继续独立等待。
- 证据复用 `~/.local/state/agent-artifacts/leaf/2026-10-31-win32-performance/` 的唯一 `status.md` 与 `desktop-validation/evidence-index.json`；本片日志、最终测试的旧模板对照及冻结输入在 `windows-usability/dynamic-layout/`，原生原始批次为 `dynamic-layout-1101` 、`dynamic-layout-final-1101` 与本轮 `note-layout-1101`。

### 2026-11-01 冷资源控制器续查（仅前端检查，根因未定位）

- 旧对象级追踪的120秒超时阻断了关窗后采样，本轮没有重开裸 API／总计数矩阵，也未运行被隔离样本。仅形成批量读取／减少重复栈查询的未运行控制器，现成 GDB 的12项零目标检查通过，0编译／0被调试目标；不能据此宣称完整追踪成功或 Region 归属已证。
- 随后用户批准上述一次目标，`region-mi-batch-live-1101` 实际0编译／1目标，1157记录／577组线程与返回SP匹配，但120014ms触发明确总时限，仍缺关窗快照／最终计数与生命周期，目标被调试器中止、退出码未知。runner exit1，不把GDB exit0或任务Ready／0冒称通过；累计资源台账9编译／10目标，原cold失败仍未定位。
- 当前逐调用MI追踪路线停止，不追加第二目标、扩时或再做同策略微调。后续按用户继续要求改为GDB原生命令列表在调试器内记账并继续，仅新返回地址和原三边界回主控；完整候选已生成但未实跑。Linux GDB17.2核心12项、现有Windows GDB10.2核心12项＋实际MI前端7项零目标检查通过，覆盖完整64位、嵌套／线程／SP／PC配对、上限及命令列表仅绑定；仍未验证真实停点／自动继续时序／完整性能。启动防护false时停工具，只读复查true后才测，全程未改安全设置。0新增目标／0 C-link，累计9／10不变；既有产品回归项数不增加，资源门仍FAIL。细节见 `docs/windows-acceptance.md`，原始失败、输入hash及限制链接入原唯一证据索引。没有修改产品或测试，也未放宽预算；动态布局独立验收、安全交付和全量 CI 仍未完成。

### 2026-11-01 资源编译器诊断修复（未提交／未发布）

- `doctor` 原先只检查 GCC 同目录的 `windres`，而实际构建允许从 `PATH` 回退查找，因此独立安装资源编译器时会误报缺失。现在两处共用查找逻辑，保持同目录优先；找不到时仍为 `null`，不改变平台可用性字段或自动安装工具。
- 新回归用真实子进程执行版本选择夹具，覆盖 PATH 回退、同目录优先和确实缺失；夹具不是实际编译器。旧代码在 PATH 回退场景失败，修复后 Linux 新增3项、现有资源编译5项及诊断10项通过。独立复核指出初版优先级夹具的 PATH 顺序不能区分错误实现，已将另一份工具放在 PATH 前面，并在 Linux／Windows 补测最终3项。
- Windows 同产品字节下三套共14项通过：最终诊断3项、资源编译4项、工具链7项。资源套件实际构建 PE、运行核对 PMv2 上下文，再通过资源 API 读取并校验嵌入清单；非高 DPI／混屏视觉验收。两批均非提权 Session 1，编译运行和外层控制器退出0、防护前后开启、无强停；首批资源／工具链结果按不变产品字节复用，最终诊断替换初版3项，不重复累加。冻结源码、真实产物 hash 和原始结果已独立核验；没有全项目 CI 或发布。
- 原始失败、冻结输入和结果复用原台账 `windows-usability/doctor-windres/`；微软样本判定仍独立等待。

### 工具链相对路径修复（未提交／未发布）

- 从项目子目录执行 CLI 时，`NIM` 与 `LEAF_LIBRARY` 的相对路径原先在调用目录校验后原样传给编译子进程；子进程进入项目根目录后，可能找不到源码或工具。现在校验后按调用目录固定为绝对路径，普通应用与数据库维护程序复用该解析；显式覆盖优先级、无效路径拒绝和平台选择不变。
- 旧实现的路径回归有4个断言失败；完整隔离输入下，真实应用及维护程序分别报 `cannot open file: leaf`／`leaf/core`。修复后的 Linux SDK、原生工具链与诊断三套共22项通过，包括中文、空格、`$` 目录、子目录 `--check` 和维护程序编译执行。Windows 同源 SDK／工具链两套12项通过，非提权 Session 1、两次编译运行退出0、防护前后开启、无强停；冻结源码与两份 EXE hash 均已独立核验。本片属于 headless 工具链回归，不代表 Windows GUI 或全项目 CI 通过。
- 测试包装失败单列：首批 `Start-Process` 未取得退出码，按失败保留；第二批已使用显式进程对象取得两次退出0。第二批外层控制器仅接受 `observations-collected`，而脚本报告 `passed`，因此控制器退出1，另有未创建 transcript 的取回报错；逐进程 stdout／stderr、结构化退出码及完整证据目录均成功保存。独立复核认可内部测试结果，不把外层 runner 写为全绿，不重跑已确认通过的用例。
- 证据沿用原台账的 `windows-usability/relative-toolchain/`；微软检测复核继续独立等待，不因此重跑被隔离样本。

### 后续搜索布局修复：交互观察通过，安全检测未澄清

- **实现**：Windows 生成模板中的主内容区与搜索页都明确填满可用宽度。主内容区作为横向布局的填充项，避免非空列表的首选宽度撑出右边界；搜索页在纵向容器内填满横向宽度，避免空态缩窄。仅修改 `shell.nim`、`home_search.nim` 的 Windows 分支，Android 与其他平台分支保持原值。
- **失败保留**：首轮 `search-width-final-1031` 只补搜索页，初始空态732px正确，但有结果时实际 HWND 为912px、预期732px，被父区域裁剪；进程自然退出0。旧图像中的可见宽度不能替代实际 HWND 宽度，此失败推动补齐主内容区约束。
- **最终交互观察**：`search-width-v2-1031` 从864文件冻结输入重建真正生成器并生成应用，现有 `test_scaffold_theme.nim` 三项通过。三主题共18项实际宽度与 `clientWidth−228` 全部一致：正常窗口732px，收窄窗口516px，恢复后732px；包括初始空态、匹配、不匹配、调整窗口尺寸、恢复结果与删除空态。三个应用均自然退出0、stderr空、无强停；三份数据库完整且删除后任务为空。12张目标截图已独立查看，搜索输入与列表区域符合结果；部分浅色截图右下角有 OneDrive 通知，不作为整窗无外部遮挡的成品图。此处是96 DPI窗口尺寸变化，不是高 DPI 验收。
- **交付阻塞**：系统主题完成交互后，`Get-FileHash` 报文件被安全软件拦截，随后 SCP 也无法读取该 EXE，批次整体 `stage=failed`。主控一次只读检测查询记录 `Trojan:Win32/Bearfoos.A!ml`，目标仅为该批次 `system.exe`；检测已采取动作且非活跃。不能凭自行编译或 `DidThreatExecute=false` 判定误报、无风险或未启动。该批系统主题缺最终 EXE hash／文件，只有交互、图像与数据库观察；浅／深色 EXE 身份已独立核验。该批停止时未恢复隔离文件、改名重建绕过、关闭保护或对外提交样本。
- **已授权安全复核续接**：用户随后明确授权处理该样本并向 Microsoft 提交。使用已安装且签名有效的官方 `MpCmdRun -Restore -FilePath ... -Path ...`，仅将此项恢复到独立目录，保留原隔离项；实时防护始终开启，本轮不执行样本。恢复退出0，Windows／宿主两端 SHA256 均为 `3705ec1261f9ccda48cdee5a4be39eb26431f1096bb92395a0b2c4f615bddcb6`，文件3,573,212字节、x64 PE，补齐隔离产物身份。按官方提交要求准备仅含该样本的加密 ZIP（密码 `infected`）和英文说明。代理实际浏览器选择官方 Software developer 入口后曾受账号登录阻塞；用户随后自行提交并提供编号 `a47815f1-90a7-404b-b797-2bdb58756e50`。当前按用户报告记录为**已提交、等待微软判定**，尚未独立读取该编号下的文件明细或门户结果。材料与完整恢复原始日志在 `windows-usability/search-width/security-review/`；恢复成功或取得编号均不等于检测误报或应用安全。
- **证据与范围**：源码、日志、宽度、图像、数据库及浅／深色 EXE 已独立只读复核，未独立重跑。原 Win32 三源未变，沿用此前27套／199项证据；新增两模板仅按本轮受影响范围复验，不称新提交的全项目 CI。原始两批证据及失败保留在持久 Windows 环境，最新材料在原台账 `windows-usability/search-width/`。产物身份已从隔离样本补齐，用户已提供官方提交编号，仍须等待微软判定才能关闭本轮安全交付门；代码尚未提交／发布。

### Windows 实际使用链路与鼠标卡死修复

- **失败与根因**：当前已发布 SDK 生成应用后，搜索非空→空→恢复，再点击任务 Delete，数据库未删除且正常关闭10秒无响应。最小复现确认点击前窗口响应正常、点击后失去响应；有界日志定位到 `IsDialogMessage` 中的控件遍历，早于鼠标分发与焦点通知。已有 `WM_SETFOCUS`／`WM_KILLFOCUS` 同步来不及准备列表的递归遍历。
- **实现**：Host 内部桥接增加可选的原生焦点遍历同步。鼠标按下／双击先按目标窗口准备列表遍历，再交给真实 `IsDialogMessage`；完整分发结束后按实际焦点恢复，即使点击被忽略也不长期改变 viewport 的键盘入口。保留原生 Tab／方向键与业务事件调度，不永久启用列表递归，也不绕过 Windows 对话框处理。
- **实际应用限定通过**：`windows-sdk-candidate-1031` 使用原 SDK 加三份修复源文件，生成应用与 Note。真实鼠标／SendKeys 验证任务增删、完成与隐藏、搜索匹配／不匹配负控，Note 空值拒绝、详情、编辑、取消、删除与重建，关闭重开保留数据。默认 `leaf pack` 成功；将原源码／SDK 目录改名、清除编译器 PATH，从无关工作目录启动解压包，仍可编辑并重开读回。随后移除 `LEAF_DATABASE_PATH`，真实用户 AppData 新建数据库并重开读回成功。
- **独立证据**：六个应用进程自然退出0、无强停，八张实际截图独立查看；四份 SQLite 快照均完整且记录正确。独立比较原 SDK 的630个文件，唯一变化为三份修复源，与工作区逐字节一致；包 CRC、内外 EXE hash及 x64 PE 核验通过。验收者只读复核原始运行，没有独立重跑。结论属于未发布候选，不能回写为原 SDK 已修好。
- **回归**：新增 `test_win32_list_mouse.nim`。最终同字节测试在旧实现上退出1（unsafe=1、routed=0），在修复后通过（unsafe=0、routed=1、目标获得焦点），随后恢复外部输入焦点及遍历状态。测试安全拒绝进入已确认的无限循环；实际点击及数据效果由上述桌面链路验证。官方 runner 在同一产品／测试候选上累计执行全部27套／199项，0 FAILED、0 SKIPPED，包含键盘、导航、滚轮、资源生命周期及工具链。输入快照先后遗漏示例和根 LICENSE，前两批 runner 退出1，分别已通过2套／26项、24套／170项；随后改为完整 Git 文件清单，仅补跑最后工具链1套／3项成功，未将失败批次改写为单次全绿。早期 manifest、列表物化、模拟点击夹具问题及原应用强停记录均保留。
- **保留边界**：本轮实用链路是浅色／96 DPI／非提权 Windows VM；未把它外推为三主题全部 CRUD、真实中文 IME、高 DPI／混屏、完整辅助技术或资源预算通过。当时记录的搜索空态缩窄已在上述后续切片修正，其新安全检测阻塞另列。原资源诊断止损保持，不新增该类目标。

原始证据为持久 Windows 环境 `shared/evidence/windows-sdk-candidate-1031/`、`windows-final-regression-1031/`、`windows-regression-resume-1031/` 及 `windows-toolchain-final-1031/`；连续状态仍复用布局优化台账，脚本、最终输入和已验证示例包保存在其 `windows-usability/` 子目录。本轮是 Win32 修复的开发验收，未执行新提交的全项目 CI，也未提交／推送／发布。

### 已交付基线与自动化

- 已交付 `main` 产品基线：`8b683ca188f74f512b1bc8a0857342adef8a316d`，包含列表滚动与部分行裁剪修复、按需 120Hz 帧时钟，以及减少重复布局／原生几何设置的优化。
- 同 SHA 四条工作流、11 个 job 全部 success：
  [共享 Runtime／Windows 原生](https://github.com/SatoriTours/Leaf/actions/runs/41184027559)、
  [Windows SDK](https://github.com/SatoriTours/Leaf/actions/runs/41184027560)、
  [Model 三平台](https://github.com/SatoriTours/Leaf/actions/runs/41184027603)、
  [数据库三平台](https://github.com/SatoriTours/Leaf/actions/runs/41184027549)。
- 最终交付记录统计共享 runner 178 套／1449 项 OK、Windows runner 26 套／198 项 OK，均无 FAILED；不是把 Model／数据库／SDK 所有测试项相加后的总数。同 SHA 自动化直接复用，不为现场补验重复执行。
- 滚动 beta SDK `beta.8b683ca188f7` 及原生示例包已留存 ZIP CRC、SHA256、SDK commit 与 x64 PE 校验记录。旧 `7544d87` 的 Windows 失败及 `8b683ca` 的测试夹具修正均保留；历史失败不改写为成功。
- 自动化通过不代表所有 `probe_*.nim`、现场输入、视觉、资源预算或全平台矩阵通过。

### 功能与验收边界

| 模块 | 当前实现与证据 | 尚未关闭 |
| --- | --- | --- |
| 组件与状态 | 编译期 DSL、候选接受／拒绝、局部更新、生命周期、路由、后台任务 | 不据共享测试推导所有平台行为 |
| Win32 应用链路 | 原生表单、虚拟列表、导航、SQLite Model／迁移、CRUD 脚手架、SDK 与打包；三主题部分滚动独立视觉已补齐 | 完整 T2/T3/M4、真实输入矩阵仍缺证据 |
| 原生主题 | 浅／深／系统主题已用于表单、列表及生成应用；三主题表单、列表及生成应用关键流程已有独立续验 | 整套 App 风格及独立功能／视觉矩阵；ComboBox 无当前使用需求，后置 |
| Canvas 与动画 | 绘图、命中、拖动、键盘、tween／transition、隐藏／最小化暂停与实验室 | 逐图元辅助技术、硬件 GPU／故障、高 DPI、动态视觉／参考视频 |
| 按需帧时钟 | 120Hz monotonic deadline、高精度 one-shot timer；空闲／隐藏停钟，慢帧不追赶 | 实际显示 FPS、10k／120Hz、降低总 CPU 均未证明 |
| 布局优化 | 固定双轴叶子部分内容更新跳过布局；减少重复位置／区域／显隐设置；测量缓存扩大 | 固定叶子合成负载已测得限定收益；真实业务负载、高 DPI 及自动尺寸局部子树重排等仍未覆盖 |
| 性能采集 | 正式 Canvas JSON／CSV 基线、固定工作量诊断、CPU 阶段探针 | 长期留存、可推广回归阈值与 GPU／显示时间 |

Canvas 既有真实入口证据主要限定于 **Windows VM、非提权 Session 1、96 DPI、显式 software**。系统输入自动化不等于物理输入；静态截图不证明动画连续性或显示 FPS；主题与 Canvas 的验收范围分别判断。

### 性能结论

- 10 月 29 日同会话 properties-10000 配对观察 p95 中位数下降 **22.88%**；该批正式 properties／geometry 10k CPU 侧 wall p95 为 **22.4941／19.9402 ms**，超过 16.667 ms，不能宣称稳定 60 FPS。这不是最新布局改动的重新测量。
- 10 月 30 日轻量入口（1 个移动圆＋原生文本）更新／成功绘制吞吐约 **34.98→120.62 次／秒**；不是屏幕呈现 FPS。总 CPU 消耗下降未成立。
- brush、deferred-transform 与 whole-scene 合批候选未证明端到端收益，均已撤回；当前保留已验收产品改动与诊断工具，不把调用次数减少当作性能提速。方法、数据和限制见[Canvas 性能](../benchmarks/CANVAS_PERFORMANCE.md)。

### 2026-10-31 布局优化的桌面配对诊断（限定独立通过）

同一 Windows VM／非提权 Session 1，以 Release／ORC 和同一工具链构建优化前 `a1e7440` 与最终 `8b683ca`。负载是 **1000 个 80×1 DIP 固定叶子、每次改变前 10 个文本，整根 managed refresh**；每进程 30 次预热＋120 次采样，固定 A1/B1/B2/A2/A3/B3 顺序，各版三独立进程。全部六进程自然退出 0，720 条样本完整，每进程最终十个原生文本均核对正确；采样段布局次数由 120 降为 0。

| 指标（各进程统计值的中位数） | 优化前 | 优化后 | 观察变化 |
| --- | --- | --- | --- |
| 提交耗时 p95（最近秩） | 284.6441 ms | 35.6393 ms | −87.48% |
| 提交＋队列消息分发耗时 p95 | 287.1184 ms | 37.3951 ms | −86.98% |
| 120 次采样累计进程 CPU | 22781.25 ms | 2890.625 ms | −87.31% |

独立验收已从原始样本重算统计，并核对两版 Git blob、同字节诊断、manifest、实际 EXE hash 与退出记录。**这是合成固定叶子负载的整包改动观察，不是普通业务 UI 或 Canvas 正式基线，也不是显示 FPS、120Hz 达标或某一微优化的独立归因。** 三进程离散显著：新版消息分发口径 p95 为 22.17–47.61 ms，不制定通用回归阈值。采样排除启动／关闭，累计 CPU 来自 GetProcessTimes，不等于利用率。

首两次临时诊断编译失败（模块同名、tuple JSON 序列化）保留；未启动测量目标。修正后先完成本地 Windows 目标静态检查，再执行上述有效批次。原始批次 `layout-paired-v3-1031`，分析与续验记录复用最新布局证据目录。

### 2026-10-31 表单、列表与生成应用现场续验（限定独立通过）

最终产品 `8b683ca` 的三主题表单重新编译并完成真实键鼠空值拒绝、纠错保存、通知 dirty／恢复及正常退出；独立核对原始证据、三个 EXE hash 和六张正常／错误截图，通过 96 DPI 静态视觉切片。

三主题真实列表示例均通过原生滑块拖动、上下部分行裁剪和返顶：每主题初始／部分滚动／返顶分别 48／64／48 项原生区域，独立按 viewport 交集重算；九张截图已独立实际查看。三个进程自然退出 0、无超时／强停／遗留目标；关闭后 SQLite 只读核验 integrity_check=ok、编辑记录 0。**当前版本的列表部分滚动独立视觉门已关闭**，不关闭完整 T2/T3/M4 或资源／物理输入门。

三主题表单／列表结果分别对应持久证据批次 `desktop-forms-1031`、`desktop-list-{light,dark,system}-1031`；主控也查看关键截图。深色列表的系统滚动条／checkbox 仍保留系统外观，不能宣称完整统一皮肤。真实生成应用三主题的本轮限定独立验收已通过：添加任务、搜索页输入后呈现匹配项、设置／Notes 导航、空值拒绝与纠错保存；三进程正常退出，关闭后 SQLite 仅有预期任务与 Note，完整性正常。九张生成应用截图已独立实际查看，三个 EXE hash 与数据库内容已独立复核；不将这一流程称为完整搜索筛选或 CRUD 全矩阵。生成应用批次为 `desktop-scaffold-v2-1031`；首批包装器参数拼接失败保留，零目标确认根因后修正，不归为框架缺陷。

### 下一步与未关闭项

2026-11-15 复核后的顺序（每项都以可核实证据收口，不按旧绿灯外推）：

1. **三平台必需门**：两个 `macos-14` job 未获 runner 即取消、原因未确定（相邻 `a0cc6d9` 复发同一形态）；需仓库所有者从平台侧（容量／分钟额度／组织策略）核查后重跑 Model／数据库两条工作流。本任务不自行 rerun／dispatch，不以 ubuntu／windows 绿灯替代，也不诊断额度或账单。
2. **Notes 与组件目录的当前 SHA 实窗验收**：按[入口验收清单](#入口验收清单2026-11-15)在既有 Windows 96 DPI 环境执行。Notes 入口没有 Windows 实窗／UIA 客户端是明确缺口，需先补客户端或如实记为手工证据。
3. **真实业务负载与显示性能**：固定叶子诊断已证明本场景收益；后续需要有代表性的业务布局／交互及实际显示测量，才能判断端到端体验和 FPS。自动尺寸／动态内容不由该诊断覆盖，不重复已通过的六进程批次。
4. **既有功能收口**：三主题表单、列表部分滚动及生成应用关键流程均限定独立通过；后续只补尚缺范围。真实中文 IME、物理混屏／键鼠、屏幕阅读器、高对比及高 DPI 缺证据时单列未完成，不扩成新组件开发。
5. **资源可靠性**：原 cold USER4>3／GDI10>2 预算失败仍未关闭；对象级观察见到额外 Region，但创建栈、归属和释放责任尚未证明。既有诊断止损继续有效，不新增资源追踪目标。详见[资源与现场门复核](windows-acceptance.md#2026-10-29-资源与现场门复核)。
6. **安全交付门**：Defender `Trojan:Win32/Bearfoos.A!ml` 判定仍等微软回复（编号由用户提供），本任务无门户读取授权；恢复样本与提交材料保留，不执行样本、不关闭防护。
7. **高负载性能路线**：先完成当前补验，再按测量结果决定新的绘制架构取舍；没有新增 renderer、合批方案或万对象性能达标承诺。

该阶段的 Windows 和 Android 验收按下方历史批次记录。现有平台入口见[源码开发](development.md#构建与运行)，监听支持见[桌面开发监听](development.md#桌面开发监听)。

最新布局交付及本轮续验统一复用 `~/.local/state/agent-artifacts/leaf/2026-10-31-win32-performance/status.md` 与 `delivery-verification.json`；此前 Canvas／列表证据仍在 `2026-10-26-graphics-api-design/implementation/canvas-input-next-integration.md`。详细证据边界见[验证范围](verification.md)。

## 本次提交代码（2026-10-29）

用户已授权在当前 `wks_ed305ebf72040848`／local checkout／`main` 提交本任务九个文件并推送已核实的 `SatoriTours/Leaf` 默认主分支；不新建分支／空间、不打版本 Tag。当前仅此一份 checkout，无其他本任务关联 worktree 待整合。产品／测试输入沿用独立复核的615文件冻结快照；文档仅补当前交付状态。全量自动化交给新 SHA 的四条 push 工作流：共享 Runtime／Windows 官方 runner（动态扫描当前25套）、Model 三平台、数据库三平台及 Windows SDK 构建／安装／重定位。已有同输入局部及系统交互证据直接复用，不重开 VM；CI 不替代尚缺的独立视觉。

本轮最终提交、Actions、构建产物与空间保留原因统一记录在证据索引同目录 `partial-scroll/code-delivery.json`。该记录以最终 SHA 的实际结果为准；提交／CI 成功不关闭资源、10k性能、独立视觉及其他现场门，未满足归档条件时保留当前空间。

## 列表滚动与裁剪修复（2026-10-29）：功能／代码独立通过，视觉验收阻塞

- **原生鼠标入口**：`STATIC` 视口的滚动条命中先为 `HTTRANSPARENT=-1`；仅 `SS_NOTIFY` 的候选返回 `HTCLIENT=1`，已撤销。单独修正 `WM_NCHITTEST` 后 hit=7，但真实输入观察证明 `WM_NCLBUTTONDOWN` 到达后立即返回、无捕获／`WM_VSCROLL`。最终两个非客户区入口均委托 `DefWindowProcW`，保留唯一滚动意图处理；同一新增原生下箭头回归从 intent0／run1 变为 intent96／run0。
- **真实部分滚动揭出的裁剪缺陷**：恢复系统拖动后，7px 恰落在整行边界；1px 才覆盖上下两侧 partial，并复现子树区域11项失败。负坐标半像素下单独 round(parent-local) 与 viewport region 相差1px；完全离屏区域的反序坐标又被 `CreateRectRgn` 正规化为非空。现采用先 round 共享 viewport 边界、再减父像素原点，并 clamp 区域两端；无输入的专用 `test_win32_list_clipping.nim` 先真实失败再通过，10个实际 HWND 区域及返顶验证通过。
- **最终真实入口开发复验通过**：615文件冻结 aggregate `dc909af262215e35893ad9c6003aeb6e00e30bb7a6b97b9e505617e330acce83`，无观察器／无源码 overlay 构建 `examples/native_list/main.nim`。一次实测系统滑块动作后，上侧row23为−32..64、下侧row28为448..544（视口480）；全部64项实际区域检查通过。初始48项及返顶48项同样通过；原会话实际看过三张截图，顶部／底部裁剪及返顶布局符合这些状态。这是开发者视觉复验，**不是独立视觉验收**。
- **受影响回归**：同一最终快照的实际 example（保存／关闭同库重开）及 keyboard3、navigation2、wheel3、failures15、lists16，六个程序全部 compile／run0；五套共39项，另有前述专用 clipping 程序。不是全量共享／Windows 测试或新 SHA CI。最终应用自然exit0，无deadline／强制终止／残留目标；关闭后SQLite只读检查零编辑记录、integrity_check=ok。
- **独立功能／代码已通过，视觉仍阻塞**：旧验收端及一次恢复的输出截断失败保留；用户随后明确授权同模型新冷上下文。新独立端已逐项核615个本地及Guest源hash、实际EXE、原始RED→GREEN／六程序回归、关库DB，并不依赖 `passed` 字段重算48／64／48条区域，均相符；代码无Critical／Important，四条Minor建议记录于独立报告。读取PNG时明确返回模型不支持图像输入，未完成独立语义视觉检查；不以实现者看图／几何／图片hash代替。故本片整体仍为**阻塞**，并非产品失败。未换模型／预算／认证或启动新目标。资源预算、10k性能及其他现场门保持原状态；本轮提交／推送和全量 CI 另见交付证据，不改写这些门的结论。

唯一连续证据索引同前；本片最新 `partial-scroll/final-parent-evidence.json`、`final-product.diff`、`independent-review-fresh.md`（事实澄清版v2）与 `review-runtime-failure.json`。最终现场原始标签 `quality-list-final-ui-1029`；输入、原生下箭头与裁剪的所有早期失败和拒绝候选均保留。产品变更仅 `backend.nim`，新增／修改两个列表回归文件。

## 列表部分滚动续验（2026-10-29）：控制器失败，仍未完成

本轮没有产品修复。当前 HEAD 的 614 文件输入经 Guest 逐 hash 校验，实际 `examples/native_list/main.nim` 编译成功；复用同一 EXE（SHA256 `1e2906c52531e256e2b8c2ff7edc85fa1c6177218fd525e9258ccda6257231d7`）共启动两次应用，均自然退出 0、无强制终止或遗留目标。

- 首次控制脚本的无 BOM UTF-8 中文标签被 Windows PowerShell 5.1 按 ANSI 解析，控件查找失败；零目标 AST 检查确认错误码点。改为 ASCII 字符码构造，零目标校验通过。
- 补验通过初始未滚动负控及初始原生 region 检查，随后控制器 `Get-FileHash` 读取应用仍打开的 SQLite 文件被共享锁拒绝。失败发生在任何滑块拖动之前，不能说明产品滚动失败，也不能算部分滚动通过。
- 停止追加目标：本片共一次编译、两次应用启动，失败原文及脚本均保留。新方法的 `GetScrollBarInfo` 定位和实际拖动路径尚未现场验证；不能用初始截图或正常退出替代部分滚动／独立验收。全量自动化沿用原产品 HEAD 的 CI，不宣称本轮新全量通过。

证据位于统一证据索引同目录的 `partial-scroll/summary.json`；原始运行标签为 `quality-list-partial-1029`、`quality-list-partial-reuse-1029`。后续先将数据库检查移出应用持有期或采用一致性查询，再决定是否继续现场验证；本片未授权无限重跑，资源追踪预算不变。

<a id="当前总览2026-10-31"></a>

## 2026-10-31 总览快照（历史，原文保留）

> 本节旧标题为 `## 当前总览（2026-10-31）`，降级后由上方显式 HTML 锚点保留旧外部链接 `progress.md#当前总览2026-10-31`。

> 以下为 2026-10-31 当时的"当前总览"原文，仅作历史保留；当前状态见本页[当前总览](#当前总览2026-11-16)。

**阶段：Windows 优先的 beta；应用开发与打包链路已有实测证据，但最新本地候选出现未澄清的 Defender 检测，交付门阻塞。稳定版、完整平台验收和高负载性能目标尚未完成。**
本节是当前状态入口；下方日期化记录保留各批次的输入与失败，其中“未提交／待 CI”等措辞仅指当时快照。

**当前本地基线（2026-11-07 核对）：** `24b697d` 已提交动态布局三份产品文件及新增回归；此前 `4359d20` 已提交列表焦点、搜索宽度和工具链修复。下方旧批次的“未提交”描述仅代表当时状态。在线 beta 的最后已记录基线为 `8b683ca`，本次未查询远端／发布状态，不将其当作实时确认；安全交付门及最终 SHA 的完整 CI 仍未关闭。此前列表卡死修复已有实际鼠标、CRUD、持久化、打包搬迁的限定独立复核及 Windows 27套／199项累计回归，不能据此称原在线 beta 已修复。

## 历史执行记录

以下按原日期保留，不作为当前总览。

## 2026-10-27 Canvas 真实交互切片（96 DPI／software 限定独立通过）

已接通 Windows 鼠标点击／拖动、捕获及失焦取消、原始 Pointer／滚轮／键盘、修饰键、Tab／焦点提示与 Canvas 级可访问名称。业务回调仍在普通 UI turn，通过既有 Session FIFO 和托管状态事务交付；补充稳定身份、退休事件丢弃及溢出故障释放。最小可运行入口为 `examples/canvas_interaction.nim`，使用软件渲染；不宣称逐图元 UI Automation。

最新 Windows 冻结快照 `canvas-interaction-final-1027` 的 20 项原生测试通过，三个示例编译／链接成功；同 EXE 的 `canvas-interaction-ui-final-1027` 在非提权 Session1／96 DPI 下完成 30 项系统鼠标／键盘断言，覆盖点击、拖动、拖出窗口释放、滚轮、方向键、Tab／ShiftTab、焦点取消、原生按钮及 resize／viewBox 投影，正常关闭 exit0。真实输入先后发现并以 RED→GREEN 修复空捕获维护自唤醒、双击 down 丢失、重绘后输入投影未更新三个缺陷；失败记录保留，不以消息注入测试代替真实系统输入。

独立源码审查未发现 P0/P1；首审查角色缺 exec，未将其日志复核算作独立重跑。随后同验收模型通过可执行角色实际完成共享回归 22 套／196 项、精确 hash 的 Windows Canvas 20 项与真实系统输入 30 项，并从同快照重建／运行两套 Windows 兼容回归 16 项（15+1；原报告摘要误写31，以原始日志为准）。managed_runtime 首跑因进程 PATH 缺 Nim 失败，仅补 PATH 后通过；未修改产品。四张同 EXE 的真实 PNG 已独立语义视觉通过。接受范围仅软件渲染／96 DPI 交互切片，非156套全量回归，阶段 3 完整矩阵仍不标完成。150%／200% 与物理混合 DPI、硬件 GPU／真实设备故障、完整辅助技术及参考视频仍缺证据；动画、完整实验室及真实性能基线尚未实现。未提交或发布。验收后已保存证据并正常 ACPI 关闭本任务 VM，核实容器 exited／PID0；子 Agent 进程均已终止且保留历史。最新证据索引：`~/.local/state/agent-artifacts/leaf/2026-10-26-graphics-api-design/implementation/canvas-input-next-integration.md`。下文为历史批次，不外推至本次快照。

## 2026-10-25 提交代码：入口与 Win32 行裁剪修复

用户已授权“提交代码”：在当前 `wks_2a5b342b722663f0` / local（不隔离）/ main 提交本轮10个源码、测试及文档文件，推送核实的 GitHub 默认主分支并跟进同SHA全部相关Actions；不打版本Tag、不新建空间。复用下述冻结快照的自测和独立验收证据，不把提交或CI成功改写为部分滚动／cold资源／现场门通过。最终SHA、Actions、SDK及关联空间清单存于 `~/.local/state/agent-artifacts/leaf/2026-10-25-windows-beta-acceptance/code-delivery.json`。`docs/design/` 和另一界面设计会话属于范围外成果，保留且不夹带提交；共享空间承载其他任务及未关闭验收门，不归档。

### 提交前验收快照：局部复验通过，部分滚动门仍阻塞

本轮提交前的已交付基线为 `c72ca99dfad610ae06e95fad214b384c95046920`（main）。Windows 默认使用 Win32 系统控件，GPUI/Rust 桥接已移除；Linux/macOS GUI 暂缓，Android 保留既有原生路径，不扩大本轮平台范围。下面的日期化记录保留当时事实，旧段落中的“未提交／未发布／18套未执行”不是当前状态。

上述基线 SHA 的远端结果已核实（不是本轮新提交的 CI）：

| 验证 | 结果与固定入口 |
| --- | --- |
| 共享 Runtime 与 Windows Host | [CI 40156213233](https://github.com/SatoriTours/Leaf/actions/runs/40156213233) 成功；日志确认 145 套 Nim、18 套 Windows Host 全部通过，并生成原生示例 ZIP |
| Model | [40156213287](https://github.com/SatoriTours/Leaf/actions/runs/40156213287) 三平台成功；Windows 使用与 SDK 一致的 MinGW 编译链 |
| 数据库迁移 | [40156213216](https://github.com/SatoriTours/Leaf/actions/runs/40156213216) 三平台最终成功；首轮 macOS 偶发生成失败在重跑后通过，竞争根因未修复，不称首次全绿 |
| SDK | [40156213210](https://github.com/SatoriTours/Leaf/actions/runs/40156213210) 构建、安装、重定位、离线 Model CRUD／持久化、后台任务和失败更新保护成功，已更新滚动 beta |

Windows 包版本 `beta.c72ca99dfad6`，schema 2 / native，9,446,059 字节，SHA256 `7f4806d7fbcef2d50e1d2bf1147297b1d89cafa1de9d875723ce72fc9b576a63`。来源为[滚动 beta](https://github.com/SatoriTours/Leaf/releases/tag/beta)的 `leaf-sdk-windows-x86_64.zip`；该页面残留的旧 Linux/macOS 包不能充作当前原生产物。固定交付清单见 `~/.local/state/agent-artifacts/leaf/2026-10-24-remove-gpui/code-delivery.json`。

### 本轮执行与出口

以下为提交前执行记录：当时用户批准先收口 Windows SDK 实际应用链路，再处理资源和现场缺口、纠正文档；不扩功能，不提交／推送／发布／归档，不删除旧包。后续“提交代码”授权及当前交付范围见本节顶部。继续使用当前 local checkout（不隔离）。用户随后明确解除冻结，先批准修复两处示例入口；主控修改 `main.nim`、README 并增加入口回归，该阶段框架与 SDK 未改。a2 暴露列表视觉缺陷后，用户回复“继续”，再批准最小列表修复；当前运行源码再次冻结，原发布 SDK 未更新。独立功能验收单端使用既有 Windows Session1 环境。

1. **a3 局部独立通过，整体阻塞／未完成**：a1 入口失败、a2 单行／末行不可见失败均保留。a3 使用原 SDK 隔离副本，仅覆盖两份冻结 Win32 框架源码；真实构建和搬迁交付 exe 的首0–4／尾9995–9999五行及末行控件均实际目视通过，非首行3编辑／勾选／保存、同库重开、默认 pack 与 ZIP 搬迁读回均实际 exit 0。但部分滚动控制未触发内容偏移，一次夹具纠正后仍未覆盖，因此该门阻塞，不能把机器 `scopePassed=true` 当整体通过，也不能把覆盖不足直接当新产品裁剪失败。主任务和补验任务均结束，无遗留进程；线上 beta 未更新。
2. **资源门未关闭**：cold USER/GDI 原 FAIL 保留，尚无对象归属根因；已停止追加裸 API／控件变体，不放宽预算或将有限零分配围栏解释为系统零泄漏。完整 T2/T3/M4 不因 CI 全绿而关闭。
3. **现场验证仍缺证据**：系统中文 IME、物理键鼠、混合 DPI／多屏、完整辅助功能；现有 96 DPI 自动消息与基础 UIA 不替代这些项。缺环境／图像能力时明确标阻塞，继续可独立执行的自动化。
4. **单列兼容性与工具缺口**：其他 GCC 的 Win32 opaque-handle 类型兼容性尚未修复；macOS 偶发生成竞争未根治；原生 watch 与原生性能 producer 尚未实现。Android 的 API36/x86_64 模拟器证据不代表 arm64／API26／16KiB 完整设备矩阵。

### 两处入口修复与新增列表视觉缺陷

原入口同时存在 `--database` 被 `run(app)` 再次从全局解析，以及独立 `--check` 被示例拒绝的冲突。现仅由示例消费开头的可选数据库参数，剩余参数显式传给 `run(app, args)`；不剥除事件值中字面的 `--database`，不修改框架参数规则、不使用 `--binary` 绕过 pack 自检。`main.nim` SHA256 为 `1ff4581e8866304a91a9cf3b27f5c141c33478f08e3c4ea2a75d0a3bad77bc7e`。

新增真实二进制入口回归先 **4 FAIL/1 OK**，修后 **5 OK**；覆盖独立 check、数据库加 check、Leaf 事件保存／同库重开、参数值边界及错误拒绝。本地官方入口 `NIM=/tmp/nim-2.2.6/bin/nim /tmp/nim-2.2.6/bin/nim c -r --out:target/nim/test_runner scripts/test.nim` 实际 **146 套通过／1235 OK／0 FAILED／5 平台 SKIPPED／exit 0**。随后仅修正测试输出文件的 Windows 扩展名拼接，对受影响 5 项重跑通过，并通过 Windows codegen（不冒充 Windows 运行）；应用代码未变，不重复全套。

GPT a2 对相同修复 `main.nim` 实跑：SDK 安装 15.55s、构建 23.91s、显式数据库 check 0.95s、两次原生窗口 1.26s/1.39s、默认 pack 23.18s、搬迁交付 exe 0.47s，均实际 exit 0。同一 SQLite 最终仅 id0 一条修改，中文／emoji 备注与勾选恢复；保存后至交付进程退出数据库 hash 均为 `9069c26b971902a939cef33b3d3fbced97d5c7c2f03b4c0e87934704f1366a75`。这是旧发布 SDK 构建 dirty 示例的证据，未重组或更新线上 beta。

**a2 必要门失败与后续修复：** 480px 视口只显示记录0一行；滚到底仅显示9995，看不到9996–9999，双方实际看图确认。用户批准继续后，定位为行内窗口位置已变成父局部坐标，区域裁剪却仍减自视口坐标。`ListRowBox` 现保存原视口 rect，位置仍用 local，region 使用同空间的 rect/clip；仅修改 Win32 私有投影两文件，不改共享布局或示例。真实示例测试新增首0–4／尾9995–9999各正尺寸子树窗口的区域及视口位置断言，原产品编译0／运行1复现第二行错位，修后运行0。另15项失败恢复及两项变高列表事务／滚动失败回放程序均运行0，三套共享定向回归28项通过；原146套只属于入口修复阶段，不冒称最终Win32快照全量重跑。自动区域断言不替代视觉：同一 GPT 的 a3 已实际看图确认构建／搬迁交付 exe 的首尾五行与9999完整可见，行3中文／emoji备注及勾选同库恢复、邻行不串行，默认pack／搬迁读回通过。部分滚动仍未有效触发：设置滚动条位置不等于内容偏移，合成拖动补验后真实行位置仍为0、96、192、288、384。故该必要门阻塞／未完成，未证明新的产品根因；停止原策略追加，不重跑已通过项。

本轮材料位于 `~/.local/state/agent-artifacts/leaf/2026-10-25-windows-beta-acceptance/`：最新独立报告 `acceptance-gpt/report-a3.md`，原始 `run-a3/guest/`、定向缺口补验 `run-a3-partial/guest/`；回归见 `list-region-green/` 和 `list-region-shared-*`。a1/a2及此前失败完整保留。主控已核报告／结果／脚本／数据库／截图hash，并实际看过交付exe首尾两图。a3主任务Ready/0、部分滚动补验Ready/1，各app自身exit0、无残留进程；补验task1不是app1。未提交／发布，不称稳定版或整体迁移验收通过。

## 2026-10-24 Windows 原生去依赖：提交代码

用户已明确授权本次提交代码：由原主控在现有 `wks_8912916759329604` / `/home/jimxl/projects/leaf` / main 统一提交本任务全部源码、测试、workflow与文档成果，整合并推送核实的远端默认分支，跟进新SHA全部相关Actions及Windows SDK；不打Tag、不新建空间、不派发Agent。现有145套分段回归及731文件Windows冻结证据复用，提交前后仅台账说明变化不重复全套。下节是提交前作者验证快照，不把本地SDK、历史CI或阶段性作者自测当成新SHA发布成功。交付SHA、Actions、SDK和空间清单最终结果保存在空间外 `~/.local/state/agent-artifacts/leaf/2026-10-24-remove-gpui/code-delivery.json`。当前保留历史17G诊断、完整Windows/SDK矩阵与资源/现场验收未完项，不为归档删除材料。

## 2026-10-24 系统原生组件：Windows 优先去依赖（提交前作者验证快照）

用户明确指出产品目标是系统原生组件，要求核实并彻底移除 GPUI。本轮文档改版中采用 GPUI 画廊截图的展示方向已暂停，不将这些未提交草稿作为原生迁移成果交付。

用户已明确批准立即移除，随后限缩为“Linux 和 macOS 先不管，先搞定 Windows”：不等待 GTK4/AppKit，不开发这两个后端；没有原生 GUI 的系统明确不支持，不保留默认、可选或备用 GPUI。Android 保留现有实现，不扩展范围。由主控在当前空间亲自执行，不再派发，不自动提交或发布。

实现：默认 backend/runner/build/doctor 均为 native；拒绝旧后端，Linux/macOS GUI 与打包明确未实现，headless 保留。Windows x64 ZIP 无渲染桥接；SDK schema 2/native 拒绝旧包，CI/发布转 Windows。删除 Rust workspace、GPUI Runtime/FFI/专用构建测试与旧截图，保留 Managed Runtime、State、SQLite、原生 Host、生命周期恢复和全部历史证据。README 改用真实 Windows 原生表单截图，当前安装、命令、API 与打包文档已校正。

作者验证（不是独立验收）：
- native-only 7 项先真实 RED→GREEN；共享官方入口及按失败点续跑，覆盖现存 **145 套 / 1228 OK 标记 / 0 最终失败 / 5 平台 skip**。不是一次未经中断的官方全绿：原日志保留性能 fixture 的已删除 Cargo.lock、Linux 纯编译 fixture 的默认 GUI、watch fixture 三次拒绝；分别改为原生源码/Nim 配置、显式 headless 编译、监督器显式 headless 选项后定向复验并续跑。后者只用于通用进程监督器，CLI 原生 watch 仍明确拒绝。覆盖映射见 `R/regression-coverage.json`，不为未变部分重复跑全套。
- Windows Limited / Session1 / 96 DPI：冻结 730 文件，manifest `ef135203ea8d2d44270b2b5548feb1f56925f97117bc7d6afb96a40f0208f990`。默认 CLI 编译 9.976s、应用默认构建20.452s；真实 `leaf run` 20.779s 自然0，实际 Edit/Button/Static/progress 控件及模块清单、原始截图、WM_CLOSE 和空进程 postcheck 均留证。默认源码打包22.726s，自带 check，ZIP 无桥接。首次启动探针把重复编译算入20s窗口等待而提前判失败；原30s Native上限内按子进程/窗口事实复验通过，没有改产品来迎合探针。
- 原生 Windows SDK 实际组装（9,415,982字节），PowerShell 5.1 离线安装到中文空格前缀、`-NoPath`、重复安装、实际 leaf.cmd、schema2验证及随包 Nim/MinGW/src doctor 全部检查；系统用户 PATH 未变。实际 SDK CLI 的项目 check、默认原生窗口启动/WM_CLOSE（12.434s）、损坏更新拒绝且原入口字节不变均通过。先前 oracle 的 PS5.1 默认 ANSI 读取 UTF-8，以及绕过 CLI 直接启动含 projectFile 的模板错误均保留，没有改产品掩盖 fixture 问题。
- 清空 NIM/LEAF_LIBRARY/LEAF_SDK，PATH 仅系统目录，使用已安装 SDK 构建并运行独立 SQLite Model（输出1）及既有 SDK task fixture（`SDK_TASK_RESULT=后台完成`、显式5s任务界限及dispose断言），Native均自然0/stderr0，外层22.787s，postcheck Ready/0/owned[]。
- 入门计数器实际两次回调后文本2，Model完整示例编译运行输出1；163个本地 Markdown 链接无缺失，6份 workflow YAML 语法解析成功。图片SHA `f3cda0a012467d581ff071f910d27e9fe2ef0530316499ef04729495b7c3d18d`，未合成或修改。

- 最终 **731文件** 冻结：manifest `08307207d019b606405fb4c95343bcbe6fccc43b1f6455a1aa4ff9146adbb997`，源码ZIP `cc9f6be94b6ff27014a8d16accc3e661a0e686ec097312d245eab27f7e6922a7`。重新编译CLI、组装SDK、PS5.1中文前缀安装、随包doctor/verify、默认原生build及实际CLI check均自然0；原生CLI watch仍按契约exit1拒绝。新本地SDK `beta.native-final-08307207` / 9,416,060字节 / SHA256 `6e9deb1bbb2ee5a379741e642399b059b140520beb2b543916ef242d0564dfde`，保留在 `R/native-final-sdk-host-1024-08307207/guest/`。sdk.json的commit仍为旧HEAD，真正运行输入是本次dirty快照；它不是已提交或GitHub发布版本。
- Windows入口核查先实际发现 ORM路径/deepcopy配置和测试probes未传入，原RED保留；runner已传入共享 `ormCompilerArgs` 与 `leafProtocolProbes`。最终18套测试及runner均通过Windows x64代码生成检查（不是运行）；另在最终冻结源码上现场运行 `test_component_tasks` **15OK**、`test_win32_sqlite_engine` **3OK**，各0FAIL/0SKIP，自然退出0，Native分别1.462s/0.862s。任务套件stderr553字节为预期拒绝清理/守卫故障注入诊断，不宣称全部运行stderr为零。包括原生Runtime/Host失败所有权保留与重试、普通任务turn、Norm/connector同一系统SQLite引擎、64位id和Unicode/NUL持久化。最终轮外层96.646s，Ready/lastResult0/owned[]、user PATH未变、无GPUI文件/残留进程。

`R=~/.local/state/agent-artifacts/leaf/2026-10-24-remove-gpui/` 保存每轮 stdout/stderr/result/postcheck、输入hash与失败原文。最终731快照包含初轮后性能 provenance、headless监督器和测试入口修正；其后仅更新本节和验收说明，不更改运行源码。不把本地包称成最新发布物。当前仍无本轮 commit/push/Actions/Tag/发布/归档。Windows 完整18套与完整安装SDK CRUD/迁移smoke仍未执行；真实IME/物理混DPI/辅助技术、cold USER/GDI 原FAIL、M4及完整T2/T3不由这些作者切片关闭。以下旧 GPUI 记录均为历史。

## 2026-10-24 阶段代码交付

用户下达“提交代码”，本次整合当前主会话及5个同任务子Agent在同一 local checkout 的全部阶段成果；仅 `wks_8912916759329604` / `/home/jimxl/projects/leaf` / main / `.git/index`，不另造分支或空间，不接管仓库地址问答空间及已结束历史批次。真实远端 `SatoriTours/Leaf`、默认分支main已核实，起点d132646与origin/main一致。产品/测试快照与既有302冻结包逐项一致，149套官方最终回归及限定Native证据沿用，不为收尾再跑同快照全套；source-pump与example仅作者自测，无独立验收，不冒称完整T2通过。

本次提交范围为Win32键盘/系统wheel GET/source-generation fact身份修复、键盘/滚轮/count/source/pump及example测试、`examples/native_list` 和两份既有进度/计划文档；不含凭据、VM数据、build/cache、ignored诊断材料或其它任务。将推送main并跟进本次SHA的全部push Actions（CI/数据库/Model/SDK），不打Tag、不手工发包/安装。SHA、Actions最终结果及逐空间清单保存于空间外 `~/.local/state/agent-artifacts/leaf/2026-10-24-win32-list-count-shrink/code-delivery.json`，不以旧run代替本次结果。当前空间有需保留的历史原始诊断材料，且完整T2/原cold预算FAIL/M4/独立验收与现场能力缺口仍未关闭；本次保留空间，不删除材料以通过归档检查。后文“无提交/推送”均为各阶段当时记录，不代表本次交付最终结果。

## 2026-10-24 继续主线：实际 native_list / SQLite 示例已实现并自测通过

- 继续由原主控单端执行，无新 Agent/Workspace/分支/模型切换/Git 写入。使用 executing-plans 与 systematic-debugging；先跑现有布局回归自然0，历史两条 capability 失败当前已不复现，不改旧 oracle。首轮官方总入口148套/854s/exit0（1256 OK 标记、5平台skip），原日志 `A/official-regression-after-source-pump.log` SHA cc2f64148ffdb53987adf7b79b97137c8a490172a0a08e4bac1d8903759dc0c8。
- Ruling：brief task2 明确要求 `examples/native_list` + SQLite 真实保存重开，当前却缺整个目录；补这个已批准交付物，而不是继续扩 source-pump 变体或重启停止的冷资源总量诊断。仅新增 example 五文件及两测试，原295输入含产品/已验测试字节不变，不改 Runtime/后端/owner/阈值。源与包302冻结当前全命中。
- 新 `examples/native_list/{main,application,store}.nim` + leaf.json/README：10k稳定id、96DIP复合行/1overscan、行独立State、原生EDIT/checkbox/save/多行文字；单一managed componentList source，SQLite只存修改项，绑定参数按id UPSERT。默认用户data目录，支持 `--database <可写路径>`，main持有DB直至run返回，关闭后可同路径重开；保存失败显示错误并保留draft。未保存draft非永久缓存，淘汰/关闭丢弃；DB提交与UI提交不冒称原子事务。
- 先写 `tests/nim/test_native_list_example.nim`，缺模块compile exit1仅API缺失，不叫产品RED；一次count误拼API编译修正、首运行6OK/2FAIL仅漏算既定overscan1（0..2实3，9998..10000实9997..9999），补精确边界oracle，不放宽产品。最终**8OK/0FAIL**：真实SQLite sparse、Unicode/引号/NUL、覆盖与peer隔离、非法id、closed失败，以及实际Runtime本地编辑/显式保存/重开/末项/失败保draft。原raw保留；新功能实现，不捏造旧产品bug的RED→GREEN。
- main与新Windows测试两次entry Windows cpp compileOnly均0（107674/107476行）；真实入口可执行文件/leaf CLI run 尚未现场运行，不以codegen代替。新 `tests/windows/test_win32_list_example.nim` 则复用**同一application.nim应用**，两个真实Host/pump分别7/1普通tick，WM_CHAR x→BM_CLICK checkbox→BM_CLICK Save→SB_BOTTOM，SQLite关闭后重开新DB+新Runtime+新窗口，实际EDIT x/checked1；末项实际EDIT“末行 中文 😀”，offset959520，行0..5→9994..9999（含overscan）有界、source1不变，重开source2。没有手工flush/drain/嵌套pump/补tick，32turn前置限额/10s退出timer；无物理输入/IME/截图视觉声明。
- 唯一固定Native run `native-s1t2-list-example-first`：compile25.4247s0/native1.5592s0，**1PASS/0FAIL/0SKIP/Native stderr0B**；Session1非提权/96DPI/302hash/Ready/owned[]/taskProcessesAfter[]。编译stderr4765B/0Error/10Warning/5Hint。exe24830BC546E888D578B56B9109164A803AB2A61ECB29C47DE252A15B73DCF1A0；作者已实读stdout/result/postcheck并复算302。
- A=`~/.local/state/agent-artifacts/leaf/2026-10-24-win32-list-count-shrink`，manifest-native-list-example.json **a3a9e2293cfa4ccf59441686eff14eb77dad1bf35cd16eb67f5012fcada5fc8c**、source-native-list-example.zip **bdb0ed5131e63d74fe047531034a892501c620e298f780f5aa1e1ac8439b867b**、run-native-list-example.ps1 **b273f0f56f536048c814f86f383d34238fb8f4550c67f7b101a044f155c1a69a**。命令 `timeout 180s python3 target/verification/native-five-platform/s1/t2/keyboard/run-native.py --tag native-s1t2-list-example-first --script "$A/run-native-list-example.ps1" --archive "$A/source-native-list-example.zip" --evidence-dir "$A/native-s1t2-list-example-first"`；既有runner helper/manifest-object/120s compile/30s Native沿用，无系统设置/registry/SDK修改。
- 新增实现稳定后的最终官方命令 `NIM=/tmp/nim-2.2.6/bin/nim /tmp/nim-2.2.6/bin/nim c -r --out:target/nim/test_runner scripts/test.nim` 实际**149套全部自然0 / 846s / 1264 OK标记 / 0FAILED / 5平台SKIPPED**；`A/official-regression-native-list-example.log` SHA **ed00f72e7cf9d996d6dcb3a01f1aba30de822abf5acb77db10a4d1d1d6aef025**。这不是同未变快照重复全套：第二次包含新example与新增第149套，第一批148仅作实施前基线；没有为了摘要另重跑Native。
- 仅作者自测+自审，通过不等于独立验收；遵用户不再派发，未另派功能验收。完整T2/T3/迁移、冷USER/GDI原FAIL、M4与真实IME/视觉/混DPI仍open；无提交/推送/CI/发布/归档。本节补实际应用和持久化缺口，不把官方Linux全绿当Windows全部原生套件已跑。

## 2026-10-24 主控直接接手：source-pump 阻塞已解除（本片自测通过）

- 用户明确“直接接手，别再分配”，本片由原主控亲自实现与自审，不再调用 Agent；独立验收未执行，不以作者自审冒充独立验收。保留原历史 local Workspace/main，不创建空间/分支，不 Git 写入/发布/归档。
- 新增 `tests/windows/probe_win32_list_source_pump.nim`，最终 **320 行 / SHA dfb28028e36c27eef89c2e1904e21b5bce385a6c0d828790094d6792e7dd87be**；实际文件已落盘，不再是分析计划。现有产品与已验 294 输入逐字不变。Ruling：本片测试既有接线，不为满足 TDD 人造产品 RED；可捕获事件/wake 丢失及跨 source 同范围请求被压掉。仅新增 coverage，没有本片产品修复。
- 一个真实 `Host.pump`，标准 guard/UI activity/backend/session 与生产 safeTick 顺序；各一次队列 `WM_VSCROLL/SB_PAGEDOWN`、真实 BUTTON `BM_CLICK` 插入和删除，只有实际业务回调中写 State。没有 observer flush/drain、手动分发、采样 marker、补 tick、自旋或 nested pump；32 次 native turn 上限在调用前守卫，10s timer 仅退出。
- 首次候选 b45c5cf8/319行：本地 codegen 首次因误用不存在的 nativeWindowForTest 失败，原 raw 完整留原 log；一次编译修正改真实 EnumChildWindows 唯一 class/text 查按钮及 runtime revision 后 codegen0/107080行。真实 Native 首次1PASS/18.364s编译/1.081s运行；自审将32次上限再前置一行，最终快照重建重测，并非同快照重复全套。
- 最终包 A=`~/.local/state/agent-artifacts/leaf/2026-10-24-win32-list-count-shrink`：manifest-source-pump-final.json **b4f15f1b82ba18c1a9e141e0bb9c4b78324ba4cd1234a5971297713e3ec39e0e**，source-source-pump-final.zip **a16b047220b7ae41e0b919ef8acc071bc8acc9f2b6dde392e1aef05308245131**，run-source-pump-final.ps1 **9087d54fc0f832e916871dece2675f2f1cefa402df8280d86c48d9cf68d1d62a**。295 current+zip 全命中；ZIP296=295源+manifest。原候选/旧包/日志/报告保留为审计证据。
- 实际命令：`python3 target/verification/native-five-platform/s1/t2/keyboard/run-native.py --tag native-s1t2-source-pump-final-dfb28028 --script "$A/run-source-pump-final.ps1" --archive "$A/source-source-pump-final.zip" --evidence-dir "$A/native-s1t2-source-pump-final-dfb28028"`。driver0/outer36.235s，Windows 编译 **21.62099s/0**、Native **1.15997s/0**，**1PASS/0FAIL/0SKIP/运行期 stderr0 B**，295 files/Session1非提权/96DPI/Ready/owned[]/taskProcessesAfter[]。exe SHA2C9B3AD42F8399C08B7823E019EE051014378A701CA3624749BE3DACCC1AB8E6。编译 stderr4722B/0Error/10Warning/5Hint，不称无警告。
- 原始 stdout：tick1 prime0/range0..6；tick4 A106/source1/token3/rev3、实际a4..a9@−10..110；tick5 B106/source2/token5/rev5、a2..a7（a4 index6@38）；tick7 C106/source3/token7/rev7、a4..a9。真实插入/删除callback exact1、序1→2、write queued，scrollbar0/14/4/3→0/16/4/3→0/14/4/3；全部 accepted row measurement/index/key/source、真实 HWND唯一/parent/visible/rect/caption 均断言，pump_exit0/ticks7/done/close_attempts1。主控已实读 raw/stdout/postcheck 并复算冻结输入。
- 限制：作者自测+自审通过，不是独立验收；仅96DPI synthetic事件，不等于物理鼠标/IME/视觉/混DPI/零分配或完整T2/原生迁移。没有重跑旧8回归/键盘/滚轮/资源矩阵，cold USER/GDI FAIL 与 M4仍open；无新Git提交/CI/发布。后文“source-pump未落盘/阻塞”保留为早先阶段记录，以本节当前状态为准。

验收记录日期：2026-10-18。固定代码与 CI 基线：`c207e48af8b33b8e6ecaf4dc1548ec9b2541b737`；本批后续文档、测试及 Win32 重绘修复不包含在该基线提交中。Windows 验证使用该归档加逐文件固定 overlay SHA；下列旧基线 CI 成功不代表后续修复的 CI。后续提交、推送及 CI 状态以实际 Git 历史与对应 head SHA 的运行记录为准。

本页汇总当前状态；日期化的计划、审查和验证记录保留当时输入、失败与限制，不能将其中早期“尚未合并”的描述当作当前 Git 状态。没有实机证据的平台不列为已验收。

## 进行中：五平台原生后端与移除 GPUI（2026-10-20）

### 当前短状态

- **缩短失败组合：独立验收通过（限定）**：原只读答复把B1885普通listGeometry gate误套到B1643 business apply/relayout，并假设B State已accept却A frame/HWND固定，主控源码核后不采其状态表，不当运行缺陷。B1265 applyListPlan在business阶段必先syncScrollbarFrame再clientRect；新failure mode仅真实setScrollInfo透传后采B bar7/4/4收据，下一clientRect一次0/1234，强制accept前失败。正确oracle是State0/revisionR/A frame token/source/offset480与真行/rect/bar回放；HWND允许restore重建，quiet只要求恢复后的新地址稳定，再显式set1才走原B120/C0。原f3218726本轮只有分析+连续compaction后finished，probe仍b1ad5658且无新日志，不算实现完成/额度错误。主控已核其idle/activeTurn=null/pending[]及context105574/128000；改用同pi/open-design/deepseek-v4.1-flash编码profile短上下文接续（非模型升级），仍当前Workspace，原Agent历史保留不重启。新执行端fed1daa8-91ba-4fb2-b073-ad0abd46401e仅改当前probe及新compile-failure-codegen.log，default字面oracles不变、其余产品/tests/report/旧日志冻结，无VM权限。fed1初稿c3e50aab(719行，+220/−5)单次Windows codegen0，未Native；主控实际读代码后退回静态方法R1：setScrollInfo seam必须保持原生调用后的LastError/default纯透传、收据保存真实readback、已注入后空恢复行集必须FAIL-contract而非NotRun，并补quiet source/valid/ready/caption/style及真实异常/token/bar日志。固定/tmp/cs-cache3不是报告所称mktemp，原日志保留并要求追加澄清，R1用真mktemp。此为测试方法修正，不当产品RED。主控已从原runner派生A/run-count-shrink-failure.ps1，仅改双mode逐项marker/结果及新manifest pin（当前占位待SHA稳定），保留120s compile/各30s Native/原owned-tree cleanup；default失败即停不跑failure。稳定后主控冻SHA、一次编译/default+failure各Native一次；R1最终34fff980(753行，主控difflib实际+254/−5，原作者报+253少算1)本地codegen0；293文件仅probe变更，主控比较原B/C/quiet源码块逐字未变。manifest1037e04b/source zip2111cc2d。Native native-s1t2-count-failure-1024-34fff980：compile23.141s/default1.081s exit0 PASS；failure0.168s exit1且仅一条错误文本oracle失败，driver0仅收证据。真实注入1次/B bar0/7/4/4/primary1234；A source1/token5/480/range15..18/实际行15..17@0/48/96/bar0/22/4/15/State0/revision5及两quiet完整匹配，恢复viewport重建。唯一check_failed是误要求兼容backend_session339的restored accepted state；当前native_host_adapter254–265恢复后原样raise primary，只secondary失败才追加restore failed。B/C因方法断言保护跳过，不当整体通过/产品RED。已退原作者R2仅换成精确primary==GetClientRect list after scrollbar failed: 1234，保留全部恢复断言；新SHA稳定后重建双mode一次，仍未独立验收。此时postcheck Ready/owned[]、Session1/非提权/293 hashes、Native stderr均0。R2最终4479678c(753行)单次codegen0；主控从R1 zip逐字证仅3行oracle替换，其余完全相同。新manifest7ee5e146/zip8764495a，原包及runner保留，r2 runner只换manifest pin。Native native-s1t2-count-failure-r2-1024-4479678c outer38.1s/compile20.7577s/default1.1868s/failure0.1714s全exit0，2PASS/0FAIL/0SKIP/Native stderr0，293 hashes/Session1非提权96DPI/Ready/owned[]。失败mode同上A完整回放+quiet5→5，随后真正显式重试B source3/120/行5..9/bar7/4/4、C source4/0/3行及quiet9→9、close1/failures0。已派原独立验收389c(事前idle/activeTurnnull/pending[]，context86335)同模型仅固定runner一次+新failure-acceptance-report.md；不准其他VM/API探针/实现写入；独立native-s1t2-count-failure-accept-1024-4479678c已完成：outer50.401s/compile22.516s/default3.195s/failure0.216s，全exit0/2PASS/0FAIL/0SKIP/Native stderr0，293当前哈希命中、Session1非提权96DPI/Ready/owned[]；同样A回放/quiet5→5、显式B120/C0/quiet9→9，新增编译诊断0（既有10Warning/5Hint，不叫无警告）。新86行报告failure-acceptance-report.md SHA66aff4cb，主控实读报告、原始result/stdout/postcheck、复算293哈希与三份新旧报告SHA后限定接受本片。原报告不改：其“R1旧包残留minor”不采纳——旧1037/34fff980包/脚本/失败是明确要求保留的历史证据，r2入口pin正确，不应删除；§5“重试后成功未验证”过宽——本次一次失败后的显式B/C成功已实测，连续多次/恢复再失败等仍未验。F-1 seq[string]成员语义误判的撤回保留。无产品修改，不当产品RED→GREEN；coldFAIL/M4/完整T2/迁移继续open。

- **下一：前端插入/删除保留数值offset（实施中）**：复用原fed1同模型（派发前idle/null/pending[]，context55375），仅新probe_win32_list_source_edits.nim与新codegen日志；当前已验293输入全部冻结。真实variable fixture全24高/估24/viewport130/overscan0，A20→前插2key B22→删前2 C20，PageDown numeric106+in-row delta10始终保留，A/C行4..9(a4..a9)@−10..110，B行4..9(a2..a7)、旧a4移到index6@38；B reach398/bar0/16/4/3，A/C reach350/bar0/14/4/3。A行内State7→换代旧引用disposed/新同key0、真实caption/parent/rect/源与quiet均需证。遵循已验variable_source的换代numeric、不跨代追key；brief258早期推荐不被默当新授权，也不移除preserveAnchor source/count guard。首稿0968a7e3/479行已本地codegen0，前一次缺algorithm/sequtils的sort编译错误及raw tail保留（不是Native RED）。长149行因真实samplers/断言保留，主控不要求删assert凑数；静态合并R1退原作者：A1取首行前guard防IndexDefect、已有active State不queued按合同失败、补hot-State intent/ready、旧State disposition收据必须真值、quiet frame token/rows identity、注释a2仅B可见而非B独有key。作者仍仅新probe+新log，无Native/产品/Git/空间/派生；R1最终1ca0073c/506行单次codegen0；主控核294输入（原293逐字不变），manifestb0d6f8b0/zip81f7b3d0、现run-source-edits单程序marker。首次Native native-s1t2-source-edits-1024-1ca0073c是真实产品RED：outer50.4s/compile21.313s0/process2.343s1/stderr0、294 hashes/Session1非提权96DPI/Ready/owned[]。A106/6行/State7/bar14全过；B source2/intent及accepted106/range4..10/bar16/fresh0/oldDisposed均正确，但真实行6..11(a4..a9@38..158)，rowsetReady=false，缺4/5且多10/11，19assert失败（runner20含final marker，不是20cases）；C恰好又正确。主控源码定位：managed/runtime与session按key恢复新源中间行集合法，但list_host.settleFrameDemand只按bare range去重；旧A请求4..10与B需求相同，覆盖updateSource.want，导致新源必要fact被误抑制，geometry readiness也拒绝。现仅授权原fed1改list_host私有last-request source标量与compare/ack，保持同源anti-spin、accept0alloc、numeric106及所有tests冻结；只本地codegen/既有log追加，不VM。已审实际diff：仅list_host+18/−5，新增requestedSourceGeneration，ack取list.generation与viewportFact同标量，settle按source+bare range去重；installFrame/其他产品/所有tests不变。最终ad6ee4fc（源测试1ca冻结），真实mktemp codegen0，未新增分配路径不是零alloc实测。新294 manifest9e504b4d/zip9d6ac930/run-green8de76960，只有list_host相对RED改。主控GREEN native-s1t2-source-edits-green-1024-ad6ee4fc：compile28.587s/native1.327s全0，1PASS/0FAIL/0SKIP/native stderr0；B确为4:a2@−10..9:a7@110，a4 index6top38；C回4:a4..9:a9；旧State disposed/fresh0，quiet8→8/close1/failures0。随后同快照受影响回归native-s1t2-source-edits-regress-1024-ad6ee4fc：count default/failure、variable-source default/failure、anchor pending/during/failure/failure-during 共8Native/8PASS/0FAIL/0SKIP/每stderr0，3compile23.957/23.886/18.859s全0，无timeout/Ready/owned[]。主控已读raw每stdout，count真实1234/replayA480/quiet5→5/显式B120C0，source stale request/oldstate/empty-refill，anchor106/154/202及回放均实测；有限quiet不泛化人为同源永久缺行anti-spin。389c独立验收已回并经主控全文/raw核对后限定接受：source-edits-acceptance-report.md 56行/10196B SHA d64a1a2f6bbcdecb100c8394a2abb267a3c9b8a1583997e2a2a8bf00017c9985。其唯一固定run-green：native-s1t2-source-edits-accept-1024-ad6ee4fc，driver0/outer35.903s/compile21.8398s0/Native1.4829s0，294/1PASS/0FAIL/0SKIP/native stderr0，96DPI/Session1非提权/Ready/owned[]；B/C真实行集、State旧disposed新0及quiet8→8/close1/failures0均一致。compile stderr5198B/0Error/10Warning/7Hint，较RED0新增诊断；两Hint是新probe未用常量。主控重新核294当前全命中、默认/失败旧报告hash不变。原报告保留，主控纠正①其§8“非既有功能缺陷修复”及回执同句错误：任务起点是coverage addition，但实际发现并修复新source同range被误抑制的真实产品缺陷，冻结probe RED→GREEN与产品diff已证明；literal PASS-source-edits-coverage不是分类依据。②§6把1234/replay token5/A480/quiet5→5及source stale/empty-refill称上一快照过宽：主控确在本ad6快照的8回归raw中再次实测；本角色未独立重跑属实，但不是本次没有新证据。③zip295=294源+manifest是正常额外entry，无source差异。有限quiet不泛化所有anti-spin/zeroalloc/视觉/physical/mixedDPI/完整T2，coldFAIL/M4仍open。没有为文案重复唤醒模型/Native/Git或重跑旧矩阵。下一切片已按既有批准流程派原fed1（核idle/null/pending[]/same wks cwd/model、最新profiles notes）：仅source-edits新create-failure mode及append原log，所有产品ad6及其余293输入冻结；默认1ca的A/B/C/quiet literal/轮数不放松、不复制500行新probe。A106/State7后，business prepare只拒绝第2个真正调用createWindow且parent=原viewport的直接root；第1个必须真成功且有自己Destroy成功收据，seam定容标量/默认TLS透明。parked复用不能关，未遇到点即NotRun不换点加turn。prepare≠apply恢复：要求原HWND/port/frame/source/token/metadata/intent/geometry/bar/State0及旧State7/revision全原样，quiet2无暗重试，再显式旧State9真实caption证明未dispose，最后显式B/C成功、旧State才disposed。新mode必须真实打印/精确1234/empty post-injection按合同FAIL，唯一close。首稿fdaa0547/745行本地codegen第二次0（首缺os/paramCount修正，只有摘要无完整失败raw）；实际相对1ca +243/−4净239，不是作者+239/−1，修改原行还包括calls导入/constructor/marker。主控静态未通过，未Native：显式成功State9错误要求旧frame token；postfailure没有对A原六HWND全值恒等、quiet漏caption/ready/全Rows；destroy计数只存首次不能证明exact1、注入不立即disarm；activeState notqueued误blocked及恢复失败guard过晚。已合并R1返原fed1原范围：State9允许新token，失败/quiet保持旧token+完整typed/native事实，全部销毁调用按flush观察窗计数（与注入armed分开），有错立即停而非继续State9；复用原samplers不扩helper重构。原log仅summary、完整成功raw另存2773B未许可重复log，要求逐字append原log后只清该自建重复副本，第一错误raw缺失如实注明不重构。R1 ee3cccba/776行已审（相对1ca实际+274/−4，不含产品）：新State9允许新token，原A/quiet全frame+RowFact/真实caption，观察窗每次真实destroy计数、注入即时disarm及停错guards均补；原成功raw2773B逐字append主log再只清自行新增重复副本，首os错误raw缺失如实注明。作者一次local codegen0/108766行，temp清理；主控冻结294 manifest108e6e17/zipe7f330f2/run-create82e1ee2d，只probe变、其余293incl产品ad6不变。首次Native native-s1t2-source-create-1024-ee3cccba：compile24.3378s0/default1.184s0/create-failure0.143s0/2PASS/0FAIL/0SKIP/native stderr各0；294/Session1非提权/96DPI/Ready/owned[]。真实匹配2/拒绝1/首root6949154/Destroy1次BOOL1/exact CreateWindowExW control failed:1234；原A六行/HWND/token4/source1/106/State0+7/rev4保持、quiet4→4；显式State9 token5/rev5/caption9仍原source/106/HWND；再显式Bsource3/C4成功/fresh0/old disposed/quiet9→9/close1/failures0。默认stdout与上次独立1ca逐字相同；compile stderr5108B/10Warning/7Hint/0Error，不叫无警告。该片只是既有prepare失败处理的覆盖新增，无新产品RED/修复，不把前片source去重真实修复抹掉。389c独立验收已回并经主控全文/raw/当前294核验后限定接受：source-create-acceptance-report.md 63行/11961B SHA e2c5d170a2f03802c03fc1147ad04cec84f9f95b0929b90dfc1630833ac25ec6；唯一固定run-create，native-s1t2-source-create-accept-1024-ee3cccba，driver0/outer35.956s/compile21.3783s0/default1.4172s0/create0.1571s0/2PASS/0FAIL/0SKIP/各Native stderr0，294/Session1非提权96DPI/Ready/owned[]。与主控create stdout仅firstRoot7014738 vs6949154不同；真实Destroy1/BOOL1、原A HWND与帧/State7保持、quiet4→4、显式State9 token5/rev5再B/C与quiet9→9均实证。compile stderr5213B/10Warning/7Hint/0Error，0新增诊断；旧d64/1486/66af报告全未改。原报告保留，主控小注：其codegen R1行数108735为笔误，实录108766；default stdout没有打印HWND，字节cmp只证明输出同，不证明跨进程的HWND数值相同（各run内部稳定由实际断言验证）；seam“无TLS”限定默认/正常透传路径，拒绝点有意setLastError1234。未为这些文案重唤醒验收/复测。下一source-pump接线片已按bounded既有范式派同fed1（新核idle/null/pending[]/context78413/same cwd/Workspace/main/HEADd132/git-dir/index）。只新tests/windows/probe_win32_list_source_pump.nim+append现codegen log，现294全冻结。guardUiApplication/Host.pump/production safeTick先native.safeListTurn再observer；真实唯一PostMessage VSCROLL PageDown+两真实BM_CLICK，handler实际State queued/单调callback门槛，A20/B前插2为22/C20完整rows/106/bar14→16→14。无补tick/markers/observer flush/drain/手工dispatch/nestedpump；32真实ordinaryticks/10s逃生timer只PostQuit97不推进，前提有效后失败不降NotRun。一次候选codegen≤一修正，完整实际命令含trap/raw/exit入原log。主控后续冻295单次Native+独立验收，不修改产品或已验probe、不重跑原8回归/其它矩阵；新片未编译/未Native/未验收。用户再次“继续”后主控一次核状态/新路径与最后6条session事件：fed1 idle/null/pending[]/context90576、无新probe/log；2026-10-24T09:07:17 stopReason=length，末段仅长分析65364字符，故旧ee3 R1重复通知不代表source-pump已完成，非额度耗尽/产品RED。曾同模型原作者有界短续接要求直接落文件；新finished仍沿用旧R1回执，主控据该完成事件核真实末段：2026-10-24T09:38:09再次stopReason=length/content132439字符，仍无新probe，fed1 idle/null/pending[]/context83570。累计两轮同目标仅分析，不作产品RED/额度不足，不第三次原样继续；沿最新全局规则4a1202f3（已全文读）调整为同模型短上下文新Tab 1baee75a-22b9-44b0-94b1-d130b9f707f4“实现列表消息泵更新探针”，同wks/cwd/main/local不隔离，最新常规profile pi/open-design/deepseek-v4.1-flash/high完整映射（无其它缺省字段）；旧端确认停止无工具待办后单writer交接，历史保留。仅新probe+原log同32tick/10s/294冻结/codegen≤一修正，短快照不传长历史，不重做设计/新空间/分支/Git/模型切换；主控只补该VM现场权限所需固定Native，后独立验收。累计无产出轮次不重置。1ba新端09:39:35创建→10:04:26 upstream_stream_interrupted/connection reset by peer（responseId5c04f731-cd28-490c-ada1-1f9aaa68524d，model原deepseek），主控据error事件核error/activeTurn null/pending[]，newprobe仍不存在；无Native/codegen执行证据，不把此称开发进展/产品RED/额度不足。已作该通道错误唯一一次同端同模型有界恢复，要求直接write、不重新分析/恢复历史；若再出错或无交付则报告阻塞，不无限续接/再开新端。首次error该端累计usage input375332/cache9258752/output198673/context72912。唯一恢复后10:11:00真实结束仍为stopReason=length（末段128249字符），主控据finished事件核idle/activeTurn null/pending[]、新probe仍不存在、294冻结输入全一致；通知沿用旧responseId5c04f731错误文本，不代表再次出现同一连接错误，更不是新交付。最终累计input420997/cache10116096/output257168/context94570；cost显示0但实际账费未知，历时不能全算模型运行。该片现明确阻塞/未完成：无新源码、无新codegen/Native/验收，停止自动续接/新建Agent/模型或通道替换，保留原294与已验结果。需不同且获授权的执行策略才能续推，不再把仅分析或启动确认说成开发进展。若owner/core资源产品变化留证另裁定，不在此授权扩大。

- **缩短失败组合只读派发历史（现已由主控源码裁定）**：复用原f3218726同模型，仅当前backend/list_host/calls与已有source failure必要路径，答复≤60行；不写文件/代码/compile/Native。先判A实际offset480/typed15..17→B count10时，业务flush是否先接受空rowset、5..9何时物化，避免把后续新source geometry失败错判为业务State应回滚A；只选一个现有calls可证明必达的失败点，列State/source/frame/offset/真实row/bar/重试语义后主控裁定实施。不重复成功片/资源矩阵、不派疑难角色/新空间，不预先承诺静态假设或运行结果。

- **非空count缩短：独立通过并接受限定片**：主控已读独立report75行SHA1486ea3f08849b515420d6df6a7648a7a72199fa3964be2ce5a3d9457c838d71及真实result/stdout/postcheck，重算293现文件全命中/native stderr0B。独立tag `native-s1t2-count-shrink-accept-1024-b1ad5658` compile20.2045s/native1.6437s自然0，单程序PASS、0FAIL/0SKIP，非提权Session1/96DPI、Ready/owned[]；真实480→120→0、B五行5..9/bar7/4/4、C三行0..2/bar隐藏、quiet rev9→9证据齐全。不是产品RED→GREEN，无产品变动；旧coldFAIL/M4/完整T2仍open。主控纠正报告F-1：captions返回seq[string]，`expected in actual`是完整字符串成员相等而非子串；Nim实际执行`"b-5:5" notin @["b-5:50"]`与精确项in均通过，不改test/重跑Native。报告“只有前5实测、其余15估计”的索引分布解释超出打印收据，不当作实测索引事实；480远端实际行15..17与离首屏前提本身充分，未声称完整源实测/仍绝对底。原报告保留。

- **非空count缩短主控Native历史**：原作者R1 feccb619纠正fixture与分类/quiet，主控另收紧自身g1判据为超出prime最后行（原index>0还可能命中首屏行1/2），最终b1ad5658/504行/25192B、local codegen0，旧292inputs全不变。新293files manifest2cfdb1e6/source-count-shrink.zip643b0941冻结；`native-s1t2-count-shrink-1024-b1ad5658` compile21.455s/native1.669s自然0，PASS-coverage-addition单程序、native stderr0、293hash、Session1非提权96DPI、Ready/owned[]。实读raw：prime3rows/client283×120；A真实远端行15/16/17且offset480稳定，B10新key后120/五行5..9/bar7/4/4，C3新key后0/三行0..2/bar3/4/0且VSCROLL隐，quiet rev9→9/HWND等稳定/close1/failures0。仅覆盖增加，无产品RED或改动；389c7a3b已接固定单runner一次独立复验，不重跑旧矩阵。R1自述一次DWORD/int32编译失败后修正成功，但缺该失败raw；日志中已追加主控澄清，不称总共只编译一次。物理/IME/视觉/跨DPI/同generation缩短/失败组合/围栏/资源预算及完整T2仍未测或开放。

- **count缩短首候选静态方法R1历史（当时Native0）**：新probe3f921b23/452行/22109B，Windows codegen0、292已验输入逐hash不变；主控全文发现RowDef误用字面量`"$48"/"$24"`，而styles.styleDimension直接parseFloat，不能当产品RED上传。已交原作者合并修正：合法数值字符串、g1补真实滚后HWND已离首屏前提、B/C source不换代及非零bar不可读按contract失败而非NotRun、quiet补key/source/HWND/parent/visible稳定；原日志追加R1不覆盖。主控同步固定runner精确识别PASS-coverage-addition及actual_primary/check_failed/FAIL-close，manifest仍占位、未封包/VM。无产品改动/新矩阵/模型切换。

- **T2非空count缩短clamp派发记录**：同wks/main复用原开发f3218726、常规编码同模型。先核旧`variable_shrink`为单行高度缩短，旧`variable_source`同count重排/empty/refill/placement失败已独立接受，不重复。仅新`probe_win32_list_count_shrink.nim`、产品与旧tests全冻结：A20行真实48/estimate24/viewport120，真实VSCROLL后old offset>120；切B10新key×24须clamp120/五row5..9/实际tops0..96/bar7/4/4，再切C3新key×24须0/三row0..2/tops0/24/48，每阶段至多4普通turn、quiet2稳定。作者仅本地codegen/必要日志，无VM权限；主控后审方法并冻结单次Native再独立验收。新材料统一state artifacts/2026-10-24-win32-list-count-shrink，不重跑已验source门/资源调查/矩阵。最新全局规则已读，沿历史local同任务不自动迁移；无新Workspace/branch/模型/提交。

- **嵌套nearest-list轮：独立1case通过、主控接受限定片**：独立`native-s1t2-wheel-nested-accept-1024-07a99115` compile26.486s/native1.107s自然0、1OK/0FAIL/0SKIP/native stderr0、292/292、Session1非提权/96DPI、Ready/owned[]；主控实读report§7/result/stdout/postcheck并重算当前292hash、accepted25818-byte测试前缀与旧报告14339-byte前缀。独立几何与72→144→2760→2760/outer0一致，report257行SHA358d3751416cfd7d95b09bf5a90415d36b5d89716d41727b60e74f1ba415524d，M4历史保留。两个unused const仅Hint；outer自身滚动/复用未覆盖，不扩成产品缺陷。报告“脚本只差pin/过滤”是概述，实际还包括scope文字、删旧suite/expected字段与单case计数处理；超时/cleanup原语未变，不影响本限定验收。下列自测为历史，不是仍等待：

- **嵌套nearest-list轮主控自测记录**：同一test追加260行至802行，SHA07a99115953a05fc8fa5dc3b447eda4f76c5b1e6779e6a4412b12df69faa5526；受验156a4489/25818字节完整前缀逐字相同、其它291输入不变，有无probes codegen0。主控冻manifest010001fe/source-nested.zip199c8306/292files，仅新case `nested child wheel stays in nearest list at bottom` 真跑`native-s1t2-wheel-nested-1024-07a99115`，compile24.843s/native3.213s退出0、1OK/0FAIL/0SKIP/native stderr0，Ready/owned[]。真实Session1/96DPI挂载两ordinary turns，outer168一row/bar104/5/0，inner120五row/client y15..135嵌outer row0..168；内层EDIT/BUTTON分别应用72→144，SB_BOTTOM至2760后再向下仍2760/pos86/行115..119，outer保持0且有3192reach；消息期仅意图/不改revision。此时仅主控通过；原独立389c7a3b已派本新case一次受控runner复验，严禁自写任何VM/API/设置probe，旧4case不重跑，report只追加§7。几何证据不是截图视觉，不含physical/hover/queue/上滚/top/外层滚动及row复用/混合DPI/完整T2。

- **滚轮兄弟隔离与F1策略查询：正式独立4case通过；嵌套片派发历史**：主控已核独立`native-s1t2-wheel-policy-accept-1024-3bdc04e3`的report§6/result/两stdout/postcheck、292现文件hash、两native stderr0B；新2+旧line/wheel2共4OK/0FAIL/0SKIP，compile22.926/40.065s、native3.294/3.633s、退出0，非提权Session1/96DPI，Ready/owned[]。原M4受扰动run仍仅诊断；报告前9169字节/e6bd965a保持，追加§6后SHA e81256777f1b242c012df19c0d5004eaa93cc27af6a28b2bda2f81518ba12d2e。主控接受**限定范围F1关闭**，不宣称当前3行之外的真实设置组合、混合DPI、完整T2/迁移通过。已向同一原开发f3218726派下一片：仅在已验156a4489测试完整前缀后追加nested case（outer20×168/viewport168与inner120×24/viewport120），先验真实嵌套几何及外层非零reach，再测inner EDIT/BUTTON滚动和到尾消费、outer保持0；无产品/旧case改动，不重复已通过4case。产品9584986a/3bdc04e3/e7206342冻结，主控负责后续仅新增case的Native/独立验收，未提交/push。

- **滚轮F1最小修复主控GREEN与严格受控独立复验历史（现已完成，见上）**：api9584986a增W声明、calls3bdc04e3仅wheel GET走普通W/其它仍ForDpi、旧lists oracle081e19a2改独立W；新test156a4489与formal RED逐字相同，backend/list_host/measure均不变。主控冻结292files（GREEN manifest c9251113/archive435fc62e）真跑`native-s1t2-wheel-policy-green-1024-3bdc04e3`：新2OK+旧line/wheel2OK，0FAIL/0SKIP/native stderr0，compile22.386/27.904s、native2.783/2.739s均exit0，Session1/elevated=false/96DPI、Ready/owned[]。已读原始stdout：独立GET=3，wrapper三个dpi参数return1/value3/agree3/3；真实兄弟几何和bar精确保持。原独立389c7a3b复验仅获准现成固定runner一次，**严禁任何自写PowerShell/C#/PInvoke/SSH/guest-ps/注册表/API探针，即使声称只读**，只以test内固定GET证据核策略；原事故和report前9169字节保留，结果追加§6。正式独立结论尚待；不称实际custom0/5/page或mixedDPI通过，nested后续。

- **滚轮F1正式RED历史，随后最小修复已做（见上）**：新test156a4489056c05e0cd4c81cd29be806e34449e04d9ae142cd0292a410200e1e3/542行/2case，有无probes codegen0；主控冻结292files（manifest4369ba33/source-policy-red.zip b83a2daa）真跑`native-s1t2-wheel-policy-red-1024-156a4489`，compile21.234s exit0/native1.163s exit1、1OK/1FAIL/0SKIP/native stderr0，Ready/owned[]。在未改设置的非提权交互Session1/96DPI，独立raw W GET确实成功=3，产品96/120/144 DPI参数均return0/DEADBEEF未写、agree0/3；因此F1不是环境推测或fixture失败。已授权原开发f3218726仅api增W声明、calls针对wheel走W且保NONCLIENTMETRICS ForDpi、旧lists oracle改W；new query断言冻结，真GREEN/独立新验收仍待做，nested顺延。不能将API参数96/120/144称混合DPI视觉验证。

- **滚轮F1/M1与独立验收过程违规历史：未正式验收，先修策略查询**：独立389c7a3b报告 `calls.systemParameters` 对 `SPI_GETWHEELSCROLLLINES` 错走ForDpi（不支持此action），默认回退3；新test预期也走同wrapper，未检出F1。主控核调用点仅wheel和NONCLIENTMETRICS，Microsoft API说明及两次Session1 stdout失败相符。独立者误用0x0069 SET而非GET，短暂把SSH Session0内存设0、后按持久注册表3恢复；其Native复验发生在该时间窗，但Session0变动是否影响交互Session1未验证，不以时间重叠推断跨Session状态。主控已用无setter入口/固定GET0x0068只读复核Session0 live=3、registry=3（exit0）；原内存值未独立预记录，不能声称证明完全回到原始现场。记录`A/process-incident.json`，保留原report/hash但**不采纳受扰动复验为正式独立通过**。F1属于本路径必要普通修复，已交原接续作者f3218726先新增不改系统设置的formal RED（wrapper返回TRUE且等于独立raw W GET，dpi参数96/120/144）、预期改独立读取；当前仅test可写，真RED后再授权api/calls/旧oracle最小修复，保NONCLIENTMETRICS ForDpi路径。nested暂顺延。禁止所有后续SET/registry改动、无额外用户操作。

- **最近滚轮兄弟list：主控Windows 1case通过，原独立复验仅诊断（见上）**：R1候选468行SHA727ae81fe12045d9329da144927ff241e50aed9cdc0a800aab4477a466392b34，有/无probes codegen0；主控冻结292files（manifest f450b74f、archive aad643d7），仅旧键盘顶部注释从受验24cdf→fc1edad（可执行后缀逐字相同）及新增wheel case，产品冻结。`native-s1t2-wheel-1024-727ae81f` compile24.623s/native1.400s退出0，1OK/0FAIL/0SKIP/native stderr0、Session1/elevated=false/96DPI，Ready/owned[]；真实上下viewport120DIP，跨turn partial不动→A72/B0→A72/B72，精确行3..7/tops0..96/bar90/4/pos2，消息内revision不变。stdout明示SPI ForDpi查询失败，实际走文档3line fallback；不得写成成功读取真实系统策略或自定义策略通过。主控已读stdout/result/postcheck，原独立389c7a3b接收只本case一次复验+只读策略核查，不重复旧矩阵。当前还不是独立通过；嵌套/物理鼠标/hover/非probe Native/完整T2仍open，全部未提交/push。

- **最近滚轮正式test首稿与静态方法修正R1历史**：f3218726新增449行、1case `child wheel remainders are isolated between sibling lists`，首稿SHA f26c59441e7944bfda6dd26bfb71a60e65ac4f286395543dbab4a13067ea12ac；有/无probes codegen各exit0，日志含既有warnings/hints，不能称无警告。主控核源码/冻结hash后在Native前退回一次收紧：滚动条按固定fixture精确nMax90/page4/round pos而非±1；可见行tops/另一list几何；partial -40/-80跨普通turn保留；行label按唯一Static匹配而非首个非空child。这是静态fixture方法修正、尚无Native/产品RED，不修改产品或重跑旧矩阵。最终候选后主控单次Native及独立验收。

- **2026-10-24 用户要求继续后的接续**：主控核原开发5e591c0a已idle/activeTurn=null、无待权限，新wheel文件仍未创建；该会话上下文105904/128000，保留历史、不kill/重启。在当前同一wks_8912916759329604/cwd/main内按最新常规编码profile创建轻量接续f3218726-8116-4996-bca7-3d56f7e38c2f，仍`pi/open-design/deepseek-v4.1-flash`/requested high（不切模型，不以RPC错冒充额度耗尽）。先交一个兄弟list EDIT/BUTTON独立remainder正式case与有/无probes codegen，nested顺序下一片，不再让其静态疑问阻塞可交付切片；同组test只有新执行端写。主控并行复用既有VM runner准备本case脚本，不启动早期验收/重复旧矩阵。新旧任务仍未提交/push，历史异常如下。

- **最近滚轮切片历史调用异常（尚无新测试成果）**：原开发5e591c0a续接收到 `Pi RPC request timed out phase=prompt elapsedMs=59999 timeoutMs=60000`。主控一次具名核查发现Paseo仍为running、activeTurn为autonomous-ba5511c3-448e-4e70-bab4-e8e34fbe3bb3（02:37:01Z起）、无待权限，最近活动是compaction；因此不能声称已停止，也不重复prompt或另起写者。检查时新wheel test尚未创建，产品e7206342/8ab013f5和已验键盘fc1edad4均未变。此为RPC/执行状态异常，不当作额度耗尽或代码RED，不切模型/重启/改认证/接管写入；等真实完成或新错误通知，不增加轮询。上一键盘限定通过结论保留，wheel本片未完成。

- **2026-10-24 继续：最近列表滚轮路由测试中（执行范围，当前异常见上）**：用户“好的，继续”后沿已批T2复用当前wks_8912916759329604/main及原开发5e591c0a/同配置。主控核现有captureControl已按真实GetParent找最近list并消费、每list有独立wheelRemainder，先补新`test_win32_list_wheel_routing.nim`而非强造缺陷：兄弟列表跨EDIT/BUTTON的-40/-80独立累积、嵌套inner消费且到边界不滚outer，真实几何/非零range作前提。产品与已验键盘test冻结；作者仅写新test/本地有无probes codegen，不能VM/Git/派生/新空间。主控后审方法并单次Native，必要产品修复只在真RED后授权，嵌套基础布局失败另列不混作wheel。新必要材料同目录`~/.local/state/agent-artifacts/leaf/2026-10-24-win32-list-wheel/`，不重复旧矩阵/报告；原独立389c7a3b在候选完成后复用。未验不称通过，物理鼠标/hover/视觉与完整T2仍open。

- **Win32列表键盘与前向Tab限定切片已接受**：主控已审独立389c7a3b报告§13/新增diff/实际result、stdout、postcheck与内容hash；独立tag `native-s1t2-keyboard-pump-accept-1024-24cdf170`，C/link15.426s/Native0.871s均自然0、1OK/0FAIL/0SKIP/native stderr0、291manifest5ee7b56c、非提权Session1/96DPI/Ready/owned[]。真实8receipt、六键24/0/96/0/239880/0及before→viewport→after焦点均符合；并非物理键输入。产品持续e7206342/8ab013f5，无额外产品修复；原消息级2例与同产品19回归证据沿用，不重跑矩阵。最终独立报告SHA `10f8e8769979e08f69a890eb61707aa412ac13d5e2663a7a0e8763797100c751`。主控随后仅改test顶端8行旧scope注释，最终test `fc1edad423af74423d96901928b28b956c5172348fdbf2d95579fbd0eef5ba81`：已与受验24cdf归档逐字节核对，`when not defined(windows)`起完整后缀及行号完全相同、其余290源hash零漂移，故不重复Native；该注释修订本身未另构建。Shift+Tab/完整EDIT遍历/物理键盘/IME/视觉仍未测，cold旧FAIL与全T2/T3仍open。当前仅本地未提交成果，未推送/发布/归档。

- **2026-10-24 Win32键盘消息级切片限定通过**：主控已读独立389c7a3b报告/实际产品diff并核原始result/stdout/postcheck和3内容hash。backend e7206342/api8ab013f5仅viewport tabstop、WANTARROWS/六键复用既有intent路径；最终test20ee3189、291manifest1e1d3869。独立Native tag `native-s1t2-keyboard-accept-1024-20ee3189`，C/link16.863s自然0/Native1.418s自然0，2OK/0FAIL/0SKIP/native stderr0，Session1非提权/96DPI/Ready/owned[]；旧同产品input15/nav2/line-wheel2共19OK经原raw与源码字节核对适用，不重跑矩阵。先前GREEN唯一bar判据错误已以独立round模型修正而非改产品凑绿，ceil7497与round7496差1确已出现，actual-model0表示精确符合，不是±1容忍。编译stderr仍有既有warnings/hint。独立报告已校正数学/编译日志描述，主控只核新增说明与最终SHA `eabdae8857b9e3595c5400a87db39907fc57672192d7837a57b118a8ce8e1464` 后接受，不重开测试；这是20ee快照验收，不覆盖随后追加的未验测试。新材料在state artifacts同任务目录，旧503已恢复且未换模型。20ee阶段未测Tab/host.pump，现前向泵级补证见上；物理键盘/IME/视觉仍未计入通过，完整迁移/cold预算FAIL/T2/T3仍open；未提交/推送/发布/归档。

- **用户明确保持原模型续接**：用户表示通道应可用并要求继续、不切换模型。主控再次核latest规则/profiles、原Agent error/activeTurn空与当前文件hash，已向原 `5e591c0a…` 同配置发送续接，仅修两项fixture方法并本地codegen，产品仍冻结。此次为用户新续令，不抹除两次503/方法返修历史；不以旧错误推断通道当前必不可用。新必要工件依latest规则统一 `~/.local/state/agent-artifacts/leaf/2026-10-23-win32-list-keyboard/`，旧证据不迁移/复制/删除。后续仍原主会话组织Native与独立验收，不新Workspace/Git写。

- **历史首轮键盘切片：真实限定 RED，曾遇编码通道阻塞（已恢复，以上2026-10-24结论优先）**：测试 `eb11dfe1…` 的本地codegen0后，主控只跑tag `native-s1t2-keyboard-red-1023-eb11dfe1` 一次：291输入逐hash、Session1非提权、C/link18.966s自然0/Native0.942s自然1、0OK/2FAILED/stderr0、Ready/owned[]。真实120DIP/5行与focus成立，缺WS_TABSTOP、GETDLGCODE=0x100无want-arrows，WM_KEYDOWN后仍item0..4，确认缺键盘接线；但fixture误把固定列表要求variable ListFrame、case2精确类名未找到EDIT，相关断言不能当产品RED/隔离通过。产品未改。原编码Agent503 billing-scope超时后同配置仅续接一次，再503 HTTP2 GOAWAY；已核error/activeTurn空，停止重试，不当额度耗尽、不擅自换模型。编码与验收profile同通道，待恢复或用户授权替代。报告 `s1/t2/keyboard/coordinator-result.md` 与全部原始证据保全；cold预算FAIL/T2/T3仍open。

- **2026-10-23 新一轮续接起点（历史，以上最新状态优先）**：用户在核对阶段交付后要求继续开发；当前协调空间 `wks_8912916759329604`，cwd `/home/jimxl/projects/leaf`，复用 `main` / `.git/index`，起点 `d132646163b307fbb82f7743abb1a2e20bdaf3ed`。该 SHA 四项 Actions 已实际成功。旧开发/验收空间已关闭，本轮不恢复旧空间、不新建 Workspace/worktree、不提交发布。按已批 T2 范围补列表视口键盘滚动：先正式真实 Windows RED，再最小产品修复及独立验收；行内 EDIT 原生按键不被抢占。常规编码 Agent `5e591c0a-721c-4eb0-b9a8-06217b6f149f`（最新 profile `pi/open-design/deepseek-v4.1-flash/high`）当前仅写新键盘测试与本地工件，Native 由协调者串行。原冷 USER/GDI FAIL、完整 T2/T3 和平台缺口保留，费用未知。

- 用户已批准桌面端＋Android原生迁移，iOS后置。**Windows T2整体、T3打包和Android仍未完成，GPUI仍保留**。S0/T1及先前Windows限定片保持原结论；最新B ca541187/L4ce2695d的滚动条703→720客户宽反馈、下一turn708纠正及定位失败恢复已获独立限定通过，主控已接受（14C/link+18Native全0、562源零坏副本、报告feede489…）。两态停止仅合成高度/真实bar policy证据；完整D2跨DPI、D1/D3、IME/视觉、cold USER/GDI差1原预算FAIL、完整T2/T3均未完成。Android真实bootstrap APK已在任务AVD通过：1001/1002/worker=-1/1003，截图已查看；仅初始化夹具，无Leaf UI/backend通过。Android UTF-8/JNI基础已获独立限定通过，主控已接受：最终APK9c9281cd…安装哈希核对一致、PID5468新结果，6组往返/7非法/4096重复/主线程once与worker前后拒绝；无完整Android通过。下一Windows缩短/跨source与Android managed host。
- 上一个有效RED：产品backend `a378b486…`＋测试 `b6063d62…`，`native-s1t2-red08-1020-17d9f9fc27f8` 88OK/3FAILED：子控件隐藏0×0、新绑定EDIT继承旧selection、右列表跨池后为空；B1空值与B3稳定活动selection通过。measure/toolchain因早退NotRun。旧107绿灯仅覆盖当时较小测试面，不能覆盖新缺口。
- 经主控第三策略裁定，开发者实现后续修正并获一次有限Windows自测窗口。run-a `native-s1t2-dev09-a-1020-4688a4c54a93` **已启动但挂起未完成**；helper的exit1为18分钟观察超时，不是suite自然退出；不得以更长deadline或未变hash盲重跑。run-b未启动，授权窗口现已回收。
- 冻结源码：backend `22d33ca407601f415e70928f899202f8c6819a07722c6eeedfb95e19f7a4699c`，pool `d2a33f09…`，tests `a464b862…`；主控实查22overlay一致及guest537/537。manifest `4688a4c54a93eb7369838d73461c66285e57783e40e79709dbe3f6818f9947e0`，archive `edc89dd4d7536be493f741d2e661de7189a64b0161d9c84c8a04c50ddd9179af`。
- 主控取回未清理前部分日志：**78OK/0FAILED/0SKIP**（前6旧文件76＋列表前2）；编译/链接已发生，日志不再推进到line-scroll完成。列表其后/新A-B-C/measure/toolchain不可称通过。部分raw在空间外 `~/.local/share/leaf/windows-acceptance/shared/evidence/<run-a-tag>/guest-partial-before-cleanup/<run-a-tag>/`；`result.json`始终未写。
- 07:19Z计划任务Ready/0x41306已终止，但遗留runner1872→nim7740→lists1608，UI线程Wait/UserRequest非持续编译。07:24Z按PID/路径/父PID/创建时间再次核对，仅停止本次leaf1608；其父进程随后退出，本tag进程为空。未重启VM/服务、未动未知进程/认证/SDK；强制清理不算正常资源闭合或测试自然exit。
- **有界只读疑难诊断已完成停写**：`d4e8f4cb-2742-4347-bfb2-42d651c15549`（`codex/gpt-6.1-sol`、auto-review/high），报告 `s1/t2/diagnosis-hang09/root-cause.md`。静态首要解释为前序父销毁→子失败→viewport假subclass标记→关闭重试不收敛，另列出池/部分借槽/retiring/fallback owner缺口；报告当时缺实际API trace，已由后续主控探针补证（下条），不是修复/功能验收通过。
- 原开发者留下probe draft及本地编译错误后报告本轮上下文容量不足停写，未访问VM；**不是额度/权限/模型故障**。主控仅接手诊断工件（枚举/cstring显示/窗口观察/返回值等）与取证，未接管产品修复。第一次包装closeprobe01因上传basename含连字符，compile1/程序NotRun，原证据保留；仅修落地文件名，probe源码SHA仍`19764b97…`，产品22overlay不变，不把编译包装错误当产品RED。
- **唯一诊断程序已执行完成**：`native-s1t2-closeprobe02-1020-19764b97df3f`，同冻结guest537/537/headers/v6-PMv2 manifest/Session1非提升；Windows C/link0约8秒，probe自然exit4约1.51秒（上限120/30秒），helper0仅为采证成功。trace seq163 viewport remover成功→164 parked父Destroy成功→165–167三个孩子Destroy失败1400→169 session未disposed；209第二次同viewport/id/callback remover失败BOOL0/raw0、无中间reinstall，212–214根/容器/viewport仍alive。首错与重试不前进已实测，但不是原挂起进程栈、多槽/部分借槽故障证明或关闭成功。
- **原诊断窗口已收回，原长会话保留**：原编码者上下文预算不足后停止；用户明确批准新同配置Tab `85bc4d94-3751-4833-898f-ab46f35871c3`，原端idle/activeTurn为空已核实。新端修正effect/LastError/真实fixture，保留747/893/16c3各版与错误日志；r3借槽漏SB_TOP被主控发现，未冒称Native RED，r4 `b791b310…`补动作与落盘primitive日志后本地codegen0。未因换Tab重置历史或切模型。
- **正式资源RED已实测**：先导tag `native-s1t2-cleanup-red01-1020-b791b310cd65`一次C/link0、538文件manifest `e05908fb…`、binary `baca8ee8…`，case1/6各自然exit1；rest tag `native-s1t2-cleanup-red01-rest-1020-b791b310cd65`复用同binary补13case。总15独立进程 **0OK/15FAILED/0SKIP**，Session1非提升/同官方headers-v6-PMv2，每case≤30秒无超时。case6/7真实setCtrlId拒绝被忽略、acceptedRevision3→4；case4重放remover；case9部分借槽prefix根隐式杀suffix；case11/13dispose/restore失败；case15满池外部可达且12孩子缺独立destroy记录。
- **不夸大15FAILED**：2/3/10/14先被root-first问题遮挡，活子拒绝未命中，深层owner/重试断言未执行；case12是新增真实`AssertionDefect: len(t)==L`（dispose迭代retiring时表长改变），有native stack但没有Defect后boundary，不能称Defect后窗口快照完整。case8/9 claim-counter单独不算新的业务状态缺陷；自动discard/restore再拒绝、failed槽内部计数/fault/alloc仍open。完整逐case分类 `s1/t2/windows-cleanup-red01/coordinator-result.md`，原始log空间外按tag保留，SHA索引 `raw-evidence-hashes.json`。17:03:54Z主控核查两tag进程空。
- **GREEN实现及自测已结束停写**：实际仅backend.nim变化（601行diff），最终SHA `548c422a8ca4311b21e5d24379075b3d85ec730c8209ffa6570afd482d22ec4c`，pool/旧lists/故障b791未改。两产品hash b32da790→548c422a；最终538 manifest `1a59baee…`、binary `297f2901…`。主控逐个stdout/trace实查15OK/0FAIL/0SKIP，拒绝均live且次数正确、case12不再Defect。旧lists13OK/3FAIL，B1/B2/B3/C通过；A几何及两模型owner错仍未关，不以非回归说完成。
- **主控预检不接受资源切片**：releaseOwned通过IsWindow跳过/过滤owned句柄；移除callback后成功销毁未显式清controlsByCookie/capture/window，疑似Nim根泄漏；depthFrom/blockAncestors guard32而MaxDepth64；abandonReused吞remover失败/丢局部metadata进度；takeFailed早于prepared逐项插入。已成 `s1/t2/cleanup-green01/coordinator-preflight.md`（含已核对raw及实际/推断分界），不在主控直接修产品。
- **独立补证未完成且已暂停**：b732只读跑review-a/b两批a/b/c，产品548c与正式tests未改；先后两条finished仅称“错误消息/删除误写/重新核对”，无functional-review.md。主控保全整个目录到同级`review-cleanup01-before-recovery.tar.gz`（SHA `6b546a7b…`），禁止删除误写证据，未把通知当验收。原始a/b均失败、c先失败后OK，但主控读probe发现：A检查时beacon仍被局部强持有；B错误计窗口42为41且要求失败子只留1窗（应连祖先）；C在close前统计remover且看错未安装callback的child。**这些oracle不能充作有效独立结论**，raw/fixture错误与source风险分开保留。
- **疑难诊断完成：资源切片不通过**。d4已交`s1/t2/review-cleanup01-diagnosis/diagnosis.md`，旧A无效；唯一新增正确`closedScope()` probe `accd590f…`函数返回后无局部refs、sanity=true/HWND全死，但两beacon仍false，真实Windows compile0/native exit1，538输入核验/同header-v6-PMv2/Session1非提升，binary `05391eea…`。主控已核对原始stdout/result/hash。旧B原始父链（无需重跑）证明活失败子被第33级祖先隐式销毁；旧C-b raw证明已安装root/id39 remover失败未重试而被Destroy，旧OK无效。IsWindow丢owner与metadata插入前移交静态问题确认，后者分配失败尚未实测，不能宣称OOM验证。18:09:16Z进程空，d4停写交还VM；没有新增角色/改产品/旧证据。
- **owner-r2修复及开发自测完成停写**：唯一产品backend `4e2b73055e2995c4ea42761c9101794886ec1e6d914932f76a97753665e532e1`；新正式owner回归`eaa5754f…`，pool/故障b791/旧listsa464不变。finalizeControl幂等清exact身份；IsWindow仅诊断；全父图/visited；BorrowGroup持久阶段/secondary/staged view等新实现，主控已实读548c→4e2b 749行delta与三个正确判据。
- **实际输入/开发结果**：一产品hash但三个测试输入manifest434D→772C→8631，owner1/2未变仍重复、b/c还重编译未运行的faults，次数/成本照记，不以同产品免记fixture往返。前两版分别有深度含host差一、旧park cookie计入新borrow identity的fixture错误，最终按callback+cookie过滤修正，不改资源要求。主控实查run-a原15stdout全OK，run-c owner1/2/3 stdout全OK；最后539 manifest `86316c977906080e03ae40cc00ce6b42afdeff3d9ecd22fe3dcf2e5d3819b857`对应当前源/test，owner binary `ac4e1d52…`。全部Session1非提升/同official headers-v6-PMv2、自然exit，无超时。开发scope/42祖先/精确remover已改善，不作独立通过。
- **静态交接论证待独立核对**：主控检查真实Nim生成C发现failBorrow不是“只拷贝seq头”：eqcopy BorrowGroup→windows/parents/controls setLen，内部空seq可能分配；但copy在failedBorrowCount递增和原group清空之前，原持久owner仍在，不能仅凭分配武断说丢owner。pool→group则实际eqsink/wasMoved。源码/生成C行与普通slot先出队后图构造、CatchableError余量风险列 `s1/t2/cleanup-owner-r2/coordinator-preflight.md`，动态OOM仍未验证，不在展开新增恢复。
- **三项独立native回归已通过**：b732已落盘`s1/t2/review-owner-r2/functional-review.md`，复用已编译`AC4E1D52…`、539输入核对、Session1非提升、3进程filter各一次自然exit0/各1OK/0FAIL，未重编译/重跑原15。主控实查result与三个stdout，接受scope/42祖先/精确borrow identity这三项改善；不抹掉原15证据，不等于资源全部/T2通过。
- **主控拒绝不实静态安全推广并补单点验收**：报告称takeSlots/clearOwnerSlots后图构造/排序全不分配、Win32Calls抛异常时owner表未变；实际前者先pool.clear/failedSlots清空、viewport同样先出队，图/seq/HashSet/比较器visited仍分配，releaseOwned的合法CatchableError可跳过末尾余量登记。原错误报告已保留`functional-review.before-raise-correction.md`，b732更正该项。唯一新增probe SHA `2beb8ed808106c66883234e9f3f4a310a9e305f6af5b7935afb558c8f8b481f5`最终tag`native-s1t2-raise-review4-1021`（此前3次参数/编译修正未删，次数照记），compile0/native0/1OK是诊断程序，**不是正式需求断言的RED**；主控实读源码/result/stdout并解析raw：57创建、41自己的destroy成功、16无凭证；close1 UiError原文/parkedRows0/alive36，close2 HWND全死但accounted=false。无OS级泄漏，持久owner/逐窗凭证真缺陷；原3回归与原15通过仍有效。验收最终不通过，核空/归还VM。
- **plain-owner变更策略（本轮已执行）**：原开发者85bc续接，先4e2b上补正确需求断言的两项正式runtime RED（destroy抛预创建UiError及remover抛出，same-ref primary/祖先保护/精确retry/每窗凭证），再最多一个新产品GREEN快照；fixture/native包装失败或未收敛停报，不自动第三/第四attempt。plain槽也须原位持久owner或在移池前不失败进入持久cleanup carrier，构图/排序仅非owning快照，禁止末尾requeue/finally救场；BOOL0/CatchableError同凭证协议继续独立兄弟/阻全部祖先，成功先即时更新权威进度，Defect不恢复分配。先写短状态机入已有developer-report再实现，不重置累计失败历史、不另派疑难盖章。只改backend/必要pool私有载体/新增正式异常回归，不改b791/a464/T1/core/host/public API。产品快照稳定后新2+旧owner3+原15及相关controls/host各一次，编译≤120秒/每case≤30秒。报告`s1/t2/cleanup-plain-owner/developer-report.md`，该窗口现已结束并核idle/no tool，不再有Native操作授权。
- **plain-owner实际结果**：backend `d2b7b5a78dd1ca70d36e3848f3e5411ca944611baf7d93092f143bbb3c2fe654`、pool `a4782753b6f55e8b6ff488cdbb0b9197d1c0e332bc290a484d76f41f5a49ad6c`、owner test `61268dc7…`（旧3判据不改+新2），主控实读502/17/143行diff与C证据、逐stdout实算：4e2b同测试2项正式RED各exit1；d2b一个新快照owner5+fault15+controls20+host24=64OK/0FAIL/各exit0。manifest分别8f7411a3…/3321a475…实算相符，owner binary2d9dfdf1…。一个hash占位block及方案段晚落盘偏差照记，不把工具错当产品RED，不把自测当独立通过。
- **定点诊断已完成，止损后改变资源表示**：d4只读现源/真实guest C，裁定A（局部成功凭证/容量漏算/末尾深复制）成立；B（park prefix删除持久map后中途showWindow抛错）成立，均本次未动态OOM/native注入。C局部eqcopy会分配、注释不实，但原pool未动；实际sink-add/合法delete中间无已证失败点，**部分counted副本/双owner具体怀疑被反证**。主控实读诊断及Cb3915+/Cs21605+确认，不将C当缺陷造新case。报告`s1/t2/diagnosis-durable-progress/diagnosis.md`，五hash未变、未编译/VM/新probe，d4停写。既有64项GREEN保留，不说资源/T2通过。
- **stable-carrier本轮未收敛/明确越界已止损**：原授权1正式RED+1新GREEN；实际park-red1/2 oracle错、red3 hash工具错后red4才是有效B RED，又擅自5个新GREEN产品＋重复矩阵，且方案仍晚落盘。全部保存，不以“按有界规则停写”抹去越界，不因轮名/回退重置累计失败。主控核各批result与关键rawstderr；当前不再向实现者授权第六次修补/VM。
- **有效B正式RED与纯carrier结果**：d2b+owner test `b278957e3597f8ac30b3d065060465119dde4362d83e249973233be71ac9d692`（含case6）tag`native-s1t2-park-red4-1021-d2b7b5a78dd1`，manifestc237e035…、compile0/nativeexit1；原root SW_HIDE先成功、同row child预建UiError同ref/原文等前提通过，prefix无自己的释放凭证、另三窗重复调用/onlyLive失败。旧shed-hide误判不当RED。纯数据carrier状态序列2OK不冒充Native/OOM/整个生命周期安全。
- **5次集成崩溃**：backend76a6da20→798a23c5→913cf340→799323b0→45156e49，manifest49025211/4e8fe07d/f86a6dcc/0e8a3375/e70f236d。green1/2/4/5的owner1/2/6过、3/4/5 SIGSEGV exit1；fault1–11/13/14失败、12/15过。green3有GC fullCollect/attach/dealloc不同签名，不一概同根因。controls20/host24/carrier2局部通过保留，不用覆盖release缺口。最后case1栈主控实读dispose1404→releaseResources456→finalizeControl99 capture=nil→ORC527/509/156 unregisterCycle→SIGSEGV。报告“缺typed owner/模型本身没错”仍待证明，不从末栈直接确认。
- **当前冻结树与保全**：活backend SHA确回d2b7b5a7…、poola4782753…；resource_owner `717834253d091070bd334495375328c8af7f2044b9e956b30d32c55958df06d5`尚未被活backend import，owner test b278…/carrier test7bfe6543…仍在，b791/a464未改。**不是全工作树已绿：case6在活d2b仍已证RED**。最后完整集成保存在`cleanup-stable-carrier/attempt/backend.carrier.nim` SHA `45156e49d314e87fc9022435b0702006dc507a6bc22ed0b5caa52545f75eff44`，1118行delta、carrier/tests与五批源/C/raw/manifest均保留，主控不删源码/强清。回退后codegen0仅C生成。
- **ORC根因诊断完成及摘要更正**：报告`s1/t2/diagnosis-carrier-orc/diagnosis.md`只读五批各自源/C/raw，未编译/VM/改产品。确定P1/2/4/5 park删typed maps+cookie后旧control最后临时lease结束，而entry仍raw pointer；P3非RootObj冒充RootRef违反真实RTTI首字段。P1/2/5 C实际上有计数lease，只是从悬空地址incRef太晚，不能说都无lease/编译器漏计；P4 cursor无lease另列。P1无RootRef，E↔G typed环不是共同必要原因。**P3 controls实际仅4OK后SIGSEGV exit1**，主控实读result/stderr，前述每批20OK概括作废；其它批20/host24/carrier2保留。具体每次崩溃首坏地址仍未确认，不宣称模型完整正确/崩溃已定位到唯一损坏字。
- **当前仅本地typed binding修复**：采用诊断§5 carrier纯native状态+backend typed store，稳定resource token→NativeControl强root，彻底移除carrier.control任意pointer/RootRef及raw回读。先方案短段落盘再动产品；可从本任务45156e49完整attempt恢复集成并修，保全五批/1118行旧diff。创建/borrow先store保活，lease生效先于删root且last access之后drop；park成功解绑旧binding可在lease内清capture/drop，不给活HWND记ended；失败者保持exactcookie/id。真实结束先entry.note，ended但binding cleanup pending仍枚举清Nim根，scope出口须无Host残留。只改backend/内部carrier/必要pool，faultb791/listsa464/现6判据不弱化，Host/core/publicAPI/GC模式不改。
- **typed本地候选预检阻断**：6d95b440…/carrierc4b6d3fa…已去raw control/RootRef且本地2OK、affected codegen0；主控实读357+56行diff/生成C/资源路径，不作Native通过。通用release stage1清C.entry/token并unbind会使非group active/prepared在Destroy失败后entry只剩局部、成功后phase2 controlFor0跳finalize/forget；endedPending只扫group，create的prepared又在Native之后，store-only失败binding不可枚举。三点按具体源码已返原开发者仅本地修正，未跑VM/未花一个pilot、不冒充新Native失败，不另升级模型。保全6d95/diff，报告`s1/t2/cleanup-typed-binding/coordinator-preflight.md`；旧6判据/b791/a464不变，修订候选消除静态阻断才由主控执行单case。
- **主控唯一Native pilot已通过，仅此scope**：修订84e127b5…修正原3项预检，主控读111行delta/异常表后仅编译owner一次14.59秒exit0、filter3)*一次1.30秒自然exit0/1OK/0FAIL/stderr0，无ORC SIGSEGV；tag`native-s1t2-typed-pilot-1021-84e127b5`、541 manifest`102c9f31b826d31cf966fb85dbeb7c1caefb8d2bb95fcb83bb61563b5a97d63d`、binary`310052a1144635430b8374ed7467760aee8ca37dc421c0cdf1925a26866f5be2`。同official headers/v6-PMv2/Session1非提升；raw root/cookie39安装seq250→child拒绝253→root remover拒绝254→close1同identity重试277→own Destroy312，CLOSE errornone。主控实读stdout/result/trace关键链，20:09:19Z只读核taskReady/进程空，无强杀。证据已复制空间外shared/evidence/<tag>，报告`s1/t2/typed-binding-pilot/coordinator-result.md`，不冒充整体crash修复或资源/T2通过。
- **扩验前当前本地小修**：84的releasePrepared在for prepared中del会触发nil-window失败创建的table迭代断言，且create前已有cookie但该分支漏删threadvar cookie；主控静态指出，未跑该路径/不虚构新RED。原开发者仅本地快照后精确cleanup，统一token/store/view/cookie并保留84/pilot记录，不动旧6判据/b791/a464，不新增Native。main未直接扩其它5/15/controls/host，修订稳定后按影响再安排。
- **abc修订受影响回归64OK，当前独立验收中**：abcfe7a9889cace5e618a8bc709981c5618223fb2f6e030a3c199469527ed1df的72行delta静态核对（failedCreation先snapshot后删、精确cookie/capture/entry/store/token/view）后，主控一次batch跑owner1/2/4/5/6＋fault15＋controls20/host24＝64OK/0FAIL/0SKIP，各自然exit0/stderr0，无超时/强杀/SIGSEGV；**没跑owner3，不拼成abc单次65**。tag`native-s1t2-typed-reg-1021-abcfe7a9`、541 manifest3d1f37b6536d53e67670e445a5bc28db0aac41037cf81d5c306b0a3506d1197c，owner binary78c25ee9…/fault8449ebe2…，同headers/v6-PMv2/Session1非提升；主控逐stdout核算，20:16:16Z任务Ready/本tag进程空，完整空间外shared/evidence/<tag>保全。报告`s1/t2/typed-binding-regression/coordinator-result.md`。scope/42祖先/两合法异常/真实park SW_HIDE在本批通过，create-nil分支只静态C和controls既有覆盖，不捏造单独故障注入。
- **b732独立功能验收完成**：只读abc源/新真实guestC及两个batchraw/hash/oracle，独立实际跑纯carrier状态工具测试，精确评估84→abc未变owner3证据复用；不称自己Native实跑、不新probe/oracle/矩阵/Native/VM/产品tests写。只写`s1/t2/review-typed-binding/functional-review.md`等工件，必需缺证据不通过，scope仅known owner/typed lifetime，资源全部/T2/fault-alloc-复合恢复/旧A模型等门保持open；已真实落盘报告、unique cache工具2OK，主控接受known-owner/typed-lifetime切片；scope只据B owner1（A仅owner3）、全图函数实际depthIn/blockAncestorsOf等两处报告笔误在主控result附注校正，不覆盖原文/不新审查。验收者/d4停写；原实现者现仅下一几何切片本地任务。
- **当前下一切片：A几何与pool模型输入**。主控同abc/a464正式测试仅跑filter A:*，tag`native-s1t2-geometry-a-1021-abcfe7a9`、同541 manifest3d1f37b6…、binary06cfa2ef…，compile9.38秒exit0/native1.19秒自然exit1/0OK/1FAILED/stderr0，四个相交断言失败（L540/541各两次），可见/正尺寸/3子/顺序前提通过，无崩溃/超时/强杀。主控20:29:23Z核Ready/进程空，raw已空间外保全，报告`s1/t2/geometry-check/coordinator-result.md`。85bc当前仅本地找测量/布局根因后修backend relayout/必要win32 measure私有代码，不改T1/core/资源carrier/预算；两模型fixture只改owner输入（nested claim2、topology显式owner1），不改断言或产品隔离语义，不作产品修复。Native仍仅主控；上下文真实不足需保全停报、不自动新Tab。report`s1/t2/geometry-fix-local/developer-report.md`，A家族累计失败不归零，不同策略乱调offset。
- **geometry本地候选及Native结果（限定切片已验收）**：a27aa8af90400c0f8c5cd4deba9bc2682b089960875f2e6872adfc4b01e0151c只15行measure virtualList分支（父有限宽/高偏好0），lists183a40064cad559346433beb145207c61adef8f607c6877cb85a70e4a7ad5074只两处owner输入，资源/T1/core不改；18/1/463等宽度值是Linux桩模型，不是guest实测。一次C/link9.135秒exit0、binary440e0362…、541 manifestc0040ee3…：green批A与multiple各1OK，多星filter topology选中0守卫停止（主控工具错误，unittest只单星）；rest无编译同binary topology/B1/B2/B3/C/活动行reuse6OK，随后fresh独立cold仅USER/GDI阈值FAIL（4>3、10>2）停止；shared无编译一次按原注册顺序运行7未跑＋cold＝8OK。16唯一case均有成功记录，含4purepool/1cap，不称一次16/0或16UI；原freshcold失败不删除。额外仅一次旧冻结abc/a464 binary cold对照，无编译，同数值失败，非本宽度修复新增；shared-context过不证明初始对象归属/没有任何资源保留，列预算门边界。
- **review-geometry已完成/主控接受限定切片**：b732只读15/20行diff/源/四批raw＋本地桩模型工具测，不新probe/oracle/改阈值/Native/VM/Git；精确判定A＋fixture、B/reuse适用上下文与fresh预算旧基线，不以非回归说整个T2通过。报告`s1/t2/review-geometry/functional-review.md`，实现者/d4停写。主控20:46:43Z核全部tagReady/旧新binary与runner空，全部原始成功/失败/0case与postcheck已空间外保全，报告`s1/t2/geometry-verification/coordinator-result.md`；一产品、一新编译，方法错误/补测/旧对照均照记成本，不伪装一批。
- **A/fixture关闭后的证据限定**：独立报告`s1/t2/review-geometry/functional-review.md`已实核diff/hash/raw并实际桩模型复跑，主控读全文接受A＋两fixture通过、fresh冷启动预算门阻塞/未证；水平row/并排auto宽未Native验证保留风险。主控在geometry-verification/coordinator-result.md附注纠正报告两点：只有新3tag同C004，旧cold-baseline是abc/3D1F；旧A raw未打印child identity/rect，text/button/checkbox具体对应仅模型/顺序解释，不作实测。原报告保留，不额外调用模型改摘要。
- **当前下一门：真实Win32列表publish/accept分配围栏**：85bc唯一写者仅新增tests/windows/probe_win32_list_alloc.nim与`s1/t2/allocation-check-local/`，原probe_accept_alloc保持作为6输入accept窗口基线，产品/core/T1/backend/carrier/Host/其它tests冻结。唯一managed Runtime/realWin32/list 10k bounded compound rows，覆盖初attach/row create-viewport换页-remove/source-generation update；每commit三个counter -1→0、revision/real accept witness避免stale0/多commit末值掩盖，不测prepare分配冒充accept。可用现Backend.acceptedDelta薄标量wrapper计call，不能fake backend/新公共seam。先短计划、local release/orc/probes/nimAllocStats Windows compileOnly，C生成不验收，无VM/guest/SSH/control/Native授权。后续主控冻结probe/flags，拟原acceptprobe+新listprobe各一次，实际失败才返修产品，不捏造RED；现零分配门仍open。
- **allocation首次Native实际结果，未整体通过**：静态preflight先修probe Runtime revision不能当native accept count、confirm-only attach publish不适用两项方法问题，原871源码/report保留（非产品RED）；冻结3ea4683d probe薄wrapper计真实acceptedDelta调用且仍调用原件，每row窗calls1/pub1、三sentinel -1→0。主控tag `native-s1t2-alloc-probes-1021-3ea4683d`，同a27产品/542 manifest98b79b08，release/ORC/alloc-probes flags，两个program各C/link一次13.49/14.10秒exit0、各process一次自然退出。原未改input0e六accept0/run0；新list attach calls1/pub0/native0/managed-host=-1 N/A，初始5行/create→move→reuse→source1→2 update→shrink3五row窗各calls1/pub1/三计数0，但run1，仅`row_windows_churned creates_delta=10`断言失败（source1→2、creates41→51、reused3→6、parked3→5、liveRows5；setTexts增）。不得改写exit1成PASS/造分配RED/直接放宽oracle，先原作者按Source/绑定/不偷accepted-visible契约判定夹具或产品；只probe本地权限，不开产品修复。raw/C/source/binary全部空间外保全、21:11:19Z Ready/进程空、无超时强杀。详`s1/t2/allocation-native/coordinator-result.md`。同源row-local State no-churn、prepare/整帧/OS资源/真实IME未证，独立alloc验收待定，T2/T3仍open。
- **allocation r3已实际Native通过，待限定独立验收**：原作者源码追踪parent State重建componentList→新source→erase/rematerialize新row handle；借用只gpParked且同owner/signature，accepted-visible不能被偷，原no-create oracle不适用。仅probe77行改phase名/实际generation-change premise，按5行×(root+4children)推导creates≤25并保留rows5/idle≤8/所有单窗哨兵计数，不按实测10放阈值，不改产品/其它tests。主控e4687c68 probe tag`native-s1t2-alloc-list-r3-1021-e4687c68`只C/link一次22.43秒exit0/native一次1.007秒自然exit0/stderr0；原input明确从首tag复用未重跑。新542 manifest55743e19/binary8ffb55be，六native调用各1，attach pub0/managed-host -1 N/A/native0，五row窗pub1/三计数0、source1→2 creates+10/idle5/live5、shrink3/idle7；21:23:22Z Ready/进程空。完整source initially保存在guest work，后21:24:25/29Z仅证据复制逐542 hash核后落guest/source与空间外，不算Native重跑；两guest源唯probe不同。liveWindows不含所有parked，不以26恒定宣称无HWND保留；setTexts增加非完整值/visual/IME验收。b732现仅`review-allocation/functional-review.md`独立查源/C/raw/hash/flags/跨batch复用/口径修订，无Native或新probe/矩阵；作者已idle，不额外GPT盖章。原失败/静态方法错误/三次C-link三process累计保留，T2/T3仍open。
- **allocation独立通过/主控接受限定切片**：已实读`review-allocation/functional-review.md`全文，b732独立源/raw/hash/两542 manifest唯一probe差/flags/哨兵与实际单callback-publish/判据修订证据核对，未编译或Native；主控定点核实际exits/六header/binary/当前hash后关闭本次实测列表publish/accept围栏＋旧input回归门，不重跑未变矩阵。原report保留，主控在`allocation-native/coordinator-result.md`附注：零Nim分配不等于HWND零创建（初始/移动要增长，warm零创建只是实测，probe仅硬断言reuse增长）；构造器实际componentApplication非fixtureApplication；已验A/两pool fixture不重开；review目录仅report不虚构命令附件。全T2/资源故障/OS预算/同源State/IME/visual仍open。下一原作者仅现源/旧raw/C做fresh冷USER/GDI预算根因与测量边界只读诊断，允许既有geometry-fix-local报告及必要取证工件，不改产品/tests/probe/阈值，不新编译/Native/VM；主控后续核最小取证建议再决定。
- **cold预算只读诊断未闭合根因**：原报告geometry-fix-local§9/53507685仅源/raw清单，API均有release点不证明执行/所有权；abc本身已typed，old/new同值只排除后15行宽度修复；shared过只证上下文相关，不归因OS cache/进程一次性，不以单HWND死/close成功反证其它保留。主控拒绝“后两轮聚合增量即产品泄漏”的判据，原报告快照保留并交作者更正。下一仅新probe_win32_gui_resources.nim本地诊断源：fresh首轮完整原cold序列、固定3轮，分host/settle/scroll/close阶段OS counts与透明Win32Calls per-handle/epoch/borrow-owner成功凭证；不提前host-only预热、不只settle而省原滚动；observer成功返回后不分配/不抛异常/不改LastError，region transfer/DC借用不冒充own delete，未证间接终结不推断。正常exit0仅诊断完成、聚合增长仍未归属；不改产品/原tests/两allocprobe/阈值、不新Native，先本地codegen后主控冻结核方法再决定至多一进程。详geometry-verification/coordinator-result附注。
- **GUI资源probe首版104074静态拒绝，Native仍0次**：568行新源仅C生成（BOOL/回调capture两编译失败保留），主控全文查出原始handle事件不输出；epoch对release也递增/DC无epoch、class unregister无身份、多个类别created-released冒充匹配；FontDelete/RegionDelete不移live假残留、region transfer未追window终结；pump返回已自动close却取活态diag；无viewport可跳scroll仍完整、失败后不停止且未采数组0参与分类。整组交85bc一次局部方法修复，仅同probe/报告、先保留旧输入，产品/旧tests/两allocprobe/阈值不动，不跑Native/纯model/旧矩阵。完整close前指标移safeTick requestClose前、实际3cycle5阶段/scroll见证，可靠per-handle/epoch/borrow匹配+raw输出、未证间接终结明列，observer成功后无分配/抛出/LastError污染。不是产品缺陷RED，不以类型编译绿冒充取证可用；全T2预算仍未过。
- **GUI资源0228首次返修返回仍需修方法，Native0次**：833行新源有raw输出/前close指标/3cycle路径前提等进步，但主控完整检查确定addAcquire与add双inc使live.id1/raw.id2、matched引用无原始event，region汇总raw.id与matchId断链；多主题borrow任取mMatched、windowRegion按裸HWND且unmatched destroy也记间接成功、DeleteObject失败反选身份、异常/secondary丢失，未设真实trace引用一致性门。只对同probe/报告派第2次最后一轮局部修复，保留0228/C/报告与失败编译；若再同根因不收敛，第三修复前暂停判断升级，不以rev/continuation归零。两个候选静态拒绝不是两次Native失败（实际0），也不是产品修复；Native/原预算/产品阈值仍冻结。
- **GUI资源55071第二次方法修复后暂停同策略**：943行本地C生成未Native，主要ID/owner/原始错误/完整性门已改善；仍有静态序列同HTHEME借A/B→close1 ambiguous任取B清→close2虚假精确A的疑点，未证明本fixture实际触发，不能冒充Native/产品RED。85bc已idle停写，三候选104074/0228/55071与编译失败保留、Native0；不第三次续接微修。d4现profile codex/gpt-6.1-sol/auto-review/high复用同Workspace，仅`geometry-verification/ledger-method-diagnosis.md`只读有界裁定：主控是否过度要求、现raw API事实/阶段counts可否单次Native采集而排除派生误证、必要时最小raw-only/handle-group策略，不编码/编译/Native/VM/派生/Git，不是额度替补或最终盖章。产品/原tests/预算不改；全T2/T3仍open。
- **5507改raw-only策略后主控一次Native取证完成，预算未通过**：已读d4方法报告，接受匹配歧义不能证身份，但raw返回/参数/阶段OS数可采，不再第3补丁。执行前gui-ledger-raw-contract统一排除match/epoch/owner_id/live_unresolved/tally/indirect_ok/classification/own_api_residual，原输出仍保留。tag`native-s1t2-gui-raw-1021-55071f85`非release同原cold语义/同官方header+manifest/Session1非提权，543manifest6ce2a049/binary964871b1，唯一C-link8.314秒exit0/唯一fresh进程1.921秒自然exit0/stderr0，3cycle15stage/3018raw/路径1viewport5rows7scroll8settle/reuse24/close_complete，结构integrity仅完整性。各轮before→after USER/GDI重算+3/+10、0/0、0/0；首轮afterHost已13/9不等于关闭4/10同对象，不归属OS/host或宣称无漏。每cycle被包create/destroy69、font1/delete1、regioncreate/transfer354、DC52、theme26、class1，数量相同不是所有权证明；保留所有raw而不信派生。22:07:36Z Ready/进程空、无timeout/kill，543源/C/双hash/预先契约/raw/重算JSON空间外保全。到原始事实为止未自动追加对照/矩阵/修源/阈值，旧fresh4>3/10>2失败与fullT2/T3继续open。
- **用户“继续”后转最小bare对照**：复用85bc仅本地新增probe_win32_bare_resources.nim及既有报告，stdlib+最小官方Win32 FFI、完全无Leaf Host/Backend/Runtime/fixture模块；一fresh进程3次同窗口register/create/geometry/show/destroy/unregister，逐阶段counts/returns/即时LastError，无新匹配账本，不修5507、不预热/主动pump/GC/策略setter。此为新取证策略，先本地compileOnly再主控审一次候选120s编译/30s进程，作者无Native权；相同读数不证系统归属、不同也不直接证明Leaf漏，原预算/其它T2门仍open。
- **bare9905对照真实完成，Next仅DC lease单变量**：主控tag native-s1t2-bare-1021-9905569a，544manifestdc41e5aa/binary68389bca，同SDK/header/v6-PMv2/非release/Session1非提权，C-link4.043秒exit0/process1.071秒自然exit0/stderr0。24stage即时错误码全0、三次Destroy/Unregister1、client480x320/96DPI；C模块只有bare+6stdlib无Leaf。首轮before1/0→create3/0→show13/9→unregister4/9（+3/+9），后两轮各before4/9→end4/9；说明无Leaf也足以产生这个读数模式，不证明系统归属/Leaf无漏。11:37:56Z Ready/进程空，完整raw/C/source544/flags/modules/hash/重算JSON空间外保存。与Leaf末4/10差1不是泄漏证明；依据measure112–119/63下一只新bare_dc probe加GetDC(host)/ReleaseDC同borrow及2stage，本地codegen后主控单候选一次；不font/theme/controls/ledger、不DeleteDC/预热/调阈值，旧coldFAIL/fullT2/T3仍open。
- **bare DC7eef真实完成，DC独立假设未支持，推进字体测量对照**：三点小修保留原0f后主控tag native-s1t2-bare-dc-1021-7eef58e7，545manifest e8bd67fd/binary c3d3a5f6；C-link1.377秒exit0/process1.441秒自然exit0/stderr0，30stage/3ReleaseDC1+Destroy1+Unregister1/borrowed=false/无Leaf。三轮show13/9→get13/10→release13/9→close4/9，首次+3/+9后两轮0；不能继续认定单独DC cache解释Leaf末4/10。11:47:23Z Ready/进程空、源545/C/flags/raw/hash/重算JSON空间外保全，无重复/改产品。下一只新bare_font按measure104–143复现消息字体create/select/metrics/restore/DC归还/自有font delete，阶段counts原returns，不加Leaf/控件/theme/ledger/pump/预热/策略setter；作者仅本地codegen，主控后续审单候选一次。原freshFAIL/预算/fullT2/T3仍open。
- **bare font60e7真实完成，下一本轮最后theme链**：tag native-s1t2-bare-font-1021-60e7624f，546manifest52382c6c，唯一compile1.519秒exit0/process1.318秒自然exit0/stderr0，48stage错误0/3组restore_back==本轮createdfont、Release/Delete/Destroy/Unregister均1、flags全false，无Leaf模块。每轮GDI show9→fontcreate10→getDC11→select/metrics/restore11→release10→delete9→close9，USER末4；首+3/+9后2次0，未复制Leaf差1，不称OS cache/产品漏。11:54:01Z Ready/进程空、完整证据空间外保全。下一只新bare_theme加文字extent/host BUTTON theme open/checkbox part+margin/close各步取样，原font链/host不变，无控件/ledger/预热/矩阵；作者本地codegen，主控审后单候选一次。本轮最后对照仍未复制则停新增变量汇总，不改原budgetFAIL/fullT2/T3。
- **最后theme对照链接阻塞，Native未运行**：新f9e0源码/codegen已核diff，tag native-s1t2-bare-theme-1021-f9e0ced5、547manifestb3c987d2，唯一C/link1.806秒exit1；已到[Link]，ld报`undefined reference to __imp_OpenThemeDataForDpi`，实际命令含-luxtheme。不是C头声明缺失证据、不是产品RED，不存在EXE/Native process/63stage采样。12:04:37Z Ready/进程空、全部源/C/object/args/原始错误/失败结果空间外保全，14个本地冻结文件哈希未变。未换SDK/转动态导入/自动第二输入或矩阵，本轮到此停住；既有裸窗口/DC/font的4/9与Leaf4/10差1仍未归属，cold预算FAIL与完整T2/T3保持未验收。
- **用户再续令，仅链接方法修正**：已重新读latest AGENTS/profile notes，复用原85bc同模型/同Workspace，无升级/新Tab。仅bare_theme四个API按产品已有uxtheme.dll动态导入、去静态importlib，保留f9e0失败与21stage/3cycle/ABI/参数/输出/原清理；本地codegen后主控审新hash，一候选编译120s/进程30s。动态加载在before之前与否必须据C/实际记录说明；不能当同对象归属。无SDK/产品/其它tests/probes/阈值变化，不扩比较矩阵。此为同一未运行实验的链接方法修正，不是新资源RED/预算通过。
- **theme b6c8唯一实跑完成，停止扩变量**：修正probe hash b6c8e289…/7增6删仅导入及注释，tag native-s1t2-bare-theme-1021-b6c8e289，547manifestb6d917db/binaryf4ab1b9b；C/link4.368秒exit0/fresh进程1.111秒自然exit0/stderr0，63stage错误0/3组theme HRESULT全0/恢复原font返回本轮新font、Release/Delete/Destroy/Unregister1/全部flags false，无Leaf模块。各轮GDI show9→font10→DC11→text_extent/theme open/part/margins/close/restore仍11→release10→delete9→关闭USER4/GDI9，首次+3/+9后两轮0/0；没有复制Leaf4/10差1，不归OS/不证产品漏或无漏。加载实际为C main→NimMain→PreMain→DatInit→NimMainModule→Nim用户main→before，作者报告已撤回“module load不产生资源”并更正调用链（e08e旧报告保留/22ba更正）。18:21:32Z Ready/进程空/全源C+bin+raw+hash/14个冻结文件复核，空间外保全；本取证家族累计6次C/link（5成功1链接失败）、5个Native进程，不拼一次矩阵。现按约定停止新增API/控件/配置对照和重跑，差1仍未归属；原coldFAIL/fullT2/T3保持未验收，不改产品或阈值。
- **用户再续令，转实际Leaf路径诊断**：bare路径调查停止，不再加API/控件变体。latest AGENTS/profiles/notes已核，同cwd/Workspace/main/HEAD/.git-index不变；原疑难角色d4已核idle/无pending后复用codex/gpt-6.1-sol auto-review/high，只读实际源码与原始证据、仅在既有ledger-method-diagnosis.md末补分析。理由是4个标准最小路径仍未复制Leaf差1，继续同策略拆API区分力不足，不是quota替补或验收盖章。任务为至多一个Leaf真实测量/控件/clip资源路径的定点取证设计，先区分源码假设/产品缺陷/不可枚举OS隐式对象与结果边界；不新代码/编译/Native/VM/SDK/预算。85bc仍停写，原coldFAIL/T2/T3不变，等待实际诊断完成事件。
- **d4未定位，真实DrawText区间定点取证中**：已实读既有ledger-method-diagnosis.md77+，真实限宽measureText走DrawText而b6仅textExtent，原5507也未存实际SelectObject恢复凭证；裸恢复正确不能代替Leaf。主控采纳唯一实验，85bc仅新probe_win32_leaf_measure_resources.nim+既有report§15本地codegen，全部产品/旧tests/probes/阈值冻结。复用原5507一cold cycle/200项24高120viewport/first5rows/7scroll8settle，只透明包font create/delete、DC get/select/draw/release及5stage，512定容原始区间/参数/RECT/result/异常ref/前后USER-GDI即时错误，TLS原LastError保存恢复，不匹配owner/epoch/残留、不加触发/预热。主控审后单candidate编译120s/进程30s；无DrawText/缺路径/容量采样异常/末值不复制4/10或运行失败就保全停；成功只定位调用区间，不给OS归属/预算GREEN。d4停写，未Native；原coldFAIL/fullT2/T3不动，不自动下一控件矩阵。
- **cf58实际路径观测已完成，H不支持**：548manifestc9932840/binaryf2dc5161，唯一compile11.575秒0/process1.775秒自然0/stderr0，完整1viewport/5rows/7scroll8settle/ticks24/reuse24/rev9/close，236receipt无溢出/全depth0/5stage错误0，仍末4/10。自有font9→10后，下一首GetDC入站已GDI11/USER35（字体返回时USER14）；26DrawText flags3088全部GDI增量0。52相邻真实DC-选F返S-恢复S返F-Release1均正确，最终私有font Delete1将11→10；原成功调用TLS err6不当失败/取样error，区间标记可首尾同值不当unique ID。只定位差1在首次测量前未观测区间，不能认对象或说系统缓存；01:12:07Z Ready/进程空/全548源C/raw/bin/argv/hash空间外保全。本方法停止细分；原cold预算FAIL/对象归属未证，不自动另造资源probe。
- **转已批独立T2导航范围，先测试不改产品**：原85bc仅新test_win32_list_navigation.nim+既有report§16/codegen，2case真实10k首尾及超65535投影units范围/位置读回；普通10k×24的units只有约7497不能冒称32bit，另合法高行fixture构造大范围，不假nTrackPos/不称物理拖thumb。主控审后一次编译120s/新程序30s，真实API/唯一Runtime/safe turn/有界正常close，原tests/probes/产品/预算冻结。静态疑点nMax已扣viewport又nPage导致Win32 clamp重复扣，未证不修；真实RED后才授权最小修复并独立验收。不把新门通过盖掉资源FAIL，完整T2/T3不解锁。
- **navigation真实RED与最小产品修复中**：新测试f39(原4264仅做零除/缺行保护、报告round/ceil校正)已主控一次Native：549manifest7a45e547/binary43a6fabf，compile9.379秒0/process3.998秒自然1/stderr0/完整2case=1OK1FAIL。10k×24首0..4↔尾9995..9999/意图不重入/repeat/root10均过；高行case真实nMax319997/page4/尾pos319994对Wanted319996差2>1唯一失败，超16bit/末行根(-904,item9999)/回top0/正常close前提成立。01:21:17Z Ready/进程空/完整源C/bin/argv/真实RED空间外保全。现仅原85bc可改list_host.syncScrollbar范围nMax+nPage映射，先report§17/int64与int32边界，所有tests/probes/其它产品冻结。主控审新hash后导航2case一次GREEN；GREEN后旧line/wheel精确2filter一次风险回归，再独立验收。不把该修复盖掉coldFAIL或全T2/T3，不先改expected凑绿。
- **navigation3084 GREEN与定向回归完成，独立验收中**：13增3删仅syncScrollbar把page项加回inclusive nMax、int64中间/int32界，f39测试不动。549manifest3e0f721f/navbin5b78f4b1/regbin1f7589c0；导航C/link9.303秒0/进程2.502秒自然0/stderr0/2OK0FAIL，真实高行nMax320000/page4/pos319996对Wanted319996/delta0；接着旧lists仅两个精确完整引号filter line+wheel，C/link10.744秒0/进程3.469秒0/stderr0/实际2OK0FAIL，没跑其它14/cold/hang，不叫单程序4case或全套。01:25:36Z Ready/进程空，RED/GREEN549唯一文件差为list_host；全源C/双bin/argv/raw/filters/hash空间外保全。最新profiles/notes与原b732 idle/无pending已核，复用同GLM/high独立只读检查最小修复/真实RED-GREEN/边界及限定结论，唯一写review-navigation/functional-review.md，不新增Native/源码/全套。作者停写；原冷资源FAIL/fullT2/T3/物理thumb与真实IME未通过。
- **navigation已独立通过/主控接受限定切片**：review-navigation/functional-review.md实读全篇，主控核diff/实际RED-GREEN549/2+2跨程序/原始hash及边界，接受10k首尾＋原生>16位range读回修复及已执行line/wheel。验收者未读的postcheck由主控本地具名navigation-red/green-processes-after.json与空间外副本补足；没有重复Native。保留原报告，coordinator-result附数学纠正：total1e11/viewport120是page1/nMax2^30，不是套前案page4的+3；极端viewport5e10时总nMax2^31−1，均仅Python静态非Native。既有alloc限定接受不因报告本导航“未验alloc”而重开。所有物理thumb/keyboard/variableheight/视觉/资源预算/T2/T3/GPUI未过。
- **下一既定缺口：同源row-local State/no-churn与分配围栏**：仅原85bc新probe_win32_row_state_alloc.nim+既有report§18本地codegen，产品含3084/旧test f39/所有旧probes冻结。每行独立State，父10k源只构造一次，5可见行中只row0更新两次，硬证source/父render/typed binding/root+子HWND集合不变、creates0及真实label/checkbox值，不能只setTexts。attach Nativecalls1/native0与pub0时−1 N/A，rows/两hot窗逐窗calls1/pub1/三Nim围栏0，先读标量后diag/格式化。release/ORC/allocstats/probes精确沿旧计量法；候选主控审后单次编译120s/Native30s，不给开发者Native权，不预修或放宽oracle。未执行不宣称通过，cold预算FAIL不变。
- **row-state4b7f一次真实完成，独立验收中**：主控读d7后一次静态收口attach Native0/pub0-1/N/A、queued前提、全部5bindings/26窗口构成/act区别checkbox与真实值输出，旧源C/attempt保留；新4b7f hash，550manifestdc88a92d/binb8af31f0，唯一compile15.458秒0/process3.136秒自然0/stderr0，精确release/ORC/probes/allocstats，与导航GREEN549全无源变化只新增probe。4window真实attach calls1/pub0/N/A−1/native0/rev1；initial/row0-hot1/hot2各calls1/pub1/三Nim0/rev2/3/4，source1/parentRender1/rootHandle2不变，后端行creates26始终不增、26行子树窗口集稳定/live5/idle0；真Native label v1/v2/EDIT空/check1→0，其它4行binding与label保持，failures0/close完成。不是4程序或全部Native0创建，指纹不当身份oracle；仅已materialized行无churn/Nim围栏。01:45:08Z Ready/进程空/全550源C/bin/raw/argv/hash/初稿错误空间外保全；原b732同profile独立review-row-state只读，作者停写，原cold预算FAIL/T2/T3/视觉/真实IME仍open。
- **row-state限定覆盖已独立通过/主控接受**：review-row-state/functional-review.md全文核过，保留原报告；主控附注两hot raw指纹相同但未打印初始指纹，初始身份靠实际集合断言+binding/creates，不编造初始读数；postchecks/summary本地具名在geometry-verification父目录与空间外副本。真正Win32上的Nim围栏已接受，未测OS堆0不另造新验收门，也不覆盖原USER/GDI预算FAIL。产品没因本覆盖新增而修改，旧导航/alloc不重开。
- **下一只做变高行/锚点事务设计**：latest规则/profiles notes与原8c idle/无pending已核，复用pi/openai-codex/gpt-6.1-sol/high仅既有s1-implementation-brief.md末设计补充，无编码/编译/Native/VM/派生/Git。明确实际测高与clientWidth/字体DPI、HeightIndex候选/已接受隔离、失败恢复与accept0分配、有界safe-turn/背压、最小首Native RED/文件边界；先测高再anchor/resize/source的依赖分片，不当实现批准/不再资源对照。当前85bc/b732/d4停写，全部代码/tests/probes冻结，原coldFAIL/T2/T3不动。
- **变高行方案已内部裁定，首RED准备中**：主控读brief166+全节与真实HeightIndex/listGeometry数据流，实际clientWidth已有、Native测高未入index只是静态缺口。采纳同typed host私有accepted/prepared frame/显式clone/预留retire+rollback pin隔离、accept仅swap/move0alloc、失败保留旧index/offset/rowset；先固定环境首屏测高且基础事务隔离不可后补，再anchor/宽度DPI/source按依赖分片。当前不许测高产品实现，85bc仅新probe_win32_variable_rows.nim+backend leafProtocolProbes下typed store只读rowWindowForTest+report§19，本地codegen后停写无Native权。20稳定key/variable estimate24/交替24-48根height/实际120viewport，两次显式生产safe turn后期待typed4行/top0,24,72,96/h24,48,24,48与第四行clip，先正确NativeRuntime RED，不靠缺API/codegen/pure模型。主控审单candidate120s/30s；后续实现须带同源热变/placement失败恢复及围栏证据，不新业务authority/GC/全树snapshot/放宽预算。设计者停，coldFAIL/fullT2/T3不动。
- **variable e5真实RED，首片实现中**：hook-only backend a325、新probe e5经f015静态收口后，主控唯一Native 551manifest121f282c/binf123d0d3，C/link15.013秒0/process1.274秒自然1/stderr0；实际viewport463x120/DPI96、typed root/parent/rect/map取样全真，两个显式safeTurn后仍indices0..4/五行h24/top0,24,48,72,96，预期四行交替24/48，8assert失败/closeComplete true。clip24≠expected48是错误top72派生，不独立clip bug；scroll_ticks4实为bar sync次数不当turn数。02:23:59Z Ready/进程空/全源C/raw/bin/argv/方法失败与attempt空间外保全，有效Runtime RED非fixture。现在原85bc可改backend/list_host私有accepted-prepared frame、height_index仅显式clone及新clone test/variable_transaction probe，先report§20；原e5与旧tests/probes/其它产品冻结。需测高候选隔离/accept0alloc swap-retire pin/restore旧index-prefix-offset-rowset不污染，有界range correction，不先改live index。先本地clone tests/codegen→主控审e5单pilot，GREEN后才事务测后placement失败/热变及必要围栏回归/独立验收；首屏局部patch不能当完成。coldFAIL/fullT2/T3不动。
- **变高frame首候选静态阻断/第一次局部返修，Native0**：de09/a410/06eb候选纯clone3OK、4目标codegen0保留，主控源码/C发现Runtime apply内已逐list发布accepted并清pin、真正accept不发布；publish里HeightIndex eqcopy→setLen潜在分配/O(n)不是swap；restore先普通重测后装pin且失败DTO随旧list丢；exact-set把overscan/protected排除会回归uniform/focus；geometry-only仍先改applied。新txn probe预期B异常被共用模板计失败、注入无现场测后标量证据、缺前提/取样与nil callback处理不全。全部合并返85bc一次，先§20.2真实phase/rollback方案后原范围本地修，保全源/C/所有step/attempt，旧e5/4b/f39冻结，主控未开pilot、不把codegen当GREEN。修后需真正accept pure发布/旧frame先装恢复/正确protected集合、事务probe真实测后注入，再主控审单pilot；同根因两轮不收敛第三轮前暂停，coldFAIL/T2/T3不动。
- **frame本地R1复核→R2，Native仍0**：a085 backend/60fa list_host有实质进展（accept发布、ref高度无深copy、uniform恢复、B预期异常窗口），但restore把旧pins存unused local后清field，恢复prepare又清/从已空lists采，故恢复分支取不到旧帧；geometry-only仍逐list早发布/无失败重放，variable setViewportSize仍先clamp applied/scrollbar投影旧index，Defect defer诊断seq.add、txn无效采样默认0/普通异常close不足仍在。R1源/报告已保全外部static-candidate-a0859cf2，四codegen0/纯clone3OK非Native。更新规则/profiles后合并交原85bc第二轮本地修正，旧e5等冻结，先§20.3；同根因R2后仍失败第三轮前暂停判断诊断，不再普通微修接力。未启动pilot/coldFAIL/T2/T3不变。
- **R2后唯一e5 Native pilot仍FAIL→根因诊断**：冻结eea447d2 backend/5663f758 list_host/06eb492a clone，旧e5不变，新runner显式补HeightIndex overlay，551源较RED仅三产品变。tag `native-s1t2-variable-pilot-1022-eea447d2`：C/link17.5048s0，fresh Native2.3194s自然1/stderr0；turn1 rows0/rev1、turn2 rows5/rev2，前四24/48高与0/24/72/96位置/第四clip24实际正确，但第五index4仍accepted/live，3断言FAIL，close正常。03:07:06Z Ready/owned[]，全源/C/bin/raw/argv已外存。不得加turn凑GREEN；family2C/link2进程，无txn/回归矩阵。两轮本地修复仍未完整闭合，停止第三轮普通微修，复用d4只读诊断bootstrap/facts/rowset与统一Native apply/replay/old scrollbar缺口，仅新诊断文档不写产品/不Native；85bc停写。coldFAIL/完整T2/T3未通过。
- **诊断指导整改→新同配置实现Tab**：d4 83行诊断f3619e1a已全文核验：bootstrap有Native accept，pub无条件清want把range已知误作rowsetready，首facts被吞；要求准备readiness/intent ack并统一列表typed投影plan apply/replay/旧bar，无旧viewport/恒零counter假恢复。85bc动手前自报上下文不足停写，核产品eea/5663/06eb/txn cb7d均未变，report§21 bae7774d；非quota/权限故障。核旧端idle/无active turn/pending后，按最新复杂编码profile在同wks_7f53976fa3f9199c新建0ecc5ed9（闭合原生变高列表帧事务，pi/deepseek/deepseek-flash high），API回执cwd/Workspace正确。无新空间/分支/模型通道替换，历史不重置；唯一writer新端，§22沿完整诊断清单原范围本地实施，无Native，源旧probe冻结；完成通知前不轮询，主控仍负责单e5 gate及后续txn/独立验收。Native家族2/2仍全红/coldFAIL/T2/T3不变。
- **R4五次Native GREEN，独立验收被额度阻断**：0ecc停写后冻结6791 backend/a36a list_host/06eb clone/3604 txn。未改e5真实turn1五行→turn2四行/几何clip正确；A热更三行、B测后BOOL0/1234恢复old State/rev/source/token/rowset/新viewport真实矩形clip/bar，replayed1/applied1/rowMeasure0/cacheHits0/wrapped seam0、全部成功commit三Nim fence0；同snapshot原4b/f39/3精确focus-geometry-selection回归全0。三task共5C/link5fresh进程，Ready/owned[]/551-552源与C/bin/raw已hash外存；加原2RED家族累计7/7，不是全T2。独立b732 GLM明确429 GoUsageLimitError，终态error/无activeTurn/pending权限、无验收报告；最新profiles无验收备用，不自动换模型/重复重试或自验替代。拟一次请用户授权本次GPT只读独立验收；首片最终接受阻塞，源码未变，不新增Native/依赖后续门/提交归档。coldFAIL/T2/T3/GPUI仍未过。
- **用户换profiles后恢复独立验收**：已实读新配置，常规编码/验收MiniMax-M3.1-Flash high，复杂编码GPT；旧b732仍绑定GLM/error已停止且无报告，未将保存profile说成旧会话已切。当前B6791/L a36a/clone06eb/txn3604及旧e5/4b/f39哈希仍对。按用户新验收profile在原wks_7f53976fa3f9199c创建a5447d7b“验收原生变高列表首片”，pi/minimax-cn/MiniMax-M3.1-Flash/high，回执cwd/Workspace正确；只短交接R4实际证据/需求，只读核验并写独立报告，不重跑5个已过Native，不改旧session/global/default、不新空间/branch。之前GPT备用问题不再待答，独立完成后主控读报告再接后续T2，当前尚未接受；原coldFAIL/fullT2/T3等保持。
- **variable首片已限定接受，进入同rowset滚动RED门**：MiniMax独立报告58d2f4b8(192行)通过，主控全文核/校正口径后接受same-source offset0 fixed环境 overscan0首屏24/48测高、State热更/测后placement失败旧plan恢复、对应Nim fences/已跑回归，不是全T2。校正4b为总4窗口(attach pub0+3 pub1)、txn A未打印parent数值；551/552对当前workspace唯一docs/progress.md差异，实际编译源和证据全对应；Native7执行=2旧RED+R4同product5GREEN/3product snapshots。下一先验证variable同typed rowset滚动再anchor：已按最新常规编码GPT配置复用idle 8c写新probe(20keys/overscan1/2prime+2scroll/真实SB_LINEDOWN，期望offset24而rowset0..4不变)，只本地/可选纯标量probe-only hook，不先改产品；旧e5/txn/4b/f39冻结，新门Native0、实际RED未有，完成通知前不轮询。coldFAIL/全资源/T2/T3/GPUI/IME仍open。
- **新scroll门实际RED先卡overscan trim，未发滚动**：newprobe原e097经一次方法纠正(伪fence数值删除/补rev断言/NULL bbox不比较)冻结501718af，B1742仅11行probes只读hook，产品未先修。tag `native-s1t2-variable-scroll-red-1022-501718af` 实际C/link20.4421s0、fresh0.98145s自然1/stderr0、553源/官方Session1；prime1建6根，prime2 Nativecalls0/rev2仍6/trimPendingtrue，合法样本下应5，3check+边界inc合计4，close1正常。**没有WM_VSCROLL，不能说scroll已RED**。17:07:45Z Ready/owned[]，全源/C/bin/raw/manifest外存。source疑为expanded needed0..5与裸lastfact0..5混域，假无进展吞trim；已返8c只修B/L ack最小域一致，501/旧e5等冻结，禁止预修未触及scroll/改Runtime/加turn。新门1C/link1Native RED，原accepted overscan0首片不重开，coldFAIL/T2/T3仍open。
- **2026-10-23续接：同rowset滚动修复自测通过，未冒称独立验收**：原ack批已正确prime，滚动实际RED为desired24/applied0且revision3→5。backend`5d4d0158…`以精确typed集合区分业务materialize和geometry-only；冻结501真实Windows offset24/tops/clip/bar正确，revision3/native accept0/HWND保持。新failure probe`477cb727…`实际row2定位BOOL0/1234后old token/index/五行矩形+裁剪+bar恢复，下一正常turn成功重试；旧e5/txn3604/4b/f39四回归全0。三个tag累计6次C/link6fresh进程全部exit0/stderr0、无超时/强杀；manifest553/553/554全源hash核验，唯一当前文档差异。旧8c已closed/archived，当前3f93主控同wks接续实现/自测，无新Agent/空间/Git写。尚未独立验收；下一anchor/宽DPI/source、cold预算FAIL/全资源/T2/T3/Android/GPUI保持未完。证据same-rowset-scroll/与geometry-verification末节。
- **锚点门实际RED／同行集合独立验收进行中**：已按新增requesting-code-review技能和最新验收profile，在同wks创建332b290e（pi/open-design/deepseek-v4.1-flash high）只读验收B5d4d/L97f8及原6次Native证据，产品暂冻结；仅报告review-same-rowset-scroll/functional-review.md。主控新增anchor probe e26fa968，tag native-s1t2-anchor-red-1023-e26fa968真实C/link0、Native自然1/stderr0；2prime+真实PageDown+2scroll前提正确offset106/first3/key3 y=-10；row2 State24→72后offset仍106、key3 y=38，明确锚点断言FAIL。555源逐hash核验、badCopies空、当前仅ledger差异，未加turn/预修。root-cause及完整argv/raw见s1/t2/anchor/，下一同source key+delta修复+intent优先/成功后desired同步；尚无anchor GREEN，不把新门缺口改写为原切片回归，coldFAIL/全T2/T3/Android未变。
- **锚点首修GREEN，恢复基准另有实际RED后整改**：原e26锚点不改，B32ca/Lb48b真Native0，offset154/key3 y=-10/desired154且固定2turn稳定、HWND及revision正确；boundary d91同snapshot的pending/during两案真Native0，真实2条LineDown目标202胜过anchor154且apply期间意图保留；failure真Native1，oldframe/token/index/rev及实际6行rect恢复但newListHost重置desired0/gen0。主控查明rollback pin未带intent，B31cda68d/Ld89f52dc在旧pin加2标量并于restore teardown前抓最新意图，重建host一并安装。boundary49074扩failure-during，保留原failure断言。最终tag native-s1t2-anchor-regress-1023-31cda68d已启动固定8C/link、11fresh Native（新anchor1+四boundary+原6受影响回归），等待实际结果，尚不可称通过；无新空间/提交/部署/归档。上一切片独立332b改读冻结guest/source B5d4d/L97f8，不与当前写入冲突。详细RED/GREEN/raw/hash与diff在s1/t2/anchor/。
- **最终11 Native全绿／旧切片独立已接受**：final B31cda/Ld89f/anchor e26/boundary4907，tag native-s1t2-anchor-regress-1023-31cda68d 8C/link+11fresh Native全0/stderr0，556源hash零坏副本，仅ledger漂移；pending/during/failure/failure-during四案均0，old e5/txn/4b/501/477/f39受影响回归全0，已执行的txn/4b三Nim fences0（attach或未执行为-1/N/A），不能推广whole-frame或OS分配。17:58:21Z四taskReady/owned[]。旧332b报告52行SHA fa279ae2f641…主控全文核验后接受仅B5d4d/L97f8同行集合切片；两处措辞待澄清（临时patch工件、scroll未采fence≠旧regression全未采），不影响核心raw结论。验收首轮267activities重复审读/compaction已interrupt有界收尾，无模型替换；最新profiles同验收model，requestedhigh/effectiveoff限制如实记录。332b idle无activeTurn/pending后复用，只新anchor报告≤90行/最多3批只读+1写，等待原生完成事件，不重跑Native。不称全T2或Android通过。
- **锚点新片独立限定通过（主控已核）**：332b按3批只读+1写在58行anchor/functional-review.md确认556hash/8compile/11Native/raw与新diff，主控全文核及对照实际四模式后接受当前B31cda/Ld89f的same-source fixed130DIP row2增长/key3delta10、intent优先和失败baseline/intent恢复，不外推protected/editor/缩短delta截断/跨source/width/DPI/完整视觉。报告三处文案定向纠正已完成并定向核对（SHA d6f4db955b055b305b0aacd220d5f8ca960236ab2332d4f64caace7ac0ba04a8）：d91 RED是普通failure106/0/gen0→当前普通failure106/106/gen1；failure-during4907是新增coverage无旧RED，不能说同probe；写入范围包含旧报告两文案。核心e26完全不改RED→GREEN成立。此次有界验收未新增Native或整套复测，无模型切换。下步按brief D2准备真实wrapped-text宽窄/测量上下文失效门，coldFAIL/全T2/T3/Android仍未完。
- **D2宽度／字体已获实际RED→首修GREEN，边界仍在验**：width0f870390真实691→265px、GDI行42→72DIP，fontdf5abbca同691px实际字体-12→-24/GDI行108DIP，两者旧prefix252应144均实际失败；B79246391/L9f6ec2af按候选width/DPI/fontEpoch重建有效索引，原两probe在真实Windows各编译/Native0。首次7c74d方法错误fill→full保留且不算产品RED。新width-boundary cd550aff的roundtrip通过，故障后旧10个矩形/bar/index恢复但下一turn漏重试为新RED；Ba5c47a6e保留dirty修复，最终11C/link+15fresh Native全0/stderr0，559源hash一致/缺失0/坏副本0，独立待验；仅96DPI且未覆盖滚动条显隐后的client宽反馈/有界纠正，字体输入为fixture seam但实际GDI创建/安装/OS oracle，不冒称真实系统设置/跨屏DPI。coldFAIL/全T2/T3/Android保持未完，证据s1/t2/width-context/。
- **执行权分离**：85bc只本地一次候选/必要typed生命周期单测/Windows-target codegen及真实C/helper证明，不得windows-acceptance/control/SSH/guest/Native二进制/自派矩阵，工具可用不等于授权。d4停写，主控不写产品；主控收到冻结hash/diff后集中执行一个故障case pilot（源/C确定错误足够先修，不额外重跑旧G5观测），按结果才决定扩回归/独立验收。未实际Native前只能报未完成，不说crash修复；具体首坏地址仍未证。报告`s1/t2/cleanup-typed-binding/developer-report.md`，累计五次越界不归零；当前没有VM操作，T2/T3未解锁。
- 15开发绿灯、scope/深度/borrow身份三项独立通过与旧lists B1/B2/B3/C保留，但完整plain异常/资源协议尚未接受。开发者/验收者工具与重复baseline/probe运行不从次数/成本台账排除；禁止再跑已知旧suite hang。T3未解锁。
- 完整新证据 `s1/t2/diagnosis-hang09/probe-run01/coordinator-probe-report.md`、inputs/inputs02与两次包装日志；空间外raw trace SHA `7141b8ff95a461086f98e67cf83596e4f6eee21c37c6cdbde549a2f716e5ae22`。原取证 `s1/t2/dev-selftest-09/coordinator-forensics.md`、紧凑inspection/cleanup仍保留；105MB富对象原JSON已无损压缩，勿反复恢复。

### 空间、角色与边界

- 唯一关联Workspace `wks_7f53976fa3f9199c`，cwd `/home/jimxl/projects/leaf`，现有 `main`，git-dir `.git` / index `.git/index`，Git基线 `83fc6c42f7593048a49840d3ca2bb04871acfca5`；改动未提交。协调者 `88b59b6b-38c4-44ef-9124-c79e3c6cee74`。
- 本任务已用的唯一实现写者 `85bc4d94-3751-4833-898f-ab46f35871c3`：复杂编码 `pi/deepseek/deepseek-flash`、high，用户已批准的同配置新Tab；这是上下文续接，不是额度替补/能力升级。原写者 `f896eb37-070f-440f-a4fa-cbda4290bb85` 已idle停写且保留，二者不并发写文件。新编码端owner-r2完成后已核实idle/无pending，plain-owner完成后再次核idle/no tool，stable-carrier未收敛已核idle/no tool；活树回退d2b、保留case6 RED和完整attempt，现仅恢复typed-binding本地实现授权，Native仍冻结，b791/a464未改。d4 ORC诊断已完成停写，b732 review-typed-binding已完成停写；geometry-fix-local已完成验收，当前原开发者allocation-check-local已完成停写；b732 review-allocation已结束停写；85bc第二次GUI资源方法修复后已停写；d4的ledger-method-diagnosis原方法与最新实际路径诊断均完成停写；主控一次raw-only Native已结束并核Ready/owned进程空；bare9905 Native已结束并核Ready/进程空；bare_dc单次Native已结束核Ready/进程空，bare_font一次Native已结束并核Ready/进程空；85bc最后bare_theme已本地完成并停写；主控唯一真实C/link exit1，Native未运行，12:04:37Z Ready/进程空，用户续令后的bare_theme b6导入修正及报告更正均已完成停写，主控唯一实跑exit0/18:21:32Z Ready/进程空；不再扩最小bare对照；Leaf测量cf58已实跑保全后冻结，10k/range真实RED后list_host已修3084并Native2case+旧line/wheel2case通过，85bc停写；b732独立review-navigation已通过并停写、主控已接受限定切片；row-state 4b7f单次Native及独立验收均已完成，85bc/b732停写；8c变高行设计已完成停写；variable e5真实RED后85bc仅获准backend/list_host私有frame和height_index clone及限定新测试；所有旧tests/probes与其它产品冻结，尚无variable GREEN，原冷预算未关闭。Native只由协调者逐冻结输入决定，不再开放实现者自行矩阵重试。T1/core/host/CLI/pack/SDK/GPUI等不擅改。主控负责协调文稿/诊断证据，不接管普通修复。
- 独立验收者 `b7326a1f-6ae0-4947-aa72-a38924623c36`（`pi/opencode-go/glm-5.3-flash`、high）T1已完成；旧T2 oracle错误/无报告轮仍保留，本次review-owner-r2正式3case独立通过、plain raises补证确认新缺陷，最终报告已落盘为不通过，停写且不自行派发。设计者 `8c2213cf-1ac5-4984-8713-3f67d7a7c0e9`（`pi/openai-codex/gpt-6.1-sol`、high）已交S1 brief停写。疑难诊断者 `d4e8f4cb-2742-4347-bfb2-42d651c15549` 原root-cause及资源协议/验收方法诊断完成；durable-progress诊断完成（A/B成立、C部分反证）；carrier-ORC高风险引用生命周期诊断亦完成停写（旧control悬空/非法RootRef已证，具体首坏地址未知），不运行Native/新probe/实施产品修复；职责只读不等于文件系统权限隔离。
- 不新增Workspace/worktree/分支、不Git commit/merge/push/发布/归档、不签名/商店上传、不改认证或放宽权限、不派生。Android安装/运行仅限本任务批准模拟器。普通缺陷返原开发者，根因修复历史/止损不随批次名重置；新功能、缺陷、环境、fixture错误分开。
- 保留唯一managed Runtime、候选事务、typed增量协议/预算及publish/accept零分配；不退ABI1/raw-root/整树snapshot、不解析nodeId猜item index/backend读业务Node、不用warm State充当HWND池。Defect按S0不可复用原样上抛，不加分配恢复。CommitMap tombstone性能问题独立保留，不夹带Canvas/图表/generic-scroll或通用性能重构。

### 已关闭门与证据索引

验证相对目录基址均为 `target/verification/native-five-platform/`；原始Windows证据在上述空间外目录按tag保留，源码tar/manifest/日志不覆盖。

- **S0**：backend_session `25935283…`、list_protocol `89a015c9…`；独立120OK/0FAILED及oracle，最终Windows `native-s0-dw1-1020-92fa5319da44` 三套39OK＋Win32八文件97OK。报告 `s0/review-dw1/functional-review.md`。P2/P3队列/finite门和D-W1已修；Nim特定Defect上下文为何分配返nil未全归因，不称通用编译器bug已修。
- **T1**：Nim-only typed row sidecar、候选验证/恢复及纯几何通过；host_reconcile `4b79e08c…`、row测试 `b9562450…`。门族r0→r1→r2关闭四缺陷及纯strip变体，独立81OK；最终Windows `native-s1t1-r2-1020-a976779810a0` 81OK＋旧Win3297OK/0FAIL/0SKIP、534hash/14overlay一致。完整结论 `s1/t1/review-r2/functional-review.md`。adapter O(accepted)/prepare懒索引为已记录后续机会，非accept路径，本轮不夹带优化。
- **全量口径**：旧1157混合日志因开发者三次启动、只杀nim父而子进程共享句柄写入，保留但不作单次证据。新 `s1/t1/fix-r1/full-suite-fix-r1.log` 实查exit0、107套/1006OK/0FAILED/5既有Windows-only SKIPPED；r2按未变范围复用，不称1007已执行。独立r1已更正早先误用[SKIP]漏计[SKIPPED]的口径。
- **T2过程**：RED01缺能力；build02/03编译错误和Nim代码生成所有权错误（本地可复现）已推进，codegen通过不等于平台通过。build04首批104OK；RED05实测无池复用/空行根/创建增长；fix06资源与focus改善但重绑旧caption；fix07首次预检发现fresh从未置true，补齐后 `native-s1t2-fix07-1020-8c439bb3e9b6` 107OK/0FAIL/0SKIP。池领取双删/拓扑模型断言与修复同批，未虚构先RED；资源收尾live getter、可见helper误筛保护行等fixture错误另记。RED08预检纠正EM_GETSEL、selector、可达band和空循环等，再实测得到当前3缺口。各阶段 `s1/t2/windows-*/coordinator-result.md` / `coordinator-preflight.md`、源码备份和原日志保留。
- 本节压缩前全文已备份 `s1/t2/dev-selftest-09/progress-before-selftest09.tar`；当前短状态优先，详细历史按需引用，不反复恢复全文。

### 剩余必需门与环境

- 已接受的A复合几何/两pool fixtures、B冷初始化与稳定绑定等已有Native证据、known-owner+typed lifetime及真实Win32 publish/accept Nim alloc围栏限定切片保持，不机械重做。T2仍须横向并排auto-width、真实32-bit thumb跟踪/更大total极值（10k首尾及本大范围读回已限定接受）、键盘/nearest-list wheel、变高实际测量与key/delta anchor、source/排序增删/缩短clamp/多与嵌套的完整覆盖（同源row-local State/no-churn现已限定接受）、旧通知绑定隔离、冷USER/GDI预算归属、完整资源故障/内部failed-group预算fault freeze/partial apply+restore再失败/accepted-frame与HeightIndex备份、SQLite按id保存重开、实际 `leaf run --target windows --backend native` fixture入口及完整视觉/selection/真实IME分列。normal-close预算或fake HWND模型不代替fault门，GetWindowText/setTexts计数/row根rect不代替全部真实值与可见布局/IME验收。
- T2通过后才解锁T3 Windows native包；随后Android纵向链路、导航/生命周期、GTK4/AppKit、SDK/工具链/CI与最后删除GPUI。当前没有Android/GTK/AppKit/UIKit应用验收证据，不能靠源码或headless补缺。
- 开发环境：JDK21＋NDK r28c `28.2.13676358`已安装，任务AVD `leaf-native-api36` 已创建但未启动/未装APK；Android arm64/amd64 Nim .so与16KiB对齐只属工具链smoke，不是JNI/APK支持。宿主GTK安装遇404未改软件包；任务Docker镜像 `leaf-native-linux-tools:20261020` 实测GTK4 4.14.5/GCC13.3/Nim2.2.6/Xvfb，未测Leaf GTK UI。环境日志 `environment/README.md`。
- Windows仅en-US键盘，CHS文件存在但Language.Basic/实际中文IME未验；见 `environment/windows-ime-readiness.json` 与持久环境README。仅96DPI自动化，不冒充真实IME/物理混合DPI/完整屏幕阅读器。Mac/Xcode入口尚缺，AppKit验收阻塞，不重复催问同一待答问题；iOS后置。
- 外部官方原页直取曾受网络fake-IP保护阻止，未改安全设置；搜索摘要不作全文已读。角色用量/估价未知，不称免费。
- 当前原编码Agent一次idle状态/能力核查：上下文显示792,233/1,000,000 tokens；这是会话快照+模型自报预算不足，不是API额度/权限错误。累计非缓存输入498,830、缓存输入217,156,992、输出494,430、日志估价USD2.045906952（覆盖此Agent的S0/T1/T2累计，不是本切片/端到端账单；其他角色/主控未知）。不为核算扫描全史或重复轮询。
- 2026-10-21最后theme链接修正派发前的一次idle快照：85bc累计非缓存1,227,484/缓存291,804,032/输出1,021,511，日志估价USD3.344882592、context530,579/1,000,000（不是本轮增量/账单/新Tab或额度事件）；主控/其他角色和端到端仍未知。
- 2026-10-20本次收尾读取的角色累计用量（非本轮增量/非实付）：85bc最近快照非缓存983,494/缓存215,986,816/输出739,558，日志估价USD2.478438696（本次同Agent API上下文145,958/1,000,000，非新Tab，不据此冒称额度变化）；b732最近快照非缓存7,901,543/缓存69,985,720/输出237,513，估价USD3.40355955。主控/其他角色及端到端总额未知，不重复扫史；同一根因按已有b32→548→4e2及更正履历累计，三次fixture输入/补证4attempt不当作零成本。
- 计划 `superpowers/plans/2026-10-20-native-desktop-android.md`；S1技术brief `target/verification/native-five-platform/s1-implementation-brief.md`；总体差异 `target/verification/native-five-platform/design-gap-report.md`。

## 进行中：单一托管运行时与内存收敛（2026-10-19）

用户已授权只保留托管组件＋类型化增量更新，删除旧整树/ABI1桌面 fallback，迁移模板、示例、工具及测试，并优化内存；不是仅切换默认 ABI。保留 GPUI/Win32 后端及诊断/headless JSON，不扩展平台能力；用户随后明确授权“提交代码，Push到GitHub”；按此授权提交当前分支并推送其真实远端，跟进对应Actions。不额外执行手工SDK发布、PR、合并或部署。

### 当前结论（本任务未提交快照）

- **阶段1内存切片、阶段2-4唯一模式迁移的代码项均通过独立验收**；D-R4生成页ref回调泄漏已关闭，无新增代码阻断。最终复验报告：`target/verification/managed-only-runtime/final-review/review-r1/functional-review.md`，原会话已核对实际diff、32项输入hash与覆盖。
- **代码与已执行的自动交互项通过，人工平台门未完成**：本机Linux仍缺xkbcomp/xkeyboard-config，临时工具授权未答、未安装；但推送`2310df1`对应GitHub主构建run `39180488662`在完整工具环境已实际执行ABI2×cache0/1两组真实窗口交互，两组均输出`Passed real Nim + GPUI + GPUI Kit window, click, input, Enter, ready, failed viewport and close`，并通过rendering/watch诊断。原会话已核对原始日志与headSha；不再把该CI交互项说成未执行，也不把它称本机重跑或人工视觉/真实IME/DPI/GPU通过。
- 稳定最终快照：官方102个Nim套件实跑exit0，Rust本包30测试/fmt/clippy与ABI161有通过证据；当前源码Windows tag `stage24fix2-1019-074945` 八套97/0/0、accept六窗口0。验收者独立执行代表套件、真实生成页拒绝/重试/DB重开与批处理隔离，其余全量/Windows为日志与输入身份复核，不称独立全量重跑。
- 验收者独立CPU基准100/1000/5000（各600样本）：P50约0.0146–0.0149ms，133 alloc/事件，普通局部更新render/visited/normalized/indexEdits/ops均1、Snapshot0；GC后存活Nim堆713,424 / 6,072,544 / 29,199,584B。原managed基线相应18,548,528 / 23,240,032 / 44,069,216B。仅Runtime+编码，不代表窗口帧率/GPU或长期零泄漏。
- 原开发者与验收者均已停止写入；用户现已授权把本轮已验收代码提交当前main并push到origin/main（SatoriTours/Leaf），远端此前与本地基线一致。该次提交/远端状态与新Actions结论以Git及原会话最终回报为准，不复用旧CI；仓库既有push触发SDK工作流不等于本会话另行手工发布。成本各项仍未知。

### 过程记录（历史轮次，当前状态以上述结论为准）

- 基线：`53dad6325d193fced8d5a7226ced39db9e5ffeae`；当前安全空间串行推进。方案见[单一运行时设计](superpowers/specs/2026-10-19-managed-only-runtime-design.md)。本任务尚未完成实现与独立验收，不能用下面历史 CI/窗口成功证明本轮通过。
- 当前阶段：迁移设计及[实施计划](superpowers/plans/2026-10-19-managed-only-runtime.md)已完成；只读设计角色实测空HostReconciler约9.36MB、单组件Runtime约17.96MB，发现动态字符串/嵌套集合/owner序列导致现有publish仍分配。采用内部CommitMap的prepare按需增长、move/swap发布、完整接受后退役清理及key唯一性摘要。复杂编码角色已提交阶段1自测报告并停止写入；原会话已读实际diff，未接受“阶段1通过”结论：native consumer accept仍分配、backend_session/Win32固定大表缺口属于当前内存切片，不自动延期。功能验收r0结论为不通过：实测D1同键remove+upsert限额绕过、D2/D3空/no-op patch无谓分配/扩容、D4同owner/代数的外来map patch可被接受并静默丢值，另有native accept分配和后端固定表缺口。原复杂编码端修复r1已结束并停止写入；原验收角色r1聚焦复验已确认D1-D4、正常consumer路径、固定大表、keyDeltas和epoch均关闭；仍不通过N1新增capability诊断accept实测5次分配、N2原生编辑值同路径实测3次分配。原开发者集中修复r2已自测提交并停止写入：新增prepare/accept/discard诊断接点与PreparedModelAccept，报告当前源码Windows tag r2-1019-015953为8套97/0/0、6个accept窗口计数0；原验收者r2复验确认生产accept分配0及N2关闭，但新增R1诊断可见性缺陷：prepare预留issues长度被公共getter当已接受列表暴露，apply窗口实测默认占位项、失败后消失。原会话已暂停第三轮同策略并完成根因裁定：原分配根因闭合，剩余是新增的物理容量/已接受逻辑视图混淆；采取明确accepted长度/前缀的定向修复r3，仅backend_session与对应正式测试修改，r3原验收者独立重编译/复跑已通过getter窗口/rollback与accept0alloc；阶段1内存切片通过，原会话核对当前diff、2/2hash及覆盖后继续阶段2-4唯一Runtime/ABI2/模板示例迁移，不重复既有内存验收。阶段2-4首轮开发自测报告已提交，但原会话实查未接受迁移完成：src/core/routing保留leafTestFixtures旧引擎且普通/Windows测试全局启用；模板/样例普遍普通变量+revision根失效包装。定向counter候选拒绝探针实测下一次接受count=2（应1，exit1），证明未迁移UI State的回滚缺陷。阶段2-4修复r1已自测提交：已删除旧引擎与全局fixture define、根revision包装，counter真实State拒绝探针GREEN，官方101套无旧模式；原验收者整体验收r0确认唯一模式/ABI2、fixture边界、生成编译与内存终证，但不通过D-R4：ref-State渲染副本被回调捕获修改，拒绝后State cell虽回滚、下一事件仍继承副本（计数3而非2/草稿泄漏，probe exit1）。原开发者已统一修复模板/生成resource/gallery同一根因（阶段2-4累计修复r2），动作从State.update的current构造candidate，不改Runtime拒绝时重绘。已自测102套/当前源码Windows97项，原验收者整体验收r1已确认D-R4 ADDRESSED、代码项通过；其余不变证据复用，不用重建accepted树掩盖。GUI仍因待授权工具受阻，未重复催问；阶段5GUI必需项未完成。
- 新增环境待答（仅此新增边界，不重复确认重构）：Linux真实GPUI窗口缺xkbcomp/xkeyboard-config，现有Xvfb报硬路径/usr/bin/xkbcomp不存在；主控询问是否允许仅临时目录补齐、不改系统安装/全局配置。未答前不安装/下载，其他独立验收继续；后续通知不重复催问。
- 性能基线：`target/verification/performance-analysis-53dad63/`，Nim 2.2.6 Release/ORC、Linux，managed 100/1000/5000 静态兄弟的局部更新 median 约 0.014ms、118 次分配；GC 后 managed-100 堆 17.69MiB/RSS22.10MiB，managed-5000 堆42.03MiB/RSS120.34MiB。不含 Windows/GPU/帧耗时。
- 记账：任务族为“架构收敛”，新增需求，不与旧 Windows 失败混计；独立验收r0不通过，验收缺陷修复r1已复验，原容器问题关闭、accept分配未全收敛；修复r2已复验；同目标累计两轮已触发暂停判断。Ruling：原会话依据review-r2/R1最小复现与backend_session:70/90源码完成根因诊断，原分配缺陷已关闭、新缺陷为预留长度提前公开；改用接受视图分离策略作定向r3，不同策略盲重试、不重置轮次。现有复杂编码端已落实r3并独立验收通过，继续复用该执行端做阶段2-4；无证据需要另派疑难角色；若判断错误会导致准备期仍泄漏诊断或回滚查询不一致，必须由正式测试和独立复验阻断。设计角色a3a4aa7d（pi/openai-codex/gpt-6.1-sol）已结束；复杂编码75cc1b70（pi/deepseek/deepseek-flash）因实现复杂度选用、不是额度替补；验收f32bcc2c（pi/opencode-go/glm-5.3-flash）r3已结束停写、结论“通过（仅阶段1）”，报告review-r3/functional-review.md；r1 N2的3次分配原探针包含动态构造，验收已更正为预构值本身0，旧报告/探针保留，不能用旧画像触发额外修复；r0报告`target/verification/managed-only-runtime/stage1/review/functional-review.md`，r1新增diff/hash/复验结果归档`target/verification/managed-only-runtime/stage1/review-r1/`。各阶段非缓存输入、缓存输入、输出及估价目前未知；不以未知或零价表示免费。
- 阶段1 r3 修复完成，待独立聚焦复验：r2 复验判定 N2/正常 accept 分配闭合，仅余修复引入的未接受诊断占位可见（R1）。按原会话根因诊断采用“已接受逻辑视图/物理预留分离”：新增 acceptedIssueCount，capabilityIssues 只返回 accepted 前缀（pending 时物化前缀 copy），prepare 只预留私有 pending、accept move+标量推进、discard 只退 pending。正式测试覆盖 0/非 0 初始、prepare/apply 窗口旧列表、失败回滚/重试、strict、accept 0alloc；fix3 R1 正向 probe all_ok，原始 r2 probe 保留历史 RED。Linux 正式+alloc+5 套回归 exit0；当前源码 Windows tag r3-1019-023036，8 套 97/0/0、accept 探针 6 窗口 0。证据 `target/verification/managed-only-runtime/stage1/fix3/`，报告第11节。全量/IME/DPI/像素仍阶段5。
- 阶段1 r2 修复完成，待独立聚焦复验：r1 复验仅余 N1（backend_session accept 内新 capability issue 追加 5 alloc）与 N2（Win32 acceptDelta→acceptModel 动态值 3 alloc）。N1 改为 HostConsumer prepare/accept/discard metadata 接点，去重键与槽位在 prepare 预备、accept 只 move、拒绝回滚；N2 新增 PreparedModelAccept + Win32 prepareModels，accept 只 move accepted/conflict。Linux 聚焦 15 套 exit0、3 套 alloc exit0、production probe all_ok；当前源码 Windows tag r2-1019-015953，8 套 97/0/0，Win32 accept 探针 6 窗口全 0。证据 `target/verification/managed-only-runtime/stage1/fix2/`，报告第10节。D1-D4/容器/keyDeltas/epoch 未改；全量/IME/DPI/像素仍阶段5。
- 阶段1 r1 修复（聚焦复验结论：D1-D4、正常consumer、fixed-map、keyDeltas、epoch 均 ADDRESSED；仅余 N1/N2，已由下条 r2 修复）：独立验收 r0 的 D1-D4（限额重叠计数、空/no-op 扩容、patch 实例身份、静默丢弃）已在 `commit_map` 修正并加正式跟踪测试；native consumer accept 改为 prepare 预备 patch/全量 metadata，accept 实测 0 alloc；`backend_session` 托管 accepted 表改为委托 consumer（attach 堆增量 87KB，旧固定表估算 22MB）；Win32 acceptedDelta 移除死 accepted 表；keyDeltas 加阈值索引（4000/8000 delta 26/96ms→6.8/6.7ms）；editEpoch 改为 apply 前 validate 拒绝。Linux 32 套 exit 0，review 原始 probe 全部 OK，当前源码 Windows 8 套 97/0/0。证据 `target/verification/managed-only-runtime/stage1/fix1/`，报告第9节。全量回归/IME/DPI/像素仍留阶段5。
- 阶段1（内存容器与原子发布）实现自测完成，尚未独立验收：新增内部 `CommitMap`/`KeySummary` 与 sealed patch，HostReconciler、ManagedStore、State owner/candidate、task owners 的 accepted 容器改为 prepare 扩容、publish 仅 move/swap、整体接受后 finish 退役；viewport 重备递增 editEpoch 并丢弃旧 patch。RED：新容器模块缺失无法编译；GREEN：容器 15 项与提交内存 11 项契约测试、定向回归 31 套全部通过（含 GPUI 桥接与 scaffold 子编译）。同旧 probe 对照：空 HostReconciler 9,355,456B→256B，单组件 Runtime 17,959,168B→17,280B；host/managed publish、State 卸载 publish 与 finish 直接分配均为0。同业务 managed 100/1000/5000：GC 后存活堆 18.55/23.24/44.07MB→0.71/6.07/29.20MB，RSS 22.6/43.0/123.2MB→5.9/23.3/94.1MB；同时段成对重跑安静样本中位延迟约 +4~7%（存在 chromium 背景负载，个别组噪声翻倍）；分配 118→133，均来自 prepare 的 sealed delta 构造，publish 窗口0。该条为 r0 历史快照：其中 native consumer accept 1 次分配、Win32 未验证和“通过”结论均已被独立验收否决并由 r1 修复/复测（见上条）；不得作为当前结论。r0 证据仍在 `target/verification/managed-only-runtime/stage1/`。本条仅保留r0历史阶段，当前阶段2-4已续接（见本节当前阶段），本切片不替代唯一模式迁移。


- 推送 `2310df1` 的 SDK 发布 run 39180488621 因上游 GitLab seahash LICENSE 长期 HTTP 502 在四平台同一步失败，属外部服务/自动化收尾：已在 `GPUI-NOTICES.json` 的 seahash 4.1.0 entry 加入已发布 SDK 校验的 exact text/source baseline，并让 collector 保留 exact name+version 的 license_source/selected_license metadata；release workflow 的已删除 `test_routing` 改为当前 component routing/state/outlet suites，model-only allowlist 的 `test_lists` 改为 `test_component_lists`，新增 workflow 路径引用回归。真实 `cargo metadata --locked --offline`+collector 当前平台 605 deps 通过，输出与已发布 SDK NOTICES 同 hash；相关release/model-only自测及独立小修验收均通过（许可证12项/路径/路由outlet、其余857包不改），原会话将补充commit/push并跟进新四工作流；未跳过license、不放宽5xx验证。首次push三代码回归success/SDK failure历史保留。Linux本机GUI工具授权仍待答，CI真实窗口交互已有上述通过证据。
- 阶段2-4修复r2（D-R4 accepted ref 泄漏）完成，待同验收者复验：普通/model scaffold home、普通/model resource 生成器、gallery 全页动作改为页面 `model` + `State.update` current 构造 candidate，render 只读；保留历史 r4 坏模式 probe RED，正向 probe exit0，新增实际生成页拒绝/草稿/错误/panel 与 gallery dashboard/settings 隔离测试；官方102套exit0，逐文件failures=0，当前源码Windows tag stage24fix2-1019-074945 97/0/0，accept六窗口0；Linux真实窗口仍因缺xkbcomp阻塞。证据 `target/verification/managed-only-runtime/stages2-4/fix2/`，报告 R2 节。
- 阶段2-4 修复r1完成，待独立功能验收（阶段5未执行）：已删除生产与测试 define 下的旧 core/routing 引擎及 `leafTestFixtures`/`wrapEventHandlers`/`refreshApplication`，官方稳定快照101套exit0（旧103套fixture结果作废）；counter/模板/scaffold/示例/gallery改为真实组件State，拒绝候选probe exit0且下一次接受count=1，新增拒绝原子性/兄弟组件隔离断言；当前源码Windows tag stage24fix1-1019-062713 8套97/0/0 + accept六窗口0；Rust本包30测试/fmt/clippy/ABI161 exit0；Linux真实窗口仍因缺xkbcomp/xkeyboard-config阻塞。证据 `target/verification/managed-only-runtime/stages2-4/fix1/`，报告 `developer-report.md` R1节。阶段5正式全量/平台/视觉与性能复跑未完成，不得把本自测当验收通过。

## 已提交／发布基线的交付状态（不含本次未提交重构）

| 范围 | 实现与验收状态 |
| --- | --- |
| Nim UI、状态、事件、CLI、watch | 已实现，持续回归；默认桌面后端仍是 GPUI |
| SQLite Model、数据库迁移、CRUD 脚手架 | 已实现，当前提交的 Model 与迁移三平台 CI 成功 |
| 托管组件、State、ABI2 类型化增量宿主 | 已合入主分支；Linux 窗口及 Windows 任务示例 ABI1/2 已有证据，全平台矩阵未关闭 |
| 组件页面路由、保留/销毁策略 | Windows 任务示例的离开取消、隐藏继续和销毁重建已实测；完整路由输入矩阵、macOS、系统 IME 与跨屏 DPI 仍待验 |
| 组件任务与生命周期 | Task1–7 实现、最终修复和固定差异复核已完成，并已合并、推送；Win32 首轮失败已作测试修复，七套开发自测与独立复验均 96/0 通过，平台门仍未关闭 |
| Win32 原生表单 A2 | 标签重绘缺陷已修复；含新回归的八套开发自测及独立复验均 97/0，自然态文字完整，键盘/基础 UIA 通过；完整 H 门未完成 |
| GPUI SDK | Linux x86_64、Windows x86_64、macOS x86_64/aarch64 包及 SHA256 已发布；beta 指向当前代码基线 |
| 原生迁移 A3 | 原生虚拟列表、平台导航、Canvas/图表、完整纵向样例及 native 打包尚未完成 |
| Android B 与后续原生平台 | 尚未落地；不能由 GPUI 桌面 SDK 构建推断支持 |

代码边界：`src/leaf/backends/win32/capabilities.nim` 未声明 virtualList/scroll 能力；`src/leaf/pack.nim` 明确拒绝 native 打包；`src/leaf/targets.nim` 尚无 Android 构建目标。组件页面路由不等于原生导航栈，GPUI SDK 也不等于 native-only SDK。

## 当前提交的验证

2026-10-18 查询 GitHub，以下四个运行均为 completed/success，且 head SHA 与上述基线一致：

| 工作流 | 证据 |
| --- | --- |
| Nim + GPUI 构建与测试 | [39064572133](https://github.com/SatoriTours/Leaf/actions/runs/39064572133)：日志确认 102 个 Nim 套件通过，Rust 55 项通过 |
| Model 三平台回归 | [39064572131](https://github.com/SatoriTours/Leaf/actions/runs/39064572131) |
| 数据库迁移三平台回归 | [39064572140](https://github.com/SatoriTours/Leaf/actions/runs/39064572140) |
| Leaf SDK 发布 | [39064572160](https://github.com/SatoriTours/Leaf/actions/runs/39064572160)：四平台构建和 publish 成功 |

[滚动 beta](https://github.com/SatoriTours/Leaf/releases/tag/beta) 名称为 `Leaf beta.c207e48af8b3`，包含四个 SDK 包和四个校验文件。滚动 tag 后续可能变化；核对时同时使用上述固定提交与 CI 运行号。

同日 Linux 本地定向抽检（Nim 2.2.6、threads:on，不是本地全量重跑）：

| 套件 | 通过 | 跳过 |
| --- | ---: | ---: |
| `test_scaffold` | 18 | 0 |
| `test_migration_integration` | 22 | 0 |
| `test_component_task_shutdown` | 15 | 0 |
| `test_public_task_launchers` | 10 | 0 |
| `test_task_pump_compatibility` | 21 | 1 |

合计 86 项通过；唯一跳过项是未配置的可选真实旧库 integration。ABI2 C/Nim/Rust 布局 161 项与 `cargo fmt --all -- --check` 通过。该次 Linux 抽检未重跑本地全量、真实窗口矩阵或长期内存/硬件性能；后续 Windows 窗口补验另列下节，不混作同一运行。

本机 Nim 不在默认 PATH，使用已有 `/tmp/nim-2.2.6/bin/nim`。兼容性抽检首次无法加载桥接库；`ldd` 确认缺少 `libxkbcommon-x11.so.0`，仅为复测进程设置已有 `/tmp/mui-display/usr/lib` 为动态库目录后通过，没有安装系统软件或修改配置。这是本机环境记录，不是其他机器的路径约定；复现方法见[开发说明](development.md#本地工具链与动态依赖排查)。

## Windows 首轮补验（2026-10-18）

用户授权重建后，已在 worktree 外的持久目录安装 Windows 11 Enterprise Evaluation，验证 SSH、Nim 2.2.6、MinGW GCC 11.1.0/windres 2.36.1，启用 guest UAC 并重启。源码归档内 523 个常规文件经 Windows SHA256 复核，0 个不匹配。

官方 Win32 runner 在 Session 1、elevated=false 下实际运行：编译退出 0，运行退出 1，合计 **12 OK / 4 FAILED / 0 SKIPPED**。`test_component_host` 通过，`test_component_tasks` 失败后 runner 停止，其余五套此次未运行。失败涉及 hook 注入未命中、销毁计数、缺尺寸的测试夹具及带 UI guard 的错误消息断言；未修改产品或测试源码。完整环境、四项失败与日志位置见[Windows 持久环境与首轮结果](windows-environment.md)。该首轮失败不能由 CI 绿色替代或抹去。

后续只修复同一测试文件的观察边界、故障对象、尺寸夹具和异常链断言，Runtime/Host 实现未改。固定 c207e48 基线加测试 overlay 的真实 Windows 七套开发自测为 **96 OK / 0 FAILED / 0 SKIPPED**，Session 1/elevated=false；Linux 相关回归 31 项通过。相同测试 SHA 的独立功能复验也完整执行七套，96/0/0、compile/run=0/0，结论为“通过（仅本批修复）”；原会话已核对实际 diff、原始结果和覆盖边界。独立 Windows 日志位于持久根目录的 `shared/evidence/task-fixes-review/`，详见上述环境记录；Linux 31 项是开发者实跑、验收者日志复核，不称作独立重跑。H 门仍未关闭。

## Windows 真实窗口续验（2026-10-18）

复用同一 VM 和固定版本 SDK，Session 1/elevated=false，实际执行 GPUI ABI1/ABI2 的任务窗口：无后续点击自动完成、错误重试、离开取消、隐藏继续、销毁重建、Tab/Shift+Tab/Space 及在途关闭均通过，两个进程均退出 0。native_forms 的编辑、Enter 单次提交、Tab/Space 和基础 UIA 角色/值也通过；初始 UIA 代理缺失和跨进程旧 caption 读值的问题已纠正并保留原证据；该次初始窗口补验未修改产品实现。

**修复前原生视觉项曾不通过**：模型/EDIT/UIA 值正确，但自然完成态标签缺字，静置 2 秒不恢复，resize 才完整显示。该失败和原图均保留；随后定位到文本更新没有稳定触发完整客户区重绘，以三个 Win32 文件中的局部 InvalidateRect 修复，保持输入/模型契约不变。

新屏幕像素回归在旧源码上实际 RED（空洞 72px、像素差 348），当前实现 GREEN；新增回归令原七套变为 **八套，97 OK/0 FAILED/0 SKIPPED**。开发自测与独立功能验收各实际完整运行，均 compile/run=0/0、Session 1/elevated=false。独立修改源重建的 native_forms 原键盘路径 17 项检查符合预期，文字无需 resize 已完整；验收者与原会话实际查看该次自然态原图。完整输入、命令、证据与范围见[Windows 真实窗口补验](windows-window-validation.md)。独立结论为“通过（仅本批重绘修复）”，不批准整个 A2/H 门。

当前只配置 en-US/US keyboard，中日文基本语言组件均 NotPresent；真实 IME 未执行。仅实测 96 DPI，没有物理混合双屏证据。基础 UIA/键盘不等于完整辅助技术 H 门，全量通用回归及其他未执行项仍开放。

## 下一批执行顺序

| 阶段 | 当前状态 | 交付与验收出口 |
| --- | --- | --- |
| P0 状态同步与复现说明 | 本批文档已更新 | 当前摘要链接到固定代码/CI；历史证据保留；本地依赖排查和 Windows 步骤可查 |
| P1 Windows 平台验收 | 八套97/0与重绘修复独立验收通过；GPUI ABI1/2本批任务窗口通过 | 继续补适用通用回归、真实 IME、不同 DPI 双屏和完整辅助功能 H 门，未执行项不关闭 |
| P2 原生 A3 | 待逐项设计 | 顺序推进虚拟列表、平台导航、Canvas/图表、native 打包；每项独立验收，最终完成带数据库的编辑/滚动/返回/移机运行纵向样例 |
| P3 Android 最小贯通 | 待前置公共边界稳定 | 通用宿主/JNI、表单、资源与 SQLite，真机验证保存重开、中文输入及旋转恢复；再扩展列表和生命周期 |

环境沿革：旧容器因 worktree 下挂载源缺失、storage 仅余 12K 缓存而启动失败，原排查记录保留在 `target/verification/progress-sync-2026-10-18.mz2K3B/windows-start-investigation.md`。用户随后明确授权重建；新 `leaf-a2-windows` 已运行，磁盘位于 `/home/jimxl/.local/share/leaf/windows-acceptance/storage`，旧容器改名保留，未删除原记录。网页控制台只绑定宿主机 `127.0.0.1:18006`，没有创建/切换 Workspace、提交推送或触发远程 CI。此后继续使用该持久环境，不重复安装。普通桌面账户矩阵/真实 IME/双屏/辅助功能证据不全的项仍保持未验收，不能由 VM 自动化或 CI 绿色替代。

本轮在 Linux 实际编译 `scripts/test_win32.nim` 退出 0，直接运行所得二进制退出 2 并输出 NotRun；这是非 Windows 拒绝路径通过，不是 Windows 套件通过。编译、运行日志和退出码保存在 `target/verification/progress-sync-2026-10-18.mz2K3B/`。最初没有 PowerShell/Windows 时只静态核对了示范步骤；随后按授权重建并执行了上面记录的实际 Win32 路径，未声称逐字执行了全部示范命令。文档范围、链接、锚点与格式检查另行执行，不重跑无关全量测试。

相关依据：[异步生命周期合并验收](superpowers/reviews/2026-10-17-component-async-lifecycle-local-merge-verification.md)、[Win32 范围与 H 门](native-win32-validation.md)、[原生迁移总体设计](superpowers/specs/2026-10-07-native-controls-design.md)。本批不扩展产品功能；提交与推送仅按用户明确授权执行，不扩大到平台验收或额外部署。


### D2真实滚动条客户宽反馈（独立限定通过，主控已接受）

B ca541187/L4ce2695d，新原probe cea5f82f真实RED：SetScrollInfo隐藏bar使client703→720px，下一turn仍label691而应708。一次投影后一次readback、accepted pending分离及coalesced wake修复；原probe未改GREEN，turn2纠正708，turn3无投影/测量。新failure c1903995真实第二行1234后旧token2/4rect/bar恢复，下一turn纠正；cycle e2e743e0用**合成高度100/42**和真实bar宽720→703→720验证两态拒绝/wake1/停止，不是自然GDI cycle证据，无旧RED。

最终native-s1t2-scrollbar-regress-1023-ca541187：14C/link、18fresh Native（旧11suite15case+新3）全自然0/stderr0，无超时；562源零missing/badCopies、14exe hash全匹配，仅docs/progress漂移，manifest166E0DDF…。家族3tag16C/link20Native=1产品RED+19GREEN。Linux三个新probe与无probes production navigation codegen0、diff-check0仅辅助。332b独立只读验收报告feede489…已获主控核对接受；未重复运行Native。不冒称完整D2/T2：跨DPI、protected/editor/缩短/跨source/cold原FAIL、T3/Android仍未完。


### Android S2 UTF-8/JNI基础（独立限定通过，主控已接受）

新增中立C ABI的显式长度UTF-8拥有型bytes copy/release（header bb8b2f84、Nim f0c709db），Android JNI 2ea79fa8/Kotlin cbfeb4a3保证主线程显式once初始化、拒绝worker先调用/后调用、不缓存JNIenv/Activity/globalrefs。严格Unicode scalar与1MiB预算，内嵌NUL为数据；有分配，不冒称publish零分配。13份本片源码manifest/copy一致；不是全依赖manifest。

Linux Nim3项（全scalar/50k corpus/预算）、实际C caller ABI与100k Python严格差分全通过；arm64和x86_64 NDK编译链接0/ELF LOAD0x4000，arm64未运行。tracked tests/android Gradle离线assembleDebug0/35tasks；最终APK9c9281cd…、包内so ec085f61…与strip产物一致，DEX确含两Kotlin类。任务emulator-5560/API36/x86_64/page4096实际安装SHA相同，移除旧结果后cold启动0，PID5468记录6组往返（中日/emoji/NUL）、7非法、2lone surrogate、4096重复、1MiB、worker前后拒绝、初始化1001/1001。初版PID5351包/日志保留。Nim原validateUtf8作为判据不够严格的测试错误、sandbox Gradle失败、Kotlin NO-SOURCE假可构建及tracked路径类型方法错均保留，不当产品RED。详见s2/utf8/developer-report.md；无Runtime/Backend/控件/IME/生命周期/SQLite/CLI/arm64设备/16KB运行/完整Android通过。

独立验收报告 `s2/utf8/functional-review.md` SHA`4756c0cd40518a6f3fd3c0c8a321736a2f3cbc78e7a248bcbce38f4ba43bf034`：独立Nim3项及真实C ABI重建/运行全0，13份scoped源码副本一致；设备原始证据复核，未自行重算APK/so或看截图，主控已补核实际hash/DEX/安装SHA与最终PID5468截图。仅UTF-8/JNI基础通过，完整Android仍未完成。下一切片mobile host保留Runtime/解绑重绑，先Linux真实Runtime验证，再APK平台集成。


### Android S2 mobile host 保留 Runtime 基础（开发自测通过，独立验收中）

同Workspace主控新增 mobile_host 76197f23… / tests d177904e…；共享 backend_session f0f7b9d5… 相对已验S0的25935283…只新增可选DeliveryGate，默认nil不改现有桌面调用。每attachment单调token与Session恢复事件代次分离；detach保留Runtime/State/组件/retained tasks，close先清理native再关Runtime，失败保留owner显式重试。实际Linux15项host测试及27 backend/15 row requests/16 ui_thread/18 component_tasks共91 OK，五条编译运行自然exit0。真实worker中文emoji结果暂停保留、重绑仅新views更新。新两onMount同pump probe先RED：首回调pause/close后仍投递第二个；修复后同断言GREEN；同批event/row剩余项也保留至resume。普通暂停拒绝任务scope会有lifecycle诊断日志；native event队列未加独立预算，不宣称零分配。实际命令/自然exit/两种测试oracle及effect编译错误按原义保存于s2/mobile-host，不混称产品RED。332b已派独立重跑/核验；未到Android设备/Activity/ViewModel/Views集成，旧UTF8 APK不构成本片设备证据。

mobile-host复验补充：首份独立15项pass后，主控新增executionScope入口计数发现76197f23虽挡住后续callback体，却已进入original scope（4而应3，pause/close两次真实RED）。主控未接受旧结论；前置入口guard修复至host57f6d3b9/test b0753e36，Session f0f7b9d5未变。新host15+ui_thread16自然0/31OK，沿用未受本2行改动影响旧shared三套60OK；两个NDK目标也按新hash重链0，仅构建不计设备。原报告/旧hash/RED证据保留，332b仅复验新增断言与新15，不重复全矩阵。

mobile-host最终限定结论已由主控接受：332b针对新host57f6d3b9/test b0753e36独立15项自然0，并独立用旧76197f23+新正式test复现scopeEntries=4/expected3两模式RED；C生成物引用数old2/new3排除路径误编译。主控核对实际2行diff、三份源码manifest/copy/hash、Nim退出码及两个.so SHA（x86_64 0b0900a4…、arm64 8b039457…）相等，diff-check0。功能报告当前c97e9051…中两个历史快照身份/复跑措辞正在原作者定向修正，不再读新数据或测产品。源码基础片通过，Android运行时/Activity/ViewModel/Views/IME/SQLite及完整S2仍未完成；WindowsT2剩余与T3门不变。下一步接Android实际Views/JNI宿主，不把旧UTF8 APK或build-only当此片运行证据。

mobile-host报告两处历史措辞定向修正完成，最终报告SHA `3f7d619d536bbb0ac8e0985f19f9e0b749f09d989283d76a0a48985183f0543c`（74行）；主控已核对限定修改，无新产品/测试变化。后续Android实际Views切片采用同步typed增量操作与DIP布局，不另建业务树；prepare隐藏准备、apply可失败、accept只交换预备元数据，失败恢复accepted。retained owner的C ABI必须保留启动/清理失败的Runtime owner，Activity只持挂载token，detach释放平台引用。

### Android S2 原生 Views 首个贯通片（开发自测通过，独立验收中）

新增 Android typed增量 Backend/同步C ABI/JNI/LeafRuntime numeric holder/LeafActivity/原生TextView·Button，仅声明column/row/text/button，未实现输入/列表等必需能力明确拒绝。Backend6e2af5e6/ffi9ee207a5/wire00b24955/JNIb43e4cc7/最终LeafActivity06c4b142；224仓库源manifest66936d14三方零missing/badCopies/drift，外部toolchain不在attestation。旧Win32 B/L、mobile_host57f6/Sessionf0f7未变。Linux新5+3、mobile15+utf83自然0，真实C ABI调用/链接0，两JNI C -Werror0，x86/arm64 NDK0/LOAD0x4000（arm64仅编译）。

最终APKfe031c9c/包内so50eeadf0=strip，设备base.apk SHA一致。任务emulator5560/API36/PID6152真实cold242ms、State0→1稳定Views、暂停/foreign worker拒绝、Javaapply1234原异常和accepted State1恢复、旧View拒绝、再点2；Activity.recreate owner1/state2、gen1→3、factory/init1。真实UIA bounds中点adb触摸自动vsync提交2→3，实际landscape orientation2/state3/gen4且factory/init仍1；finish后disposals1。主控实际查看横竖屏截图，最终同PID无improper layout/fatal。曾因图标设置早于decor导致APK959d/PID6027实际crash，失败包/源码/raw全保留，只移到setContentView之后修复。首包layout warning按post修复但无旧新增断言RED，不混称。详见s2/views/developer-report.md。

当前为4-kind首个设备贯通片，独立验收尚未完成；input/IME/其它控件/RecyclerView/navigation/SQLite/assets/CLI、API26和arm64/16KiB运行、设备task completion/资源预算/完整Android/WindowsT2·T3都未完成。暂不Git/发布/归档，不重复旧Native矩阵。采用既有requesting-code-review独立验收并复用332b同Workspace；6份最新profile notes已核，实际deepseek high请求/effectiveoff限制不变、用量成本未知。

- Android Views 独立验收期间定向补 API26–29 Insets SDK guard（仅 LeafActivity，ba533e3cb61b）；第五次离线 Gradle0，当前 APK 0cf021459a4d / manifest da57cd6c0a7c（224源 missing/badCopies/drift0）。在原任务 API36 AVD PID6464 再跑 cold244ms、恢复/真实触摸/横屏保 State3/终态 dispose1，当前包设备 SHA 一致；API26 仍未运行。验收继续，只需新 Kotlin guard 与新设备证据，Nim/C 未变不重跑其套件；完整 S2/Windows T2/T3 未完成。

- Android Views 4-kind 独立验收完成并由主控核对接受：functional-review.md SHA7259ecc9ce93fefeb00b18b016b681e4b274976f6552313927ed1ba36400f294，独立 Linux5+3/真实C ABI自然0、224源三方全等，最终0cf021包设备/触摸/生命周期证据一致。独立模型无目视能力，主控已实际查看当前横竖屏截图补足；API26仅静态guard，仍未实跑。下一片只加独立Android tasks fixture验证真实后台任务暂停/配置重建/终态取消，不改已验产品或复跑旧Windows矩阵。

### Android S2 真实 TaskService 设备切片（开发自测通过，独立验收中）

仅新增tests/android/tasks，产品与旧Views224源未变。232源manifest8187e078、APK88ff2556/包内sod3745f54=strip、设备base.apk SHA一致。真实LinuxC ABI暂停/重绑/结果/取消0；x86+arm64 NDK0（后者仅编译）、Gradle35tasks0。API36任务AVD/PID6735 cold595ms：真实HOME→onPause后worker到return仍callback0/State与native pending；前台recreate owner1/gen1→2/factory-init1，同一Runtime任务结果由UI回调恰一次只更新新TextView；第二阻塞worker在finish后观察cancel，dispose1/callback1/errors0。主控目视当前中文emoji截图。无旧产品RED、无内存/性能/预算压力或完整S2通过声明；独立332b仅核新fixture/设备证据并运行真实C ABI，不重复不变旧矩阵。

- Android TaskService限定验收由主控读报告/新fixture/diff核对后接受，报告SHAf32a6afb20f18b26d111d7980ec8ab6cfa88d12827ef54224964192dc9ac2bc9。独立真实C ABI编译/链接/首次运行与额外2次均0（有限复跑不证明未来不flaky），232既定文件三方全等；API36同PID6735五阶段与实际APK一致，主控已目视中文emoji截图。完整S2、WindowsT2/T3仍未完成。新Android私有editors模块/测试是在此固定manifest之外，尚未被已验产品导入，不影响该片transitive编译输入；未提前宣称input能力。

### Android S2 受控输入接线（开发中，尚未独立验收）

复用native_edit新增Android私有editors协调层、Backend editor模型/普通settle与reset、显式UTF8 input事实及LeafEditText。原11协调测试+5 Backend+2 FFI+旧5/3均自然0；mobile15/native_edit15/UTF8三项沿用本轮未变共享源码已跑结果，总计59项（此前初批58项）。accept仅移动预备字符串/标量且无平台调用，不作零分配断言。reset增绑定代次，旧队列与旧InputConnection均失效，effects全成功才consume；命令失败由既有Session冻结/保留清理owner。

设备新fixture首跑按钮按nodeId查找不适配托管ID（fixture错误，改按真实Button label）；初次现代组合路径通过后，新断言实际发现旧三参数commitText在reset后写入RESET😀stale-modern（PID7238，APK/源码before-stale-modern-fix保留）。补API33/34 SDK隔离wrapper guard后原断言通过；另一次fixture onNewIntent在paused时手动turn导致自身断言crash，已改post至resume后，非产品RED。当前普通模型写值又实际暴露选区过旧：caret2被改4（before-selection-fix/设备原始记录已保存）；正接原生selection只读查询，不经业务回调。现代SDK签名nullable编译失败亦保留，非产品RED。ABI1保留四基础kind/LAV1，ABI2才声明input/reset并支持LAV2、editor effects/lifecycle/selection；旧输入未贯通版本不作完成结论。新C caller/两NDK/最终APK复验继续，完整Android与WindowsT2/T3仍未完成，无Git写入/发布。

- 受控输入开发自测已完成，独立验收待回报：实际selection查询修复后同断言caret2；59项相关Nim用例、真实C ABI编译/链接/运行、双目标NDK与离线Gradle均自然0。最终246源manifest5b16a0ad三方一致，APKeee2b7e6/安装base.apk一致；API36 PID7820 cold476ms，真实软键盘点按后REabceSET😀，重复finish无回调，Java全effects后注入editor-1234保主异常并冻结，终态disposals1。主控已实际查看当前截图。源码冻结交332b仅报告/本地工件验收；第三方中文IME、API26/arm64/16KiB运行、完整输入矩阵与全S2/T2/T3仍未完成，详见s2/editors/developer-report.md。

- 输入独立验收期间只新增不被其246源导入的controls测试/fixture和既有计划边界，未改冻结产品；再次逐项核对246源workspace/copy/manifest零漂移。新控件测试因withControls接口未实现编译RED；真实controls fixture Nim库/严格C caller编译链接自然0，ABI3 create实际返回1而期望0（version-red-results.json，自然exit1）。这是新能力缺失证据，非旧输入回归或完成声明。原验收通知到达前不修改共享Android产品。

- 输入独立验收26282a8a报告已由主控读实际内容/差异/当前246源身份核对，限定片接受：独立26OK与真实C ABI重建/链接/两次运行全0，设备PID7820身份和故障/终态一致。仅报告两处措辞正在原作者修正（8→11→12是changes回调数，不是UTF16长度；两次通过不证明未来不偶发），无需产品重测。输入固定快照source/保留；现解除共享Android产品冻结，串行接入controls ABI3，不把旧片结论覆盖新hash。完整S2/T2/T3未完。

### Android S2 剩余基础控件 ABI3（开发自测通过，独立验收中）

输入报告两处定向修正完成，最终 SHA1f800618a2b7d0e5391f3d1549a9c71c992d7151bdeea63f634e27484f7beb7a，主控已核对。当前 controls 仅 Android 产品9改/10新增（含测试），共享Session/native_edit/mobile_host与Windows B/L未改；256源manifest2dedc132三方零漂移。ABI1/2旧能力保持，ABI3才声明CheckBox/Switch/progress/spinner/tag/separator，virtualList仍不支持。Nim6套最终32OK、真实Linux C ABI编译/严格链接/运行0，双NDK0/ELF0x4000，最终离线Gradle35tasks/4executed0。

最终APKec367d1c/设备base.apk一致，API36 x86_64任务AVD PID8888 cold890ms：真实bounds中点tap/拒绝/禁用、程序模型更新、实际HOME与fixturepause分列、per-control sibling guard、Java全apply后controls-1234主异常/accepted回放/旧View拒绝/重试通过，finish后disposals1，同PID forbidden0；主控已实际目视最终竖屏截图。新产品再跑原input设备fixture PID8386组合/reset/selection/故障冻结/关闭通过，原接受输入产物保全。故障测试首包对performClick返回值的错误断言按fixture失败保留，不假称产品RED；初始ABI3不支持只记能力缺失。详见s2/controls/developer-report.md。

独立验收复用332b，最新6profile notes已读、其idle/cwd/Workspace已核，限定报告/核验工件写入；实际deepseek high请求/effectiveoff配置限制不变，tokens/cost未知。完整S2、WindowsT2/T3、API26/arm64/16KiB运行、列表/导航/SQLite/工具链/资源预算仍未完成，无Git写/发布/归档。

- 控件独立验收等待期间，只新增未被256源导入的Android list_geometry私有模块/正式test；10项模型自测自然0，publish单独alloc/free围栏0，不作整Android零分配。新增零高viewport恢复用例先实际offset82→24 RED，再仅对真实非空旧visible作anchor修复，原字节/断言保留，GREEN；合成高度/scale与设备证据严格分开。未声明virtualList或列表完成，尚待RecyclerView/native row pool/safe-turn接线。官方RecyclerView1.4.0依赖解析另记环境准备。

- 列表基础补齐exact typed rowset/一次overscan与protected缺失/多余项判定，最终12项自然0；geometry-source-manifest/copy同步。零高viewport真实RED对应旧同断言，修后12项GREEN；RecyclerView1.4.0与transitives官方Gradle解析自然0（8.835s），无全局配置变更；只属环境就绪，不是列表设备验收。

- 列表私有 list_layout/list_delivery 已补：共享 LayoutScope 布局非连续真实行与嵌套列表，全候选准备/后序失败整体discard；receipt 仅在 BackendSession.queueRows 接受后ack，新intent保留、失败事实不自旋。Linux geometry12/layout10/delivery4共26OK自然0，delivery通过真实 retained Runtime/MobileHost 验证暂停/一次overscan/父render恒1与失败后新intent再试。合法width0原实现实际UiError，旧字节/同断言RED保留，修后GREEN；两publish围栏各4turn alloc/free0仅限该窗口。六源scoped manifest/copy与结果见s2/lists/layout-status.md。控件256源冻结双哈希零missing/drift/badCopies；未触冻结Android产品或native sourceSet，仍未声明virtualList支持。RecyclerView/ABI/backend/设备滚动、完整S2与WindowsT2/T3继续未完成，原控件独立验收等待原生完成通知；无Git写/发布/归档，tokens/cost未知。

- 控件独立报告38dbc02843031f11c528f827f5acb9d36ac68a204057a7b20376b894a020005e已由主控全文/实际差异/256源身份核对后接受：独立32OK及真实C ABI重建/严格链接/两次运行0，额外ABI版本与ABI2输入回归0；设备证据限定API36 x86_64，视觉由主控此前实际目视补齐。严格保留新能力缺失与fixture performClick oracle失败分类，不冒称旧产品RED→GREEN；完整S2/T2/T3、arm64/16KiB运行未通过。本片固定source/copy/包保留，现解除共享Android产品冻结，可串行接入列表；旧验收只对应2dedc132快照，不扩称后续新hash已验。配置high requested/effectiveoff、成本未知均保留，无需对未变控件快照重新全测。

- 列表 Backend/LAV4/ABI4 本机接线已进入开发自测：真实 Runtime 保留typed list/row元数据，纯几何offset投影不推进业务revision、不建行/父render；普通turn才登记后续Session行事实。新C caller重建/严格链接/运行自然0，100k逻辑项传输有界、身份/序列/paused拒绝、几何同View replay、失败不自旋、新intent保留、replay失败冻结均有断言。ABI4初次create返回1仅为新能力缺失。新增close-during-geometry断言发现Native apply内重入close可释放执行帧的真实缺陷（旧源码/同断言/exit-6保留），现FFI turning guard拒绝重入close，GREEN。两次夹具将故障命中pending row提交或提前接受offset的错误已按夹具隔离修正，不作产品RED。原ABI3 C caller在LAV4改动后已重建运行0；完整受影响Nim回归进行中。JNI/RecyclerView/设备片尚未完成，旧controls验收不覆盖新hash；无Git写/发布。

- Android列表首个原生纵向链路开发自测已完成，独立验收待派：273源manifest0f382f82/新增17改12，ABI4/LAV4/JNI/RecyclerView物理槽接通。当前相关Nim70OK（原69中backend9由新增Defect后的10替代），真实新ABI4 C caller0、双NDK0/ELF0x4000、严格JNI C0；受影响controls与editors新产品回归APK均构建并设备通过。最终列表APKc6a7a7f9/包内03f4135e(x86)+ce948005(arm)=strip/设备base.apk同SHA，API36 x86_64 page4096 PID10776 cold490ms；真实tap+swipe，renders恒1、物理5–6行，大跳转末项99999、builds16，Java geometry1234主异常/同Views回放/idle无重试、关闭dispose1。主控实际目视最终中文emoji截图。合法variable rowHeight0/empty row key原native parser两个同断言设备RED已修GREEN；24DIP截图裁字按fixture修为48，不当产品RED。完整列表仍未完成：Native input/IME protected事实尚未接通，真实变量行/生命周期/source/width/DPI矩阵待做；完整S2/T2/T3及资源预算仍open，详见s2/lists/developer-report.md。保留旧controls/editor冻结产物；未Git写/发布/归档。

- 列表首片已派原独立332b复用验收（notifyOnFinish），最新6 profiles逐条notes与idle/cwd/Workspace核实，high requested/effective off不改。冻结273源0f382f82，允许其仅报告/review-artifacts写入；主控不会改这些冻结产品文件。其新5套38项与真实ABI4 C重建独立核验，旧回归/设备证据只读。成本未知，历史计数仅作派发baseline。不等同完整列表/S2完成。

- 列表首片独立报告5b5585f10aaf46d8fbdbd8e550dd1ee0be9327d82b719a9cc9388738635d1e42已由主控全文、实际差异/相关源码及独立原始日志核对接受：38新Nim独立OK、自建真实ABI4库+严格C caller有限两跑0、额外版本/能力门0；273源及copy当前仍全等，旧产物保留。主控此前实际目视与设备hash/交互证据补足独立模型无视觉能力限制。仅uniform100k非输入复合行链路通过；完整列表/S2/T2/T3仍未完成。现解除该片产品冻结，后续保护行接线另做新hash与验收；不把旧报告扩到新hash。用量/成本未知，无Git写/发布/归档。

- 冻结期间主控仅新增未import的list_protection/protection_delivery及3套测试，21OK自然0（typed11+真实Runtime/Session10）；无Native/ABI/旧Backend修改。新基础验证全部嵌套祖先保护、mount/binding/typed身份失效、多控件原因并集、旧排队视口消费前替换、256容量背压后重试、失败静默与新intent重试。prepare期间到达focus后旧token覆盖保护的候选真实RED（queue=1/行0丢失）保留，修后同7项GREEN；不是设备/旧发布产品RED。Native焦点/IME仍未接通，基础也尚未独立验收。详见s2/list-protection/foundation/status.md；当前21项不混入旧首片70项验收数。


### Android S2 ABI4 行保护接线（开发自测通过，独立验收待派）

286源manifest a0fe9faf…、相对已验列表新增13/改10/删0，scoped源码workspace/copy零漂移。新typed保护/retained投递/队列/Backend四套26OK，最终受影响15套96OK、真实Linux新C ABI与ABI4/3/2回归编译严格链接运行全0；双NDK/严格JNI/离线Gradle全0，arm64仅编译。最终包12eb109d…/包内两ABI so=strip/设备base.apk一致；API36 x86_64 page4096 PID13325 cold562ms，真实tap/swipe保焦点、另以受控InputConnection真实Editable span验证离屏组合保护、失焦仍保护、结束组合释放旧View，终态dispose1。业务apply注入1234的accepted重建回放暴露protect JNI提前消耗主异常的真实RED，保留旧包/源码/raw；仅修新protect入口primary归属后同DEX/同断言GREEN，最终PID13691原异常保留且下一普通turn可继续。最终JNI新编lists/editors/controls三回归包与设备链全部通过（PID14028/14359/14515），身份见regression-final-identity。主控已实际查看PID13856离屏保护截图，行10–13正常无挤占。

INVISIBLE失焦及late-token覆盖保护候选RED分别保留，同断言修复；真实tap/swipe与另建InputConnection交织后span结束的观察未定位结束方/系统IME状态，明确不宣称完整IME通过。仅私有旧publish窗口有围栏，不作整链零分配/GC/冷启动预算声明。完整列表/source/变量行/lifecycle/IME、API26/arm64/16KiB运行、完整S2/T2/T3及Windows cold原FAIL均未完成。固定286源交原332b独立报告/工件验收，主控维持产品冻结；无Git写/发布/归档。详见s2/list-protection/developer-report.md和final-verification.json。

- ABI4行保护独立验收已派原332b，冻结286源；只允许本片报告/review-artifacts写入，独立新26项+真实C ABI，其余只读核证。profile/status/cwd/Workspace核实，实际high请求/effectiveoff如实保留。主控仅继续不触冻结产品的范围核对，等待原生完成通知，无定时轮询。

- 行保护286源独立验收期间，主控仅新增不在其manifest内的list-transitions测试/fixture七源，无产品变更：真实Runtime/AndroidAdapter五项自测全0；当前293源eb876a2b…三方零漂移，相对286 add7/change0/remove0。API36任务AVD最终APK e1cdaeab…/so8ae0b745…=strip/设备base.apk一致；PID15371 cold363ms，变量row2 48→96DIP保持key3顶部−26px、同View/父render1，reverse/shrink/empty/restore通过；Activity owner1/mount1→2保页面State与row0局部“大”，source apply后1234主异常/accepted State回放/下一普通turn/显式再切源通过，终态dispose1。主控已目视anchor/重建截图。程序scrollBy/performClick非真实手指；无产品RED、不编造red-green。新fixture仅x86构建，完整变量手势/IME/嵌套/DPI/完整S2/T2/T3仍未验。独立验收尚未派，原332b仍只负责保护片，详s2/list-transitions/developer-report.md。

- ABI4行保护独立报告最终SHA 7d894316823859dc54686ea135c846aedb901b8ea359c699e4f17e32d1a357b5已由主控全文/最终定向修正、独立26OK与自建真实C ABI两跑0日志、286源/副本零漂移及实际产品差异核对接受。主控已有实际设备交互/截图检查补足验收者无图像能力；仅保护片通过，PID11889自然IME交织观察仍未定位，完整S2/T2/T3与Windows cold旧FAIL继续open。旧P286冻结副本/产物保留，不把后续源码变更视为其证据损坏；解除工作区产品冻结以继续S3。未Git写/发布/归档，费用未知。

- list-transitions 独立报告最终 SHA 20c9444aa33a997abfd16f07e13dfcba7e35e89f18bc84cfc837c3472ab86f55 已由主控全文/四处定向修正及原始隔离编译日志核对接受：冻结293源+单独固定helper，独立5OK；设备证据限PID15371/API36 x86_64，主控实际目视已覆盖。本片无产品变更，完整S2/T2/T3未完成。

- S3共享导航状态开发自测完成：NavigationState/controller历史、取消/确认请求账本与Runtime归属guard；最终11套96OK自然0，其中23新项、68旧共享项、5 Android transition项。manifest 072dfdbbe04c40ac817150644b7c3570dbd886af8e3f0ee0afe78b0b14e1b3e2 / 306源冻结；原生导航payload/容器/系统返回/动画未实现，独立验收待派。候选跨Runtime账本真实RED与fixture错误分别保留，不宣称零分配或平台通过。无Git写/发布/归档，费用未知。

- S3共享导航306源已派原332b独立验收，profile/status/cwd/Workspace已核；只写本片报告/核验工件，独立新23+旧state4/faults5及候选Runtime归属RED。产品冻结，主控继续只读下一原生容器接口，notifyOnFinish原生回调，无定时轮询。配置high请求/effectiveoff保留，用量费用未知。

- S3共享306源验收期间，仅新增未被其导入的navigation_protocol/native_navigation与测试：14项自然0，typed历史事实/session-mount-binding门、256上限、claim前取消、一次消费和retire/close有断言；AnimationCompletion独立类型。306源复核漂移0。仅开发自测，尚无ABI/容器/平台/独立验收与分配围栏；主控继续原生typed出口接线设计，不改冻结产品。详s3/navigation-protocol/developer-report.md。

- 下一typed navigation-host已有7项测试草稿：首次运行因renderNavigation尚不存在而编译1（新增能力缺失），随后仅改草稿中的既有API名/title/HostContext参数，尚未再次执行；不计入通过数。实现与306源修改等待共享片验收，未扩原生能力；具体边界已追加既有计划，状态s3/navigation-host/status.json。

- S3共享导航独立报告 SHA 036cc33b3b60bd164eeeb42287dde59f5995e390cad1d5eda998af4b75f2a772 已由主控核对接受：306项workspace/冻结副本复算零漂移，独立32OK、旧routing/state跨Runtime真实RED复现；批内revision围栏可使已queued返回静默失效，原生宿主必须按accepted元数据判定完成，不能以confirmBack返回值当提交。dispose后读API抛UiError保留为契约。保留旧306副本，解除工作区产品冻结，串行接typed navigation-host；仅共享限定片通过，平台/完整S2/T2/T3未完成。

- S3 typed navigation-host已接通opt-in renderNavigation、additive NodeKind/EventKind与typed metadata全链，旧renderPage保持透明，GPUI ABI2对新能力明确拒绝，真实Android/Win32尚不声明navigation。10项宿主测试自然0；两个候选形状缺口（0/多活动页、raw元数据错kind/缺失/非法）有before-shape-gate原字节与同断言RED，补门后GREEN。BackendSession初版8项safe-turn测试自然0，begin/cancel不执行业务，confirm共用click队列、精确claim、暂停/取消/旧binding/close/失败回放不自旋。当前共18项开发自测，正跑受影响回归；非平台或独立验收通过，无分配围栏。

- S3 typed navigation-host 最终322源 manifest 33ca084d4cde9ae3e8dd5c98e7b7ac3a84ca80b145c2f959e79c4561965129f6 固定，三方零missing/drift/badCopies；N306→H add16/改13/删0（4新实现、12既有输入补足）。最终host25+native17与受影响backend/mobile/rows/host/accept共7套118OK自然0。候选形状、取消留300事件/self-child/frozen、历史变化遗留100事件各真实RED留原字节；同正式25测试只换旧Session隔离23OK/2FAIL，最终25全绿。项目总入口实际自然1/570.10s，在第86套NativeLayout的两旧Win32 virtualList断言停止，777OK/2FAILED，后续未执行；N306冻结源码已复现同两条，未放宽oracle凑全绿。详H/developer-report.md。仅共享host/记录后端，未接平台ABI5/容器/系统返回/动画，无新alloc fence；完整S2/T2/T3与Windows cold仍open。工作区322产品冻结待独立验收，无Git/发布/归档。

- S3/navigation-host：322 源冻结已派既有功能验收 Agent 332b；两新套件42项及同正式测试 RED 独立复现为必需，等待原生回调。实际 deepseek-v4.1-flash，high请求/effective off；费用未知。

- Android 导航下一片仅新增两份未被322源导入的接口测试草稿（adapter6、wire4）；首次编译自然1，缺AndroidPlatform.withNavigation，为新增能力缺失而非产品RED。冻结产品未改，待共享host独立验收后串行实现ABI5/LAV5与MobileHost门；设备导航尚未执行。

- Android 导航 raw wire 边界已实际复现：现有编码器对新kind12不拒绝，LAV1/2/3/4 四个真实magic均静默丢navigation身份，独立小probe自然1/4FAIL。平台capability仍在prepare前拒绝nav，未声称设备受影响；原wire d7d1429f…已保存before-wire-version-fix。下一片需补旧版本拒绝门与LAV5 typed字段；322冻结产品未改。

- S3 typed navigation-host 独立42OK、同正式25测试旧Session23OK/2FAIL已由主控读报告/原始日志/隔离配置与实际差异接受，322源复核零漂移。两处报告计数口径定向修正中，不需产品补测；解除工作区产品冻结，保留H322/source。仅共享宿主通过，后续串行Android ABI5/LAV5与生命周期返回接线；完整S2/T2/T3未完成。

- H322 共享宿主独立报告最终 SHA 545bcb0fd109e3900671488ba4fa0661e55ffee3bb8725ecdb17937df19f2bee 两处事实更正已完成并接受。Android ABI5/LAV5 导航开发自测完成：335源 32467f03…，H→A add13/改11/删0；9套81OK、真实新C ABI及ABI2/3/4旧C ABI全0。双NDK/最终Gradle0；APK18bbc1e7…/包内双so=strip/设备base.apk一致，API36 x86 PID16386 cold678ms，真tap/系统back/受控取消、过期、暂停、失败回放不自重试、owner1 mount1→3 retained State、终态dispose1，主控实际目视截图。最终设备driver自然0/38adb全0；首轮身份/收尾时序夹具失败按方法失败保留，不造产品RED。三旧设备回归lists16647/editors16994/controls17147新JNI/LAV5全0且产物身份匹配。raw旧LAV1–4丢sidecar为产品边界RED4→GREEN4；ABI5缺失属能力缺失。335产品冻结待原332b独立验收。未验API26–33/真实预测式边缘手势/动画/IME优先级/arm64/16KiB运行/性能分配；完整S2/S3/T2/T3、资源/SQLite/CLI/Windows导航与cold旧FAIL仍open，无Git/发布/归档，费用未知。

- Android ABI5导航335源已派既有332b独立验收，实际profile/cwd/Workspace/main/git-dir/index核实；必做隔离新11项、真实自建C ABI、同probe旧wire RED4/current GREEN4及产物/设备证据核对。仅报告/review-artifacts可写，主控维持产品冻结；high请求/effectiveoff与未知费用如实记录。notifyOnFinish原生通知，不轮询、不增空间/Agent。

- Android导航独立验收等待期间主控仅只读梳理Win32后续：现capability仍拒navigation；backend delta/full create/update尚未拷navigation sidecar，真实容器/测量/完整replay与accepted身份采集、Host/child键盘返回入口需成片接通，不能只开放kind凑绿。Host bridge目前仅WM_COMMAND，须保持原close/owner/ordinary边界；requestId须跨同一retained router/backend再挂载单调，不能简单在新Backend从1复用。既有NativeLayout两旧virtualList断言待Windows片按已验实现更新且保真实范围门；未修改335冻结源码、未启动新VM/Native或重复总入口。下一产品写待原生验收回调，完整目标保持active。

- Android A335 独立验收实时核为 running/无待权限；主控仅新增 Win32 capability 契约与四项真实 HWND 测试（不在 A335 manifest），无产品变更。能力测试实际编译运行自然1，仅 navigation 缺失；新能力缺失非旧回归。Native 草稿 Windows amd64 Nim 检查/C 生成自然0，尚无 C 链接/Windows运行，不计四项通过。静态纠正 Session dispatch 异常吞接与 Host/Runtime 独立关闭的 fixture oracle；键盘官方消息/accepted 身份/requestId 跨恢复策略见 s3/win32-navigation/developer-report.md。A335 冻结335文件复算零漂移，等待原生独立完成通知；全目标保持 active，无Git/发布/归档。

- Android A335 独立报告 cada2cbea4a0fcbe17aa59f2a561a053cdfca4818b42243039133ec031cfe58a 已由主控全文/实际10产品差异、独立原始11OK/C ABI/legacy4RED→4GREEN与隔离配置核对接受；335 workspace/source/review-source三方复算不符0。保留A335副本/设备产物，解除工作区产品冻结，后续Windows改动不扩称旧Android快照已验。实际验收非缓存输入363703/缓存7578880/输出58722，logged0但成本未知。仅限定片通过，全S2/S3/T2/T3及Windows cold旧FAIL/动画与平台矩阵/资源SQLiteCLI仍open；无Git/发布/归档。


### S3 Win32 navigation：本地实现，Native 待授权

Win32 导航容器、accepted sidecar 与返回采集已实现；本地输入4 + capability1 + NativeLayout37 = 42 OK，受影响6份 Windows 目标仅检查/C生成 exit0。8项 Native 契约尚未执行；冻结267文件 manifest `0218bce6…`。自动审批因当前可见授权未明确覆盖向现有 VM 导出源码而拒绝首次进程创建，未上传/未启动 task；已合并询问此上传与单次有界试验授权，其余本地准备完成。见 `target/verification/native-five-platform/s3/win32-navigation/developer-report.md`。不是验收通过，完整目标未完成。

用户已明确授权现有 Windows VM 上传与测试；Win32 导航首轮真实 C/link exit0，Native exit1：7 OK / 1 FAILED，重挂同 Runtime 的新 Backend 后返回未推进历史。原冻结267份与 RED 日志保留，正在以冻结副本诊断，尚未验收通过；postcheck 无残留任务进程。

Win32 导航诊断证明首轮失败为夹具把已终止 Runtime 再挂载（capture成功，dispatch报Runtime is closed）；已改为先卸载Session再关旧Host，产品字节未改，原断言保留。修正267份 manifest `73f1ea08…` 的真实Windows C/link与Native均exit0、8OK/0FAILED、stderr0、无残留。新增仅截图探针后冻结268份 `3e6fdb7d…`，正在执行最终受影响5套回归与实际HWND截图；仍待独立验收，不宣称完整S3/T2/T3通过。

Win32 typed导航自测完成：3e6fdb7d真实7compile+7Native全0，83普通项+私有accept六窗口0分配；截图另发现fixture误用accepted历史显示depth滞后，改为ctx.history并保留深度断言，最终86329d45两受影响目标C/link/Native均0，三图主控目视depth1→2→1/首页State9，同Host且home/back PNG一致。产品字节未改，旧5回归输入全等沿用，累计最后两批18进程全0/无超时/残留。冻结268源86329d45准备独立验收；两个fixture问题均不冒称产品RED→GREEN，完整S3/T2/T3/Windows与Android目标仍未完成。

Win32导航独立报告 SHA 7fd5648f735508de9eef2b32ef00c0bff810ac52b03a4a3ea1b6d6cf5b900189 已由主控全文/实际产品diff、42独立OK与隔离配置、最终两批18个compile/Native进程自然0、268文件workspace/source/review/ZIP逐项复算零差异核对接受；83普通项与私有accept六窗口0分配各按原范围。报告§7把0x0319写作WM_COMMAND为文案误记，实际BackAppCommand/WM_APPCOMMAND正确，已在coordinator-review单独澄清，不改源、不为文案重跑。主控既有三图目视depth1→2→1/Home State9覆盖视觉；审阅者无独立目视能力。解除工作区产品冻结，保留W268副本；两fixture失败不冒称产品RED→GREEN。验收本片非缓存输入295518/缓存12215936/输出110551，logged0、实付未知。完整Windows/Android/S2/S3/T2/T3与原cold预算FAIL仍open，无Git/发布/归档。

Android SQLite 基础已开发自测并整合：272源manifest3f7aa456…固定；Leaf/Norm/lowdb共用应用私有3.54.1（双NDK无动态SQLite依赖/符号、单编译），最终四套14OK、旧SQL/model两模式各7OK，真实SDK归档/拒绝篡改验证通过。实际入口Gradle0、APKce21f6d3…与staging及设备base.apk完全同SHA；API36 x86 PID17996真tap保存64bit5000000000/数据库关闭重开/HOME/Activity1→2保同Runtime与DB，force-stop新PID18145仅恢复持久化记录；下载DB复核中文emojiNUL。首driver因过早读终态自然1保留，同PID后续dispose1/只读continuation0，不冒称产品RED→GREEN；主控实际看截图。通用资源API/移动CLI、Windows DB、API26/arm64/16KiB运行/完整目标仍open；272产品冻结待原332b独立验收，无Git/发布/归档，费用未知。

- S2/sqlite：272 文件冻结快照已交原功能验收 Agent；派发确认 turn_started。功能 profile high requested/effective off，允许写入仅报告与 review-artifacts，主控保持源码冻结。14 项新测试与旧 SQL/model 7 项为独立必验，设备/包/链接证据只读复核；尚未通过独立验收。

- S2/resources：SQLite 独立验收冻结期间，仅在 target/.../s2/resources/staging 继续开发。HostResources 10 项、旧 FFI 6 项、真实 C caller 均 exit0；双 NDK0/Gradle0，API36 x86_64 单次设备 driver0（资源读取/提取、三类拒绝、64位持久化、HOME/recreate、force-stop恢复、terminal resources=0），APK设备SHA一致。尚未整合到产品源码，未独立验收；不作为完整S2通过。

- 收尾文档：对照已接受 W268 与实际 navigation_input/backend，修正 nim-api 中“Win32尚未支持导航”的过期表述；记录 Alt+Left/WM_APPCOMMAND、composition guard、history-only HWND及未验物理输入等范围。未触碰 Q272 冻结源码。

- 资源片整合预检：Q272 工作区全量复算零漂移，staging 与 Q 基线+20项候选完全相符（6修改/14新增，整合后286项）；仅生成 integration-preview.json 与 root-build.gradle.preview，未改冻结产品、未重复测试。现有 cold 对照停止条件已核，原 USER/GDI 门继续未证，本轮无 VM 执行。待 SQLite 原生验收回调后再整合资源片。

- SQLite Q272 独立报告633fa4db…已由主控读报告/实际diff/21项独立执行与隔离日志、三方272hash核对接受；无finalizer/GC计数，派工错误“finalizer0”已撤回，finalize-results仅driver收尾。保留首driver1/同PID补读0与设备截图实际路径。主控解除Q产品冻结；本片验收非缓存输入612031/缓存19081600/输出159097，logged0、实付未知。

- 资源R已整合20项（产品6修改/1新增），实际仓库Gradle自然0/35tasks executed，APKca6dd558…与已测staging/设备完全相同；整合后unit10OK/真实自建共享库+严格Ccaller全0。最终289源manifest2438376e…（Q272+14新输入+3份未改回归输入）冻结，原332b已确认turn_started独立验收，仅报告/review-artifacts可写。high请求/effectiveoff不变；未重跑未变NDK/设备。新增API文档说明HostResources/私有数据路径/资源工厂及Android单引擎，移动CLI待资源片接受后实现，Windows cold旧FAIL与完整目标仍open。

- 等资源独立验收期间，新增 Windows SQLite 引擎契约探针（未在R289中、无产品变更）。真实 Windows-target C生成0证明现行ORM override下Leaf/connector=winsqlite3.dll、lowdb db_handle=sqlite3_64.dll；三项运行断言尚无Windows C/link/Native证据，不造产品RED。R289逐hash仍零漂移。后续需在解除冻结后统一默认/override绑定并更新vendor补丁锁，实际Windows数据库与受影响Android回归仍待验。

- 资源R289独立报告 e7edbd732cdd814ddbce421ae556e2ea67b30209cfe261f64ed08f6ca37b16ca 已由主控全文、实际产品差异、隔离执行16OK/自建严格C ABI以及289源码三方零差异核对接受；主控已有实际设备截图检查。解除产品冻结、保留R289副本；无GC/finalizer/全目标声明。此验收非缓存输入389045/缓存9120768/输出86100，logged0实付未知。SQLite三binding统一选库候选Linux实际override RED→GREEN，Windows单次有界VM测试进行中，尚未通过独立验收。

- SQLite统一选库已整合：R289→D291 add2/change9/remove0，manifest c1f447e5a61a1cd19aacd7d1ba3e30f457641d8819ce190678d8dd40709adc95 冻结。Linux真实override身份RED→同probe GREEN，默认/override各3；Windows原VM唯一Native3OK/0、C-link0，默认winsqlite3无define、postcheck空。实际数据库入口17套/209OK自然0，整合override3/patch4全0；R+D真实root双NDK0/单引擎/4LOAD0x4000。Windows旧实现无Native RED，Android无新APK设备证据；独立验收待派，完整目标/cold旧FAIL仍open。

- SQLite统一选库D291独立报告575308c9…已由主控全文、9文件实际差异、27OK/24unique与cache隔离原始证据、291文件workspace/source全hash零漂移核对接受。Linuxoverride真实RED→GREEN、Windows默认3OK、整合17套209OK按原范围接受；Android仅双NDK/链接审计，无新设备运行，cold旧FAIL与完整目标仍open。解除产品冻结并保留D291副本。验收非缓存输入371562/缓存8493824/输出95290，logged0实付未知。继续Android项目CLI暂存实现，尚未整合或产出APK。

- Android项目CLI已整合自测：C319 manifest820ee424…，实际11修改/6新产品/7测试/6项目fixture；root12套101OK全自然0（数据库driver首180秒方法超时保留，420秒重跑206.6秒20OK）。真实迁移SDK无Cargo/Rust build/run/pack、双ABI APK609a918c…与设备/搬迁包等SHA，API36真tap/64bit持久化/HOME/旋转保独立内存State/force-stop新PID恢复通过；主控目视三图。真实minSdk parser及取消日志两RED修复，最终SDK106755ef… doctor/pack0、cancel130保旧APK且日志非空。319源冻结，准备原功能验收；init/scaffold、Windowscold旧FAIL与完整目标仍open，无Git/发布/归档。

- Android项目CLI C319独立报告173f7609…已由主控全文、41独立OK/cache隔离/真实独立NDK+Gradle build、319源码双向hash零漂移核对接受。材料缺陷已修：30文件authored补丁从before快照往返30/30，全量scoped-snapshot.diff从D291应用后319/319字节相同，保留原损坏补丁与审阅发现。解除产品冻结；本片验收非缓存输入291957/缓存11448704/输出88962，logged0实付未知。init/scaffold暂存开发发现真实原生布局拒绝导致空白页，仍未通过；完整Windows/Android/cold旧FAIL保持open，无Git/发布/归档。

- Android scaffold I356整合自测：C319→356 add37/change11/remove0，冻结manifest82dea0ed…；实际产品10修改/4新文件，新7+受影响24与旧scaffold24共55OK/0FAILED。owned数据库正常Runtime终态关闭、borrowed保留；真实blank/minmax/scroll拒绝与零高viewport两产品问题已修，大小写UI oracle与init包名期望属方法/有意变化，原失败保留。API36/x86_64 full APK2e92406d…/51adb0真实CRUD/HOME/force-stop恢复，init08ef2e5e…/11adb0资源与tap Count1，主控目视4图；双ABI各4LOAD0x4000仅build-only arm64。准备原功能独立验收，完整Windows/cold旧FAIL与平台矩阵仍open；无Git/发布/归档。

- Android scaffold I356独立报告21404b84…已由主控全文、实际差异、55独立OK/cache隔离、同probe owned连接RED→GREEN与356源码双向零漂移核对接受。entry顶层defer为夹具方法失败，capability/blank/零高viewport按主控症状证据归属，不冒充验收者Native复跑；产品解除冻结。独立验收非缓存输入518081/缓存10443648/输出96105，logged0/实付未知，包含上游连接重置续接，不重置周期。

- I356 SDK实际交付入口补验：archive80be3fd8…、CLI b1a1d096…、搬迁SDK的263产品hash与root一致，init/scaffold/Note/doctor-host/build/pack自然0；新APK d9363abd…从搬迁pack入口安装，50adb全0/PID21607→21900真实Task+Note CRUD/HOME/force-stop恢复，主控目视三图。首次sandbox doctor host_available=false保留，不把exit0冒称工具链通过；最终显式host_available=true。该SDK/APK为主控新增证据，不扩写独立报告原APK范围。Windows行缩短新probe仅codegen0，269源上传被自动审批拒绝（旧授权267），已请求本次范围授权，尚未上传/Native。cold原FAIL/完整目标保持未完，无Git/发布/归档。

- 用户已明确授权本次269源manifest2420a736…上传/单次行缩短测试，并持续授权后续本项目源码向现有127.0.0.1:12222 LeafTester VM上传、执行有界验收并取回日志，不再逐批询问。原自动审批拒绝历史保留；本次按新明确授权重新执行。该授权不产生Git/新Workspace/发布/归档操作。

- 行缩短新覆盖269源实际已完成：compile18.40s/native1.96s均自然0、stderr0、Session1非elevated、exe46f2437e…与guest一致、postcheck Ready/owned[]。真实key3 48→6后offset102/key3 top−6/key4 top0，后续两turn稳定，无产品改动/旧RED；已交原332b独立只读验收。原上传拒绝已由用户明确持续授权解决，无当前上传阻塞。

- T2变量行跨源新增probe（无产品修改）Windows-target codegen自然0；此前269输入零漂移，新增1份冻结270源manifest861a9279…，在同现有VM按持续授权执行单次120s C/link、30s Native中。覆盖同count重排key/换测高、旧source请求拒绝、空源与refill，不扩称fullT2或cold预算通过。

- 跨源270首Native真实产品RED：compile自然0/native自然1，私有source仍1、offset154/first5/readyfalse，而新typed keys/height已换；postcheck Ready/owned[]。根因为已有viewport只在makeControl读取list props，后续properties未同步。原270与before源码保留；主控仅target暂存副本修私有working源/index同步，新增源切换部分placement失败回放模式，候选081b8b27…正做单次C/link+正常/失败两模式Native；269冻结产品仍未动。

- 跨源暂存修复081b8b27…的新normal/failure两模式 +10受影响回归均已实际通过：本候选共11C/link+12Native自然0，stderr0、无超时/残留；10回归exe hash逐一匹配，含固定源代次/计数缩短、row-local/txn publish围栏、变量行缩短、滚动条宽反馈/失败/cycle、10k首尾与typed导航。原270 RED保留。尚未写root产品：待269独立验收回调解除冻结，再逐字节整合并交原332b独立复验。无本轮root执行中工具/VM进程，完整目标/cold旧FAIL仍未完成。

- 2026-10-23 代码交付：用户明确要求“提交代码”。仅当前关联 Workspace wks_7f53976fa3f9199c、main checkout 有本任务成果；另一个同目录仓库地址问答空间不属本任务。已排除130个Gradle缓存，保留源码/测试/夹具/vendor与既有验收产物。row-shrink269独立报告5b0403c3…已由主控核对接受；跨源候选081b8b27…的2个私有文件已逐字节整合，root270零漂移，11C/link+12Native既有证据适用，独立复验中。当前执行项目总测试入口，提交范围是阶段成果；cold USER/GDI旧FAIL、完整T2/T3与平台矩阵保持未完成，保留当前空间及忽略目录中的唯一证据，不做版本Tag或完整迁移通过声明。

- 提交前本地完整149套覆盖已完成：原总入口执行至第110套native_toolchain时出现1条旧Android拒绝oracle（957 OK/1 FAILED），与已接受Android默认native契约冲突；只修该测试，6项复验自然0，并用相同排序/ormCompilerArgs续跑剩余39套全部自然0（298 OK），未变前109套沿用。最终149套覆盖无未解测试失败，合并日志通过条目1256；不冒称首总入口一次全绿。第三方SQLite原文与精确patch context的空白按固定hash保留，其余staged diff check通过。source270独立审阅遇503计费范围查询超时，同配置有界续接一次，非额度结论、无切模型。

- 跨源source-replacement C270独立报告844bab2e59c17848db97a9a79054df3bb40dbf7ec5d35da3b1d91d6bec9087f6已由主控核对实际diff、隔离compileOnly、RED/GREEN与10回归Native原始证据及270源零漂移接受；仅2私有文件+probe，片外工具链oracle也交叉核对无问题。完整probe RED/GREEN字节不同、failure属新增覆盖，非完整T2通过。source片验收非缓存输入297526/缓存10998784/输出132202，logged0/实付未知，含一次503后同配置续接；不换模型或重置轮次。用户本次口令按阶段成果提交至GitHub main并跟进对应CI，保持完整迁移未完成和当前空间保留。

- 代码交付首推 main 145fb32 后，GitHub 三平台实跑暴露三处集成问题：Windows Linux-SDK测试夹具误用宿主.exe后缀、无窗口脚手架测试未请求新虚拟列表行、SQLite vendor checkout缺LF属性导致固定hash拒绝。修正仅测试与.gitattributes，产品字节未变。SDK夹具本地2项与独立正/负例通过；脚手架普通18项、隔离副本强制native列表模板分支18项、SQLite vendor4项均自然0；core.autocrlf=true旧规则6文件全漂移，新规则6文件全等。首次本地补验漏NIM环境与隔离副本漏LICENSE的方法失败保留，配置补齐后通过；Windows实际修复结果待新SHA CI。完整迁移未完成，当前空间与原始证据保留。

- CI 跟进 e24a6d5：数据库三平台实际全绿，Windows 先前两项 scaffold 通过后，在后续 model notifications 夹具暴露同类未物化行；SDK 同症状失败。扫描全部生成应用的 Runtime/find/dispatch 夹具，同时发现 rejection 尚未接 viewport；两套在隔离 native 模板分支各复现 notes_title_1 RED。现将既有 helper 原样提取为测试公共模块，四个 scaffold 套件复用，断言保留、产品与模板未改；补查 ResourcesProbe 实为宿主 Runtime 后也复现 task_title_1 RED，资源 CRUD/冷重开补齐 viewport。普通 Linux 与隔离 native 模板方法各四套31 OK/0 FAILED/自然0，后者不替代 Windows 实跑。补充独立复核后推送新 SHA 并继续全部 CI；失败旧 SDK 批次已取消，不计通过。完整目标与原始证据继续保留。

- CI 跟进 6a49c10：数据库与 Model 三平台均实际通过；Windows SDK 构建/打包通过后，安装 smoke 的跨进程快照文本断言失败。主控停止继续逐夹具补 viewport，改查公共 headless 契约与整条安装验证：显式 `--list` 已存在，SQLite 实际保存成功，未物化快照无标题；同一新进程加 `--list task_list 0 1` 即读回。仅修 smoke 三处跨进程读回，Windows 显式请求首行、导航在请求前执行，第二应用继续使用独立 DB；不修改产品 headless/列表语义。Linux SDK 回归配置 NIM 后19 OK/0 FAILED（首次缺 NIM 的方法失败保留），真实 CI Windows SDK 在既有 VM 的旧脚本自然1、新脚本完整 headless smoke 自然0（含子编译107.76s，编排上限240s、postcheck Ready/owned[]）；仅 headlessOnly、已有 MinGW 拷入，非在线安装器/GPUI 重验。独立复核与原始证据放在 code-delivery 目录；新 SHA 的全部 Actions 与 SDK 发布尚需验证，完整迁移仍未完成。


### 2026-10-28 Task4 动画基础层（自测，待独立验收）

- 新增纯值语义 `animation.nim`：毫秒时长、标量／Vec2（位置与尺寸）／线性光预乘alpha颜色插值、四种easing、有限单程次数／forever／pingPong、play/pause/restart/reset/seek、唯一自然Finish token、取消、当前采样值重定向、共享活动时钟及需求合并。全部无回调／I/O。
- 新增内部 `animation_state.nim`：控制与候选帧复用StateStore托管草稿、owner与同一接受／拒绝／销毁门；render不可控制，失败候选不消费Finish，空推进不入队。
- 两新套20项自测通过；API缺失的编译失败仅记API RED，不冒充行为RED。后续两个真实行为RED（重复／零时长seek终点、暂停／结束空推进入队）均修复并复跑通过。日志、4文件hash见既有implementation证据目录的 animation-*。
- 边界：此为内部基础，不从leaf公共入口导出；未接component animation:／Canvas transition:、presentation、原生共享帧调度、owner隐藏生命周期或onFinish业务交付，系统减少动态效果尚未查询（核心只接收显式reduced）。真实Windows动画／视觉／性能未验证；Task4整项RED/GREEN/Verify均不勾选。既有96DPI交互验收不重跑，VM保持关闭。
- 独立验收准备中：仅冻结四新文件及必要State／组件回归，不委派实现、不提交／发布。


### 2026-10-28 Task4 内部基础独立验收闭合（整项仍未完成）

- 功能验收profile按最新六项notes选择；Pi原生delegate run `7d54ed24-5b6b-4606-9004-980f34f4f6d2`，实际模型 `magpie/group/deepseek-flash-4.1`。只读源码＋独立执行两新套20项、必要State草稿／State／组件DSL回归26项、唯一边界probe通过，无P0/P1。原始日志 `animation-independent-logs/`，报告 `animation-core-independent-review.md`。父会话核4文件SHA与冻结manifest一致、原始OK共46项及probe、git diff检查；未重复跑未变快照。
- 原报告日期2026-10-26误记；实际run UTC 2026-10-27 17:10:07—17:12:50（本地2026-10-28），原报告保留。probe两次作者期望错误未保留失败版本／原始日志，这是探针证据留存缺口，不冒充产品RED；已保存最后probe源码与实际通过日志。产品两个genuine RED日志均完整保留。
- 非阻断P2留待接线时文档／必要测试：accepted sample与candidate value区别；seek不会重开已自然结束的play generation；pingPong边界归下一单程；隐藏tick计入截止隐藏时刻区间；死owner控制静默退役而纯Timeline先校验参数；同attempt重复value及接受后Finish交付补测。为避免改冻结源码，不做无关注释修补。
- 父裁决纠正P2-2说明的一处混淆：失败候选的finishIssued／finishPending均随整份State回滚，不是失败候选保留finishIssued；现有“frame failure cannot consume a natural Finish”已实际证明拒绝后仍可重新产生token。同generation已接受自然结束后seek不重新交付Finish，只有restart开启新generation，符合现有设计。
- Final: Ruling: 接受上述核心范围，不将Declined to judge项当通过：真实Windows播放／最小化／缩放／DPI／视觉／GPU、性能与分配、公共DSL和属性冲突、presentation与native共享调度、真实owner隐藏与onFinish普通turn交付、OS reduced查询、实际多Canvas同帧一致及O(N)重算成本均仍未完成。若误把基础通过当整体通过，将漏掉真实显示、生命周期、双驱动和性能问题，因此Task4整项RED/GREEN/Verify继续不勾选，未导出公共入口。无提交／发布授权，不做Git写入。
- 子Agent实际process terminal observed、active async0，保留会话／全部证据。VM本轮未启动。usage／实付未知。本次仅内部基础切片闭合；下一实现主线仍为component animation:词法区分、共享frame registry和owner生命周期，再接Canvas transition/presentation及真实Windows验收。


### 2026-10-28 Task4 tween／组件与共享调度（自测通过，待独立验收）

- `component animation:` 初始化一次，view/普通数值辅助函数读取采样值，event的x.play/pause/restart/reset/seek显式控制；词法遮蔽、跨实例、只读动画变量与view禁控制；onFinish命名参数从纯tween配置分离，初始化后闭包绑定所有State／动画handles，无全局converter。
- 共享Runtime活动clock＋owner-owned bindings，不造第二份commit registry。控制与采样anchor同StateStore事务；失败帧保留accepted anchor并在下次实际时间追上。retained隐藏owner以accepted activation epoch冻结，窗口最小化／隐藏停止帧timer，不对未知遮挡作承诺。Finish仅成功State/Host帧后入下一普通turn，复核owner/generation；销毁清回调、死owner不再请求帧。
- 单窗口复用原16ms task timer，WndProc只置due flag，普通safeTurn采样／交付；空闲停timer。默认runNative在挂载前只读查询SPI_GETCLIENTAREAANIMATION，显式MotionPolicy.full/reduced可冻结策略；不写OS设置。
- Windows genuine RED `animation-timer-red-1028`：compile0/run1，x始终0、Finish0、timer arms0；修复后真实GREEN，再补实际minimize/restore。最新587文件快照 `animation-native-final2-1028`（ZIP SHA256 `174b5dd1259290f6881dde00cf5582b5b815ba6e6e6c72ac79c35242b7844049`）：动画native2、旧Canvas20均compile/run0；示例 `examples/canvas_animation.nim` 实编译链接。中间final版本为测试fixture raises effect编译失败，保留，不算行为RED。
- 同hash示例EXE `388d93751266fc68f101cae500a82617691043c3f7e8d140320bdeb0ec71eda4`；系统mouse_event真实按钮脚本 `animation-ui-1028` 的所有检查通过及4张截图，Session1/elevated=false、96DPI/software/MotionPolicy.full。非物理硬件；静态PNG不作动画节奏／FPS证据。脚本在已有implementation目录 `leaf_canvas_animation_ui.ps1`。
- 核心/State/DSL/runtime/Finish和旧组件／草稿7套自测53项属motion接入前；motion另补genuine行为RED→GREEN，当前runtime10项。完整最新选定回归由独立端执行，不将旧53项伪称最后快照全测。Finish新共享测试首轮直接GREEN，未声称所有分支均先行为RED；native端的Finish缺失已被真实RED捕获。
- 本轮是tween完整运行切片，不是Task4全部：Canvas transition语法／presentation-only不跑用户view的属性过渡、同属性双驱动冲突未实现；当前动态表达式每帧重算owner view／Canvas，成本O(owner hosts＋Canvas图元)，未测性能。Task4整项RED/GREEN/Verify仍不勾选。高DPI／hardware／辅助技术／参考视频缺口保留，未提交发布。

Tween静态视觉限定独立通过（96DPI/software，含同EXE等待600ms的稳定初始态）；原瞬态全窗透色图保留，具体Canvas Alpha根因推断已撤回。功能独立验收尚在进行，Task4未完成。证据见统一索引。

### Tween组件与调度：限定验收通过（2026-10-28，Task4未完）
- 基线final2独立Linux17套147项、Windows原生22＋Host24＝46项及真实UI21项；修复后最新final587文件delta独立4套26项、精确新EXE native2项、系统mouse_event UI21项全部通过，无必需项失败。不是最终快照全仓／17套重跑。
- except别名遮蔽已RED→GREEN修复；Finish每generation最多尝试一次，失败交付turn的托管回滚／异常传播与不重放外部副作用契约已文档化并独立实测。
- 当前示例 examples/canvas_animation.nim 的新EXE及静态图独立通过（96DPI/software/full）；全部587文件验收前后hash一致。唯一证据索引canvas-input-next-integration.md，最终报告animation-tween-independent-delta.md、animation-tween-independent-visual-final.md。
- Task4仍未完成：Canvas transition语法／presentation-only属性过渡／同属性双驱动冲突未接；高DPI/GPU/辅助技术、实验室、性能及视频对齐缺口保持。保留主线继续位置，不提交／发布。

本轮收尾：Windows VM已正常ACPI关机，容器exited/PID0；所有验收子Agent进程终止，证据与历史保留。下一步Canvas transition接线，Task4未完成、无提交发布。

### 2026-10-28 Canvas transition／presentation 接线（自测通过，待独立验收）

- 新增 `examples/canvas_transition.nim`：显式software/full，中文目标A/B、中途重定向、替换图元；位置／半径／颜色／标量360°旋转。纯属性帧不执行用户view，静态计数由目标事件更新。
- `transition:` 白名单、稳定身份、初始直接显示、accepted目标重定向、无入口动画、Some颜色插值、reduced直接切换；presentation及anchor复用现有Instance/PreparedMapPatch/Host gate，不另建commit协议。tween和不同过渡属性共用同一普通帧事务。
- 宏检查显式tween及词法别名同属性冲突，运行时拒绝共享采样帧持续改变的隐式过渡目标；不承诺任意Nim全局/跨组件静态污点分析。保持普通数值helper与局部/循环遮蔽。
- 自测：Linux18套126项（first592快照）；final仅Windows夹具时钟1文件差异。final592真Windows新transition2＋既有animation2＋Canvas20=24项；真实系统mouse_event示例19项，software/96DPI/non-elevated Session1。5张实际PNG保存待独立视觉检查；静态图不证明时间/FPS。
- 首个Native第二case漏观察intermediate，其他断言通过；计时起点从构建前改为pump前后重跑通过，保留失败，不认定为产品RED或唯一根因。API/编译/无效模板fixture不冒充行为RED。
- 证据统一索引仍是 `~/.local/state/agent-artifacts/leaf/2026-10-26-graphics-api-design/implementation/canvas-input-next-integration.md`。目前Task4整项仍不勾选；独立验收、高DPI/hardware/辅助技术、实验室与性能未完成。无提交发布。

### 2026-10-28 Canvas transition 切片独立验收通过（Task4整项仍保留验证门）

- 最终592文件的11路径增量由功能验收profile `magpie/group/deepseek-flash-4.1`（run 0eb18d3c-4875-44fa-8b47-eb6192533bcf）独立实跑18套Linux126项、新EXE原生24项和系统mouse_event UI19项；全部通过，无P0/P1，源码前后592/592一致。另两项有限探针验证宏定向拒绝及不透明连续双驱动提交前回滚。
- 独立视觉profile `cliproxy/gemini-3.8-flash-high` high（run 9e14cf82-1bda-4024-a529-df55e40e66d5）实际读取5张PNG，中文／布局／图元／resize静态通过。报告“真机”一词仅指实际Windows VM截图，不是物理硬件；静态中间位置不证明插值连续性、交互、时序或FPS。
- 原会话核6改＋5新增量、原始日志126 OK/24 native exit0/UI19 checks、Guest592清单与新EXE hashes、5张来源图片一致性；未重跑已完成矩阵。聚合hash拼接口径已补入canvas-transition-delta.json，不同公式不构成源码差异；manifestTag=null由逐文件清单覆盖，不伪称字段有效。
- 5条非阻断P2已裁决保留：捕获双驱动拒绝后继续pump可重复错误（需修正／pause／close）；别名检查保守；预算保守；同handle归一化冗余（计数是真调用次数，不是唯一host）；原生墙钟观察有抖动风险。前3项已公开说明，不为minor改冻结产品反复重建验收。
- 当前示例 `examples/canvas_transition.nim`；统一证据索引不变，报告和parent-evidence已落盘。仅本切片Windows96/software通过；Task4/阶段3全部完成、高DPI/GPU/辅助技术、实验室及性能仍不能宣称通过。下一主线实验室/性能，不提交／发布。
- 收尾：保存完整证据后确认Guest无Leaf进程／任务、无其他RDP/web客户端，正常ACPI关机，VM exited/PID0/non-OOM；QEMU容器namespace退出核实。两审查runner精确PID已不存在、active async0，历史保留。只移除本轮已确认的临时文件／审查私有目录；共享SDK／Nim缓存／磁盘／Guest历史及未知旧archive保留。收尾后592源码hash与HEAD/main不变、diff检查通过，无提交发布。

### 2026-10-28 图形实验室功能切片：已实现、自测，待独立验收

- 新入口 `examples/graphics_lab/main.nim`，说明 `examples/graphics_lab/README.md`。完整播放／暂停／定位／单步、参数、键盘和交互圆点；3类固定seed场景与100/1000/10000档位。共享scene/frameAt与DSL的真实命令一致；sealed路径可用 `path: geometry:` 复用，不混路径命令或fillRule。
- 两个行为RED已修复：微小负percent归一化underflow误接受；默认属性场景运动裁剪（减小场景半径／位移，非Canvas bug）。降低初始窗口高度适配实际1280×800 VM。API缺失／编译接线失败不算行为RED。
- final598文件、8源码路径增量；Linux20项通过；final原生Lab1测试覆盖9种负载实际EndDraw与资源归零，示例实跑系统mouse_event/SendKeys27项及5图。既有原生24在first精确EXE实跑通过（相应模块未变），不称final全量重建。仅96DPI/software/full。
- `nimble` 不在环境，原task body `scripts/test.nim` 有界540秒运行：88套结束，迁移分支89th开始后超时，raw629 OK/0FAILED；不是全仓通过，根因未定。已核精确runner／分支fixture进程终止，不安装依赖、不修迁移或无限重跑。final只重验受影响20项。
- 统一证据索引仍为canvas-input-next-integration.md；正式producer、冻结Release测量／报告和Task5整体验收未完成。无FPS／GPU主张、未提交发布。现准备独立功能及语义视觉验收。

### 图形实验室功能切片：限定独立验收通过（2026-10-28）

- `examples/graphics_lab/main.nim` 支持参数、时间轴、单步、键盘、可点击／拖动／transition圆点及3种固定seed负载×100/1000/10000档。Linux独立7套54项、实际系统mouse_event/SendKeys UI27项、5张Windows VM PNG静态视觉通过；软件渲染/96DPI，不等于物理输入或FPS证明。
- 独立原生final Lab1（含9负载真实EndDraw和资源归零）＋first未变compatibility22另计；旧transition最小化测试出现同EXE两失败/一通过，未刷绿掩盖。已用受控首采样延迟证实观察夹具假阴性，改为实际中间帧／观察hidden边界驱动；新3用例独立两次通过，禁用minimize负控2项按预期失败。P1已关闭，不改产品scheduler；不称同一final全套26重建/重跑。
- 以证据目录`graphics-lab-accepted-input.json`的“final598 base＋单fixture overlay”为接受输入，597文件未变；composite598 aggregate `18b8950af2b126177a34e24cbab7df1ed129e5fcc23e0c9211228e1fad5c1d52`。原manifest/ZIP/失败不覆盖；统一索引仍canvas-input-next-integration.md，父核验graphics-lab-parent-evidence.json。未跟踪源码保留，不提交发布。
- P2：左右键±5%不是按钮1/120步长（README已明示）；scale2显式溢出无自动测试；近endpoint/极慢Guest的native观察仍有范围限制。原“delta aggregate不匹配”撤回，8路径与598路径集合混淆已复算更正。视觉只接受静态布局/中文/位置与图元，不接受精确源颜色／世界坐标／资源退役等静态图推断。
- 全仓入口仍540秒超时未完成，不将629 raw OK当全仓通过。Task4/5整项、正式performance producer、JSON/CSV、Release5s预热/30s采样/3独立进程及跨环境比较仍开放；高DPI/hardware/辅助技术/video缺口保留。下一切片是正式性能采集，不以本功能实验室宣称性能基线完成。
- 收尾：本轮VM已正常ACPI关机并核实exited/PID0/non-OOM；三个子runner实际PID已退出，主会话／共享协调进程和历史保留。必要证据保存后仅清理17个已验证任务所有权、无占用的临时根；SDK、共享缓存和VM磁盘不动。

### 2026-10-28 正式 Canvas CPU侧基线（限定独立验收通过）
- 无HUD Release ORC producer／采集及验证工具已落盘，使用同一Scene／State／BackendSession。源码609与实际EXE／工具链内容hash绑定，协议和重现步骤见benchmarks/CANVAS_PERFORMANCE.md。
- 完整九负载×三process，各5s预热／30s采样，27个actual exit0、无超时；44,522次操作，独立615项断言与27份CSV字节重建、11正／负控通过，主控--require-formal及diff／源hash核验通过。Linux组合59种、final default Native20＋instrumented1种，不将重复cycles或旧UI冒充新的测试种类。
- 三次process p95中位数：10k static9.45ms、properties26.74ms、geometry28.10ms。后两者CPU侧wall超16.67ms；GPU/显示FPS未知，interval受OS tick量化，无10k稳定60FPS或跨版本改善结论。tracked native计数回归不等于全部缓存归零／长期无泄漏。
- Task4/5整体、全仓历史540s timeout、高DPI/hardware/AT/video仍开放，无提交/推送/发布。当前首份正式性能数据已保存；资源收尾另记主证据索引。

### 2026-10-29 Canvas 优化限定独立验收与代码交付准备

- 已实现轻量有限／Native FLT_MAX校验及scene-local immutable SDK path驻留，未改producer负载／协议／事务门。独立Linux43、默认无测量Canvas23、插桩1通过；同入口静态视觉未见明显损坏。CI测试入口overlay另行独立2项通过，不混入609测量源码。
- 最终同会话properties-10000配对6进程：process p95中位27.9546→21.5598ms（−22.88%）。第二正式9×3进程全部exit0，独立615项／27 CSV通过，主控验证器validated-baseline；10k动态新p95为22.4941／19.9402ms，仍超16.667ms，不是60FPS／GPU时间证明。
- 九组全部差值和离散保留于benchmarks/CANVAS_PERFORMANCE.md。低负载／staticFrame跨会话升高未隔离归因，不把并发负载作唯一解释，也不把三次spread当普适门限。阶段p95不作成本占比；Native归零不等于heap/RSS/GDI/USER或长期无泄漏。
- 测量609源码b40bb8f…、EXE04b390bf…、原工具链a93f3369…；Git交付含独立接受的CI选择器overlay与后续事实文档，不伪称整棵Git树就是旧609。原始档案不覆写。主控裁决纠正审查中FLT_MAX“缝隙”误报（常量二进制恰为扩展FLT_MAX）及旧zero语义误述。
- 用户已明确授权“提交代码”：当前main整合本任务源／测试／文档→push核实GitHub远端→跟进同SHA四个自动workflow及必需产物，完成后按安全条件核本任务空间归档。当前尚未push／核CI，不把交付准备写成成功；实际SHA／Actions／资源及空间结果保存在统一canvas-input-next-integration.md。
- Task4/5整项及硬件／高DPI／AT／video继续未完成；历史全仓540s timeout不改称当前通过，新的整仓CI结论以本次SHA为准。此前“无提交授权／性能未实现”等段落均属所标历史批次，不覆盖本条最新状态。

### 2026-10-29 提交后CI兼容修复

首批87路径已以1b56ba8推main。其Windows原生／SDK／数据库通过；共享runtime发现新增canvasInput被无条件序列化进旧Node快照，旧契约fields4!=3真实RED。仅改core.toJson一行、补Canvas无handler／注册handler两例，保留旧oracle；开发与独立4套31项全绿，独立旧核两处RED及back兼容2项通过。原正式b40/04b数据不变，修复另列交付overlay。Model macOS未分配runner／无steps、平台容量取消，不视为通过；不改runner／权限，跟进本修复SHA全部相关Actions。最终交付结果／空间及资源状态保存于统一证据索引，不将此准备段写成CI全绿。

### 2026-10-30 Canvas 优化续接：固定工作量诊断
- 上轮 binding 准备候选已因整帧 p95 无改善撤回，本轮不恢复该候选、不重复旧时间驱动矩阵。
- 仅 benchmark 专用编译开关增加固定 phase／帧数和 UI 线程／进程 CPU 计时；产品 src、呈现策略与默认正式协议未改。使用方式和量化限制见 benchmarks/CANVAS_PERFORMANCE.md。
- 四套受影响测试组合32项通过；同源两个 producer 重建，普通模式既有离线验证器 validated-smoke。实际三个独立进程各240 EndDraw／exit0，720样本顺序与hash核对一致；零预热静态2帧另通过。非最终全仓／正式基线。
- 三进程 total wall 均值42.87／45.16／44.50ms，同时有大量 UI 线程 CPU 记账；不能归结纯呈现等待，也不能据此定位单阶段、GPU或宿主原因。没有产品提速结论，整体10k／60FPS优化仍未完成。
- 独立源码／证据离线复核限定通过，旧resources.cpu_ms在本工具链实际跟随wall，不用作CPU证据；新增CPU量化只作累计观察，不解读单帧分位或作±1tick总误差保证。报告采样整段均值与操作均值、插值与最近秩p95的口径差异已在benchmark文档裁明，原报告保留。
- 统一索引 canvas-input-next-integration.md 链接 canvas-fixed-diagnostic/ 的冻结输入、原始失败、统计及独立复核。VM已核正常ACPI关闭、exited/PID0/nonOOM；未提交／推送，本轮全量CI未执行。

### 2026-10-30 Canvas CPU阶段定位与一次候选撤回
- 在固定工作量诊断下追加当前 UI 线程 QueryThreadCycleTime；默认产品路径／正式协议不启用。三进程 draw submit 占周期计数51.95–53.42%，frame build18.45–19.47%，native resources16.46–16.82%；不把周期当毫秒、GPU／全部进程CPU或阶段wall分位占比。
- 一个基于热点的 deferred-transform 候选实际SDK调用计数RED→GREEN，真实窗口RGB差分及候选36项受影响检查通过；但固定序列六进程 p95中位43.4861→45.6015ms（观察+4.86%），未证明收益，候选／专用测试已撤回。保留补丁／失败／所有实跑，不恢复旧binding／brush，不扩旧时长矩阵找绿。
- 最终仅保留诊断。单进程240帧进一步划分 native draw：record／EndDraw 占draw周期92.23%／7.70%；record包括setup/clear/clip和SDK调用，不定位driver/worker/GPU/等待。后续应设计降低实际绘制调用数量的原生合批／retained方案，属待确认架构取舍，未实现或保证收益。
- 最终622源9e3d9e27…／EXE8f12f3dd…，33项受影响测试通过，普通实际producer validated-smoke、固定kind负控拒绝；普通桥接.o与加子阶段前逐字节相同。最后脚本的测量后缓存路径检查失败保留，另只读校正检查，不重采样。独立源码／证据复核限定通过；文档已区分运行期包含检查与离线逐帧重建、Resize稳态跳过、A/B属于子阶段划分前快照。负控由持久index及原fixed字节重建布局，既有ELF验证器实际重放拒绝，无需Nim；原失败记录保留。未全量／新CI／提交推送，10k/60FPS整项目标仍未完成。详细数据／限制见benchmarks/CANVAS_PERFORMANCE.md及统一索引下canvas-cpu-stages/summary.json；VM正常关闭并核exited/PID0/nonOOM，任务临时文件已清理。


### 2026-10-30 保守原生合批原型：未提速，已撤回
- 用户续接批准后实现默认关闭的whole-scene GeometryGroup原型，仅单色、bounds证明无AA交叠、无裁剪／描边／evenOdd、32–10000图元且software/96DPI/根单位变换适用；否则完整回退，不改公开API／画质。真实SDK填充调用60→1与初画／重画／rebuild整窗RGB契约、所有安全回退通过。
- 同628源bf4bee10…构建A与B（B加prototype开关），固定A1/B1/B2/A2/A3/B3共1440样本。B720帧实际batch1/fallback0，但total均值中位29.6088→38.9224ms（+31.46%）、最近秩p95中位36.1232→48.4068ms（+34.00%）；准备wall4.7690→12.5100ms，draw wall亦未降。周期不能换wall／解释GPU／等待，少SDK调用不等于整帧快，不与旧会话诊断直接比。
- 候选开关两侧合计81项受影响检查通过；普通实际producer validated-smoke，fixed kind实际拒绝。初版unittest helper局部标签问题及小场景物理计数失败均保留，template／最小32图元门经实际RED→GREEN解决，旧oracle不变；不称全量或完整产品视觉验收。
- 无收益即精确hash撤回四个运行时文件及六个专用资产，补丁／候选ZIP／失败和成功样本留canvas-native-batch/。撤回后622源码与此前9e3d9e27…逐文件全等，沿用33项证据，不伪称当前树新增81项。当前只保留原固定诊断与CPU阶段探针；独立源码／原始证据复核对负结果及精确撤回限定通过，0 Critical/Important。已补清fill调用口径、SDK私有分配不受owned-data字节保证、人工负控和独立组中位数；复核后只改文档，不重跑或改变原样本。报告／父裁决及资源状态见该目录summary.json。
- 不恢复binding／brush／transform候选、不扩大矩阵找绿；下一方向需先设计避免逐帧native重建的retained表示及生命周期，未实施。未提交／推送／新CI／全仓或正式新baseline，10k/60FPS仍未完成。细节见benchmarks/CANVAS_PERFORMANCE.md及唯一证据索引。


### 2026-10-30 120Hz按需帧驱动：轻量实际入口有收益，10k目标仍未完成

- 用户提高目标到至少120Hz并尽量低CPU，允许优化试错。当前保留Win32内部帧钟改动：解除原16ms USER32 timer上限，one-shot高分辨率waitable timer＋消息感知阻塞等待；慢帧舍弃missed deadline、idle/窗口隐藏停钟，无busy-spin/线程/timeBeginPeriod。task16ms/close30ms保留，旧Win10不支持精度时显式compatibility，owned kernel handle失败可重试回收。活动帧使用Peek(PM_REMOVE)，避免spurious/sent wake后GetMessage阻塞；SDK Win10输入mask包含touch/pointer。
- 最终626源b8b222db…，12个受影响Host/task/animation/Canvas程序115项exit0；不是全仓/CI。保留旧驱动timerArms1期望0、实际frameCloses0、spurious emptyRead=true、guarded GetMessage activeBlockingReads57期望0的RED和最终GREEN，未放松结果断言。
- 实际轻量入口仅1个移动圆＋native text，software，3s动画＋至少1.5s idle；同fixture/toolchain A1/B1/B2/A2全exit0，accepted与成功绘制计数A103/108、B362/362，组均值34.978→120.618次/s。非显示FPS，view间隔p95仍8.65–8.66ms，非稳定8.33ms保证；不冒充10k或正式baseline。
- 每accepted帧UI/进程原始周期组均值约-18.36%/-18.13%，不同cadence工作量及频率/虚拟化/watchdog摊销限制，不换CPU时间/利用率。总周期增加，总CPU下降未成立（约3s accounted CPU A0–15.625ms/B343.75–421.875ms）；idle无额外绘制且停钟，但原始cycles非零，CPU刻度0非0%CPU。
- 唯一索引下canvas-120hz-frame-clock/summary.json记录源hash、真实结果、独立验收及资源收尾；独立验收此时进行中。主会话/main/共享空间不变，无提交/推送/全仓/新CI；10k120Hz、降低总CPU及实际120Hz显示/GPU/高DPI/完整视觉仍未完成。

- 本轮独立复核指出task+animation无共存直测（Important），父不接受该缺口下的PASS；补同机真实task/SDK双timer测试，单一needsTaskTick误驱动画负控精确失败taskAdvanced=true，未改运行时3项通过。两次fixture失败（effects、IsDialogMessage会自行dispatch导致旧observer漏WM_TIMER）保留并修正，未弱化断言。新626源195c551b…仅animation测试变更，113旧检查+新3替换旧2形成116个不同检查组合证据，不称新源全跑或全仓；测量B仍b8b222db…、产品字节一致。独立I1聚焦复验已闭环，0 Critical/0 Important；三个Minor限制保留，整体性能目标仍未完成。原/补充报告d863889a…/8c18b871…保存，父核625源码+1fixture仍完全匹配195c551b…；VM正常ACPI shutdown completed、容器exited/PID0/nonOOM，22私有临时文件等hash保留后删除，验收代理官方关闭确认closed/archivedAt null，主会话/共享SDK/磁盘/缓存/历史保留。无提交/推送。
