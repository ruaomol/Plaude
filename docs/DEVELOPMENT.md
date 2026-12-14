# 开发指南

[返回首页](../README.md) · [English](DEVELOPMENT.en.md)

## 第一次从源码安装

在 Apple 芯片 Mac 上准备 Git、Swift、包含 macOS 26 语音 API 的 macOS SDK、Python 3.11+、Node.js 22.19+ 和 npm。应用的最低运行版本为 macOS 14。首次构建需要联网。

```sh
git clone https://github.com/ruaomol/Plaude.git
cd Plaude
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
python3 Scripts/check-public-tree.py --bundle
swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
```

已有新检出的源码可跳过前两行。仓库为私有时需用有访问权限的账号克隆。构建脚本会安装缺少的项目依赖，下载并校验固定版本的 Pi，将它放入应用。无需在系统里另装 Pi。首次构建会在源码目录外生成本地开发签名。

启动检查会打开隔离的测试实例并正常退出。通过后把 `dist/Plaude.app` 复制到「应用程序」，按[首次使用图解](START.md)连接模型。如果已有同名应用，先保留旧版和草稿。已有实例运行时，请保存工作并正常退出后再做启动检查。

## 开发与调试

在项目根目录执行以下命令。

```sh
npm ci --prefix Runtime/Pots --ignore-scripts
npm ci --prefix Web/ChatSurface
python3 Scripts/prepare-piri-host.py
swift build
npm --prefix Web/ChatSurface run check
```

[构建脚本](../Scripts/build-app.sh)负责资源校验、Swift 编译、WebKit 打包和本机签名。可选的 Pillow 用于从源图生成应用图标。准备自带 Pi 的 Apple 芯片测试包时，使用以下命令。

```sh
PLAUDE_BUNDLE_PI=1 bash Scripts/build-app.sh release
swift Scripts/check-packaged-launch.swift --public --require-bundled-pi
```

默认构建使用 `bash Scripts/build-app.sh release`，启动检查省略 `--require-bundled-pi`。输出为 `dist/Plaude.app`。替换前先正常退出，保留任务和草稿。调试和实际安装分别验证。

## 制作安装包

先按上面的命令构建随附 Pi 的应用。使用 Python 3.11 或更高版本建立临时工具环境。

```sh
python3 -m venv .build/dmg-tools
.build/dmg-tools/bin/python -m pip install dmgbuild==2.0.0
.build/dmg-tools/bin/python Scripts/build-dmg.py
(cd dist && shasum -a 256 -c Plaude.dmg.sha256)
```

[安装包脚本](../Scripts/build-dmg.py)生成 `dist/Plaude.dmg` 和校验文件。脚本挂载只读镜像，检查应用签名、主程序摘要和「应用程序」链接，完成后卸载。

应用使用 `app.plaude.community`。应用和安装包使用这台 Mac 上的固定开发证书 `Plaude Local Development`。首次构建在用户的 `Library/Application Support/Plaude Community/Signing` 生成签名材料。后续构建复用，勿提交、打包或随意清除。可用 `python3 Scripts/check-local-signing.py` 测试连续签名。面向其他用户分发前请按[检查表](../PUBLIC-REVIEW.md)准备正式签名和公证。

## 代码入口

| 功能 | 主要入口 |
| --- | --- |
| 启动、模式和会话 | [PlaudeApp](../Sources/Plaude/PlaudeApp.swift)、[AppStore](../Sources/Plaude/AppStore.swift) |
| 首次设置和手填模型 | [PublicSetupView](../Sources/Plaude/PublicSetupView.swift)、[ModelConfigurationView](../Sources/Plaude/ModelConfigurationView.swift)、[PiEndpointCatalog](../Sources/PiKit/PiEndpointCatalog.swift) |
| Pi 隔离和调用 | [PiRuntime](../Sources/PiKit/PiRuntime.swift)、[ACPClient](../Sources/PiKit/ACPClient.swift)、[工具策略](../Resources/RuntimeBridge/plaude-policy.mjs) |
| 桌面操作和任务 | [原生工具](../Runtime/PiriNative/README.md)、[Pots](../Runtime/Pots) |
| 交互与页面 | [Swift 界面](../Sources/Plaude)、[WebKit](../Web/ChatSurface)、[独立网页版](../Web/Website) |

候选版标识由 [PublicEdition.json](../Resources/PublicEdition.json) 和 [Package.swift](../Package.swift) 确定。构建输入见[资源来源](SOURCES.md)。应用运行时使用随包资源。桌面构建只处理 Web/ChatSurface，独立网页版由作者维护。

## 官网和仓库首页

从仓库根目录开始，用以下命令检查官网。

```sh
cd Tests/Website
npm ci
npx playwright install chromium webkit
npm test
```

仓库首页的图像已随源码提供。更新演示需要 WebP 工具中的 `img2webp`。在本目录运行 `node readme.mjs` 和 `node readme.mjs --en`，检查中英文横幅、按钮及减少动态效果时的静态图。英文图中文字由 [readme.en.json](../Tests/Website/readme.en.json) 提供。片头另由 [readme-film.mjs](../Tests/Website/readme-film.mjs) 制作，需要 `cwebp`、`webpmux` 和原始横版镜头。仓库只提供片头成品和静帧。

发布时，GitHub Pages 的 `gh-pages` 分支根目录和离线包根目录都只放 `Web/Website` 中的站点文件。安装包和校验链接的版本须与 [Info.plist](../Resources/Info.plist) 一致。

## 更新桌面执行组件

通常直接使用已固定的 arm64 产物，`python3 Scripts/check-agent-desktop-source.py` 校验版本、补丁、文件摘要和签名。需要重编时，在工作目录外准备[清单](../Resources/RuntimeBridge/AgentDesktop/SOURCE.json)指定的上游提交，应用其中记录的 `background-activation.patch`。用 `python3 Scripts/build-agent-desktop.py --source /path/to/checkout` 构建，再跑一次来源检查。脚本会在编译时移除 Cargo 和检出目录的本机绝对路径。

## 常见问题

- Pi 无法启动时，核对所选的可执行文件或安装目录。使用随附 Pi 时检查架构与下载校验记录。
- 手填接口后仍看不到模型时，检查当前版本的配置目录和模型 ID，再重新连接。模型出现在列表中只表示 Pi 已读取配置，调用可用性需实际发一条消息确认。
- 资源校验失败时检查源码、锁文件和来源记录。生成物在 `.build/`、`Artifacts/` 和 `dist/`，修改源码后重新构建。
