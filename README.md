<div align="center">

# Leaf

**用 Nim 写原生桌面应用，不用嵌入浏览器。**
界面和业务逻辑写在一起，按钮与输入框交给系统原生控件。

[![CI](https://github.com/SatoriTours/Leaf/actions/workflows/ci.yml/badge.svg)](https://github.com/SatoriTours/Leaf/actions/workflows/ci.yml)

Windows x64 优先的 beta · [同源书架：三端运行](examples/bookshelf/README.md) · [第一个应用](docs/getting-started.md) · [文档](docs/README.md)

</div>

## 我的书架

这是一个单栏书架：搜索框下面是书名和作者。输入 `设计`，只剩《设计心理学》和《写给大家看的设计书》；清空输入框，四本书全部回来。

下面是[同一个窗口的 `view` 源码](examples/bookshelf/main.nim#L25)节选：

~~~nim
textField shelf.query, key = "search", placeholder = "搜索书名"
list shelf.matchingBooks, key = "books", rowHeight = 58,
     styles = style({"height": "full"}):
  column:
    gap: 3
    text item.title
    text item.author, variant = "secondary"
~~~

`textField shelf.query` 把输入写回状态，`shelf.matchingBooks` 用普通 Nim 代码按书名筛选。你只要描述一行里如何显示 `item`，Leaf 会用 `item.id` 识别每一行，按需创建可见行与预留行。

## 在 Windows 跑起书架

需要 **Windows x64、Nim 2.2.6+ 和 MinGW（含 windres）**。在仓库根目录打开 PowerShell：

~~~powershell
nim c -d:release --out:target/nim/leaf.exe src/leaf_cli.nim
cd examples/bookshelf
..\..\target\nim\leaf.exe run
~~~

在“搜索书名”中输入 `设计`，再清空它。示例无需数据库。关闭窗口后，运行 `.\target\nim\app.exe --dark` 试用深色主题。

想边改边看，把最后一条命令的 `run` 换成 [`dev`](docs/development.md#windows-开发监听)，保存 `main.nim` 后窗口会自动更新。若构建失败，先看[工具链诊断](docs/installation.md#windows-源码运行)。[截图采集说明](docs/screenshots/README.md#书架截图)

## 更完整的应用示例

- [预约](examples/booking/README.md)：绑定姓名和日期，用可复用的步进器限制人数。
- [读书清单](examples/reading_list.nim)：把列表和编辑器拆成可复用组件；编辑草稿，点保存才更新内存中的清单。
- [Leaf Notes](examples/native_notes/README.md)：默认使用 shadcn/ui Neutral 浅色主题。左栏搜索、中栏浏览摘要和日期、右栏默认阅读，点“编辑”进入原生输入框；点保存才把正文和标题写入 SQLite。

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/leaf-notes-theme-20261122/notes-dark.png">
    <img src="docs/screenshots/leaf-notes-theme-20261122/notes-light.png" alt="Leaf Notes 原生三栏工作台：左栏搜索和标签，中栏七篇示例笔记，右栏阅读中文笔记，顶部可收藏、归档或进入编辑。">
  </picture>
  <br><sub>Leaf Notes · 旧版工作台实窗（2026-11-22，Windows 11，96 DPI） · <a href="docs/screenshots/leaf-notes-theme-20261122/notes-light.png">浅色原图</a> / <a href="docs/screenshots/leaf-notes-theme-20261122/notes-dark.png">深色原图</a> / <a href="docs/screenshots/leaf-notes-theme-20261122/README.md">截图来源</a></sub>
</p>

## 能力与平台边界

Windows x64 已发布开发 SDK beta，不是稳定版。Linux x86_64 有 GTK 4.14+ 原生窗口、本地开发 SDK 和可搬迁应用包，后两者未公开发布；Android 可从同一书架源码构建原生 Views 的 debug APK，文件校验不等于设备验收。三端的启动命令、运行条件及预期见[同源书架](examples/bookshelf/README.md)，各组件按[逐项三端台账](docs/ui/component-gallery/README.md)判断。macOS 的基础 AppKit 宿主支持普通容器、文本与按钮。Windows beta 的历史交付门见[开发进度](docs/progress.md)。

| 想做什么 | 从这里开始 |
| --- | --- |
| 学状态、布局和事件 | [第一个应用](docs/getting-started.md) → [声明式组件](docs/declarative-components.md) → [Nim API](docs/nim-api.md) |
| 学 Windows 原生交互 | [原生表单](examples/native_forms/README.md) · [万行 SQLite 列表](examples/native_list/README.md) · [低层计数器](examples/counter.nim) |
| 生成带数据库的应用 | [脚手架](docs/scaffolding.md) → [Model](docs/models.md) → [迁移](docs/migrations.md) |
| 构建、打包与理解架构 | [源码开发](docs/development.md) · [桌面应用打包](docs/packaging.md) · [架构](docs/architecture.md) |

## 性能：10,000 个对象的 CPU 侧开销

Leaf 按 key 更新受影响的组件，虚拟列表按需创建行，不需要浏览器运行时。

| 10,000 个对象 | CPU 侧单次操作 p95 |
| --- | ---: |
| staticFrame（静态场景重绘） | 11.67 ms |
| properties（每对象改属性） | 22.49 ms |
| geometry（每对象改几何） | 19.94 ms |

Windows VM · 软件渲染 · 10,000 对象 · 三次进程 p95 中位数（2026-10-29）。

CPU 侧耗时，不代表显示 FPS；动态场景尚未达到稳定 60 FPS 目标。完整方法与结果见 [Canvas CPU 侧性能采集](benchmarks/CANVAS_PERFORMANCE.md)。

[MIT 许可](LICENSE) · 第三方清单见打包产物内的 `licenses/inventory.json`。
