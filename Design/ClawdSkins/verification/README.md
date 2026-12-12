# 校服皮肤原生验收

在 macOS 图形会话中，使用安装了 Pillow 的 Python 3，从 Claudex 仓库根目录运行。三个参数依次是包含 `assets/` 的皮肤目录、图板标题、输出目录。

```sh
/usr/bin/python3 Design/ClawdSkins/verification/verify.py Design/ClawdSkins/IrohaUniform '一色彩羽校服' Artifacts/iroha-uniform-skin
```

工具构建并链接当前 Debug 模块，在一个穿透鼠标的小浮窗中使用实际的 `OriginalClawdSVG` 和表情投影。运行期间保持屏幕亮起，系统的「减少动态效果」关闭。探针另行开启皮肤的减少动态投影以验证静帧。它仅加载本地 SVG，无需登录、麦克风或通话连接。

`verification.json` 记录每张姿态的 SHA-256、原生视口、截图边界和取样帧，包含九种表情交接、左右持镜爪反向、静态解码和连续切换时的渲染器状态。`preview.png` 与 `motion.gif` 将原生透明画面放大排版。GIF 以 120 毫秒间隔回放采样，完整动作循环可在各个皮肤的预览页查看。

普通电话收起后的横岛与竖岛按 76 × 48 和 44 × 44 pt 分开取样。十个通话活动各取八帧，说话时再叠加惊讶表情的最大抬身幅度取八帧。`compactPhoneBounds` 按左、上、右、下记录透明留白，以快照像素计。共享窗沿从下边缘展开的初始帧单独记录。反向测试读取 WebKit 已有的 CSS 过渡，检查握爪的当前变换确实落在起、终角度之间；后台窗口停在零进度时，在同一过渡上设定取样时间，数据里标为 `timeline sample`。

`python3 Scripts/check-clawd-probe.py SideIslandArtwork --roles-only` 通过实际竖岛视图检查三个角色、左右停靠、普通通话和共享，核对活动切换前后保留同一 WebKit 文档和呼吸进度，以及 2× 视口像素对齐。
