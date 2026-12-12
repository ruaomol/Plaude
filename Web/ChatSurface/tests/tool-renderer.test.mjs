import test from 'node:test';
import assert from 'node:assert/strict';
import {parseHTML} from 'linkedom';
globalThis.document=parseHTML('<html><body></body></html>').document;
const {renderToolSections}=await import('../../../.build/ChatSurfaceTests/reference-markdown.mjs');

test('tool result is literal code rather than response prose or inline Markdown',()=>{
  const text='✅ patch completed for\n`/Users/example/Identity.md`\n**Files:** <script>literal</script>\n```json\n{"a":1}\n```';
  const {document}=parseHTML(renderToolSections([{id:'response',title:'Response',text}]));
  assert.equal(document.querySelector('code').textContent,text);
  assert.equal(document.querySelectorAll('script,strong,.font-claude-response-body,.reference-prose-host').length,0);
  assert.equal(document.querySelector('p').textContent,'Response');
});
test('native ANSI spans preserve text while rendering supplied terminal colors',()=>{
  const {document}=parseHTML(renderToolSections([{id:'response',title:'Response',text:'before \x1b[31mred\x1b[0m after'}]));
  assert.equal(document.querySelector('pre code').textContent,'before red after');
  assert.equal(document.querySelector('code span').getAttribute('style'),'color:#c82829');
});
test('long output is retained rather than silently cut at the old host limit',()=>{
  const text='read-only output\n'.repeat(5000)+'VISIBLE_TAIL';
  const {document}=parseHTML(renderToolSections([{id:'response',title:'Response',text}]));
  assert.equal(document.querySelector('code').textContent,text);
});
