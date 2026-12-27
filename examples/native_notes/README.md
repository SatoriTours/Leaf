# Leaf Notes · 原生笔记 Demo

[示例目录](../README.md) · [入口](main.nim) · [启动参数](launch_options.nim) · [界面组件](application.nim) · [SQLite 存储](store.nim)

一个用 **Nim 组件状态、原生控件与 SQLite** 写的三栏笔记应用。桌面入口使用 Windows Win32 或 Linux GTK4，提供 shadcn/ui Neutral 浅色（默认）／深色外观、左栏搜索、中栏虚拟列表与右栏阅读和编辑。标题与正文草稿在点“保存”时写库，新建、收藏、归档是独立的即时操作。

以下为 2026-11-22 旧版工作台实窗，供对照布局和交互，配色以当前构建为准。

[浅色主窗](../../docs/screenshots/leaf-notes-theme-20261122/notes-light.png) · [深色主窗](../../docs/screenshots/leaf-notes-theme-20261122/notes-dark.png) · [原图来源和验收范围](../../docs/screenshots/leaf-notes-theme-20261122/README.md)

### 窄窗阅读与编辑（Windows 11，600 DIP，96 DPI）

| 默认阅读：格式化文本 | 点击「编辑」：原生 EDIT |
| --- | --- |
| ![深色 600 DIP 阅读态，正文显示小标题和列表](../../docs/screenshots/leaf-notes-theme-20261122/notes-dark-reading-600.png) | ![同一笔记的深色 600 DIP 编辑态，显示原始纯文本和保存按钮](../../docs/screenshots/leaf-notes-theme-20261122/notes-dark-editing-600.png) |

## 入口与分层

| 文件 | 责任 | 可照搬的地方 |
| --- | --- | --- |
| `main.nim` | 唯一进程入口：解析参数 → 解析数据库路径 → 打开 store → `run` | 参数在 `run` 之前处理；数据库句柄存活到窗口关闭 |
| `launch_options.nim` | 纯参数与路径解析、演示数据集创建；不删除任何文件 | 不依赖窗口和 SQLite，可直接单测 |
| `store.nim` | 表结构、一次性播种（`seeded`）、参数绑定、显式保存 | 业务 id 稳定；播种不覆盖旧库，正文和标题需显式保存 |
| `application.nim` | 组件 State、草稿、筛选、虚拟列表、主题 | 界面不直接读写文件，只发事件、收状态 |
| `leaf.json` | `entry`、`include`、`backend` | `leaf build` 的项目入口 |

建议阅读顺序：`main.nim` → `launch_options.nim` → `store.nim` → `application.nim`。

## 复用默认控件与主题

Notes 用 `leaf/widgets` 的原生 `button`、`input`、`text`、`separator` 组合布局。搜索框和编辑态的标题、正文使用系统输入控件（Win32 EDIT，GTK4 GtkEntry／GtkTextView）。桌面版在导航与摘要中使用同一个选中面板，叶片标记不占用键盘焦点。其他应用可以直接使用[共享主题与控件](../../docs/nim-api.md#桌面主题)：

```nim
import leaf/[core, widgets, native_theme]

# app 是已有的 Application。
let darkApp = app.withNativeTheme(shadcnDark)
let navigation = button("新建", variant = "ghost")
let search = input("", placeholder = "搜索笔记")
let save = button("保存", variant = "primary")
```

旧版工作台：[浅色共享组件原图](../../docs/screenshots/leaf-notes-theme-20261122/components-light.png) · [深色共享组件原图](../../docs/screenshots/leaf-notes-theme-20261122/components-dark.png)

阅读态用 `leaf/reading` 的共享原生文本和变高滚动列表，可复用 `readingView(title, source, key="reader")`。编辑态使用原生纯文本输入控件。

## 从源码构建并运行

Windows x64 和 Linux x86_64 使用[各自的原生工具链](../../docs/development.md#需要哪些工具)。以下命令从仓库根目录开始。

```powershell
nim c -d:release --out:target/nim/leaf.exe src/leaf_cli.nim
cd examples/native_notes
..\..\target\nim\leaf.exe build --output target\LeafNotes.exe
.\target\LeafNotes.exe --demo
```

```sh
nim c -d:release --out:target/nim/leaf src/leaf_cli.nim
cd examples/native_notes
../../target/nim/leaf build --target linux --output target/LeafNotes
./target/LeafNotes --demo
```

启动时控制台先打印数据集路径与重开命令，然后打开窗口（应用请求 1184×776 DIP，实际窗口尺寸由系统和工作区决定）：

```
Demo database: C:\Users\<你>\AppData\Local\Temp\leaf-notes-demo\demo-20261118-101500-12345\notes.sqlite3
Reopen: --database "C:\Users\<你>\AppData\Local\Temp\leaf-notes-demo\demo-20261118-101500-12345\notes.sqlite3"
Seed: created
```

`leaf run` 接受 Leaf 自己的参数（`--check`／`--headless`／事件／诊断）。需要指定 Notes 参数时，先 `leaf build`，再直接运行上面生成的程序。

## 启动参数与隔离的演示数据

启动时把应用参数写在 Leaf 自己的参数（`--check`／`--headless`／`--trace` 等）之前。

| 参数 | 作用 |
| --- | --- |
| （默认） | Windows 用 `%APPDATA%\leaf-notes\notes.sqlite3`，Linux 用 `$XDG_DATA_HOME/leaf-notes/notes.sqlite3`（默认 `~/.local/share/leaf-notes/notes.sqlite3`） |
| `--demo` | 每次启动在系统临时目录下的 `leaf-notes-demo/demo-<UTC>-<pid>/` 新建数据集，打印路径与 `Reopen:` 命令 |
| `--database PATH` | 打开指定数据库（含上面打印的演示库路径），用于重开同一个数据集 |
| `--theme light\|dark\|system` | 启动主题：默认 `light` 为浅色，`dark` 为深色，`system` 用平台默认外观 |
| `--help` | 打印用法 |

- `--demo` 与 `--database` 互斥（任何顺序、后面跟 `--headless` 也一样），冲突在打开数据库前就报错退出，不创建、不改动任何文件。
- 演示数据集是**新建**的：不删除文件、不覆盖已有数据集，侧车文件（`-wal`／`-shm`／`-journal`）也不会被清理。旧的 `--reset` 已移除，传入会报错并提示改用 `--demo`。
- 演示根目录如果是符号链接会被拒绝，避免把数据集写进别的目录。
- 新建空库才写入七篇示例，并记下 `notes_meta.seeded`；之后用 `--database` 重开不再播种（`Seed: existing`）。
- 演示数据集会留在系统临时目录下供重开。运行 `--headless`／`--check` 同样会打开数据库，复验请指定 `--demo` 或独立的 `--database`。

## 截图步骤（实窗证据）

前提：非提权交互桌面、缩放 100%（96 DPI）、单屏。记录当时的源码提交、EXE SHA256、DPI 与启动参数。

```powershell
# 仓库根目录 → 示例目录
cd <仓库根目录>\examples\native_notes
.\target\LeafNotes.exe --demo --theme light
```

1. 每次 `--demo` 都是全新数据集，浅色首屏天然可复现；等窗口稳定后只截取本窗口（Win+Shift+S 或 Print Screen）。
2. 存到**新的批次目录**，为该次采集另建子目录，不覆盖任何历史批次。
3. 关闭窗口，再运行 `--demo --theme dark`（同样会得到全新数据集），将深色原图保存在同一批次目录。
4. 在批次说明记录客户区尺寸、原图尺寸及 SHA-256。保留原始 PNG，不放大、修图或移除水印；不把设计稿、HTML 或缩放图当作实窗证据。
5. 同一批截图使用同一个 EXE 与同一份源码 hash；换了 EXE 就重拍。

`--check`／`--headless` 能验证编译、状态与数据层，但**不创建窗口**：不能当作截图或“窗口正常显示”的证据；截图也不能反过来证明 headless 通过。两者分别记录。

## 保存 → 退出 → 重开核验

1. 在示例目录用**一次启动**完成编辑与退出码记录，同时记下打印的路径：

   ```powershell
   $p = Start-Process .\target\LeafNotes.exe -ArgumentList '--demo' -PassThru -NoNewWindow
   # 控制台打印 Demo database / Reopen / Seed: created；复制 Reopen: 后面的路径
   ```

   窗口里是七篇示例；`Seed: created` 表示这是全新数据集。
2. 点“新建笔记”，输入标题“重开核验”和两行正文，点“保存”。保存成功后回到阅读态，底部显示“所有更改已保存”。
3. 正常关闭窗口（标题栏 × 或 Alt+F4），再用同一个进程对象取退出码：

   ```powershell
   $p.WaitForExit(); $p.ExitCode
   ```

4. 用第 1 步打印的 `Reopen:` 命令重开（**不要再加 `--demo`**，否则会新建第二份数据集）：`.\target\LeafNotes.exe --database "<路径>"`。控制台必须是 `Seed: existing`，在列表中按标题找到并选中“重开核验”（不要求排在第一条），核对两行正文均与保存前一致；如需选中复制，点“编辑”进入原生输入框。
5. 若重开时又出现 `Seed: created`，说明路径不对或又用了 `--demo`；这一项不算通过，先核对命令再重试。
6. 再验整理结果：收藏后重开仍在“已收藏”，归档后重开仍在“归档”，移回笔记后回到“全部笔记”。

自动化覆盖（共享、headless，不替代窗口检查）：`tests/nim/test_native_notes_launch.nim`（参数校验、演示数据集隔离、无删除、符号链接拒绝、显式路径保存重开）、`tests/nim/test_native_notes.nim`（播种一次、搜索、失败不改坏数据）、`tests/nim/test_native_notes_app.nim`（草稿、保存后重开、收藏／归档、错误提示）。

```sh
# 仓库根目录
nim c -r --path:src --out:target/nim/test_native_notes_launch tests/nim/test_native_notes_launch.nim
nim c -r --out:target/nim/test_runner scripts/test.nim   # 全量共享套件
```

## 可以试什么

- **新建**：立即创建“未命名笔记”；首次启动七篇示例，重开不重复播种。
- **搜索与筛选**：标题、正文、emoji；收藏／归档／标签；空结果可清空恢复。
- **阅读与编辑**：打开笔记先读。在阅读态点“编辑”进入系统文本框，正文支持换行、折行、滚动、选区、复制和原生撤销。阅读态支持滚动，进入编辑态后可选区复制。
- **保存**：点“保存”才写入标题与正文。成功则回阅读／详情；失败留在编辑态并保留草稿。点“阅读”（桌面）或“返回”（手机）只切换视图，不保存也不丢弃草稿。
- **取消**：桌面与手机编辑页均提供可见“取消”动作（`key="cancel"`），将当前笔记草稿恢复为最后一次已保存的正式数据，不写正式库。
- **保留草稿**：切换笔记／筛选时未保存内容留在本次会话；窗口底部在有未保存内容时显示提示。桌面关闭进程会丢弃未保存草稿；Android 手机端在后台切回／旋转时保留内存态与路由，并将未保存草稿隔离写入 `note_drafts` 表供冷启动恢复（绝不写入正式 `notes` 表），取消或保存后清理。
- **手机端导航（Android）**：同一 `Notebook` 模型与 SQLite store，通过 `ComponentRouter` / `renderNavigation` 按 列表 → 详情 → 编辑 导航；系统返回键与页内“返回”均保留草稿且不误写正式库。
- **整理**：收藏／归档立即持久化标志，不会顺手保存正在编辑的标题或正文。
- **保存失败**：空标题或数据库不可写时报错并保留草稿，不冒充成功。

应用把数据保存在本机 SQLite 库中，无网络访问或上传。标签用于筛选，当前界面没有修改标签的操作。

阅读态只解释少量行首标记：空行分段，`# ` 或 `## ` 是小标题，`- ` 或 `• ` 是列表项，`> ` 是引文。除此之外一律按文字显示，不运行 HTML 或解析链接。切换阅读不会改写 SQLite，也不会给旧笔记添加标记；编辑时看到原始纯文本。

## 边界与验证状态

- [2026-11-22 Windows 11 实窗批次](../../docs/screenshots/leaf-notes-theme-20261122/README.md)为旧版 96 DPI 验收记录。旧版覆盖浅深阅读、600 DIP 读写与键盘滚动，以及保存、关闭重开、筛选保存和整理操作。
- [双桌面真实入口回归](../../benchmarks/DESKTOP.md)覆盖 Notes 搜索、缩窗、轮滚动和空闲采集。保存后重开、中文 IME、混合缩放、高对比、读屏器与触摸须在目标桌面逐项检查。旧 Windows 批次的阅读区可用 Tab 和 End 操作，Windows 内建 UI Automation 未报告该阅读区可键盘聚焦。
- 未保存的草稿不跨进程保留。旧示例库不会重新播种或因进入阅读态而改写。
