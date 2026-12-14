<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/title-still.webp">
    <img src="docs/media/title.webp" width="100%" alt="Plaude 官网 · 稻浪、雨伞、笔墨与茶山">
  </picture></a>
</p>

<p align="center"><strong>用你选的模型，在 Mac 上写作、编程，和 AI 同事一起工作。</strong></p>

<p align="center">
  <a href="https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg"><img src="docs/media/buttons/mac-zh.png" width="118" height="38" alt="下载 Mac 版"></a>
  <a href="https://ruaomol.github.io/Plaude/work.html"><img src="docs/media/buttons/explore-zh.png" width="94" height="38" alt="在线体验"></a>
  <a href="https://ruaomol.github.io/Plaude/design.html"><img src="docs/media/buttons/watch-zh.png" width="94" height="38" alt="看短片"></a>
</p>

<p align="center"><sub>Apple 芯片　·　macOS 14+　·　<a href="https://github.com/ruaomol/Plaude/releases/tag/v0.2.1">v0.2.1</a>　·　<a href="README.en.md">English</a></sub></p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/work.html#code"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/overview.png">
    <img src="docs/media/desktop.webp" width="100%" alt="在 Plaude 里规划预算、查看代码改动、和 Bot 同事分工。点此试用。">
  </picture></a>
</p>

<p align="center">在 Code 里逐行检查改动，跑完测试，再请 Bot 同事整理发布说明。</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/cuet.html"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/cuet-still.png">
    <img src="docs/media/cuet.webp" width="100%" alt="Cuet · 圈选画面中的皮影人物并提问。点此体验划词、圈选和追问。">
  </picture></a>
</p>

<p align="center">选中一句话，或圈出画面里的细节。按 <kbd>⌥ 空格</kbd>，随时问 Cuet。</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/duet.html"><picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/media/duet-still.png">
    <img src="docs/media/duet.webp" width="100%" alt="Duet · 查看频道任务，打开行程文档。点此体验。">
  </picture></a>
</p>

<p align="center">把行程交给 Duet 去排。回来时，在原来的频道里看路线、改计划。</p>

---

<p align="center">
  <a href="docs/START.md"><img src="docs/media/buttons/setup-zh.png" width="98" height="38" alt="首次使用"></a>
  <a href="docs/DEVELOPMENT.md"><img src="docs/media/buttons/build-zh.png" width="106" height="38" alt="从源码构建"></a>
  <a href="https://github.com/ruaomol/Plaude/issues/new/choose"><img src="docs/media/buttons/issue-zh.png" width="98" height="38" alt="反馈问题"></a>
</p>

<details>
<summary><strong>安装 Plaude，连接第一个模型</strong></summary>

需要 Apple 芯片 Mac 和 macOS 14 或更高版本，部分语音功能需要 macOS 26。安装包已包含 Pi 1.6.1，使用本地开发签名，尚未经过 Apple 公证。

1. 下载 [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg) 和 [SHA-256 校验文件](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg.sha256)，按[图解](docs/START.md)核对文件。退出旧版后，将 Plaude 拖入「应用程序」。
2. 点 **连接聊天模型**，选择服务商，填写模型 ID 和 API Key，再点 **保存并连接**。本机运行 Ollama 时可以直接选择它。
3. 在 **认识 Cuet** 中选择跟随聊天模型，或单独指定模型和接口。开启快捷键后，按 `⌥ 空格` 或双击右 `⌘` 呼出 Cuet。点 **开始使用**，发条消息试试。

[使用指南](docs/USER_GUIDE.md) · [桌面操作与权限](docs/NATIVE_COMPUTER_USE.md)

</details>

<details>
<summary><strong>没有 API Key，能先试试吗？</strong></summary>

可以。[网页版](https://ruaomol.github.io/Plaude/)使用示例数据，无需登录。可以先[调一调周末预算](https://ruaomol.github.io/Plaude/work.html#chat)、[给 AI 同事分工](https://ruaomol.github.io/Plaude/work.html#bot)，或[试用文档技能](https://ruaomol.github.io/Plaude/skills.html#trial)。

也可以[下载离线演示](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude-Web.zip)，解压后打开 `index.html`。

</details>

<details>
<summary><a name="让-ai-从源码安装"></a><strong>让 AI 从源码安装</strong></summary>

把下方内容复制给能在这台 Mac 上执行命令的助手。API Key 由你在 Plaude 里填写。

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

<details>
<summary><strong>参与开发与资源说明</strong></summary>

[参与开发](CONTRIBUTING.md) · [全部文档](docs/README.md) · [资源来源](docs/SOURCES.md) · [第三方声明](Resources/ThirdPartyNotices) · [发布检查](PUBLIC-REVIEW.md)

Plaude 是独立的非商业学习项目，与 Anthropic 无隶属关系，不读取 Claude 账号或会话。项目尚未指定整体许可证，第三方资源保留各自的许可和声明。

</details>
