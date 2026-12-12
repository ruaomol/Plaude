# Clawd · 1.0.1

目标平台：Coopanion，形象包 API 2（manifest 2）。形象 ID `clawd`。

## 安装

在 Coopanion 的「装扮 → 导入」中选择 `clawd-1.0.1.zip`，然后选用「Clawd」。ZIP 根目录直接包含 `figure.json`，无需其他依赖。

## 形象

赤陶色的水彩方块小家伙：四条短腿、两只小手臂、两只竖长的眼睛，平时没有嘴，说话时才张开。全部美术由 ClaudeAnimationBase 的 p5.brush 绘制代码直接画出（未改动其代码），每个部件有 3 张手绘版本，以每秒 8 次轮换，形成手绘动画的「抖线」效果。

## 表情与动作

共 45 个词：kit 的全部表情与动作，加上 `working`、`listening`，以及 Clawd 自己的 `laugh`、`proud`、`cool`、`idea`、`starstruck`、`chomp`。

- 每个表情都是「表情 + 动作」，沿用素材里按节拍运动的 EMO 表；换表情时眼睛先挤一下，身体带回弹地进入新状态。
- 身体颜色随心情变化：生气发红、难过发蓝并有额头阴影和小雨云、害怕发白、喜欢泛粉。
- 转身不是翻卡片，而是素材的五张关键视图：正面、四分之三、侧面、背面四分之三、背面。走路是四分之三视图，跑步是侧面加笔刷拖影，转圈经过背面。
- 跳舞每次换一种舞步。`chomp` 让身体上半部像饭盒一样掀开，露出尖牙。
- `working` 和工具调用时戴安全帽，`listening` 时戴耳机，结束后换回你选的帽子。

## 帽子

装扮页「帽子」一行有 14 个选项：不戴、派对帽、安全帽、皇冠、光环、巫师帽、礼帽、软呢帽、头带、毛线帽、蝴蝶结、小花、耳机、猫耳。

## 声音

气泡打字时，Clawd 不用默认的「哔哔」方波声，而是敲小陶罐一样的「咚咚」声：7 个短音，全部程序合成，没有录音。音高在五声音阶上，所以任何文字连起来都顺耳；同一个字总是同一个音。开启设置里的「说话声」（音节库）时，由音节库代替。

## 文件

| 文件 | 内容 |
|---|---|
| `figure.json` | 清单、词表、帽子维度 |
| `model.json` | 视图、腿、手臂、弹簧等全部可调参数，内含配准表 |
| `part-registration.json` | 每张部件图相对自身原点的位置 |
| `figure.js` | 入口：把 kit 每帧的数据转成部件的位置 |
| `expressions.js` | 表情表与换表情的表演 |
| `moves.js` | 时间函数、关键视图、舞步 |
| `effects.js`、`effect-policy.js` | 手绘反应符号，以及什么表情显示什么符号 |
| `secondary.js` | 帽子与手臂的弹簧 |
| `clean-sources.js` | 读取部件贴图 |
| `tex/`、`thumb.png`、`thumbs/` | 部件贴图、封面、帽子缩略图 |
| `voice/` | 说话声的 7 个短音 |

爱心、泪滴、睡眠 z、灰尘、音符和影子由 Coopanion 的 kit 绘制，本包不重复绘制。

## 来源与许可

- 角色美术与动作代码来自 John Heibel 的 ClaudeAnimationBase（MIT，许可见 `LICENSE-ClaudeAnimationBase`）。
- 包结构参考「GPT 龙娘」1.0.2（Asryto），未使用其任何美术或贴图。
- 代码按 AGPL-3.0-or-later 发布（见 `LICENSE`），来源详见 `UPSTREAM.json`、`SOURCE.json`。
- Clawd 是 Anthropic 的吉祥物。素材的 MIT 许可只涵盖其代码，不包含角色或商标权利；本包仅供个人使用，公开分发或商用前请自行确认。

## 验证

- 用官方 `web/kit/body.js` 和 `web/figure-frame.js` 的未改动副本运行，并按服务器源码复现沙箱和 CSP；ZIP 由该环境加载。
- 按 `src/packs.ts` 的规则检查清单。
- 查看了 73 种状态的接触表（含深色背景、小尺寸、状态恢复），不等于逐帧检查。
- 模拟运行 10 分钟（36000 帧），触发全部词、点击和拖拽，无错误、无 NaN。
- 说话声经官方 `web/sound.js` 播放并测量，峰值与默认提示音相当；音色未经人耳试听。
- **尚未在真实的 Coopanion 桌面应用中安装测试**；多屏、不同 DPI 和重启后的情况未验证。

---

**English summary.** Clawd, the terracotta block, as a Coopanion API 2 figure pack. All art is painted by the unmodified p5.brush code from ClaudeAnimationBase, with three boil drawings per part. It has 45 words, five drawn key views, mood tints, a lunchbox `chomp`, 13 hats and its own synthesised clay-pot talking voice. Character art and animation code are MIT (John Heibel); the pack's code is AGPL-3.0-or-later. Clawd is Anthropic's mascot, and the MIT licence covers code only, so this pack is for personal use. It was tested on the official kit and frame in a reproduction of the host's sandbox, but not yet in the Coopanion desktop app.
