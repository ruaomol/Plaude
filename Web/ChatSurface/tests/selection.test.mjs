import test from 'node:test';
import assert from 'node:assert/strict';
import {boundedSelectionHistory,splitQuotedMessage} from '../selection-model.mjs';
import {fitSelectionRect,resizeSelectionRect,selectionBounds} from '../selection-layout.mjs';

test('selected quote blocks replay separately without consuming the actual question',()=>{
  assert.deepEqual(splitQuotedMessage('> first\n> \n> second\n\n> 另一段\n\nExplain this\nwith a second line'),{quotes:['first\n\nsecond','另一段'],text:'Explain this\nwith a second line'});
  assert.deepEqual(splitQuotedMessage('ordinary\n> nested quote'),{quotes:[],text:'ordinary\n> nested quote'});
  assert.deepEqual(splitQuotedMessage('> > nested\n\nquestion'),{quotes:['> nested'],text:'question'});
  assert.deepEqual(splitQuotedMessage('>     code\n>   indentation\n\nwhy?'),{quotes:['    code\n  indentation'],text:'why?'});
});

test('follow-up context removes complete old exchanges rather than orphaning an assistant reply',()=>{
  const history=Array.from({length:12},(_,i)=>({role:i%2?'assistant':'user',content:String(i).repeat(100)}));
  const bounded=boundedSelectionHistory(history);
  assert.equal(bounded.length,8);assert.equal(bounded[0].role,'user');assert.equal(bounded.at(-1).role,'assistant');
  const big=boundedSelectionHistory(Array.from({length:8},(_,i)=>({role:i%2?'assistant':'user',content:'x'.repeat(7000)})));
  assert.equal(big.length,2);assert.equal(big[0].role,'user');
});

test('selection windows stay usable within the viewport and native composer inset',()=>{
  const bounds=selectionBounds(420,600,130);
  assert.deepEqual(fitSelectionRect({x:900,y:900,width:500,height:400},bounds),{x:12,y:58,width:396,height:400});
  const tiny=selectionBounds(240,310,130),rect=fitSelectionRect({x:-10,y:-40,width:384,height:300},tiny);
  assert.equal(rect.width,tiny.width);assert.equal(rect.height,tiny.height);assert.equal(rect.x,tiny.left);assert.equal(rect.y,tiny.top);
  const automatic=fitSelectionRect({x:100,y:550,width:384,measuredHeight:260},selectionBounds(840,780,130));
  assert.equal(automatic.y,378);assert.equal(automatic.height,undefined);
});

test('all eight resize edges preserve their opposite edge and clamp without a ratio lock',()=>{
  const bounds=selectionBounds(1200,1000,130),rect={x:250,y:180,width:400,height:300};
  for(const edge of ['n','e','s','w','ne','se','sw','nw']){
    const resized=resizeSelectionRect(rect,edge,48,32,bounds);
    assert.equal(resized.x,rect.x+(edge.includes('w')?48:0));
    assert.equal(resized.y,rect.y+(edge.includes('n')?32:0));
    assert.equal(resized.width,rect.width+(edge.includes('e')?48:edge.includes('w')?-48:0));
    assert.equal(resized.height,rect.height+(edge.includes('s')?32:edge.includes('n')?-32:0));
  }
  assert.deepEqual(resizeSelectionRect(rect,'se',-900,-900,bounds),{x:250,y:180,width:280,height:224});
});

test('pointer selection must belong to its prose and actually change the range',async()=>{
  const {TranscriptSelectionIntent}=await import('../selection-model.mjs');
  const source={},other={},text={};
  const range=(start,end)=>({startContainer:text,startOffset:start,endContainer:text,endOffset:end});
  const before=range(0,8),after=range(1,12);
  const selected=range=>({source,range});
  const selection=range=>({rangeCount:1,isCollapsed:false,getRangeAt:()=>range});
  const intent=new TranscriptSelectionIntent();
  assert.equal(intent.accepts(selected(before)),true,'Accessibility selection works before a pointer gesture');
  intent.begin(null,selection(before),1);intent.end(1);
  assert.equal(intent.accepts(selected(before)),false,'Dragging a window/control must not rediscover old selected prose');
  intent.begin(other,selection(before),2);intent.end(2);
  assert.equal(intent.accepts(selected(after)),false,'A drag in another message cannot open a toolbar on this message');
  intent.begin(source,selection(before),3);
  assert.equal(intent.accepts(selected(after)),false,'No toolbar appears while still dragging');
  intent.end(3);assert.equal(intent.accepts(selected(before)),false,'Unchanged text is not a new selection');
  assert.equal(intent.accepts(selected(after)),true,'A new range in the actual source is accepted');
  intent.begin(source,selection(before),4);intent.changed(null);intent.end(4);
  assert.equal(intent.accepts(selected(before)),true,'Collapsing then selecting the same phrase remains deliberate selection');
});

test('native drag, cancelled pointer and stale release stay cancelled until a new selection action',async()=>{
  const {TranscriptSelectionIntent}=await import('../selection-model.mjs');
  const source={},text={},range={startContainer:text,startOffset:0,endContainer:text,endOffset:8};
  const selected={source,range},intent=new TranscriptSelectionIntent();
  intent.cancel();assert.equal(intent.accepts(selected),false,"A file dragged in from another app has no document pointerdown");
  intent.begin(source,null,5);intent.cancel();
  assert.equal(intent.end(5),false);
  assert.equal(intent.accepts(selected),false,'dragstart/drop cannot become text selection on pointerup or late selectionchange');
  intent.keyboard();assert.equal(intent.accepts(selected),true,'Shift arrows and select all recover the keyboard selection path');
  intent.begin(source,null,6);
  assert.equal(intent.end(5),false);assert.equal(intent.accepts(selected),false,'An old pointer cannot finish a replacement gesture');
  assert.equal(intent.end(6),true);assert.equal(intent.accepts(selected),true);
});
