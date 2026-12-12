# 第一次使用 Plaude

[返回首页](../README.md) · [English](START.en.md)

**第一次用 Pi？** 选「使用随附 Pi」就行。Pi 是 Plaude 用来连接模型、运行工具的小程序，已经装在应用里。你不用打开终端，也不用注册 Pi 账号。聊天需要一个可用的模型服务。

## 把 Plaude 装到 Mac

1. 在屏幕左上角打开「 → 关于本机」。确认「芯片」一项为 Apple 芯片，macOS 为 14 或更新版本。部分语音功能需要 macOS 26。
2. [下载 Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg)。双击镜像，把左侧的 Plaude 拖到右侧「应用程序」。更新前先保存工作并退出旧版本。
3. 从「应用程序」打开 Plaude。已让 AI 从源码安装的用户可以直接进入下面的设置。

这是使用本地开发签名的试用版，尚未经过 Apple 公证。如果系统阻止打开，请先核对来源。也可以让 [AI 从源码构建](../README.md#让-ai-从源码安装)，保留 Mac 的系统安全设置。

<details>
<summary>如何检查安装包是否下载完整？</summary>

把同一版本的 [Plaude.dmg.sha256](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) 和 Plaude.dmg 都放在「下载」文件夹中，文件名保持不变。打开「终端」，粘贴下方命令并按回车。

```sh
cd ~/Downloads && shasum -a 256 -c Plaude.dmg.sha256
```

看到 `Plaude.dmg: OK` 表示文件与发布的摘要一致。若不同，请停止安装，从[版本页](https://github.com/ruaomol/Plaude/releases/latest)重新下载两个文件。

</details>

## 跟着三个画面设置

<p>
  <img src="media/setup-pi-zh.png" width="32%" alt="第一步，使用随附 Pi">
  <img src="media/setup-chat-zh.png" width="32%" alt="第二步，连接聊天模型">
  <img src="media/setup-call-zh.png" width="32%" alt="第三步，通话可稍后设置">
</p>

1. **欢迎使用 Plaude**。点黑色的「使用随附 Pi」。如果显示「使用 Pi」，直接点它。
2. **开始聊天**。点「连接聊天模型」，再点「添加模型」。按下方说明填写并保存。
3. **和小 C 通话**。先试文字聊天就点「稍后设置」。需要语音时再选通话模型。

## 「添加模型」里填什么？

打开你所用模型服务的开发者控制台，在 API 文档、模型列表和密钥管理里查找以下内容。已有本地模型服务也可以使用。

<img src="media/model-zh.png" width="448" alt="添加模型窗口，依次为协议、接口地址、模型 ID 和 API Key">

| 这一项 | 怎么填 |
| --- | --- |
| 顶部协议 | 服务商写的是 Chat Completions 就选「OpenAI 兼容」。写的是 Responses 就选「Responses」。写的是 Messages API 就选「Anthropic」。 |
| 接口地址 | 复制服务商提供的 Base URL，包含开头的 `https://`。页面里的浅灰文字只是示例，实际地址需要填进去。 |
| 模型 ID | 从服务商提供的模型列表复制准确的 ID，保留原有大小写和连字符。 |
| API Key | 在服务商的密钥管理页创建，直接粘贴到 Plaude。只有本机接口可以留空。切勿发给助手或贴到 Issue。 |

点「保存并连接」，在「聊天」里选刚才的模型。试着发一句「用一句话介绍自己」。看到实际回复才说明已连通。模型调用费用取决于你的服务商。

## 遇到问题

- **GitHub 显示 404**。请用有仓库访问权限的账号登录，打开[版本页](https://github.com/ruaomol/Plaude/releases/latest)，再点 Assets 下的 Plaude.dmg。
- **只看到「安装指引」**。当前应用没有找到随附的 Pi。重新打开从上述 DMG 安装的应用，或用带 `PLAUDE_BUNDLE_PI=1` 的命令构建。
- **没有密钥**。可以先点「跳过这一步」，等有可用的模型服务再配置。想先看看效果，可以[下载交互演示](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Tour.zip)，解压后双击 `index.html`。
- **保存后无法聊天**。核对接口协议、地址和模型 ID，确认密钥能使用该模型。请勿上传包含密钥的截图、`models.json` 或 `auth.json`。

[了解聊天、Code 和通话](USER_GUIDE.md) · [桌面操作与权限](NATIVE_COMPUTER_USE.md) · [反馈问题](https://github.com/ruaomol/Plaude/issues/new/choose)
