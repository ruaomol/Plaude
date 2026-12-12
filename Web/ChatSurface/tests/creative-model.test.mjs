import test from 'node:test';
import assert from 'node:assert/strict';
import {filterCreative,creativeMedia,creativeText} from '../creative-model.mjs';
const entries=[{id:'mg:09-bauhaus',family:'mg',category:'styles',title:{zh:'几何构成',en:'Geometric Bauhaus'},categoryTitle:{zh:'MG 风格',en:'MG Styles'},styleKey:'09-bauhaus'},{id:'shotcraft:card-stack',family:'shotcraft',category:'ui-entrance',title:{zh:'卡片堆叠',en:'Card Stack'},cardName:'card-stack',categoryTitle:{zh:'界面登场',en:'UI Entrance'}},{id:'remocn:soft-blur-in',family:'remocn',category:'remocn-typography',title:{zh:'柔焦文字入场',en:'Soft Blur In'},description:{zh:'字符逐个显现',en:'Characters reveal with blur'},cardName:'soft-blur-in',styleKey:'soft-blur-in',categoryTitle:{zh:'文字动效',en:'Typography'}}];
test('effect search resolves Chinese titles, exact card names and English with combined filters',()=>{
 assert.deepEqual(filterCreative(entries,{query:'BAUHAUS 几何'}).map(e=>e.id),['mg:09-bauhaus']);
 assert.equal(filterCreative(entries,{query:'card-stack',family:'mg'}).length,0);
 assert.equal(filterCreative(entries,{query:'卡片',category:'ui-entrance'}).length,1);
 assert.equal(creativeText(entries[0].title,'en-US'),'Geometric Bauhaus');
 assert.deepEqual(filterCreative(entries,{query:'文字 blur',family:'remocn',category:'remocn-typography'}).map(entry=>entry.id),['remocn:soft-blur-in']);
 assert.equal(filterCreative(entries,{family:'shotcraft',category:'remocn-typography'}).length,0,'Remocn categories cannot accidentally filter another source');
});
test('preview projection admits only packaged media; rejects external urls, script and traversal',()=>{
 assert.equal(creativeMedia('media/mg/09-bauhaus.mp4'),'plaude-chat://creative/media/mg/09-bauhaus.mp4');
 assert.equal(creativeMedia('media/remocn/soft-blur-in-hd.mp4'),'plaude-chat://creative/media/remocn/soft-blur-in-hd.mp4');
 assert.equal(creativeMedia('posters/remocn/soft-blur-in.jpg'),'plaude-chat://creative/posters/remocn/soft-blur-in.jpg');
 for(const path of ['https://example.com/v.mp4','media/mg/../../../secrets.png','media/mg/x.html','posters/mg/a.svg','media/foo/a.mp4','media/mg/a.mp4?x=1'])assert.equal(creativeMedia(path),undefined);
});
