# Plaude 内置桌面工具

这里维护从 Piri 取用的 Swift 源码。构建不访问另一个工程、应用、用户配置或模型服务。仓库内的文件就是编译输入。同步上游变更时按文件核对差异和测试，避免整目录重新导入覆盖本地改动。

## 来源与本地修改

- [sources.json](sources.json) 保留导入时 Piri 的原文件 SHA-256。键对应上游 `Sources/Piri/<键>.swift`。部分文件只选取类型或函数。例如 `PiRuntime` 只取工具结果，`PiriBackend` 只取桌面提示及语言判断，`PiriWebSearch` 只留网址检查。该清单记录原始输入，本地维护文件可与上游不同。
- [DesktopToolbox](Sources/DesktopToolbox.swift)、[SharedWindowControl](Sources/SharedWindowControl.swift) 和 [工具描述](Sources/PiriToolCatalog.swift) 保留同一套原生控件、截图、输入、播放与回执。Plaude 直接传结构化窗口参数，显式指定的窗口优先。宿主按 macOS 14 的部署目标编译，按系统版本使用 ScreenCaptureKit 的子窗口选项。操作前核实焦点和窗口的实际命中结果。工具集只包含当前接入的六项。文件工具只读，应用快捷方式仍走 `desktop_app`。
- [取景程序](Helper/main.swift) 来自 Piri 的 `Sources/NativeDesktopHelper/main.swift`，上游 SHA-256 为 `711433c121c8541373f31b2e24c317414befdaed381c8c6edbe5a91269e0d16b`。文件头另记 Claudex 原始来源。
- [窗口反馈](Sources/DesktopWindowFeedback.swift) 来自 Piri 的 `Sources/Piri/Reused/DesktopWindowFeedback.swift`，上游 SHA-256 为 `85b73e1e140f4caed19f9961acc810367008c749f03e8a349a22694831ef1748`，在本仓库维护颜色与宿主适配。
- [Pi 扩展](../../Resources/RuntimeBridge/piri-native-tools.mjs) 来自 Piri 的 `Sources/Piri/Resources/Pi/native-tools.mjs`，上游 SHA-256 为 `7bf654db06169f4b1c876aebc54a8f284e09a4ca82ff72c76d7469df91fea955`。扩展按 Swift 目录注册工具并折叠失效观察。桌面和网页可以在同一轮使用。
- [浏览器](Sources/PiriEgoBrowser.swift) 采用 Piri 的 Ego SDK 操作和 Claudex 的 `Resources/RuntimeBridge/call_browser.py` 生命周期检查思路，后者原文件 SHA-256 为 `e1352a0fd9ceee4404e8e191ce0b79daa136e0ac0adb45ac19ee71d6c097cf6b`。宿主保留同一对话的空间，轮次结束即清除旧引用。
- [宿主](Host/NativeHost.swift) 与 [PiKit 适配](../../Sources/PiKit/PiriNativeHost.swift) 负责进程、轮次身份、取消和 JSONL 通信。模型与会话由 Plaude 的 Pi 持有。

## 构建和分发

运行 `python3 Scripts/prepare-piri-host.py --check` 检查 Swift 类型，去掉 `--check` 编译并提取目录。完整应用打包会自动执行。独立验证和依赖见[开发说明](../../docs/DESKTOP_CONTROL.md)。

AgentDesktop 的来源、补丁与许可见 [SOURCE.json](../../Resources/RuntimeBridge/AgentDesktop/SOURCE.json) 和 [LICENSE](../../Resources/RuntimeBridge/AgentDesktop/LICENSE)。Ego Lite 由用户自行安装。源码来源记录不授予分发权，公开发布前应确认 Piri、Claudex 及各第三方组件的许可和署名要求。
