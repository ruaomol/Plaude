import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';

const build = new URL('../../../.build/ChatSurface/',import.meta.url);
const read = file=>fs.readFileSync(new URL(file,build),'utf8');
const tint = fs.readFileSync(new URL('../text-selection.css',import.meta.url),'utf8').trim();

test('every packaged document and standalone Bot panel loads the shared text selection style',()=>{
 const pages=fs.readdirSync(build).filter(name=>name.endsWith('.html'));
 assert.ok(pages.includes('index.html')&&pages.includes('bot-chat.html'));
 for(const page of pages){
  const styles=Array.from(read(page).matchAll(/href="plaude-chat:\/\/surface\/([^"]+\.css)"/g),match=>read(match[1]));
  assert.equal(styles.filter(style=>style.includes(tint)).length,1,page);
 }
 for(const sheet of ['bot-voice','bot-operation','bot-appearance','bot-inspector']){
  assert.ok(read(sheet+'.css').includes(tint),sheet);
 }
});

test('reading a selection keeps the same tint as dragging across text',()=>{
 const css=read('chat.css');
 assert.match(css,/::selection\s*\{\s*background-color:\s*var\(--plaude-text-selection\);?\s*\}/);
 assert.match(css,/::highlight\(plaude-reading-selection\)\s*\{\s*background-color:\s*var\(--plaude-text-selection\)/);
});
