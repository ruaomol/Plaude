import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import {createRequire} from 'node:module';
import {build} from 'esbuild';
import {parseHTML} from 'linkedom';
import {catalogIconIdentity} from '../catalog-icon-model.mjs';
import {isPublicEdition,omitInspirationSurfaces} from '../public-edition.mjs';

// Exercise the actual extracted desktop components. The standard check builds
// these reviewed source slices first; no cards, promo or layout are mocked.
const base=path.resolve(import.meta.dirname,'..'),generated=path.resolve(base,'../../.build/ReferenceCache/desktop-5.11492.5');
const aliases={
 '@desktop/ui':'shared-frame-OqIZuVXu.js','@desktop/directory-card':'c3c3eda79-YiQR80pT.js',
 '@desktop/directory':'c86c18ff2-abce0ZzK.js','@desktop/discover-promo':'ccea1f474-D9tnpfvl.js',
 '@desktop/integration-layout':'shared-19-CuJAfC_8.js','@desktop/integration-description':'cae01a6fc-DybK7nSo.js',
 '@desktop/connector-detail':'cc141fa17-j8V20UOw.js',
 '@desktop/library-toolbar':'c25fac51d-CPmF0erC.js','@desktop/directory-filter':'cfd5b0526-DZp76qCA.js',
 '@desktop/creative-flipbook':'cc8fbca95-Chi07ilU.js',
};
const publicEdition=isPublicEdition(path.resolve(base,'../../Resources'));
const result=await build({absWorkingDir:base,plugins:publicEdition?[omitInspirationSurfaces(base)]:[],stdin:{contents:`
 import React from 'react';
 import {renderToStaticMarkup} from 'react-dom/server';
 import {Provider,Button} from '@desktop/ui';
 import {IntegrationDirectory,IntegrationDetail} from './customization-integrations.jsx';
 import {Customization} from './customization.jsx';
 import {NativeDesktop} from './desktop-host.jsx';
 import {setInterfaceLocale} from './localization.mjs';
 export function render(snapshot,detail=false,full=false){
  setInterfaceLocale(snapshot.locale||'zh-CN');
  const control=entry=><Button>Add</Button>;
  return renderToStaticMarkup(<Provider platform="desktop" mode="light" font="anthropic" experimental={{fizzyLake:{parts:['color']}}}><NativeDesktop.Provider value={{snapshot,action:()=>{}}}>{full?<Customization snapshot={snapshot} action={()=>{}}/>:detail?<IntegrationDetail snapshot={snapshot} action={()=>{}} control={control}/>:<IntegrationDirectory snapshot={snapshot} action={()=>{}} control={control}/>}</NativeDesktop.Provider></Provider>);
 }`,resolveDir:base,sourcefile:'integration-components-entry.jsx',loader:'jsx'},alias:Object.fromEntries(Object.entries(aliases).map(([name,file])=>[name,path.join(generated,file)])),bundle:true,write:false,platform:'node',format:'cjs'});
const compiled={exports:{}};
new Function('module','exports','require',result.outputFiles[0].text)(compiled,compiled.exports,createRequire(import.meta.url));
const render=(snapshot,detail=false,full=false)=>parseHTML(compiled.exports.render(snapshot,detail,full)).document;
const entry={id:'native-a',name:'Native plugin',description:'Actual native catalogue summary',provider:'Pi',installed:false,canInstall:true};
const snapshot=(item=entry)=>({locale:'zh-CN',tab:'插件',discover:true,sessionID:'native-fixture',query:'',entries:[item],discovery:{banners:[{id:'native-feature',title:'Native feature',description:'A long native summary with <literal> text.\nSecond line.\nThird line remains in the original paragraph.',label:'Pi',entryIDs:[item.id]}]}});
const disabled=button=>button.hasAttribute('disabled')||button.getAttribute('aria-disabled')==='true';

test('actual plugin promo accepts its native string summary and exposes Add or Added accurately',()=>{
 const document=render(snapshot()),promo=document.querySelector('[data-testid="discover-promo"]');
 assert.ok(promo);
 if(publicEdition)assert.match(promo.querySelector('.catalog-promo-art img').getAttribute('src'),/plugins\.svg$/);
 assert.match(promo.querySelector('p').textContent,/A long native summary with <literal> text/);
 assert.equal(promo.querySelector('literal'),null);
 assert.doesNotMatch(promo.textContent,/\[object Object\]/);
 const add=promo.querySelector('button');
 assert.equal(add.textContent,'添加');assert.equal(disabled(add),false);
 const installed=render(snapshot({...entry,installed:true})).querySelector('[data-testid="discover-promo"] button');
 assert.equal(installed.textContent,'已添加');assert.equal(disabled(installed),true);
 const blocked=render({...snapshot(),busy:true}).querySelector('[data-testid="discover-promo"] button');
 assert.equal(disabled(blocked),true);
});

test('actual connector card shows one publisher and hides its generic connector kind',()=>{
 const document=render({locale:'zh-CN',tab:'连接器',discover:true,sessionID:'native-fixture',query:'',entries:[entry],discovery:{groups:[{id:'http',title:'http',entryIDs:[entry.id]}]}});
 const card=document.querySelector('[data-customization-card]');
 assert.equal((card.textContent.match(/Pi/g)||[]).length,1);
 assert.doesNotMatch(card.textContent,/Connector|连接器/);
 assert.match(document.querySelector('[data-customization-section="http"]').textContent,/HTTP/);
});

test('actual detail omits empty settings while preserving structured native metadata',()=>{
 const document=render({...snapshot(),detail:{id:entry.id,kind:'plugin',entry,notice:'Native runtime state requires reconnection',tools:[],skills:[],revision:'native-r1',settings:[
  {name:'args',value:[]},{name:'path',value:''},{name:'repository',value:'native-owner/native-repo'},
  {name:'revision',value:'native-ref'},{name:'capabilities',value:{commands:['native-command'],enabled:true}},
 ]}},true);
 const metadata=[...document.querySelectorAll('aside h3')].map(node=>node.textContent);
 assert.ok(metadata.includes('源码仓库'));assert.ok(metadata.includes('固定版本'));
 assert.equal(document.querySelector('[data-integration-detail] p[role="status"]').textContent,'Native runtime state requires reconnection');
 assert.ok(!metadata.includes('参数'));assert.ok(!metadata.includes('安装位置'));
 assert.match(document.querySelector('aside').textContent,/native-command/);
 assert.doesNotMatch(document.body?.textContent||document.toString(),/\[object Object\]/);
});


test('actual connector detail respects native configuration ownership while retaining testing',()=>{
 const detailEntry={...entry,installed:true,canConfigure:false};
 const state={...snapshot(detailEntry),tab:'连接器',detail:{id:entry.id,kind:'connector',entry:detailEntry,tools:[],skills:[],settings:[],revision:'native-r1'}};
 const owned=[...render(state,true).querySelectorAll('button')];
 assert.equal(owned.some(button=>button.textContent==='配置'),false);
 assert.equal(disabled(owned.find(button=>button.textContent==='测试连接')),false);
 const writable={...state,detail:{...state.detail,entry:{...detailEntry,canConfigure:true}}};
 assert.equal(disabled([...render(writable,true).querySelectorAll('button')].find(button=>button.textContent==='配置')),false);
 assert.equal(disabled([...render({...writable,busy:true},true).querySelectorAll('button')].find(button=>button.textContent==='配置')),true);
});


test('actual en-US customization tabs and installed plugin promo translate native dynamic labels',()=>{
 const document=render({...snapshot({...entry,installed:true}),locale:'en-US'},false,true);
 assert.deepEqual([...document.querySelectorAll('.customization-tabs button')].map(button=>button.textContent),['Skills','Connectors','Plugins']);
 const added=document.querySelector('[data-testid="discover-promo"] button');
 assert.equal(added.textContent,'Added');
 assert.equal(disabled(added),true);
 assert.doesNotMatch(document.querySelector('.customization-toolbar').textContent,/插件|连接器/);
});

const skillSubjects=[
 ['aihot','news'],['airtable','table'],['himalaya','mail'],['notion','notebook'],['songsee','wave'],
 ['agent-merge-conflict-arbiter','branch'],['antigravity-cli','rocket'],['blackbox','code'],
 ['dynamic-workflow','workflow'],['honcho','memory'],
];
const skillEntries=skillSubjects.map(([name])=>({
 id:'official/development/'+name,name,description:'Native description for '+name+' with <literal> text.',
 source:'official',provider:'Pi',author:'Native publisher',installed:false,
}));

for(const discover of [false,true]){
 test('actual '+(discover?'discovered':'installed')+' Skills cards use distinct hand-drawn subjects and preserve native content and controls',()=>{
  const items=skillEntries.map(item=>discover?item:{...item,id:'/local/skills/'+item.name+'/SKILL.md',installed:true});
  const document=render({locale:'zh-CN',tab:'Skills',discover,sessionID:'skill-artwork-fixture',query:'',source:'all',
   page:1,pages:1,canTrial:true,busy:false,skills:items,installedSkills:items,grouped:false},false,true);
  const cards=[...document.querySelectorAll('[data-customization-card]')];
  assert.equal(cards.length,items.length);
  assert.deepEqual(cards.map(card=>card.querySelector('[data-icon-subject]')?.getAttribute('data-icon-subject')),skillSubjects.map(([,subject])=>subject));
  assert.equal(new Set(cards.map(card=>card.querySelector('[data-icon-subject]')?.getAttribute('data-icon-subject'))).size,items.length);
  for(const [index,card] of cards.entries()){
   const item=items[index];
   assert.equal(card.getAttribute('data-customization-card'),item.id);
   assert.equal(card.querySelector('.customization-card-name').textContent,item.name);
   assert.ok(card.textContent.includes(item.description));
   assert.equal(card.querySelector('literal'),null);
   if(discover){
    const trial=card.querySelector('button[aria-label="试用 '+item.name+'"]');
    const add=card.querySelector('button[aria-label="添加 '+item.name+'"]');
    assert.ok(trial);assert.ok(add);assert.equal(disabled(trial),false);assert.equal(disabled(add),false);
   }else{
    assert.ok(card.querySelector('button[aria-label="'+item.name+' 更多选项"]'));
    assert.equal(card.querySelector('button[aria-label="添加 '+item.name+'"]'),null);
   }
  }
 });
}

test('a skill keeps the same drawing and wash across installed paths, discovery identifiers and plugin namespaces',()=>{
 for(const name of [...skillSubjects.map(([name])=>name),'unique-study']){
  const discovered=catalogIconIdentity({id:'official/development/'+name,name},'skill');
  const installed=catalogIconIdentity({id:'/Users/local/skills/'+name+'/SKILL.md',name,description:'A changed local summary'},'skill');
  const namespaced=catalogIconIdentity({id:'/runtime/plugins/sample/skills/'+name+'/SKILL.md',name:'sample:'+name,provider:'Different publisher'},'skill');
  assert.deepEqual(installed,discovered,name+' changes after installation');
  assert.deepEqual(namespaced,discovered,name+' changes under plugin namespace');
 }
 assert.deepEqual(catalogIconIdentity({name:'unique_study'},'skill'),catalogIconIdentity({name:'unique study'},'skill'));
});
