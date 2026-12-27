# 同源书架：Windows、Linux 和 Android

三个目标使用同一份 [main.nim](main.nim) 和[项目清单](leaf.json)。桌面默认使用[shadcn/ui Neutral 浅色主题](../../docs/nim-api.md#桌面主题)，用 `--dark` 启动已编译的程序可切换到深色；Android 注册同一个书架工厂，由原生 Views 显示，不使用浏览器。

## 从源码运行

先取得与源码匹配的 CLI。已有匹配 SDK 时直接用它的 `leaf`；否则准备 Nim 2.2.6+ 和本机 C 工具链，按[源码开发](../../docs/development.md)从仓库根目录编译 CLI，再执行 `cd examples/bookshelf`。下表的工作目录都是这个含 `leaf.json` 的目录。若 CLI 不在 PATH，把命令开头的 `leaf` 换成它的路径（源码构建的 PowerShell：`..\..\target\nim\leaf.exe`；Linux：`../../target/nim/leaf`）。选自己要用的一行，不是在同一台机器上依次交叉编译三个目标。

| 目标 | 正式命令与预期 | 开发与运行条件 |
|---|---|---|
| Windows x64 / Win32 | `leaf run --target windows` 编译并打开书架窗口。 | 在 Windows x64 使用 Nim、MinGW GCC 和 windres 构建；运行已编译应用需要 Windows x64 图形桌面，不需要开发 SDK。 |
| Linux x86_64 / GTK | `leaf doctor --target linux --json` 查看 `host_available`，再用 `leaf run --target linux` 编译并打开书架窗口。 | 开发需 Nim、GCC、pkg-config 和 GTK 4.14 或更高的 GTK 4 开发文件。运行需兼容的 glibc、对应 GTK 4 运行库及图形会话。实际测试为 Ubuntu 24.04 系、GTK 4.14.5、X11。 |
| Android / Views | `leaf build --target android` 生成 **debug APK**：`target/android/bookshelf.apk`，不会打开设备。只有获准安装时才用 `leaf run --target android --device SERIAL`，把 SERIAL 换成已授权 adb 设备的序列号。 | 构建需匹配的 Leaf/Nim、SDK Platform 36、Build Tools 36.0.0、NDK、JDK 21、Gradle 9.1.0 及离线依赖。调试运行另需 adb、API 26+ 和匹配 ABI（arm64-v8a 或 x86_64）的设备或模拟器。参见 [Android 入口与配置](../../docs/nim-api.md#android-入口)。 |

**打开后的预期**：四本书 → 输入“设计”，只剩《设计心理学》和《写给大家看的设计书》 → 清空，恢复四本。桌面缩窄窗口可检查滚动。

## 不打开窗口调试搜索

在书架项目目录使用[桌面无窗口调试](../../docs/development.md#桌面无窗口调试)，无需 GTK，不会启动 Android 设备：

```sh
leaf doctor --headless --json
leaf build --headless
leaf run --headless --change search 设计 --list books 0 2 --stats --dump-tree target/books.json
```

搜索后列表计数为 2。`--list books 0 2` 让虚拟列表生成这两行，终端和 `target/books.json` 可看到《设计心理学》和《写给大家看的设计书》以及 `performance` 统计。只检查初始界面可运行 `leaf --check`。

## 哪些结果可以沿用

- **Windows**：[已发布的 x64 beta SDK](../../docs/installation.md) 有对应版本的安装、书架与 Notes 实窗记录；不等于当前工作树已重新通过 Windows 现场或稳定版发布门。
- **Linux**：冻结书架的 X11 筛选、清空、窄窗滚动和应用包搬迁已有实测。本地开发 SDK 与[给用户运行的 tar.gz 应用包](../../docs/packaging.md)不是同一种产物，两者均非公开发布。GTK 4.14 是支持下限，不能把 4.14.5 的结果外推到其他补丁、Wayland 或真实中文输入法。
- **Android**：冻结书架和 Notes 的 APK 已核包名、启动入口、签名完整性、两 ABI 主库的 ELF 与 ZIP 对齐及资产。这是文件检查，不证明设备上的搜索、IME、16 KiB 页加载或商店签名。

书架展示的控件不是平台能力上限。要试带 SQLite 的应用，从书架目录执行 `cd ../native_notes`，即可使用同一 CLI 构建 [Notes](../native_notes/main.nim)。例如在 Linux 执行 `leaf build --target linux --output target/notes`，再运行 `./target/notes --demo` 打开独立演示库（需要系统 SQLite）；Android 用 `leaf build --target android` 生成 `target/android/notes.apk`。Windows 步骤和历史截图见 [Notes 示例说明](../native_notes/README.md)。

每个组件在三端的证据与待验项见[原生能力台账](../../docs/ui/component-gallery/README.md)。70 个 ID 是跟踪范围，不是 70 项已完成。
