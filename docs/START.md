# 第一次使用 Plaude

[返回首页](../README.md) · [English](START.en.md)

第一次打开，只需装好 Plaude、连接一个聊天模型，然后发条消息。Cuet 桌面助手默认跟随聊天模型，也可以随时单独配置。

## 先安装

需要 Apple 芯片 Mac 和 macOS 14 或更新版本。部分语音功能需要 macOS 26。

1. [下载 Plaude.dmg](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg)。
2. 双击打开，把 **Plaude** 拖进「应用程序」，再从那里打开。更新前请先退出旧版。

安装包尚未经过 Apple 公证。如果 macOS 拦住了，先核对下载来源，或[让 AI 从源码安装](../README.md#让-ai-从源码安装)。

<details>
<summary>如何检查安装包是否下载完整？</summary>

把同一版本的 [Plaude.dmg.sha256](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude.dmg.sha256) 和 Plaude.dmg 都放在「下载」文件夹中，文件名保持不变。打开「终端」，粘贴下方命令并按回车。

```sh
cd ~/Downloads && shasum -a 256 -c Plaude.dmg.sha256
```

看到 `Plaude.dmg: OK` 表示文件与发布的摘要一致。若不同，请停止安装，从[版本页](https://github.com/ruaomol/Plaude/releases/tag/v0.2.1)重新下载两个文件。

</details>

## 连接聊天模型

Plaude 会自动启动随附的 Pi。点「连接聊天模型」，首次添加会直接打开表单。已经配置过模型的话，从列表中选择即可。

<p>
  <img src="media/setup-chat-zh.png" width="38%" alt="欢迎使用 Plaude，点连接聊天模型">
  <img src="media/model-zh.png" width="56%" alt="添加模型，选择服务商并填写模型 ID 和密钥">
</p>

1. 选择 **Anthropic、OpenAI、DeepSeek、OpenRouter、Gemini 或 Ollama**。预设会填好接口协议和地址。
2. 从服务商后台复制准确的 **模型 ID** 和 **API Key**。输入框内的灰字是示例。只有本机服务可以留空密钥。
3. 点「保存并连接」。Pi 载入并选中模型后，就会进入「认识 Cuet」。完成引导后，回到聊天发一句「你好」，确认服务商接受这组模型和密钥。

选择「自定义」会直接显示全部字段。使用预设时，点「高级选项」可修改协议、接口地址和图片输入能力。远程地址需要使用 HTTPS。更换服务商或地址会清空表单中的密钥。

## 设置 Cuet

<img src="media/setup-cuet-zh.png" width="340" alt="认识 Cuet，可设置全局快捷键、模型和独立接口">

保留「跟随聊天模型」，或者点模型名选另一个 Pi 模型。也可以打开「独立接口」，填写兼容 OpenAI Chat Completions 的服务。Pi 自定义模型的密钥保存在本机 `models.json`，Cuet 独立接口的密钥保存在 macOS 钥匙串。

点「开始使用」进入工作区。开启全局快捷键后，按 `⌥ 空格` 或双击右 `⌘` 就能呼出 Cuet。「设置 → 系统」可以重新打开引导。Duet 和 Bot 通话使用单独选择的「语音」模型。

## 遇到问题

- **GitHub 显示 404**。请打开[版本页](https://github.com/ruaomol/Plaude/releases/tag/v0.2.1)，再点 Assets 下的 Plaude.dmg。
- **提示找不到 Pi**。当前应用没有找到随附的 Pi。重新打开从上述 DMG 安装的应用，或用带 `PLAUDE_BUNDLE_PI=1` 的命令构建。
- **没有密钥**。可以先点「稍后设置」，等有可用的模型服务再配置。可以先[在线体验](https://ruaomol.github.io/Plaude/work.html)，也可以[下载离线演示](https://github.com/ruaomol/Plaude/releases/download/v0.2.1/Plaude-Web.zip)，解压后双击 `index.html`。
- **保存后无法聊天**。核对接口协议、地址和模型 ID，确认密钥能使用该模型。请勿上传包含密钥的截图、`models.json` 或 `auth.json`。

[了解聊天、Code 和通话](USER_GUIDE.md) · [桌面操作与权限](NATIVE_COMPUTER_USE.md) · [反馈问题](https://github.com/ruaomol/Plaude/issues/new/choose)
