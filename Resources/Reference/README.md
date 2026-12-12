# 固定参考输入

此目录是维护源码和构建输入，不能当缓存删除。正常 Web 构建从这里读取原版快照，不需要安装 Claude、Grok Bot 或保留逆向时的临时目录，也不读取这些应用的账号、凭据或缓存。

- `ClaudeUI`：普通对话、菜单、字体、图标、动效及延迟模块；来源与逐文件摘要见 `reference-lock.json`。
- `ClaudeCodeRenderer`：独立 Code Alluvium 渲染器，版本目录内的 `source-lock.json` 固定源码。
- `ClaudeToolRenderer`、`ClaudeDecisions`：工具、确认和工作区组件，各自保留来源锁。
- `ClaudeDesktop`：新版侧栏、画廊、Mods 等静态闭包，`SOURCE.json` 固定版本及文件摘要。
- `BotMode`：Bot、Grok 组件和动效；`UPSTREAM.json` 与各快照的 `SOURCE.json` 保存来源。
- `CodexActivity` 与 `CodexTranscript` 保存活动和会话展示所需的输入。
- `ClawdRig` 保存 Bot 的原始形象包。`Duet` 与 `DuetReact` 提供频道、通话和侧栏所需资源。
- `Pots` 记录任务调度器来源。小 C 的交互素材另见 [Companion](../Companion)。

`.build/ReferenceCache` 保存可重新生成的模块。渲染器产物在 `.build/ChatSurface` 和 `.build/ChatReference`，打包时随应用交付。

运行 `node Scripts/check-code-renderer-isolation.mjs` 验证独立构建。用 `node Scripts/check-bundled-renderer.mjs dist/Plaude.app/Contents/Resources` 检查已交付包的资源依赖。
