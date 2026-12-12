import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
import {codeBlocks} from '../model.mjs';
globalThis.document=parseHTML('<!doctype html><html><body></body></html>').document;
const {renderCodeMarkup}=await import('../../../.build/ChatSurfaceTests/reference-markdown.mjs');
const render=text=>parseHTML(renderCodeMarkup(text)).document;

test('Code uses the shipped Alluvium parser and CDS Prose, including inline parser initialization',()=>{
  const doc=render('## 标题\n\n**粗体**、*斜体*、~~删除~~、`code`\n\n[来源](https://example.com)');
  assert(doc.querySelector('[data-alluvium]'));
  assert(doc.querySelector('[data-cds=Prose][data-prose-font=sans]'));
  assert.equal(doc.querySelector('h3').textContent,'标题');
  for(const tag of ['strong','em','del','code','a'])assert(doc.querySelector(tag),tag);
  assert.equal(doc.querySelector('a').getAttribute('data-link-source'),'https://example.com');
});
test('Code tables retain native scroll wrapper, column alignment and inline content',()=>{
  const doc=render('| 作品 | 说明 |\n| :--- | ---: |\n| **测试** | [详情](https://example.com)<br>第二行 |');
  assert(doc.querySelector('.epitaxy-table-scroll.prose-scroll table'));
  assert.equal(doc.querySelector('th').getAttribute('scope'),'col');
  assert(doc.querySelector('td strong'));assert(doc.querySelector('td a'));assert(doc.querySelector('td br'));
  assert.equal(doc.querySelectorAll('th')[1].style.textAlign,'right');
});
test('Code nested lists and task lists keep hierarchy',()=>{
  const doc=render('- parent\n  - child\n    1. nested\n\n- [x] done\n- [ ] pending\n\n> quote');
  assert(doc.querySelector('ul li ul li ol li'));
  assert.equal(doc.querySelectorAll('input[type=checkbox]').length,2);
  assert(doc.querySelector('blockquote'));
});
test('Code keeps fences literal and model HTML inert',()=>{
  const doc=render('```html\n<script>alert(1)</script>\n```\n\n<img src=x onerror=alert(1)>\n\n![pixel](https://example.com/pixel)');
  assert.match(doc.querySelector('pre').textContent,/<script>alert\(1\)<\/script>/);
  assert.equal(doc.querySelectorAll('script,img,iframe').length,0);
});
test('Code URLs route through the host without native or script navigation',()=>{
  const doc=render('[script](javascript:alert%281%29) [local](/tmp/file.swift)');
  for(const link of doc.querySelectorAll('a'))assert.doesNotMatch(link.getAttribute('href'),/^(?:javascript|file):/);
});
test('Code groups consecutive calls and preserves narration, widgets and questions',()=>{
  const input=[{id:'n1',kind:'assistant'},{id:'s1',kind:'tool'},{id:'s2',kind:'tool'},{id:'n2',kind:'assistant'},{id:'q',kind:'tool',question:true},{id:'w',kind:'tool',widget:{type:'tasks'}},{id:'b',kind:'tool'}];
  const blocks=codeBlocks(input);
  assert.deepEqual(blocks.map(b=>b.items.map(i=>i.id)),[['n1'],['s1','s2'],['n2'],['q'],['w'],['b']]);
  assert.equal(blocks[1].kind,'tools');assert.equal(blocks[4].kind,'item');
});
test('Code thinking visibility does not remove tool or response content',()=>{
  const input=[{id:'t',kind:'thought'},{id:'s',kind:'tool'},{id:'a',kind:'assistant'}];
  assert.deepEqual(codeBlocks(input).flatMap(b=>b.items.map(i=>i.id)),['s','a']);
  assert.deepEqual(codeBlocks(input,'thinking').flatMap(b=>b.items.map(i=>i.id)),['t','s','a']);
});
