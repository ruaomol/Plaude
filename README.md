# Plaude

**简体中文** · [English](README.en.md)

Plaude 是一款 Mac 上的 AI 助手。用你自己的模型聊天、写代码，也可以共享窗口，边看边聊。

<p>
<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg"><img src="docs/media/buttons/download-zh.png" width="128" height="36" alt="在 Mac 上安装"></a>
<a href="#让-ai-从源码安装"><img src="docs/media/buttons/source-zh.png" width="98" height="36" alt="让 AI 安装"></a>
<a href="docs/START.md"><img src="docs/media/buttons/guide-zh.png" width="112" height="36" alt="首次使用图解"></a>
</p>

适用于 **Apple 芯片 Mac，macOS 14 或更新版本**。部分语音功能需要 macOS 26。

## Mac 版操作演示

![Plaude 示例动画。拖动周末餐费滑块，查看草稿修复的代码差异并运行测试，再打开两位 Bot 同事的报告。](docs/media/demo-zh.gif)

## 官网

<p align="center">
  <strong>从首屏滑到页脚</strong><br>
  一路看过互动演示、功能切换和 Pi 技能。到官网可以自己试。
</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><strong>打开官网 ↗</strong></a>&nbsp;&nbsp; · &nbsp;&nbsp;<a href="https://github.com/ruaomol/Plaude/releases/latest/download/Plaude-Web.zip">下载离线演示</a>
</p>

<p align="center">
  <a href="https://ruaomol.github.io/Plaude/"><img src="docs/media/official-site-scroll.webp" width="672" alt="Plaude 官网从首屏滚到页脚的实录"></a>
</p>

## 在 Mac 上安装

Pi 随安装包装好，不用另装。聊天用你自己选的模型。

1. 打开 [Plaude.dmg](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg)，把 **Plaude** 拖到「应用程序」。
2. 打开 Plaude，点 **使用随附 Pi** → **连接聊天模型** → **添加模型**。
3. 填入服务商提供的接口地址、模型 ID 和 API Key，点 **保存并连接**。通话可以选「稍后设置」。

[查看校验文件](https://github.com/ruaomol/Plaude/releases/latest/download/Plaude.dmg.sha256) · [打不开或不知道该填什么？](docs/START.md)

## 让 AI 从源码安装

想从源码安装？复制下面这段话，发给能在你 Mac 上运行命令的 AI 助手。API Key 只填在 Plaude 里。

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

[自己动手构建](docs/DEVELOPMENT.md) · [查看安装后的三个步骤](docs/START.md)

## 试试看

| 想做的事 | 可以这样开始 |
| --- | --- |
| 对比两版设计 | 在 **Chat** 粘贴两张截图，问「哪一步让用户多点了一次？」 |
| 修复一个问题 | 在 **Code** 选择项目，先让它写一个能复现问题的测试，再检查修改。 |
| 准备一次发布 | 在 **Bot** 里让一位同事整理更新，另一位检查安装步骤。在 **Duet** 频道里讨论结果。 |
| 一边看一边聊 | 给 **小 C** 打电话，选择要共享的窗口。切回文字后保留对话，停止收音和持续共享。 |

## 为什么叫 Plaude？

![Plaude 插画，两位女孩一起捧着橙色的小玩偶](docs/media/plaude.png)

把 Claude 开头的 C 换成 Pi 的 P，就得到了 Plaude。

<details>
<summary>展开六格漫画，看看这个小玩偶是怎么来的</summary>

![虚构的 Plaude 小故事。蓝发女孩想用中文聊天，索性拿起针线，自己缝了一个橙色玩偶。](docs/media/origin.png)

</details>

## 文档与反馈

[使用指南](docs/USER_GUIDE.md) · [桌面操作与权限](docs/NATIVE_COMPUTER_USE.md) · [全部文档](docs/README.md) · [反馈问题](https://github.com/ruaomol/Plaude/issues/new/choose) · [参与开发](CONTRIBUTING.md)

Plaude 是独立的非商业学习项目，与 Anthropic 无隶属关系。它通过 Pi 连接你自己选的模型。应用不读取 Claude 的账号或会话。项目尚未指定整体许可证，第三方资源保留各自的声明。详见[资源来源](docs/SOURCES.md)和[发布前检查](PUBLIC-REVIEW.md)。
