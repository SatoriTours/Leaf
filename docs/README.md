# Leaf 文档

**第一次使用，先选平台运行[同源书架](../examples/bookshelf/README.md)。** Windows x64 可使用已发布的 beta SDK；Linux x86_64 的 GTK 窗口、本地开发 SDK 与应用包已有实测，但没有本轮公开下载；Android 生成 debug APK，不以构建代替设备验收。发布与安装范围见 [SDK 安装](installation.md)。macOS 的独立范围见 [AppKit 最小宿主](native-macos-validation.md)。

[返回项目首页](../README.md) · [Windows 原生表单](../examples/native_forms/README.md) · [当前能力与限制](progress.md)

## 第一次使用

| 步骤 | 你会得到什么 |
| --- | --- |
| **01 · [安装 SDK](installation.md)** | 配好工具，运行最小应用 |
| **02 · [第一个应用](getting-started.md)** | 从完整代码理解「状态 → 界面 → 事件」 |
| **03 · [生成完整应用](scaffolding.md)** | 页面、CRUD、SQLite 与测试一起就位 |
| **04 · [打包给别人](packaging.md)** | 可搬迁的桌面应用包 |

## 正在写应用

| 需要 | 查阅 |
| --- | --- |
| 布局、控件、事件与 State | [Nim API](nim-api.md) |
| 查询、保存、校验与事务 | [SQLite Model](models.md) |
| 建表、升级与回滚 | [数据库迁移](migrations.md) |
| 路由、页面组与生成器约定 | [应用脚手架](scaffolding.md) |
| 完整界面的源码 | [原生表单](../examples/native_forms/README.md) · [SQLite 列表](../examples/native_list/README.md) · [Notes 入口](../examples/native_notes/main.nim) |

## 理解或开发框架

| 主题 | 查阅 |
| --- | --- |
| 谁管理状态？如何提交和绘制？ | [架构与设计](architecture.md) |
| 查一个组件在 Windows、Linux、Android 上验过什么 | [70 项组件画廊与逐项台账](ui/component-gallery/README.md) |
| 源码构建、测试、诊断与性能 | [源码开发](development.md) |
| 哪些已经交付，哪些尚未验收？ | [开发进度](progress.md) |
| 结果对应哪个输入和环境？ | [验证记录](verification.md) |

<details>
<summary>维护者入口：Windows 原生验证与历史证据</summary>

这些是平台验收材料，**不是上手教程**。旧批次的数字与 ABI 不代表当前完整能力。

- [Win32 范围与 H 门](native-win32-validation.md)：原生控件、构建和真人检查。
- [Windows 验收步骤](windows-acceptance.md)：身份、输入、runner 与判定。
- [Windows 环境记录](windows-environment.md)：持久环境、失败及复验。
- [真实窗口补验](windows-window-validation.md)：键盘、UIA、视觉失败与修复。

</details>

---

**阅读约定**：标有“节选”的代码需要上下文；“完整示例”可按所列命令运行。截图来自真实应用，但单个平台的图片、headless 检查或 CI 构建都不等于全平台视觉验收。
