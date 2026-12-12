import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {intl,resolveCDSLabel,getIntl} from '../localization.mjs';
import {toolStatusMessage} from '../model.mjs';
test('original deletion and separate CDS labels both use Simplified Chinese',()=>{
 for(const [message,expected] of [['Delete chat','删除对话'],['Delete task','删除任务'],['Are you sure you want to delete this chat?','确定要删除这段对话吗？'],['Delete','删除']])assert.equal(intl.formatMessage({defaultMessage:message}),expected);
 assert.equal(resolveCDSLabel('cancel','Cancel'),'取消');assert.equal(resolveCDSLabel('close','Close'),'关闭');
});
test('Chinese timeline counts and interpolated file titles retain their values',()=>{
 assert.equal(intl.formatMessage({defaultMessage:'{count, plural, one {# step} other {# steps}}'},{count:36}),'36 个步骤');
 assert.equal(intl.formatMessage({defaultMessage:'View {title}'},{title:'my-file.html'}),'查看my-file.html');
});
test('all imported original renderer messages have a Chinese translation',()=>{
 const report=JSON.parse(fs.readFileSync(new URL('../../../Artifacts/rea/localization-coverage.json',import.meta.url)));assert.deepEqual(report.missing,[]);assert.ok(report.messages.length>=32);
});
test('current activity and source summaries preserve Chinese, English and Japanese wording',()=>{
 for(const [locale,writing,read] of [['zh-CN','正在撰写…','正在读取 source.swift…'],['en-US','Writing…','Reading source.swift…'],['ja-JP','作成中…','source.swift を読み取り中…']]){
   const catalog=getIntl(locale),message=toolStatusMessage({toolName:'read_file',subject:'source.swift'});
   assert.equal(catalog.formatMessage({defaultMessage:'Writing…'}),writing);
   assert.equal(catalog.formatMessage(message,message.values),read);
 }
 assert.equal(intl.formatMessage({defaultMessage:'Thought for {seconds}s'},{seconds:8}),'已思考 8 秒');
 assert.equal(intl.formatMessage({defaultMessage:'Read {count} files'},{count:2}),'读取了 2 个文件');
 assert.equal(toolStatusMessage({toolName:'web_search'}).defaultMessage,'Searching the web…');
 assert.equal(toolStatusMessage({toolName:'terminal'}).defaultMessage,'Running a command…');
 assert.equal(toolStatusMessage({toolName:'memory',memoryAction:'view'}).defaultMessage,'Reading memory…');
});
test('shared interface controls follow hot-switched locale without touching user content',async()=>{
 const {ui,setInterfaceLocale,subscribeLocale}=await import('../localization.mjs');let changes=0;
 const original=globalThis.document,root={lang:'zh-Hans',dataset:{cjkOrder:'zh-hans'}};
 globalThis.document={documentElement:root};
 const stop=subscribeLocale(()=>changes++);
 try {
  setInterfaceLocale('zh-CN');assert.equal(root.dataset.cjkOrder,'zh-hans');assert.equal(changes,0);
  for(const [locale,settings,newChat,cjkOrder] of [['en-US','Settings','New chat',undefined],['ja-JP','設定','新しいチャット','ja'],['zh-CN','设置','新对话','zh-hans']]){
   setInterfaceLocale(locale);assert.equal(ui('设置'),settings);assert.equal(ui('新对话'),newChat);
   assert.equal(root.lang,locale);assert.equal(root.dataset.cjkOrder,cjkOrder);
   const counts=ui('显示 {shown} / {total} 项技能。',{shown:5,total:12});assert.ok(counts.includes('5')&&counts.includes('12'));assert.ok(!counts.includes('{'));
   assert.equal(ui('user-generated-file.swift'),'user-generated-file.swift');
  }
  assert.equal(changes,3);
 } finally {stop();if(original)globalThis.document=original;else delete globalThis.document;setInterfaceLocale('zh-CN');}
});
test('About Pi is the only product link in the account menu',()=>{
 const sidebar=fs.readFileSync(new URL('../sidebar.jsx',import.meta.url),'utf8');
 const line=sidebar.split('\n').find(line=>line.includes("action('pi')"));
 assert.ok(line?.includes('ArrowOutSquare')&&line.includes('关于 Pi'));
 assert.ok(!sidebar.includes("action('about')"));
 for(const locale of ['zh-CN','en-US','ja-JP']){
  const translated=getIntl(locale).formatMessage({defaultMessage:'关于 Pi'});
  if(locale==='zh-CN')assert.equal(translated,'关于 Pi');else assert.notEqual(translated,'关于 Pi');
 }
});
