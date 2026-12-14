# Plaude

**简体中文** · [English](README.en.md)　 ·　[官网](https://ruaomol.github.io/Plaude/)　 ·　[更新记录](https://github.com/ruaomol/Plaude/releases/latest)

在 Mac 上用自己的模型工作。选中一段文字，叫 **Cuet** 帮你改写。打开项目，在 **Code** 里检查改动。需要分工时，把任务交给 **Bot** 同事，在 **Duet** 频道里跟进。

<p>
<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg"><img src="docs/media/buttons/download-zh.png" width="128" height="36" alt="在 Mac 上安装"></a>
<a href="#让-ai-从源码安装"><img src="docs/media/buttons/source-zh.png" width="98" height="36" alt="让 AI 安装"></a>
<a href="docs/START.md"><img src="docs/media/buttons/guide-zh.png" width="112" height="36" alt="首次使用图解"></a>
</p>

适用于 **Apple 芯片 Mac，macOS 14 或更高版本**。部分语音功能需要 macOS 26。安装包已包含 Pi，使用本地签名，尚未经过 Apple 公证。

[![Plaude 短片《一弧万象》，暮色中，一人走过映着天空的梯田](docs/media/horizon.jpg)](https://ruaomol.github.io/Plaude/assets/horizon.mp4?release=bf9fa71)

[播放《一弧万象》 · 24 秒](https://ruaomol.github.io/Plaude/assets/horizon.mp4?release=bf9fa71)　 ·　[在浏览器里试用交互演示](https://ruaomol.github.io/Plaude/)

## 在 Mac 上安装

1. 打开 [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg)，把 **Plaude** 拖进「应用程序」。
2. 点 **连接聊天模型**，选择服务商，填写模型 ID 和 API Key，点 **保存并连接**。使用本机模型可以选 Ollama 或自定义接口。
3. **Cuet** 默认跟随聊天模型，也可以单独指定模型或接口。点 **开始使用** 进入工作区。

[下载 SHA-256 校验文件](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256)　 ·　[看图配置模型和 Cuet](docs/START.md)

## 从一件具体的事开始

| 入口 | 试试看 |
| --- | --- |
| Cuet | 选中邮件里的一段话，按 `⌥ 空格` 或双击右 `⌘`，让它「把这段话缩到三行，保留所有日期」。 |
| 聊天 | 选用能看图的模型，粘贴两版截图，问「哪一步让用户多点了一次？」 |
| Code | 选择项目目录，先写一个能复现问题的测试。检查代码差异后，再跑一次测试。 |
| Bot | 请一位同事整理更新记录，另一位按新用户的视角检查安装步骤。 |
| Duet | 给这次发布建一个频道，语音讨论还没定下来的问题，之后回到频道查看文字记录。 |

## 让 AI 从源码安装

把下面的提示词发给能在 Mac 上执行命令的助手。密钥由你在应用内填写。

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

[自己动手构建](docs/DEVELOPMENT.md) · [配置聊天模型和 Cuet](docs/START.md)

## 文档与反馈

<p>
  <a href="docs/USER_GUIDE.md"><img src="docs/media/buttons/user-guide-zh.png" width="98" height="36" alt="使用指南"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/feedback-zh.png" width="98" height="36" alt="反馈问题"></a>
  <a href="CONTRIBUTING.md"><img src="docs/media/buttons/contribute-zh.png" width="98" height="36" alt="参与开发"></a>
</p>

[桌面操作与权限](docs/NATIVE_COMPUTER_USE.md)　·　[全部文档](docs/README.md)

Plaude 是独立的非商业学习项目，与 Anthropic 无隶属关系。应用不读取 Claude 账号或会话。

项目尚未指定整体许可证。第三方资源保留各自的声明，见[资源来源](docs/SOURCES.md)和[发布检查](PUBLIC-REVIEW.md)。
