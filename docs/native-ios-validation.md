# iOS Simulator 最小 UIKit 宿主

**目标是 Apple silicon Mac 上的 arm64 iPhone Simulator（iOS 15.0+），不是 iphoneos。** 新的 `leaf init` 在 `leaf.json` 声明 `platforms.ios.entry = "src/ios.nim"`；这一行入口调用 `runUIKit(projectDemoApp)`，业务仍在各平台共用的 `src/app.nim`。旧项目不因缺少 iOS 配置而失效；要启用此目标，需自行添加并 include 对应入口。

UIKit 单 scene 拥有 window/controller。row/column 使用共享布局，UILabel 和 UIButton 位于安全区内；普通按钮动作只排队，到下一次主队列回合才处理。失活保留计数但作废旧输入；断开退休这次挂载。资产来自 bundle 的 `assets/`，不依赖工作目录。此切片不包含 IPA、签名、真机、自动启动、多窗口、后台任务或全部 Leaf 控件。

## 目前可以证明什么

Linux 可运行以下检查（Nim 2.2.6，源码根目录）。前两项运行生产 Nim 逻辑，第三项使用正式 CLI、解析 plist、生成目标 C 并检查 Objective-C 编译与链接**计划**。均不能证明 Apple SDK 可编译、可安装、真实点击或实际画面已通过。

```sh
nim c -r tests/nim/test_ios_project.nim
nim c -r tests/nim/test_uikit_scene.nim
NIM="$(command -v nim)" python3 tests/ios/compile_plan.py
```

## 仅在获准的 Mac 与专属模拟器上执行

1. 使用含此改动的 CLI 和匹配的 Leaf 源库（不要用旧版发行包）。确认 `uname -m` 为 `arm64`、`nim --version`、`xcodebuild -version`、`xcrun --sdk iphonesimulator --show-sdk-path`、`xcrun --sdk iphonesimulator --find clang`。不自动安装 SDK、启动模拟器或更改 Xcode 配置。
2. 在空目录运行下面命令。编译使用 Xcode 报告的 clang、SDK 与 `arm64-apple-ios15.0-simulator`；成功时 stdout 是唯一的新目录 `target/ios/build-…/IOSCounter.app` 的绝对路径。编译、架构或 Simulator 平台检查失败不发布新 bundle，不替换上次结果。

   ```sh
   leaf init IOSCounter && cd IOSCounter
   APP="$(leaf build --target ios)" || exit 1
   test -x "$APP/LeafApplication" && cmp assets/message.txt "$APP/assets/message.txt"
   plutil -lint "$APP/Info.plist"
   xcrun lipo -archs "$APP/LeafApplication"
   xcrun vtool -show-build "$APP/LeafApplication"
   ```

3. 用**明确获准的、已开机的专属 iPhone 模拟器 UDID**，不要使用 `booted` 泛指其他设备。核对 Simulator 版本、架构与该 UDID。以下安装不接触真机或签名：

   ```sh
   UDID='填入获准的专属模拟器 UDID'
   ID=org.example.ioscounter
   xcrun simctl install "$UDID" "$APP" &&
     xcrun simctl launch "$UDID" "$ID"
   ```

4. 在对应 Simulator 窗口检查安全区、标题、原中文资产和 `Count: 0`。真实点击 **Add** 一次，等待显示 1，再点一次显示 2。回主屏再恢复，须仍为 2，不得自行多加一次。记录系统版本、实际 bundle/可执行哈希，以及 0/1/2 和恢复时的观察或截图。Linux 的句柄稳定性断言不能代替此步。
5. 终止并重新启动：`xcrun simctl terminate "$UDID" "$ID"`，再运行上面的 launch，确认新的业务从 0 开始且按钮可用。进程重启不是 scene disconnect 的证明；失活不销毁和旧 scene 的迟到回调另有生产入口回归。不要清空共享模拟器。没有授权的 Apple 运行端时，这些步骤记为**未执行**。
