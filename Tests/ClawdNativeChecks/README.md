# 原生探针维护

桌宠快捷输入、阅读分页和菜单已恢复到提出 Coopanion 重构请求前的自制原生实现。相应的 `InputFocus`、`ConversationUI`、`QuickEntry`、`ComposerBounds`、`CompanionPolish`、`ReplyFlow`、`ThoughtLayout`、`SurfaceFeedback` 与 `Performance` 探针恢复使用。

- `ConversationUI`：同一编辑器穿过发送、增量回复、停止、阅读、翻页与预览；保留草稿、选择、IME 和主窗口隔离，并检查回复只弹入一次。
- `InputFocus`：真实窗口键盘输入、失焦回焦、菜单/预览返回及输入法组合。
- `QuickEntry` / `ComposerBounds`：紧凑编辑器、独立草稿、多行边界、待确认事务和缩放。
- `VoiceBubble`：假识别器驱动听写，不开启真实麦克风。
- `DockIsolation`：停靠/隐藏后无通知回路，主草稿和会话保持原归属。
- `Scripts/check-selection-native.py`：保留的划词卡拖动、八向缩放和边缘连续遍历。
- `SoundContinuity` / `SpeechParity` / `CallCaptions`：共用声音、发音和通话字幕路径。
- `CompanionMenus`：实际来源窗口菜单、原版 Menu、主窗口 portal 隔离和选择后清理；`RegionEncoding`：合成原像素图片编码、5 MB 上限及主线程响应，不采集用户屏幕。
- `CallQuestions`：实际问题组件、单/多选和自定义答案、草稿、失败重试、原始 RPC、麦克风暂停/恢复与主窗口问题隔离；`CallFollowOn`：持续讲话及原生收尾预算内不抢答。均使用受控传输，不开启设备或模型。
- `CallSpeechFlow`：不带参数时检查证据门槛；带音频路径时经实际本机 SpeechAnalyzer 实时馈送合成文件。结果不能当作真实麦克风、回声和所有语言的验收。
- `CallWakeCharacters`：小 C 口令、忽略已下线角色词、设置变更和交出麦克风。`CallWakeRecognition` 生成普通话音频，在不打开麦克风的情况下走实际本机唤醒路径。
- `CharacterPlaybackContinuity`：通过 AVAudioEngine 离线渲染检查角色 PCM 首包、连续排程、欠载恢复和打断清理。

旧 Web 气泡引擎的 `BubbleEngine` / `BubbleSound` / `BubbleAuxiliary` 专用探针随其退出当前调用链，恢复前源码存于 `Artifacts/companion-rollback/retired`。历史报告不代表恢复后的验证结果。物理输入法、声音设备和真实模型仍需分别核验。
