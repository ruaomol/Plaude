// Run with: ego-browser nodejs < Scripts/validate-chat-viewport.mjs
// Requires the local production-bundle QA server on 127.0.0.1:4187.
const task=await taskSpace('plaude-original-motion-audit-20261020');
const page=task.page('p2');
await page.goto('http://127.0.0.1:4187/surface/index.html');
await page.cdp('Emulation.setDeviceMetricsOverride',{width:980,height:680,deviceScaleFactor:1,mobile:false});
const streaming=await page.evaluate(async()=>{
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  window.__qa={sessionID:'viewport-production-audit',mode:'chat',bottomInset:180,dockTopInset:12,textSize:16,files:{},attachments:{},answers:{},questions:[],dark:false,reducedMotion:false,busy:true,items:[{id:'u',kind:'user',text:'中文、emoji 和 Markdown 对照'},{id:'r',kind:'assistant',text:'第一段 **渐隐'}]};
  window.plaudeUpdate(window.__qa);await pause(130);
  const partial=document.querySelector('.assistant-turn .standard-markdown').textContent;
  window.__qa.items[1].text+='效果**与中文🦀。\n\n```javascript\nconst x = "你好";\n```\n\n尾段保持连续。';
  window.plaudeUpdate({...window.__qa});await pause(180);
  const fades=document.getAnimations().filter(animation=>animation.id==='delta-fade').map(animation=>{
    const timing=animation.effect.getTiming(),frames=animation.effect.getKeyframes();
    return {easing:timing.easing,fadeMs:timing.duration*frames[1].offset};
  });
  window.__qa.busy=false;window.plaudeUpdate({...window.__qa});await pause(100);
  return {partial,fades,strong:document.querySelector('.assistant-turn strong').textContent,code:document.querySelector('pre code').textContent,final:document.querySelector('.assistant-turn .standard-markdown').textContent};
});
await page.evaluate(()=>{window.__qa.items[1].text=Array.from({length:35},(_,i)=>`第 ${i+1} 段，中文、Typography、🦀以及 **完整 Markdown**。`).join('\n\n');window.plaudeUpdate({...window.__qa});});
await page.waitForFunction(()=>document.querySelector('#transcript-scroll').scrollHeight>1500);
await page.mouse.move(550,300,{label:'inspect transcript scroll boundary'});
await page.mouse.wheel(0,-315,{label:'read earlier transcript content'});
const reading=await page.evaluate(async()=>{
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));await pause(180);
  const el=document.querySelector('#transcript-scroll'),p=document.querySelector('.assistant-turn .standard-markdown p'),range=document.createRange();
  range.selectNodeContents(p);getSelection().removeAllRanges();getSelection().addRange(range);
  const before={top:el.scrollTop,selected:getSelection().toString(),fade:getComputedStyle(document.querySelector('.transcript-bottom-fade')).opacity,jump:!!document.querySelector('.scroll-bottom'),topFade:getComputedStyle(document.querySelector('.transcript-top-fade')).opacity,fadeBottom:getComputedStyle(document.querySelector('.transcript-bottom-fade')).bottom};
  window.__qa.items[1].text+='\n\n新来的流式尾段，不应抢走阅读位置。';window.__qa.busy=true;window.plaudeUpdate({...window.__qa});await pause(250);
  window.__qa.bottomInset=280;window.plaudeUpdate({...window.__qa});await pause(80);
  return {before,after:{top:el.scrollTop,selected:getSelection().toString(),sameParagraph:p===document.querySelector('.assistant-turn .standard-markdown p'),inset:getComputedStyle(document.documentElement).getPropertyValue('--transcript-bottom-inset')}};
});
await page.click('.scroll-bottom');
await page.waitForFunction(()=>{const el=document.querySelector('#transcript-scroll');return el.scrollHeight-el.scrollTop-el.clientHeight<1;});
const jump=await page.evaluate(()=>({distance:document.querySelector('#transcript-scroll').scrollHeight-document.querySelector('#transcript-scroll').scrollTop-document.querySelector('#transcript-scroll').clientHeight,fade:getComputedStyle(document.querySelector('.transcript-bottom-fade')).opacity}));
const reduced=await page.evaluate(async()=>{
  const pause=ms=>new Promise(resolve=>setTimeout(resolve,ms));
  window.__qa.sessionID='reduced-toggle';window.__qa.items[1].text='开始输出。';window.plaudeUpdate({...window.__qa});await pause(80);
  window.__qa.items[1].text+='新内容逐字渐入。**中文🦀和 Markdown**。'.repeat(15);window.plaudeUpdate({...window.__qa});await pause(140);
  const before=document.getAnimations().filter(animation=>animation.id==='delta-fade').length;
  window.__qa.reducedMotion=true;window.__qa.dark=true;window.plaudeUpdate({...window.__qa});await pause(40);
  return {before,after:document.getAnimations().filter(animation=>animation.id==='delta-fade').length,shown:document.querySelector('.assistant-turn .standard-markdown').textContent.length,expected:window.__qa.items[1].text.replaceAll('**','').length};
});
await page.cdp('Emulation.setDeviceMetricsOverride',{width:420,height:580,deviceScaleFactor:1,mobile:false});
const narrow=await page.evaluate(()=>({overflow:document.documentElement.scrollWidth>innerWidth,dark:document.documentElement.dataset.mode,background:getComputedStyle(document.querySelector('.transcript-bottom-fade')).backgroundImage}));
const result={streaming,reading,jump,reduced,narrow};
const checks={bold:streaming.strong==='渐隐效果',fence:streaming.code==='const x = "你好";\n',deltaFade:streaming.fades.length>0&&streaming.fades.every(fade=>Math.abs(fade.fadeMs-400)<.1&&fade.easing==='linear'),readingPosition:reading.before.top===reading.after.top,selection:reading.before.selected===reading.after.selected&&reading.after.sameParagraph,inset:reading.after.inset==='280px',fadeAlignment:reading.before.fadeBottom==='168px'&&reading.before.topFade==='1',jump:jump.distance<1&&jump.fade==='0',reduced:reduced.before>0&&reduced.after===0&&reduced.shown===reduced.expected,narrow:!narrow.overflow};
const fs=await import('node:fs/promises');
await fs.writeFile('Artifacts/viewport-browser-validation.json',JSON.stringify({checks,result},null,2));
console.log(checks);
if(Object.values(checks).some(value=>!value))throw Error('Viewport validation failed');
