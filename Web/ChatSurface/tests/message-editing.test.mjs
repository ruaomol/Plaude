import test from 'node:test';
import assert from 'node:assert/strict';
import {canSaveMessageEdit,MessageEditKeys} from '../message-editing.mjs';
function key(key,options={},target=new EventTarget()){
  return {key,currentTarget:target,...options,nativeEvent:{timeStamp:1000,...options},preventDefault(){this.prevented=true;},stopPropagation(){this.stopped=true;}};
}
function input(type){const event=new Event('beforeinput',{cancelable:true});Object.defineProperty(event,'inputType',{value:type});return event;}
test('editing cannot resubmit unchanged, blank or locked text; meaningful whitespace is preserved',()=>{
  assert.equal(canSaveMessageEdit('原文','原文'),false);
  assert.equal(canSaveMessageEdit('原文',' \n\t'),false);
  assert.equal(canSaveMessageEdit('原文','新文',true),false);
  assert.equal(canSaveMessageEdit('原文',' 原文\n'),true);
});
test('Return saves, Shift Return inserts a line, and Escape cancels without bubbling',()=>{
  const keys=new MessageEditKeys();let saved=0,cancelled=0;
  const options={save:()=>saved++,cancel:()=>cancelled++,canSave:()=>true};
  const newline=key('Enter',{shiftKey:true});keys.handle(newline,options);assert.equal(saved,0);assert.equal(newline.prevented,undefined);
  const enter=key('Enter');keys.handle(enter,options);assert.equal(saved,1);assert.equal(enter.prevented,true);
  const escape=key('Escape');keys.handle(escape,options);assert.equal(cancelled,1);assert.equal(escape.stopped,true);
});
test('WebKit IME confirmation never submits; a following paragraph Enter can submit exactly once',()=>{
  const keys=new MessageEditKeys(),target=new EventTarget();let saved=0;
  const options={save:()=>saved++,cancel:()=>{},canSave:()=>true,appleWebKit:true};
  keys.handle(key('Enter',{isComposing:true,keyCode:229},target),options);assert.equal(saved,0);
  keys.compositionEnd(1000);keys.handle(key('Enter',{timeStamp:1100},target),options);
  target.dispatchEvent(input('insertCompositionText'));assert.equal(saved,0);
  keys.compositionEnd(2000);keys.handle(key('Enter',{timeStamp:2100},target),options);
  const paragraph=input('insertParagraph');target.dispatchEvent(paragraph);assert.equal(paragraph.defaultPrevented,true);assert.equal(saved,1);
  target.dispatchEvent(input('insertLineBreak'));assert.equal(saved,1);
  keys.dispose();
});
