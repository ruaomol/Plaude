import test from 'node:test';
import assert from 'node:assert/strict';
import {conversationSegments,codeBlocks,linkedFile} from '../model.mjs';
import {botReplyPresentation} from '../bot-thread-model.mjs';
import {providerCodeBlocks} from '../provider-renderer-shared.mjs';
import {antigravityBlocks} from '../antigravity-flow.mjs';

test('image results remain in the conversation when later tools or replies arrive',()=>{
 const image={id:'image',kind:'tool',toolName:'image_generate',widget:{type:'image_generation',status:'completed'}};
 const rows=[image,{id:'later',kind:'tool',toolName:'terminal'},{id:'answer',kind:'assistant',text:'Done'}];
 assert.equal(conversationSegments(rows)[0].kind,'widget');
 assert.equal(conversationSegments(rows)[0].items[0],image);
 assert.equal(codeBlocks(rows)[0].kind,'item');
 const bot=botReplyPresentation({items:rows});
 assert.ok(bot.visible.includes(image));
 assert.ok(!bot.records.includes(image));
});

test('the image tool keeps its position and identity from generation through display or stopping',()=>{
 const before={id:'intro',kind:'assistant',text:'Creating it'};
 const after={id:'caption',kind:'assistant',text:'Here it is'};
 for(const status of ['running','loading','completed','failed','stopped']){
  const image={id:'image',kind:'tool',toolName:'image_generate',pending:status==='running',widget:{type:'image_generation',status}};
  const rows=[before,image,after];
  assert.deepEqual(conversationSegments(rows).map(segment=>[segment.kind,segment.items[0].id]),[
   ['response','intro'],['widget','image'],['response','caption'],
  ]);
  assert.deepEqual(codeBlocks(rows).map(block=>block.id),['intro','image','caption']);
  assert.ok(botReplyPresentation({items:rows,active:status==='running'}).visible.includes(image));
 }
});

test('codex and antigravity image_generation widgets break out of tool clusters and stay inline',()=>{
 const skill={id:'skill',kind:'tool',toolName:'skill_read',skill:true,subject:'imagegen'};
 const image={id:'codex:img-1',kind:'tool',toolName:'codex_image_generation',providerToolKind:'imageGeneration',widget:{type:'image_generation',status:'completed',provider:'codex'}};
 const shell={id:'codex:sh-1',kind:'tool',toolName:'terminal',command:'python3 upscale.py'};
 const blocks=providerCodeBlocks([skill,image,shell]);
 assert.deepEqual(blocks.map(b=>[b.kind,b.id]),[['tools','skill'],['item','codex:img-1'],['tools','codex:sh-1']]);

 const agShell={id:'ag:sh-1',kind:'tool',toolName:'run_command',providerToolKind:'execute'};
 const agImage={id:'ag:img-1',kind:'tool',toolName:'generate_image',widget:{type:'image_generation',status:'running',provider:'antigravity'}};
 const agProse={id:'ag:a-1',kind:'assistant',text:'正在为您生成插画，请稍候……'};
 const agBlocks=antigravityBlocks([agShell,agImage,agProse]);
 assert.deepEqual(agBlocks.map(b=>[b.kind,b.id]),[['work','ag:sh-1'],['item','ag:img-1'],['item','ag:a-1']]);
});

test('linkedFile resolves sandbox:/ paths and workspace relativePath image links',()=>{
 const files=[
  {id:'f1',name:'portrait.png',path:'/Users/test/.codex/generated_images/t1/portrait.png',href:'file:///Users/test/.codex/generated_images/t1/portrait.png'},
  {id:'f2',name:'upscaled.png',path:'/Users/test/work/output/upscaled.png',relativePath:'output/upscaled.png',href:'file:///Users/test/work/output/upscaled.png'},
 ];
 assert.equal(linkedFile('sandbox:/Users/test/.codex/generated_images/t1/portrait.png',files)?.id,'f1');
 assert.equal(linkedFile('output/upscaled.png',files)?.id,'f2');
 assert.equal(linkedFile('./output/upscaled.png',files)?.id,'f2');
});
