---
name: pi-music
description: 使用 Pi 娘播放网易云歌曲、读取歌单、批量入队和控制本地播放器；优先用低成本结构化动作，复杂自然语言再用 request。
---
## 能力分层

- `search`、`daily_songs`、`playlist_list`、`playlist_detail`、`library_liked`、`status` 是读操作，返回网易云真实数据。
- `play` / `append` 只接受真实 `track_ids`；先 search、daily_songs 或 playlist_detail，绝不猜 ID。
- `playlist` 用真实 `playlist_id` 整批播放/追加，单次最多保留 300 首；返回 `queue_truncated` 时必须告诉用户省略数量，`append` 还会按歌曲 ID 去重并返回 `queue_deduplicated`。
- `daily_songs` 是独立的真实数据接口；上层 AI 根据语义决定何时调用，再从返回的真实 ID 中选择并调用 `play` / `append`。插件不把推荐策略或关键词判断硬编码进 `request`。
- `clear` 同时停止 mpv、清空队列并把当前索引设为 -1；`stop` 只停止播放，不清队列。
- `pause`、`resume`、`toggle`、`next`、`replay`、`volume`、`status` 用于高频控制。
- `request` 是自由度入口：把自然语言交给配置的小模型，适合“按心情点歌”“歌单里的日语歌”“换一首”等复合指令；每日推荐数据请由上层 AI 先调用 `daily_songs` 再规划。对简单动作不要调用 request，避免重复模型调用和上下文成本。
- 宿主会按 provider 能力发送结构化请求：原生 DeepSeek 不发送不兼容的 `json_schema` 参数，而是用 prompt-only JSON + 本地 schema 校验；这不是失败，不要因此再次调用 `request`。

## 推荐调用路径

1. 单曲：`search(query)` → 从返回的 `tracks[].id` 选定 → `play` 或 `append`。
2. 歌单：`playlist_list()` → 按名称选真实 `playlists[].id` → `playlist(playlist_id)`。需要查看曲目或做外部筛选时先 `playlist_detail`。
3. 复合自然语言：只调用一次 `request(text, session, model?)`，不要先自行猜歌名或 ID。
4. 播放中先 `status` 看队列和 `index`；`next` 在队列有下一首时顺序切换，队列已到末尾会触发模型驱动的真实搜索续播。自然放完也会自动续播；`radio_pending=true` 表示后台正在选歌。不需要单独的 `random` action，“换一首/随机来一首”走 `request`。

如果工具返回“歌单不存在或编号无效”或“歌曲不存在或编号无效”，说明网易云返回了 404 或 `请求参数错误 (code: 400)`，不要把它当作暂时性故障重试；如果工具返回“请等待 5 秒后再试（不要连续重试）”，才把它当作暂时性错误：等待后最多重试一次，不要在同一轮连环调用。

## 歌单筛选与真实性

`playlist detail` 已显式请求 300 首，绕过 neteasecli 默认只返回 50 首的限制，并返回 `total_count/truncated`。用户说“歌单里的日语歌”时，`request` 会把完整曲目交给配置模型挑选（允许纯汉字日语艺人/歌名）；模型只返回曲目索引，实际播放仍由插件使用真实曲目 ID 完成。模型失败时才退回假名提示筛选。
`daily_songs` 读取网易云 `/v3/discovery/recommend/songs`，仅在插件进程内缓存 10 分钟；CLI 本身尚未暴露该命令，因此插件通过随附的窄桥接脚本复用 neteasecli 的登录态和 API 客户端。

## 成本和上下文

结构化动作（search、list、detail、play、append、status、控制动作）不额外调用点歌模型，适合后台和高频操作。`request` 会使用当前指定的短会话；`session` 可设为专用会话以避免携带无关聊天历史，`model` 可显式指定别的模型（不传就走主模型）。插件传给点歌模型的是压缩后的队列窗口和少量历史，不会把整张 300 首队列重复塞入上下文。不要为了简单动作把整段聊天上下文重复传入。只报告工具实际返回的播放状态，不把失败说成成功。
