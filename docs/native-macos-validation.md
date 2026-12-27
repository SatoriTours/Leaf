# macOS AppKit：最小原生验收

仅支持普通 `column` / `row`、AppKit 标签和按钮。正式 `leaf init` 模板无需修改：
标题的 `font_size: 26`、容器的 `padding: 24` / `gap: 12` 和 `Add` 的
默认 `primary` 变体均在此范围内。默认使用[桌面主题](nim-api.md#桌面主题)，仅为这些控件提供 Neutral 浅深色。

## 在获准的 Mac 上验证

使用装有真实 Apple SDK 的 Apple silicon 或 Intel Mac（当前包的最低版本是 macOS 15）
及本次源码构建的 Leaf CLI。先记录 `uname -m`、`sw_vers`、`nim --version`、
`xcrun --find clang`、`xcrun --sdk macosx --show-sdk-path`；若装有 Xcode，也记录
`xcodebuild -version`。不要用 Linux 的 Nim `--compileOnly` 代替这些检查。

在临时目录（路径可以含空格和中文）创建 **未修改** 的正式模板：

```sh
leaf init AppKitCounter
cd AppKitCounter
shasum -a 256 src/app.nim assets/message.txt
leaf build --target macos
leaf --check
leaf --headless --click add --click add
leaf run --target macos
```

- 用 `file target/nim/app`、`otool -L target/nim/app` 确认真正的 Mach-O 及
  AppKit 链接。用鼠标点 `Add` 两次，看到 `Count: 0 → 1 → 2`。
  检查标题为 26 点，中文资源没有乱码或遮挡，主按钮为黑底白字、圆角 6 点、高度至少 36 点，且同一个
  NSButton 在两次更新中仍有效。如需直接核对对象地址，用已获准的本地调试器
  观察两次 `recordClick:` 的 `sender`。
- 分别用 `.withNativeTheme(shadcnDark)` 和 `.withNativeTheme(systemTheme)` 复验深色与系统外观。启动时已开启增强对比度的窗口应保留系统绘制。
- 点窗口关闭按钮，进程应退出且不再投递输入；再启动应显示 `Count: 0`。
  运行下文的 typed 宿主测试补核进程内 Runtime 重挂与旧绑定拒绝。
- 从另一个目录用绝对路径启动 `<project>/target/nim/app`，确认中文资源和窗口
  同样正常。自定义 `build --output` 路径若不在标准布局内，直接启动时应显式
  设置绝对的 `LEAF_PROJECT_ROOT`。显式 `--help`、`--check`、`--headless`
  不应打开窗口；CLI 的后两项以无 GUI 的二进制执行。

仍在项目目录，验证现有未签名本地 ZIP/`.app` 路径：

```sh
project="$PWD"
leaf pack --target macos --output "$project/dist-appkit"
mkdir "$project/appkit-unpacked"
unzip "$project"/dist-appkit/*.zip -d "$project/appkit-unpacked"
bundle="$project/appkit-unpacked/AppKitCounter.app"
plutil -lint "$bundle/Contents/Info.plist"
cmp "$project/assets/message.txt" "$bundle/Contents/Resources/app/assets/message.txt"
binary="$bundle/Contents/MacOS/appkitcounter"
(cd /tmp && env -u LEAF_PROJECT_ROOT "$binary" --check)
(cd /tmp && env -u LEAF_PROJECT_ROOT "$binary" --headless --click add --click add)
(cd /tmp && env -u LEAF_PROJECT_ROOT open -W "$bundle")
```

从 ZIP 解出的 `.app` 必须表现与 `leaf run` 相同：中文资产、可见窗口、两次真点击、
稳定按钮、正常关闭。不运行显式签名、公证或发布步骤；Apple silicon 链接器
可能自动写入本地运行所需的 ad hoc 签名，这不是发布签名。

## 无 Apple SDK 时可验证的内容

`nim c -r --path:src tests/nim/test_appkit_host.nim` 用实际 init 的工厂和资产、
生产 AppKit typed 宿主及替代的原生视图接口，覆盖更新、布局、旧输入失效、
关闭资源清理和写后失败恢复。Apple arm64 的 Nim `--compileOnly` 只检查源码分支、
生成 C 及计划中的 Objective-C/链接命令，不编译桥接、不链接 Mach-O，也不验收窗口。
