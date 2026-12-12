# 第一次使用 Plaude

[返回首页](../README.md) · [English](START.en.md)

第一次打开，只需装好 Plaude、连接一个聊天模型，然后发条消息。通话可以以后再设。

## 先安装

需要 Apple 芯片 Mac 和 macOS 14 或更新版本。部分语音功能需要 macOS 26。

1. [下载 Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg)。
2. 双击打开，把 **Plaude** 拖进「应用程序」，再从那里打开。更新前请先退出旧版。

这个预览版还没经过 Apple 公证。如果 macOS 拦住了，先核对下载来源，或[让 AI 从源码安装](../README.md#让-ai-从源码安装)。

<details>
<summary>如何检查安装包是否下载完整？</summary>

把同一版本的 [Plaude.dmg.sha256](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) 和 Plaude.dmg 都放在「下载」文件夹中，文件名保持不变。打开「终端」，粘贴下方命令并按回车。

```sh
cd ~/Downloads && shasum -a 256 -c Plaude.dmg.sha256
```

看到 `Plaude.dmg: OK` 表示文件与发布的摘要一致。若不同，请停止安装，从[版本页](https://github.com/ruaomol/Plaude/releases/latest)重新下载两个文件。

</details>

## 跟着三个画面点

<p>
  <img src="media/setup-pi-zh.png" width="32%" alt="第 1 步：点击使用随附 Pi">
  <img src="media/setup-chat-zh.png" width="32%" alt="第 2 步：点击连接聊天模型">
  <img src="media/setup-call-zh.png" width="32%" alt="第 3 步：暂不通话就点稍后设置">
</p>

1. **点「使用随附 Pi」**。安装包里已经有 Pi，不用另装。如果按钮写的是「使用 Pi」，点它就行。
2. **点「连接聊天模型」→「添加模型」**。照下面这张表填。
3. **不打电话就点「稍后设置」**。想通话时，再单独选一个通话模型。

## 「添加模型」里填什么？

打开你用的模型服务后台，把下面四项找齐。本机已有模型服务也可以用。

<img src="media/model-zh.png" width="448" alt="添加模型窗口，依次为协议、接口地址、模型 ID 和 API Key">

| 这一项 | 怎么填 |
| --- | --- |
| 顶部协议 | 服务商写的是 Chat Completions 就选「OpenAI 兼容」。写的是 Responses 就选「Responses」。写的是 Messages API 就选「Anthropic」。 |
| 接口地址 | 粘贴服务商给的 Base URL（接口地址）。浅灰文字是示例，别照抄。 |
| 模型 ID | 从服务商的模型列表直接复制，不用手打。 |
| API Key | 到服务商后台创建，直接粘进 Plaude。只有本机接口可以留空。不要发给别人。 |

点「保存并连接」，回到「聊天」选刚添加的模型，发一句 **你好**。收到回复就连上了。

## 遇到问题

- **GitHub 显示 404**。请用有仓库访问权限的账号登录，打开[版本页](https://github.com/ruaomol/Plaude/releases/latest)，再点 Assets 下的 Plaude.dmg。
- **只看到「安装指引」**。当前应用没有找到随附的 Pi。重新打开从上述 DMG 安装的应用，或用带 `PLAUDE_BUNDLE_PI=1` 的命令构建。
- **没有密钥**。可以先点「跳过这一步」，等有可用的模型服务再配置。想先看看效果，可以[下载交互演示](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Tour.zip)，解压后双击 `index.html`。
- **保存后无法聊天**。核对接口协议、地址和模型 ID，确认密钥能使用该模型。请勿上传包含密钥的截图、`models.json` 或 `auth.json`。

[了解聊天、Code 和通话](USER_GUIDE.md) · [桌面操作与权限](NATIVE_COMPUTER_USE.md) · [反馈问题](https://github.com/ruaomol/Plaude/issues/new/choose)
