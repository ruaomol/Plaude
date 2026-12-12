import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
globalThis.document=parseHTML('<!doctype html><html><body></body></html>').document;
const {renderBotMarkup,renderOperationalMessage}=await import('../../../.build/ChatSurfaceTests/reference-markdown.mjs');

test('the original coworker message hosts one safe rich renderer with inline peers and folded results',()=>{
 const html=renderBotMarkup('你好，我是 Plaude。\n\n和小橙一起完成。\n\n| 项目 | 结果 |\n| --- | --- |\n| 键盘 | 支持 |\n\n```js\nconst alarm = new Date();\n```');
 const {document}=parseHTML(html);
 assert.equal(document.querySelectorAll('.sand-message[data-role=assistant]').length,1);
 assert.equal(document.querySelectorAll('.sand-message-prose p').length,2);
 assert.equal(document.querySelectorAll('.bot-mention').length,1);
 const mention=document.querySelector('.bot-mention');
 assert.equal(mention.textContent,'@小橙');
 assert.equal(mention.dataset.botId,'peer');
 assert.ok(mention.classList.contains('bot-mention-inline'));
 assert.equal(mention.querySelector('svg,.bot-avatar'),null);
 assert.ok(mention.getAttribute('style').includes('--bot-tint:#C6613F'));
 assert.ok(document.querySelector('.bot-table-result table'));assert.ok(document.querySelector('.bot-code-result pre'));
 assert.equal(document.querySelector('.bot-prose-bubble'),null);
});

test('a system operation keeps its stable message ID and renders a localized neutral bubble without user controls',()=>{
 const {document}=parseHTML(renderOperationalMessage('Review **the notes**.','en-US'));
 const row=document.querySelector('[data-message-id=native-input]');
 assert.equal(row.dataset.botOperationalOrigin,'voice_work');
 assert.equal(row.getAttribute('aria-label'),'System');
 assert.equal(row.querySelector('.operational-message-label').textContent,'System');
 assert.equal(row.querySelector('.operational-message-bubble p').textContent,'Review **the notes**.');
 assert.equal(row.querySelector('button'),null);
 assert.equal(row.classList.contains('user-message'),false);
});
