export function register(on, {locale='zh-CN'}={}) {
  on('ui.render', {component:'AbovePrompt'}, async ($, e, next) => {
    const {Box,Text}= $.ui.resolve(e), agents=await $.agent.list();
    if(!agents.length)return null;
    const labels=locale==='en-US'?{submitting:'Submitting',queued:'Queued',started:'Running',completed:'Completed',failed:'Failed',cancelled:'Cancelled'}:locale==='ja-JP'?{submitting:'送信中',queued:'待機中',started:'実行中',completed:'完了',failed:'失敗',cancelled:'キャンセル済み'}:{submitting:'提交中',queued:'排队中',started:'执行中',completed:'已完成',failed:'失败',cancelled:'已取消'};
    return Box({flexDirection:'column',gap:1,children:agents.map(agent=>Box({justifyContent:'space-between',children:[
      Text({children:agent.title}),Text({dimColor:true,children:labels[agent.status]||agent.status})
    ]}))});
  });
}
