# 打包原生桌面应用

[文档首页](README.md) · [开发环境](development.md)

## Windows x64（ZIP）

在项目目录执行：

```powershell
leaf pack --target windows
# 或使用已编译的 Windows x64 应用：
leaf pack --target windows --binary path/to/app.exe --output dist
```

默认打包会从暂存的 include 内容编译应用，再运行暂存产物的 `--check`；不允许编译器悄悄引用未打包模块。提供 `--binary` 时检查文件头及 x64 架构，**不运行这个外部产物**，应由提供者另行验证。

打包产物：

```text
dist/
  <slug>-<version>-windows-x86_64.zip
  <slug>-<version>-windows-x86_64.zip.sha256
```

ZIP 包含 `bin/<slug>.exe`、`app/` 中的资源与源文件、`licenses/` 和说明。不需要渲染桥接 DLL；控件来自 Windows，默认 SQLite 使用系统 `winsqlite3.dll`。自定义 SQLite 动态库或其他业务原生依赖需另行安排，不会自动收集。

路径冲突、符号链接、输出覆盖 include/许可目录、已有发布文件都会被拒绝；整批暂存成功后才发布，不覆盖旧包。请保留 SHA256 和完整产物。

## Linux x86_64（tar.gz）

项目开发者在有 Nim、C 工具链、pkg-config 和 GTK 4.14 或更新的 GTK 4 开发文件的 **Linux x86_64 / glibc** 环境中，从含有 `leaf.json` 的项目目录运行：

```sh
leaf pack --target linux --output dist
```

例如，书架产物是 `bookshelf-0.1.0-linux-x86_64.tar.gz` 和同名的 `.sha256`。将这两个文件交付给用户；用户**不需要 Leaf CLI、Nim、项目源码或开发机路径**。在存有这两个文件的目录，确认来源可信并解到新目录：

```sh
sha256sum -c bookshelf-0.1.0-linux-x86_64.tar.gz.sha256
mkdir bookshelf-release
tar -xzf bookshelf-0.1.0-linux-x86_64.tar.gz -C bookshelf-release
app="$(pwd)/bookshelf-release/bookshelf/bin/bookshelf"
(cd /tmp && "$app")
```

- 交付**整个解包目录**，不单发 `bin/<slug>`。目录内有已编译应用、`app/leaf.json` 运行资源定位标记、已声明的资源、`README.txt` 和 `licenses/`。常规资源放在项目 `assets/` 并加入 `include`；`asset("…")` 相对包内资源查找而非当前目录。不需要设置 `LEAF_PROJECT_ROOT`。
- 要在当前用户的应用菜单中显示该应用，在解包目录运行 `sh install-desktop.sh`。脚本写入 `$XDG_DATA_HOME/applications/<identifier>.desktop`，默认数据目录是 `~/.local/share`。`platforms.linux.icon` 可指向项目内的 PNG、SVG 或 XPM 图标。入口引用当前解包路径，移动后再运行脚本即可刷新；删除该 `.desktop` 文件可移除菜单入口。
- 默认从暂存的 `include` 编译，在包布局中运行 `--check`。保留声明的数据；暂存里的 Nim 模块和编译配置（`*.nim`、`*.nims`、`*.nim.cfg`、`nim.cfg`）不随应用分发，除非它们被明确作为 `assets/` 数据。运行资源标记不是开发项目清单。
- 也可提供可信的 `--binary /path/to/app` 或 `platforms.linux.binary`。只接受具有 x86_64 glibc 解释器和可执行入口的 ELF；打包器检查但不执行外部二进制，不验证它是否实现 GTK、是否与项目匹配或能否找到自定义动态库。提供者必须单独验证。不是 SDK、AppImage、安装器或静态通用包。
- 运行端需与构建产物 ABI 兼容的 glibc、GTK 4.14 或更新的 GTK 4 运行库（`libgtk-4.so.1`；仅有此库名不能证明版本达标）及系统依赖，包括 GLib、Cairo 和可用图形会话。使用系统 SQLite 的应用还需要 `libsqlite3.so.0`。不会捆绑或下载这些库；可用 `readelf -d bin/<slug>` 查看直接依赖。实际验证环境为 Ubuntu 24.04 系、GTK 4.14.5、X11；4.14 是支持下限，不代表在 4.14.0 或更新小版本上实跑过；不据此宣称 Wayland、musl、ARM、所有 GTK 4 或所有发行版通过。
- 如果从应用菜单启动失败，在终端运行 `bin/<slug>` 查看错误。加载器报告缺少 `.so` 时安装对应运行库，GTK 报告无法打开显示时检查当前图形会话。可在同一 GTK 环境用 `xvfb-run -a python3 tests/release/test_linux_desktop_package.py /path/to/leaf` 验证装包、搬迁和桌面启动，另需 `gio` 和 `xdotool`。
- Linux 输出可用绝对路径或相对路径（如 `dist`、`../dist`）。目录名之后不允许再写 `..`，以免遇到符号链接时改变输出位置；请直接写目标目录。
- 包和校验文件只在全部暂存成功后发布；任一目标文件已存在均不覆盖。失败修复后请用新输出目录重试，不要删除已有正式产物。

## 边界

- 从源码编译窗口及打包需要 Windows x64、Nim、MinGW 和 windres。
- 本文不覆盖 macOS 打包；不支持 `--target all`。
- Android 保留现有 `leaf pack --target android` 路径，需已有工具链；当前是 debug APK，不是商店签名发布。
- 自动 `--check` 验证逻辑，不代表视觉、IME、混合 DPI 或完整设备验收。
- 必须核对对应源码提交的 SDK 工作流和产物，不能以旧 SDK 产物代替新原生包。
