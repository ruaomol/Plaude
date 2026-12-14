<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><img src="docs/media/overview.png" width="100%" alt="Plaude for Mac · 在 Code 中修复切换会话时丢失的草稿，查看改动并运行测试"></a>
</p>

<p align="center"><strong>在 Mac 上用自己的模型写作、改代码，和 AI 同事一起工作。</strong></p>

<p align="center">
  <a href="https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg"><img src="docs/media/buttons/download-zh.png" width="144" height="40" alt="下载 Mac 版"></a>
  <a href="https://ruaomol.github.io/Plaude/work.html"><img src="docs/media/buttons/web-zh.png" width="144" height="40" alt="体验网页版"></a>
</p>

<p align="center">
  <a href="README.en.md">English</a>　·　<a href="https://ruaomol.github.io/Plaude/">官网</a>　·　<a href="https://ruaomol.github.io/Plaude/design.html">看短片</a>　·　<a href="https://github.com/ruaomol/Plaude/releases/tag/v0.2.0">v0.2.0 更新记录</a>
</p>

## 先在浏览器里试试

网页演示用的是示例数据。无需登录或填写密钥，也可以[下载离线版](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude-Web.zip)，解压后打开 `index.html`。

| [问问 Cuet](https://ruaomol.github.io/Plaude/cuet.html#frame) | [交给 Duet](https://ruaomol.github.io/Plaude/duet.html) |
| :--- | :--- |
| [![Cuet 圈选示例，马背上的牧人望向远处的牛群](docs/media/cuet.png)](https://ruaomol.github.io/Plaude/cuet.html#frame) | [![Duet 频道里的对话、任务和文档](docs/media/duet.png)](https://ruaomol.github.io/Plaude/duet.html) |
| 圈出画面里的牧人，问「他在看什么？」也可以选中邮件里的一句话，请 Cuet 帮你写回信。 | 点「体验 Duet」，切换频道，看看后台任务做到了哪一步，再打开同事整理好的文档。 |

- **[对话](https://ruaomol.github.io/Plaude/work.html#chat)**　周末有 500 元预算。拖动餐费滑块，看看还剩多少钱可以安排活动。
- **[Code](https://ruaomol.github.io/Plaude/work.html#code)**　切换会话后，没发出去的草稿不见了。逐行检查修复，再跑一次测试。
- **[Bot](https://ruaomol.github.io/Plaude/work.html#bot)**　让两位 AI 同事分头写发布说明、检查上线步骤，在群聊里跟进。
- **[技能](https://ruaomol.github.io/Plaude/skills.html#trial)**　把会议笔记整理成周报，或把开支明细做成表格。

## 在 Mac 上安装

**Apple 芯片 · macOS 14 或更高版本**。部分语音功能需要 macOS 26。安装包随附 Pi 1.6.1，使用本地开发签名，尚未经过 Apple 公证。[下载 SHA-256 校验文件](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg.sha256)

1. 打开 [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/download/v0.2.0/Plaude.dmg)，把 **Plaude** 拖进「应用程序」。更新前先保存工作并退出旧版。
2. 打开 Plaude，点 **连接聊天模型**。选服务商，填入模型 ID 和 API Key，点 **保存并连接**。如果本机已运行 Ollama，可以直接选它。
3. 在 **认识 Cuet** 中保留「跟随聊天模型」，或指定另一模型或独立接口。点 **开始使用**，发条消息试试。

开启全局快捷键后，选中一段文字，按 `⌥ 空格` 或双击右 `⌘` 就能呼出 Cuet。通话用的语音模型可以单独设置。

<p>
  <a href="docs/START.md"><img src="docs/media/buttons/guide-zh.png" width="112" height="36" alt="首次使用图解"></a>
  <a href="#让-ai-从源码安装"><img src="docs/media/buttons/source-zh.png" width="98" height="36" alt="让 AI 安装"></a>
</p>

## 让 AI 从源码安装

<details>
<summary>展开并复制给能在这台 Mac 上运行命令的助手</summary>

```text
请在这台 Mac 上从源码安装 Plaude。请直接执行，完成后告诉我结果。
把 https://github.com/ruaomol/Plaude.git 克隆到新目录，阅读 docs/DEVELOPMENT.md。
检查 Apple 芯片、macOS、Swift 和 SDK、Python 3.11+、Node.js 22.19+ 和 npm。
缺少工具时帮我准备，遇到系统授权再提示我。进入仓库根目录运行下方命令。
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
此命令会安装项目依赖并打包 Pi，无需全局安装 Pi。请勿改用 DMG。
成功后运行 python3 Scripts/check-public-tree.py --bundle
再运行 swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
通过后把 dist/Plaude.app 复制到 ~/Applications 并打开，带我完成首次设置。
保留已有应用、配置和草稿，不覆盖、不强退。密钥由我在应用中填写。
```

</details>

自己构建请看[开发指南](docs/DEVELOPMENT.md)。API Key 只在本机的 Plaude 中填写。

## 文档与反馈

<p>
  <a href="docs/USER_GUIDE.md"><img src="docs/media/buttons/user-guide-zh.png" width="98" height="36" alt="使用指南"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/feedback-zh.png" width="98" height="36" alt="反馈问题"></a>
  <a href="CONTRIBUTING.md"><img src="docs/media/buttons/contribute-zh.png" width="98" height="36" alt="参与开发"></a>
</p>

[桌面操作与权限](docs/NATIVE_COMPUTER_USE.md) · [常见问题](https://ruaomol.github.io/Plaude/resources.html) · [全部文档](docs/README.md)

Plaude 是独立的非商业学习项目，与 Anthropic 无隶属关系，不读取 Claude 账号或会话。项目尚未指定整体许可证。第三方资源保留各自的许可和声明，详见[资源来源](docs/SOURCES.md)、[第三方声明](Resources/ThirdPartyNotices)和[发布检查](PUBLIC-REVIEW.md)。
