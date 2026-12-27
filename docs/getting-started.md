# 第一个 Leaf 应用

[文档首页](README.md) → **第一个应用** → [生成完整应用](scaffolding.md)

**本页计数器使用桌面 CLI：Windows x64，或 Linux x86_64 / GTK 4.14+（GTK 4 系列）。** 使用与源码匹配的 CLI 和工具链；若想直接运行现成项目或构建 Android APK，先看[同源书架的三端命令](../examples/bookshelf/README.md)。Android 不是把桌面程序加上 `--headless`。macOS 的最小 AppKit 路径见[原生验收](native-macos-validation.md)。iOS 仅有 [UIKit Simulator 最小切片与验证步骤](native-ios-validation.md)，不含真机签名或发布。旧 SDK 不能代替当前源码。

**目标：点击按钮，让界面上的数字加一。** 先看数据流，再看完整代码。

```mermaid
flowchart LR
    A["state：保存数字"] --> B["view：描述界面"]
    B --> C["点击按钮"]
    C --> D["按钮动作：更新状态"]
    D --> A
```

## 1. 创建项目

先按[安装说明](installation.md)准备匹配的 SDK，或按[源码开发](development.md)编译 CLI。以下用 `leaf` 表示已配置的命令或 CLI 的绝对路径；从你希望创建新项目的目录执行：

```sh
leaf init my-app
cd my-app
leaf run
```

桌面模板窗口默认使用[shadcn/ui Neutral 浅色主题](nim-api.md#桌面主题)。关闭它，然后把 `src/main.nim` 替换为下面的**完整代码**。

在 Windows x64 上使用当前源码构建的 CLI 时，也可以把上面的 `leaf run` 换成 [`leaf dev`](development.md#windows-开发监听)。保持窗口打开，保存代码后即可看到计数器。进入第 3 步前关闭窗口或按 Ctrl+C。

## 2. 写一个计数器

```nim
import leaf

component Counter:
  state:
    count = 0
  view:
    column:
      padding: 32
      gap: 16
      text "我的第一个 Leaf 应用"
      text count:
        key: "count"
      button "增加 +1", key = "add":
        count += 1

when isMainModule:
  quit(run(app(Counter, title = "第一个 Leaf 应用", width = 460, height = 320)))
```

`state` 在组件挂载时初始化；`view` 读取状态；按钮动作更新状态。稳定的 `key` 也让测试能按名称点击或读取控件。`app` 构造应用描述，`run` 负责桌面或 headless 启动。

> 不要在 `view` 渲染期间写状态。事件写入由 Runtime 校验和提交；普通 Nim 副作用不会随着 UI 拒绝而回滚。

## 3. 不打开窗口，也能检查交互

在同一项目目录执行：

```sh
leaf --check
leaf --headless --click add --click add
```

第二条命令运行真实 Nim 回调，输出的树中 `count` 文本应为 `2`。这验证逻辑，不验证画面、焦点或输入法。带数据库的应用初始化可能产生写入，检查时请指定测试数据库。

## 下一步

| 想继续学 | 去哪里 |
| --- | --- |
| 搜索、选择、编辑与保存 | [读书清单源码](../examples/reading_list.nim) · [字段绑定、列表和事件](declarative-components.md#虚拟列表与命名事件) |
| 声明可复用控件、绑定输入 | [声明式组件](declarative-components.md) · [预约示例](../examples/booking/README.md) |
| 增加布局、输入框和列表 | [Nim API](nim-api.md) · [待办源码](../examples/todo.nim) |
| 看完整应用可以长什么样 | [Windows 原生表单](../examples/native_forms/README.md) |
| 不想从零搭页面和数据库 | [生成 CRUD 应用](scaffolding.md) |
| 想知道状态为什么这样设计 | [架构与提交边界](architecture.md) |

## 用同一个项目构建离线 Web 页面

需要包含 Web 构建器的 Leaf CLI 和源码库、Nim 2.2.6，以及支持 BigInt 的现代浏览器（已在 Chromium 验证）。在源码仓库可执行 `nim c -d:release --out:leaf src/leaf_cli.nim`，然后使用该 CLI 的绝对路径，或将它加入 PATH。使用已搬迁的开发 SDK 时，可用 `NIM` 指定编译器、用 `LEAF_LIBRARY` 指定当前仓库的 `src` 绝对路径；旧 SDK 不会因为清单新增字段而自动获得此功能。

```sh
leaf init ParityProbe
cd ParityProbe
leaf run --target web
leaf run --target web --no-open       # 自动化或无桌面环境
leaf --watch --target web --no-open   # 前台监听，Ctrl+C 停止
```

需要本机 HTTP 地址而不是直接打开 file:// 页面时，可以使用开发服务器：

```sh
leaf serve --target web
leaf serve --target web --port 4173 --no-open
```

服务器只绑定 127.0.0.1，会先构建当前 Web 页面，再提供 index.html、app.js 和构建目录中的资源。默认端口由操作系统选择，终端会打印实际地址；按 Ctrl+C 停止。它只用于本地开发，不是生产部署服务器。生产环境请把 leaf build --target web 的输出交给正式静态文件服务器。

Web 业务可以直接用回调式 fetchText，普通页面不需要接触 async 和 await：

```nim
import leaf/web

fetchText("/api/message") do (response: WebResponse):
  if response.ok:
    echo response.body
```

HTTP 4xx/5xx 会保留在 response.status 中；网络失败时 response.error 非空。需要组合多个异步请求时，仍可使用返回 Future[WebResponse] 的 fetchText 形式。它是浏览器专用 API，不能用于桌面原生目标。

**直接打开命令打印的 `index.html`，并将同目录的 `app.js` 与它放在一起。** 不需要本地服务器，也不会下载依赖。run 和 `leaf build --target web` 使用同一个正式构建器，每次成功都写入新的 `target/web/build-…/`，不覆盖旧页面。run 默认请求系统打开页面；若请求失败，会保留已打印的路径并提示手动打开。只想构建或不希望调用系统打开程序时，用 build 或 `--no-open`。

Web watch 在前台监听项目清单和纳入构建的源码、资源；只有第一次成功会请求打开浏览器，`--no-open` 则一次也不请求。每次更新成功后，**打开终端打印的新路径**；旧标签页不会热刷新。构建失败会报告原因，前一版页面继续可用，保存修正后即可重试。

不写 `--target` 时仍走原生目标。Web 不接受 `--backend`、headless、事件或原生窗口监听选项；只有 pack 接受 `--output DIR`。这些是正式项目命令，不是独立示例脚本 `examples/browser_counter/build.sh`。

在任意目录运行 `leaf doctor --target web --json`（也可省略 `--json`）。它报告宿主、实际选用的 Nim 和 Leaf 源码目录，在私有临时目录用正式 Web 构建清单暂存 SDK，并用 Nim JS 编译一次内置 DOM 示例（编译限时 15 秒），检查能否产出离线页面和 JS 后清理。不会编译当前项目，不需要 GCC、Android SDK、浏览器或服务器。命令退出 0 表示成功生成报告；请查看 `host_available`，为 `false` 时检查 `host_error`。为 `true` 也不表示已安装浏览器、已打开页面或已验证交互。

交付给其他机器：在项目目录运行 `leaf pack --target web`（默认输出到 `dist/`），或用 `--output DIR` 选择目录。把 `<slug>-<version>-web.zip` 与同名 `.sha256` 交给接收方：校验后完整解压，直接打开 `<slug>/index.html`，保留相邻的 `app.js`。包内还有 README 和许可证，不需要 SDK 或服务器。pack 从声明的项目输入重新编译 `platforms.web.entry`，不接受 `--binary`；若目标 ZIP 或校验文件已存在，换用新目录或版本。

正式 Web 构建在一次性的私有目录编译：`project/` 仅暂存声明的项目文件和 `leaf.json`，`sdk/` 按 CLI 内置清单逐项取 Leaf 源文件，不搜索原项目或 SDK 中的额外 sibling 模块。框架新增正式输入时要同步更新 `src/leaf/web_sdk_sources.txt`；请使用匹配的完整 SDK。两根可嵌套，但不能为同一目录，也不能将同一 SDK 清单文件再声明为项目输入。输入单文件最多 16 MiB，项目、SDK 各最多 64 MiB；资产原有的更小限额仍适用。请用模块导入和项目内相对名，不要依赖原机器路径。

Web 组件的 `typeId` 区分项目和框架，包含完整相对模块路径与组件名；它是逻辑身份，不是磁盘路径。普通 Nim 函数名也基于私有目录内的相对布局，原生组件身份不变。这不是对不受信任的 Nim 程序的文件系统沙箱：应用主动使用绝对导入、嵌入源码位置、读取外部文件、携带私有资产，或换用其他编译器/调试设置，仍可能披露信息。不保证任意输入匿名，也不承诺 ZIP 逐字节可复现。

新建最小项目的桌面、Android、Web 入口都调用同一个 `src/app.nim`，读取同一份 `assets/message.txt`。旧项目不必改动；需要 Web 时，在现有 `leaf.json` 的 `platforms` 下增加 `"web": {"entry": "src/web.nim"}`。入口必须是项目内已纳入 `include` 的普通 Nim 文件。例如：

```nim
import leaf/web
import ./app
let host = mountWebProject(myApplicationFactory)
```

工厂接收借用的 `HostResources` 并返回 `Application`。`mountWebProject` 会**先**校验包内资源再调用工厂；业务使用 `resources.readAsset("message.txt")`，显式卸载用 `host.close()`。仅 `include` 声明范围内的 `assets/` 普通文件会进入包，名称与原始字节以 Base64 写入非执行型 HTML 数据元素。每个文件至多 1 MiB，共至多 1,024 个；文件内容与 UTF-8 名称合计不超过 8 MiB。缺项、路径穿越、越界、关闭后访问、索取私有数据路径或文件提取都明确报错。不模拟文件系统、SQLite 或 Worker，也不会把依赖数据库的完整 scaffold 自动转换为 Web 应用。

### 保存一条业务记录

在新建的试验项目中，用[笔记示例的 src/app.nim](../examples/web_records/src/app.nim) 替换同名文件。运行 `leaf run --target web`，输入文字并点 **Save**。关闭浏览器，再用同一浏览器配置打开该页，或打开 watch 新打印的页面，即可看到旧记录。ZIP 只包含程序，不包含笔记。

业务只需 `import leaf/app_resources` 和 `std/options`：`resources.writeRecord(key, value)` 保存，`resources.readRecord(key)` 返回 `Option[string]`（无记录是 `none`，已保存空文本是 `some("")`）。键和值须为 UTF-8；键长 1–128 字节，值至多 64 KiB。宿主不提供此能力、已关闭、超限或浏览器拒绝访问时会抛出 `UiError`，不会退回内存。写失败保留旧值；关宿主只撤销访问，不删除数据。打包资产仍是只读的。

正式 Web 宿主按 `leaf.json` 中完整的 `identifier` 区分应用，与显示名、版本、构建目录无关。在同一浏览器存储区，相同标识就表示同一逻辑应用；不同应用请用不同标识。这是避免误读误写的命名约定，不防同一 origin 下主动访问存储的恶意代码。离线跨目录读回实测于 Linux Chromium 152；`file:` 页的存储行为没有跨浏览器保证。清除浏览器数据可能删除记录，换配置或设备不会同步。它不是 SQLite，也不改变原生宿主的持久化方式。
