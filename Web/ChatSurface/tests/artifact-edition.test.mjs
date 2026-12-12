import test from 'node:test';
import assert from 'node:assert/strict';
import path from 'node:path';
import {createRequire} from 'node:module';
import {build} from 'esbuild';
import {parseHTML} from 'linkedom';
import {omitInspirationSurfaces} from '../public-edition.mjs';

const base=path.resolve(import.meta.dirname,'..'),generated=path.resolve(base,'../../.build/ReferenceCache/desktop-5.11492.5');
const aliases={
 ui:'shared-frame-OqIZuVXu.js',sidebar:'shared-18-BODM8r1p.js',artifacts:'c230724a2-B_vKOaFr.js',
 'artifact-empty':'cc4cd7497-DvktXPWb.js','artwork-grain':'c6d7d9bc6-CDoFqHKR.js',slider:'c2d9b9a76-BcGee88C.js',
 'creative-flipbook':'cc8fbca95-Chi07ilU.js','gallery-tokens':'shared-9-D9vZBbBO.js','discover-promo':'ccea1f474-D9tnpfvl.js',
};
const result=await build({absWorkingDir:base,plugins:[omitInspirationSurfaces(base)],metafile:true,stdin:{contents:`
 import React from 'react';
 import {renderToStaticMarkup} from 'react-dom/server';
 import {Provider} from '@desktop/ui';
 import {Artifacts} from './desktop-artifacts.jsx';
 import {NativeDesktop} from './desktop-host.jsx';
 import {setInterfaceLocale} from './localization.mjs';
 export function render(snapshot){
  const action=()=>{};
  setInterfaceLocale(snapshot.locale);
  return renderToStaticMarkup(<Provider platform="desktop" mode="light" font="anthropic"><NativeDesktop.Provider value={{snapshot,action}}><Artifacts snapshot={snapshot} action={action}/></NativeDesktop.Provider></Provider>);
 }`,resolveDir:base,loader:'jsx'},alias:Object.fromEntries(Object.entries(aliases).map(([name,file])=>['@desktop/'+name,path.join(generated,file)])),bundle:true,write:false,platform:'node',format:'cjs'});
const compiled={exports:{}};
new Function('module','exports','require',result.outputFiles[0].text)(compiled,compiled.exports,createRequire(import.meta.url));
const render=changes=>parseHTML(compiled.exports.render({locale:'zh-CN',artifactKinds:[{id:'docs',title:'文档'},{id:'slides',title:'幻灯片'},{id:'design',title:'设计'}],files:[],...changes})).document;

test('public renderer graph needs neither gallery nor vendored pack sources',()=>{
 const paths=Object.keys(result.metafile.inputs);
 assert.ok(paths.includes('public-artifact-ports.mjs'));
 assert.ok(!paths.some(p=>/creative-(gallery|hero|player)\.jsx|prompt-gallery\.jsx|Reference\/(CreativeArt|PromptLibrary)\//.test(p)));
});
const tabs=d=>[...d.querySelectorAll('[role=tab]')].map(n=>n.textContent);
test('public artifact gallery without packs has just My artifacts and the real creation controls',()=>{
 const d=render({inspirationAvailable:false});
 assert.deepEqual(tabs(d),['我的产物']);
 assert.equal(d.querySelector('[role=alert]'),null);
 assert.equal(d.querySelectorAll('.artifact-category').length,3);
 assert.ok([...d.querySelectorAll('button')].some(n=>n.textContent.includes('新建产物')));
 assert.ok(d.querySelector('[aria-label="搜索产物"]'));
});
test('public edition ignores leftover packs, not files or file errors',()=>{
 const snapshot={inspirationAvailable:false,creativeLibrary:{error:'motion-error'},promptLibrary:{error:'prompt-error'},
  files:[{id:'f',revision:'1',title:'fixture.md',kind:'Markdown',typeSlug:'pages',updatedAt:10000}]};
 const d=render(snapshot);
 assert.deepEqual(tabs(d),['我的产物']);
 assert.match(d.querySelector('.desktop-artifact-gallery').textContent,/fixture\.md/);
 assert.equal(d.querySelector('[role=alert]'),null);
 assert.equal(render({...snapshot,error:'file-error'}).querySelector('[role=alert]').textContent,'file-error');
});
test('full and legacy snapshots retain both inspiration views and diagnostics',()=>{
 for(const options of [{},{inspirationAvailable:true}]){
  const d=render({...options,creativeLibrary:{error:'motion-error'}});
  assert.deepEqual(tabs(d),['我的产物','动态灵感','静帧灵感']);
  assert.equal(d.querySelector('[role=alert]').textContent,'motion-error');
 }
});

