import test from 'node:test';
import assert from 'node:assert/strict';
import React from 'react';
import {renderToStaticMarkup} from 'react-dom/server';
import {getIntl} from '../localization.mjs';
import {formatDesktopMessage,createDesktopIntl} from '../desktop-message.mjs';
const render=(locale,message,values)=>renderToStaticMarkup(React.createElement(React.Fragment,null,formatDesktopMessage(getIntl(locale),{defaultMessage:message},values)));
const sort='<muted>Sort ·</muted> {label}';
const muted=chunks=>React.createElement('span',{className:'text-muted-as-secondary'},chunks);

test('actual desktop Sort rich-text message renders its muted node in Chinese, English and Japanese',()=>{
 for(const [locale,label,prefix] of [['zh-CN','名称','排序 ·'],['en-US','Name','Sort ·'],['ja-JP','名前','並べ替え ·']]){
  const markup=render(locale,sort,{label,muted});
  assert.equal(markup,`<span class="text-muted-as-secondary">${prefix}</span> ${label}`);
  assert.doesNotMatch(markup,/<\/?muted>|&lt;\/?muted/);
 }
});

test('interpolated labels remain escaped text and cannot introduce message tags or HTML',()=>{
 let calls=0;
 const label='<muted>user label</muted><img src=x onerror="alert(1)"> & {label}';
 const markup=render('en-US',sort,{label,muted:chunks=>{calls++;return muted(chunks);}});
 assert.equal(calls,1);
 assert.match(markup,/&lt;muted&gt;user label&lt;\/muted&gt;/);
 assert.match(markup,/&lt;img src=x onerror=&quot;alert\(1\)&quot;&gt; &amp; \{label\}/);
 assert.doesNotMatch(markup,/<img|onerror="/);
});

test('nested static formatting and React-valued placeholders retain nodes',()=>{
 const markup=render('en-US','<muted>Choose <strong>{label}</strong></muted>',{muted,strong:chunks=>React.createElement('strong',null,chunks),label:React.createElement('em',null,'A & B')});
 assert.equal(markup,'<span class="text-muted-as-secondary">Choose <strong><em>A &amp; B</em></strong></span>');
});

test('plain messages, plural counts and unknown static tags keep readable text',()=>{
 assert.equal(render('zh-CN','View {title}',{title:'A < B'}),'查看A &lt; B');
 assert.equal(render('en-US','{count, plural, one {# step} other {# steps}}',{count:2}),'2 steps');
 assert.equal(render('en-US','<unknown>Visible text</unknown>',{}),'Visible text');
});


test('direct desktop intl calls share rich text handling while plain strings retain their type',()=>{
 for(const locale of ['zh-CN','en-US']) {
  const intl=createDesktopIntl(getIntl(locale));
  const plain=intl.formatMessage({defaultMessage:'View {title}'},{title:'<muted>A & B</muted>'});
  assert.equal(typeof plain,'string');
  const markup=renderToStaticMarkup(React.createElement(React.Fragment,null,intl.formatMessage({defaultMessage:sort},{label:'<script>literal</script>',muted})));
  assert.doesNotMatch(markup,/<\/?muted>|&lt;\/?muted|<script>/);
  assert.match(markup,/&lt;script&gt;literal&lt;\/script&gt;/);
  assert.equal(renderToStaticMarkup(React.createElement(React.Fragment,null,intl.formatMessage({defaultMessage:'<unknown>Readable</unknown>'}))), 'Readable');
 }
});
test('date-grouped artifact lists have the original locale formatting ports',()=>{
 for(const locale of ['zh-CN','en-US','ja-JP']){
  const adapter=createDesktopIntl(getIntl(locale)),date=new Date(2026,10,15,14,30);
  assert.equal(adapter.formatDate(date,{month:'long',year:'numeric'}),new Intl.DateTimeFormat(locale,{month:'long',year:'numeric'}).format(date));
  assert.equal(adapter.formatNumber(12000),new Intl.NumberFormat(locale).format(12000));
  assert.ok(adapter.formatTime(date));assert.equal(adapter.formatDateToParts(date,{month:'long'}).some(p=>p.type==='month'),true);
 }
});
