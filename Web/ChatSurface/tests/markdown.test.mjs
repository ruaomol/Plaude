import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
// The shipped parser decodes entities through a DOM element at module load.
// Give the Node harness a real DOM; production continues using WebKit's DOM.
globalThis.document=parseHTML('<!doctype html><html><body></body></html>').document;
const {renderReferenceMarkup:render}=await import('../../../.build/ChatSurfaceTests/reference-markdown.mjs');

test('production reference parser renders response structure and GFM',()=>{
  const html=render('# 标题\n\n**加粗**、*斜体*、`code`\n\n| A | B |\n| --- | --- |\n| 1 | 2 |\n\n- one\n- two\n\nhttps://example.com');
  for(const tag of ['h1','strong','em','code','table','thead','tbody','ul','li'])assert.match(html,new RegExp('<'+tag+'[ >]'));
  assert.match(html,/data-link-source="https:\/\/example.com"/);
});

test('reference human dialect preserves user Markdown instead of response formatting',()=>{
  const html=render('**原文**\n\n第二段 https://example.com\n`file.swift`',{human:true});
  assert.match(html,/\*\*原文\*\*/);
  assert.doesNotMatch(html,/<strong/);
  assert.match(html,/<a[^>]+href="https:\/\/example.com\/?"/);
  assert.match(html,/<code[^>]+dir="ltr"/);
  assert.match(html,/whitespace-pre-wrap/);
});

test('reference fenced code stays inert and model images do not load remotely',()=>{
  const html=render('```html\n<script>alert(1)</script>\n```\n\n<script>alert(2)</script>\n\n![private](https://example.com/pixel)');
  assert.match(html,/data-testid="code-block-copy"/);
  assert.match(html,/&lt;script&gt;alert\(1\)&lt;\/script&gt;/);
  assert.doesNotMatch(html,/<script|<img/);
});

test('thoughts share original paragraph and link parsing without response typography',()=>{
  const html=render('Read https://github.com.\n\nNext paragraph.',{thought:true});
  assert.match(html,/<a/);
  assert.equal((html.match(/<p[ >]/g)||[]).length,2);
  assert.doesNotMatch(html,/font-claude-response-body/);
});

test('table cell HTML breaks become real line breaks without executing HTML',()=>{
  const html=render('| A | B |\n| --- | --- |\n| first<br>second | <img src=x onerror=alert(1)> |');
  assert.match(html,/first<br\/?>(?:<\/[^>]+>)*second/);
  assert.doesNotMatch(html,/<img|onerror="/);
});

test('original inline color chips exclude issue references',()=>{
  const html=render('Color #D97757 and `#AABBCC`. PR #aabbcc.');
  assert.match(html,/background-color:#D97757/);
  assert.match(html,/background-color:#AABBCC/);
  assert.doesNotMatch(html,/background-color:#aabbcc/);
});

test('RTL paragraph direction ignores leading code and code stays LTR',()=>{
  const html=render('`code` שלום עולם');
  assert.match(html,/<p[^>]+dir="rtl"/);
  assert.match(html,/<code[^>]+dir="ltr"/);
});

test('links cannot turn model URLs into native or script navigation',()=>{
  const html=render('[bad](javascript:alert%281%29) [native](file:///tmp/private)');
  assert.doesNotMatch(html,/href="(?:javascript:|file:)/);
});

test('unknown code languages preserve literal contents and trailing normalization',()=>{
  const html=render('```unknown\nline one\r\nline two\n```');
  const {document}=parseHTML(html);
  assert.equal(document.querySelector('pre code').textContent,'line one\nline two');
});

test('nested lists retain hierarchy and compact original list rendering',()=>{
  const html=render('- parent\n  - child\n    1. nested\n\n> quote\n>\n> second');
  const {document}=parseHTML(html);
  assert(document.querySelector('ul li ul li ol li'));
  assert.equal(document.querySelectorAll('blockquote p').length,2);
});
