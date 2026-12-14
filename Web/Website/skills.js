// Skill IDs match the Mac app's installed library. Copy and examples are presentation-only.
const PiSkills = [
  ["docx","文档排版","把散落的笔记整理成结构清楚的 Word 文档。","把会议记录整理成一页项目周报。","周报已分成进展、风险和下一步三节。","项目周报.docx"],
  ["xlsx","电子表格","整理明细，用公式汇总数据并生成图表。","把三个月的开支按类别汇总。","已按月份和类别分组，合计会随明细更新。","季度开支.xlsx"],
  ["pptx","演示文稿","把提纲和素材排成可以继续编辑的幻灯片。","把这份调研整理成五页演示文稿。","五页初稿已排好，第一页是核心结论。","调研分享.pptx"],
  ["pdf","PDF 处理","提取文字和表格，合并或拆分文件。","合并这三份合同，按日期排序。","三份合同已按签署日期合并。","合同汇编.pdf"],
  ["frontend-design","前端设计","根据内容设计页面布局、样式和交互。","为我的摄影作品做一个首页。","首页已按拍摄地分组，作品可以点开放大。","index.html"],
].map(([id, name, info, prompt, answer, file])=>({id,name,info,prompt,answer,file,icon:`<img src="assets/skills/${id}.svg" alt="">`}));
