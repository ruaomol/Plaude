import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import {parseHTML} from 'linkedom';
import {createParser} from '@openuidev/lang-core';
import {splitIntelligentContent,safeUIState} from '../intelligent-ui/protocol.mjs';
import {verifyIntelligentSource} from '../intelligent-ui/build.mjs';
globalThis.document??=parseHTML('<!doctype html><html><body></body></html>').document;
const {library,promptOptions}=await import('../../../.build/ChatSurfaceTests/intelligent-library.mjs');

test('only explicit top-level assistant fences enter the interactive renderer',()=>{
  const source='Before **bold**.\n\n```openui\nroot = Col([Text("hello")])\n```\n\nAfter.\n\n```js\nconst text = "openui";\n```';
  const parts=splitIntelligentContent(source);
  assert.deepEqual(parts.map(x=>x.kind),['markdown','intelligent','markdown']);
  assert.equal(parts[1].program,'root = Col([Text("hello")])');
  assert.equal(parts[1].closed,true);assert.match(parts[2].text,/```js/);
  for(const text of ['> ```openui\n> root = Col([])\n> ```','    ```openui\n    root = Col([])\n    ```','````text\n```openui\nroot = Col([])\n```\n````','```OpenUI\nroot = Col([])\n```'])assert.equal(splitIntelligentContent(text).filter(x=>x.kind==='intelligent').length,0);
});
test('CRLF, tilde fences, multiple blocks and interrupted streams preserve identity',()=>{
  const text='~~~openui-lang\r\nroot = Col([])\r\n~~~\r\n\r\n```openui\nroot = Card([])';
  const blocks=splitIntelligentContent(text,true).filter(x=>x.kind==='intelligent');
  assert.deepEqual(blocks.map(x=>[x.index,x.program,x.closed]),[[0,'root = Col([])',true],[1,'root = Card([])',false]]);
  for(const suffix of ['```','```o','```open','```openui','```openui-lan'])assert.doesNotMatch(splitIntelligentContent('Normal prose\n'+suffix,true).map(x=>x.text||'').join(''),/```/);
  assert.equal(splitIntelligentContent('```openui\nroot = Col([])',false)[0].closed,false);
});
test('one upstream library supplies the shipped component and function schemas',()=>{
  assert.equal(verifyIntelligentSource().commit,'03213439358bf3408ad61a46ec9e3230c5572e48');
  for(const name of ['Col','Card','Slider','Button','Checkbox','Chart','Table','Svg','Path','Map','MapMarker','Code','Markdown','Math'])assert(library.components[name],name);
  for(const name of ['HtmlView','YouTube','SearchImage'])assert.equal(library.components[name],undefined);
  for(const name of ['Range','Payment','Allocate','GroupBy','Format','Toggle'])assert(library.functions[name],name);
  const prompt=fs.readFileSync(new URL('../../../Resources/RuntimeBridge/intelligent-ui-guide.txt',import.meta.url),'utf8');
  assert.equal(prompt.trimEnd(),library.prompt(promptOptions));assert.match(prompt,/```openui/);
});
test('adapted programs parse through the actual OpenUI 1.0 parser',()=>{
  const parser=createParser(library.toJSONSchema());
  for(const program of [
    'root = Card([Slider($n, 0, 100, 1, "Count"), Text(@Format($n * 2, "number", 0)), Button("Reset", @Reset($n), "outline")])\n$n = 5',
    'root = Col([Svg([Circle($x, 50, 10, "chart1")], "0 0 100 100"), Slider($x, 0, 100), Chart("bar", [{name:"A",value:2},{name:"B",value:4}], "name", ["value"])])\n$x = 10',
    'root = Map([MapMarker("West Lake", 30.24, 120.14)], true, $place)\n$place = "West Lake"',
  ]){
    const result=parser.parse(program);assert(result.root);assert.equal(result.meta.incomplete,false);assert.deepEqual(result.meta.unresolved,[]);assert.deepEqual(result.meta.errors,[]);
  }
  const errors=parser.parse('root = Col([HtmlView("<script>bad()</script>")])').meta.errors;
  assert(errors.some(e=>e.code==='unknown-component'));
});
test('state bridge rejects prototype keys, excessive depth, bytes and non-finite numbers',()=>{
  assert(safeUIState({$count:2,form:{name:{value:'你好',componentType:'Input'}}}));
  for(const state of [null,[],{$x:Infinity},JSON.parse('{"__proto__":{}}'),{$text:'x'.repeat(65000)},{$list:Array(1025).fill(0)}])assert.equal(safeUIState(state),null);
  let deep={};for(let i=0;i<14;i++)deep={next:deep};assert.equal(safeUIState(deep),null);
});
