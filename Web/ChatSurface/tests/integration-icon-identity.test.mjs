import test from 'node:test';
import assert from 'node:assert/strict';
import {catalogIconIdentity as icon} from '../catalog-icon-model.mjs';
import {catalogIconURL} from '../customization-model.mjs';
import seed from '../../../Resources/RuntimeBridge/pi-discovery.json' with {type:'json'};

test('every bundled MCP provider keeps its local drawing when installed under a different name',()=>{
 const expected=['notebook','check','brush','workflow','brush','book','cloud','database','book','chart','balance','terminal'];
 assert.deepEqual(seed.connector.items.map(row=>icon(row).subject),expected);
 for(const row of seed.connector.items){
  assert.deepEqual(icon(row),icon({id:'mcp:mine',name:'mine',provider:row.provider,category:'http'}));
 }
});
test('package and provider identities do not inherit the registry namespace or transport',()=>{
 for(const [name,subject] of [['pi-subagents','workflow'],['pi-mcp-adapter','puzzle'],['pi-hermes-memory','memory'],['pi-permission-system','key'],['pi-web-access','search'],['browser-loop','browser'],['pi-background-tasks','check']]){
  const registered=icon({name:'@vendor/'+name,id:'npm:@vendor/'+name});
  assert.equal(registered.subject,subject);
  assert.deepEqual(registered,icon({name,id:'local:123'}));
 }
 assert.equal(icon({id:'registry:io.github.upstash/context7',name:'Context7',category:'http'}).subject,'book');
 assert.equal(icon({provider:'mcp.notion.com.invalid',name:'Slack',id:'mcp:slack'}).subject,'chat');
 assert.equal(catalogIconURL('data:image/svg+xml;base64,PHN2Zz4='),null);
});
