# 验收清单

从[开发指南](DEVELOPMENT.md)准备依赖。按改动选择检查，记录 macOS、Pi 版本、运行结果及没有覆盖的环境。

## 自动检查

```sh
python3 Scripts/check-public-tree.py
python3 Scripts/check-interface-localizations.py
npm --prefix Web/ChatSurface run check
python3 -B -m unittest discover -s Tests/RuntimeBridge -p 'test_*.py'
node --test Tests/RuntimeBridge/pi-policy.test.mjs Tests/RuntimeBridge/piri-native-policy.test.mjs
python3 Scripts/check-clawd-probe.py PublicSetup
python3 Scripts/check-clawd-probe.py ModelConfiguration
python3 Scripts/check-clawd-probe.py FailedCallDismissal
python3 Scripts/check-clawd-probe.py CuetPreferences
python3 Scripts/check-clawd-probe.py CuetBackgroundDuet
bash Scripts/check-assistant.sh
```

## 官网和仓库首页

按[开发指南](DEVELOPMENT.md#官网和仓库首页)安装浏览器依赖。运行 `npm --prefix Tests/Website test`，检查桌面和窄屏导航、交互演示、短片、下载按钮和配置引导。核对中英文首页的图文链接、版本号、安装包和校验文件。解压离线包后，把 `WEBSITE_URL` 设为解压目录内 `index.html` 的完整 `file://` 地址，复跑网页测试。

## 语音和工具

先构建随附 Pi 的版本。以下检查使用本机离线模型和临时目录，不需生产密钥。

```sh
python3 Scripts/check-public-tree.py --bundle
resources="dist/Plaude.app/Contents/Resources"
python3 Tests/RuntimeBridge/check-all-voice-native.py "$resources/PiCLI/bin/pi" "$resources/RuntimeBridge" "$resources/RuntimeBridge/plaude-native-host"
python3 Tests/RuntimeBridge/check-duplex-app.py
```

第一项验证随包 Pi、工具注册、原生宿主和回执。第二项验证应用会话、模拟麦克风和播放队列。更多实机检查见[桌面控制](DESKTOP_CONTROL.md)。

## 手动复核

- 首次启动分别检查无 Pi、无模型、手填接口、保存失败、重新连接和独立选择聊天、Cuet 与语音模型。空列表不显示无效选项。缺少通话模型时先配置，连接失败后按电话按钮应关闭窗口且不重新拨号。检查深浅色、窄窗口、键盘和输入法。
- Chat 与 Code 粘贴原图，核对预览、草稿、焦点和权限答复。核对 Bot 工作归属、Duet 频道和 Cuet 的划词、圈选、Pi 自动跟随、指定模型、独立接口取消及保存失败。
- 使用真实模型和麦克风分别测试 Chat、Code、Duet 和 Bot 通话。自然告别应播完再挂，引用和否定应继续。另测插话、立即重拨、手动挂断、共享结束、原页面保留及任务归属。
- 打包后退出正在运行的候选版，再执行[独立启动检查](DEVELOPMENT.md)。发布前完成[检查表](../PUBLIC-REVIEW.md)。
