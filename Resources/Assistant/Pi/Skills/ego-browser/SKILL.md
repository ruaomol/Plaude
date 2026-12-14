---
name: ego-browser
description: Operate websites like a human in Ego Lite via Piri's ego_browser tool for live e-commerce prices, anti-scraping platforms, and automatic fallback when silent web lookup is blocked.
---

# Ego Browser（拟人网页操作）

1. **适用场景**：电商价格/库存/优惠、强风控与需登录平台数据（京东、淘宝、天猫、闲鱼、小红书、知乎、B站、微博、豆瓣等），以及 `web_search` / `web_extract` 缺实时数据或遇风控拦截时的同轮自动切换。
2. **拟人流程**：优先调 `action="site_search"`（传 `site` + `query`）自动从首页搜索框输入并点击提交；勿手工拼爬虫式搜索 URL。再用返回 `snapshot` 中的 `@数字` 引用调 `click` / `fill(submit=true)` / `scroll` 进入详情核实，新开标签页自动接管，可用 `tabs` / `select_tab` 切换。
3. **验证移交**：仅在回执报 `HANDOFF` 时请用户在 Ego Lite 完成登录/验证，随后用 `resume` 恢复。
