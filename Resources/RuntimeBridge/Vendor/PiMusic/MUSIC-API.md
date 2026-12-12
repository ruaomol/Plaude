# pi_music 接口说明

`pi_music` 是本地网易云播放器的能力层。它把“读数据”“验证真实曲目”“播放/控制”和“自然语言编排”分开，供对话 AI 低成本组合使用。

## 动作总览

| action | 必要参数 | 用途 | 是否调用点歌模型 |
| --- | --- | --- | --- |
| `search` | `query` | 搜索真实歌曲，返回 `tracks[].id` | 否 |
| `daily_songs` | 无 | 读取网易云今日推荐歌曲（真实曲目，10 分钟内存缓存） | 否 |
| `playlist_list` | 无 | 列出登录账号的歌单和真实 ID | 否 |
| `playlist_detail` | `playlist_id` | 拉取歌单全部曲目（最多 300），并保留服务端总数 | 否 |
| `library_liked` | 无 | 读取红心曲库中的真实曲目 | 否 |
| `play` / `append` | `track_ids` | 用真实 ID 替换队列 / 追加队尾 | 否 |
| `playlist` | `playlist_id` | 整批替换或追加歌单；可选 `japanese_only` 是低成本假名兜底 | 否 |
| `request` | `text` | 处理点歌、日语筛选、换歌和复合指令 | 是，使用配置模型 |
| `status` | 无 | 查看当前曲目、队列、索引、`queue_limit` 和 `radio_pending` | 否 |
| `pause` / `resume` / `toggle` / `next` / `replay` / `stop` / `clear` / `volume` | 按动作 | 播放控制 | 否 |

## 低成本组合

```text
pi_music({"action":"playlist_list"})
→ 选择返回的 playlists[].id
pi_music({"action":"playlist","playlist_id":"2695740789"})
```

想先检查曲目再决定时：

```text
pi_music({"action":"playlist_detail","playlist_id":"2695740789"})
```

每日推荐：

```text
pi_music({"action":"daily_songs"})
→ 返回今日推荐的真实 `tracks[].id`

# 上层 AI 的组合方式（示意）
tracks = pi_music({"action":"daily_songs"})["tracks"]
ids = AI 根据用户语义从 tracks 中选择真实 id
pi_music({"action":"play", "track_ids": ids})
# 需要接在队尾时，把 play 换成 append
```

这是一个独立的数据接口，不调用点歌模型，也不参与 `request` 的关键词判断。上层 AI 自己理解用户语义后，
需要每日推荐时先调用 `daily_songs`，再从返回的真实 `tracks[].id` 中选择，最后调用 `play` 或 `append`。
这样“推荐几首”“随便来一首”“推荐日语歌”等策略都由上层 AI 自主决定；插件只负责取数和保证 ID 来自网易云。
推荐接口不可用时会明确报错，不会把普通搜索结果冒充日推。

结果包含 `total_count` 和 `truncated`；若 `truncated=true`，不要把当前曲目列表误认为完整歌单。

不要让模型自己编歌曲 ID。`play` / `append` 的 `track_ids` 必须来自最近一次 `search`、`daily_songs` 或 `playlist_detail` 的结果；歌单播放的 `playlist_id` 必须来自 `playlist_list`。

## 自然语言入口

仅在需要语义判断时调用一次 `request`，例如：

```json
{
  "action": "request",
  "text": "把ウィドウアンカ歌单里的日语歌加进队列"
}
```

插件会列出真实歌单、拉取完整曲目，再让配置模型返回曲目索引；最终仍只播放网易云返回的真实 ID。`session` 可使用短的专用会话（例如 `music-radio`），避免把无关聊天历史带入点歌请求；`model` 可显式指定低成本模型。

结构化结果由宿主 `PluginLlm` 在本地校验。原生 DeepSeek 端点不发送其不支持的
`json_schema` wire 参数，改用 prompt-only JSON 后再做同一份本地校验；因此不会为每次
点歌白付一次 400 再进入兜底链。其他 provider 若主请求拒绝结构化参数，也只在当前请求的
fallback ladder 中复用一次降级结果，不会让同一候选 endpoint 重复撞同一个 400。

请求上下文只带当前曲目、队列长度/剩余数量、附近几首和最近少量历史，不会把 300 首队列整份塞进模型；完整歌单曲目只在确实需要语言筛选时发送给筛选调用。

## 队列和续播边界

- 队列上限为 300。超过上限不会静默成功：返回 `queue_truncated` 和 `queue_limit`，对话回复必须说明省略数量。
- `append` 会按歌曲 ID 去重，返回 `queue_deduplicated`，对话回复会说明跳过数量。
- `clear` 会停止 mpv、清空队列、重置 `index=-1`；`stop` 不清队列。
- `next` 有下一首时顺序播放；队列已到末尾时，后台用 `request` 生成搜索词、搜索真实歌曲并播放一首。自然播放到 EOF 时同样续播。
- 不需要单独的 `random` action：手动“换一首/随机来一首”由 `request` 根据队列状态选择 `next` 或真实搜索；后台 EOF 使用同一条逻辑。
- 随机请求会把当前曲目和最近少量历史提供给模型，提示其优先避开刚播歌曲；真实性仍由 search 结果校验保证。
- `radio_pending=true` 表示自动续播正在进行，此时 `notice` 会显示“正在选歌，稍候自动续播”。用户主动 `play`、`clear` 或切歌会使旧的自动续播失效，不应被后台请求覆盖。

## 错误处理

工具返回 `{"ok":false,"error":"..."}` 时，不要声称已播放。404/`not found` 以及网易云 `请求参数错误 (code: 400)` 会明确映射为“歌单不存在或编号无效”或“歌曲不存在或编号无效”；其他常见错误包括未登录、歌曲无可用播放地址、网易云超时和播放器未连接。遇到暂时性网易云/播放器错误时，工具会提示等待约 5 秒；不要在同一轮立即连续重试，以免重复消耗主模型调用。
