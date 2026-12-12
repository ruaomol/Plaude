export function register(on, {locale='zh-CN'}={}) {
  on('ui.render', {component:'AbovePrompt'}, async ($, e, next) => {
    const {Box,Text}= $.ui.resolve(e), usage=await $.session.usage(), context=usage.context;
    if(!context?.window)return Text({dimColor:true,children:'Pi · '+({'en-US':'No context usage yet','ja-JP':'コンテキスト使用量はまだありません'}[locale]||'暂无上下文用量')});
    return Box({justifyContent:'space-between',children:[
      Text({dimColor:true,children:'Pi · '+await $.session.model()}),
      Text({dimColor:true,children:context.tokens.toLocaleString()+' / '+context.window.toLocaleString()+' · '+Math.round(context.percent)+'%'})
    ]});
  });
}
