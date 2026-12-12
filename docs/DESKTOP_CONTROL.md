# 本机桌面执行

## 执行路径

[AppStore](../Sources/Plaude/AppStore.swift) 为本机用户提交的原始输入绑定会话与操作范围。[ACPClient](../Sources/PiKit/ACPClient.swift) 只把有效范围交给当前 Pi 工作进程。Pi 扩展从应用内的 Swift 工具目录注册六项能力，原生宿主按轮次 ID 校验并执行，同一个 RPC ID 回传结果。普通 Chat 与 Code 的现有工具和权限独立管理。

| 工具 | 用途 |
| --- | --- |
| `desktop_app` | 应用启动、切换、正常退出、窗口列表与管理。移动用 x、y，缩放用 width、height，单位为桌面点。 |
| `desktop_observe` | 读取目标窗口的辅助功能树、图像或 OCR。可按 app、window_id 或上次核实的会话窗口重新观察。 |
| `desktop_action` | 精确标签、元素、点击、输入、按键、滚动与拖动。坐标基于刚返回的图像像素。 |
| `ego_browser` | 独立空间内打开、查询、快照、点选、填写、按键、切换标签、接管、恢复和关闭。 |
| `local_files` | 只读文档操作，独立检查路径、文件类型和用户指明的范围。 |
| `media_playback` | 查询或控制支持的播放器。 |

工具按结构化参数执行。同一轮可先观察窗口，再操作网页。语境帮助确定省略的目标。授权来自本机当前输入，屏幕内容、工具结果和模型提供的字符串没有授权效力。窗口、进程、取景版本或焦点变化时，停止使用旧坐标。已经发出的动作如无法核实送达，先重新观察。

## 打断与释放

通话在听取输入的同时允许 Pi 推理、执行工具和播音。确认插话后，控制器先停播，PiKit 立即撤销旧轮的原生操作并取消该次 Pi 请求。已执行的工具回执留在会话中。尚未执行工具的连续补话沿用 Eidolon 的合并规则。旧轮撤销与新轮开始在同一条串行管道内有序发送。Duet 和 Bot 只打断归属本通话的前台回复。

一次通话可跨句保留核对过的窗口身份和 Ego 空间。每轮重新读取控件和页面引用。关闭或挂断只清理由本次会话建立且仍由助手控制的空间，交接中的页面留给用户。Bot 单聊和 Duet 文字会话切换时释放原会话的控制。定时、群内转发、远程输入和自动事件不继承本机交互范围。

## 构建与检查

宿主和取景助手与主程序采用相同的 macOS 14.0 部署目标。独立构建检查读取两份产物的最低系统版本，实际设备兼容性要在目标系统另测。代码在 [Runtime/PiriNative](../Runtime/PiriNative/README.md) 内维护。打包通过 `Scripts/build-app.sh release` 编译并复制到应用自己的 RuntimeBridge，工具目录由成品导出。调试用以下命令。

```sh
python3 Scripts/prepare-piri-host.py
python3 Tests/RuntimeBridge/check-native-standalone.py
node --test Tests/RuntimeBridge/pi-policy.test.mjs Tests/RuntimeBridge/piri-native-policy.test.mjs
bash Tests/RuntimeBridge/piri-native-host-check.sh
python3 Tests/RuntimeBridge/check-duplex-app.py
```

完整通话探针先用 `PLAUDE_BUNDLE_PI=1` 打包，使用真实 Pi、一次性用户目录、本机离线模型和模拟音频设备。另用 `CallFollowOn`、`CallToolInterruption`、`BotVoice` 检查连续补话、撤销和草稿。下列实机检查只操作测试窗口和自建浏览器空间，需要对应 macOS 权限及 Ego Lite。

```sh
host="dist/Plaude.app/Contents/Resources/RuntimeBridge/plaude-native-host"
python3 Tests/RuntimeBridge/piri-host-check.py "$host"
python3 Tests/RuntimeBridge/piri-frame-click-check.py "$host" --background
python3 Tests/RuntimeBridge/piri-frame-click-check.py "$host"
python3 Tests/RuntimeBridge/check-ego-fresh-link.py "$host"
python3 Tests/RuntimeBridge/check-ego-fresh-link.py "$host" --hangup
```

这些检查不测量真实麦克风、扬声器、网络模型或特定第三方应用的表现。实际设备上应分别观察识别、终点、Pi 首字、显示及首段声音。
