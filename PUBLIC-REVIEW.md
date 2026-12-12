# 发布前检查

Plaude 已在 GitHub 公开，供非商业学习交流。桌面安装包使用本地开发签名，项目尚未选定整体许可证。公开可见不代表第三方材料获得了新的授权。

- [ ] 确定项目许可证、版权声明及允许发布的范围。分别核对源码仓库、网站和应用包。
- [ ] 逐项确认 [UI 快照、角色、字体、音效和网页素材](docs/SOURCES.md)的使用和分发范围，记录授权或替换方案。
- [ ] [Point Taken](Resources/ThirdPartyNotices/PointTaken.txt) 标明 GPLv3，`Ink.swift` 直接参加 Swift 构建。核对整包分发安排。同步检查 Clawd、Pi、Piri 和 npm 依赖的许可及对应源码。
- [ ] 运行 `python3 Scripts/check-public-tree.py` 检查本机配置、凭据特征和文档链接，再复核拟发布文件。排除模型配置、密钥、签名、会话、测试输出、缓存和安装包。单独复核网页中的外链、演示数据与下载目标。
- [ ] 从干净源码完成[构建和验收](docs/ACCEPTANCE.md)，记录系统版本、Pi 版本以及实际设备与在线模型结果。准备 Developer ID 签名和公证，再在另一台 Mac 上验证首次安装与升级。当前 DMG 尚未经过 Apple 公证，核对来源后再安装。

[第三方声明](Resources/ThirdPartyNotices)随源码保留。通过测试只说明测试覆盖到的行为。
